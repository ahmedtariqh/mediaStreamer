import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import '../services/database_service.dart';
import 'media_entry.dart';
import 'media_preferences.dart';

class PlaybackController extends ChangeNotifier with WidgetsBindingObserver {
  static final instance = PlaybackController._();
  PlaybackController._();
  static const channel = MethodChannel('com.mediastreamer/player');
  Map<String, dynamic> state = {};
  bool pip = false, _busy = false, _foreground = true;
  Timer? _poller;
  int _lastSave = 0, _queueVersion = -1;
  bool _disposed = false, _hasDetails = false, _initialized = false;
  String? actionError;
  Object? _queueRaw;
  List<MediaEntry> _queueCache = const [];
  List<MediaEntry> get queue {
    final raw = state['queue'];
    if (!identical(_queueRaw, raw)) {
      _queueCache = ((raw as List?) ?? [])
          .map((x) => MediaEntry.fromMap(x as Map))
          .toList(growable: false);
      _queueRaw = raw;
    }
    return _queueCache;
  }

  int get index => (state['index'] as num?)?.toInt() ?? 0;
  MediaEntry? get current => queue.elementAtOrNull(index);
  bool get playing => state['playing'] == true;
  bool get visible => state['visible'] == true && current != null;
  bool get audioOnly => state['audioOnly'] == true || current?.audio == true;
  int get position => (state['position'] as num?)?.toInt() ?? 0;
  int get duration => (state['duration'] as num?)?.toInt() ?? 0;
  double get rate => (state['rate'] as num?)?.toDouble() ?? 1;
  Future<void> init() async {
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    channel.setMethodCallHandler((call) async {
      if (call.method == 'pipChanged') {
        pip = call.arguments == true;
        notifyListeners();
        if (pip) _schedulePoll();
      }
    });
    await refresh(full: true);
    _schedulePoll();
  }

  void _schedulePoll() {
    _poller?.cancel();
    if (!_initialized || _disposed || (!_foreground && !pip)) return;
    final delay = (playing || state['buffering'] == true)
        ? const Duration(milliseconds: 500)
        : const Duration(milliseconds: 2000);
    _poller = Timer(delay, () async {
      if (_disposed) return;
      if (_foreground || pip) {
        await refresh();
      }
      _schedulePoll();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      unawaited(refresh(full: true).then((_) => _schedulePoll()));
    } else if (!pip) {
      _poller?.cancel();
    }
  }

  bool _stateChanged(Map<String, dynamic> prev, Map<String, dynamic> next) {
    const keys = [
      'queueVersion',
      'index',
      'position',
      'duration',
      'playing',
      'visible',
      'buffering',
      'error',
      'rate',
      'repeat',
      'shuffle',
      'volume',
      'audioOnly',
      'a',
      'b',
      'sleepUntil',
      'castName',
      'completedUri',
    ];
    for (final k in keys) {
      if (prev[k] != next[k]) return true;
    }
    return !identical(prev['queue'], next['queue']);
  }

  Future<void> refresh({bool full = false}) async {
    if (_busy) return;
    _busy = true;
    try {
      final wantFull = full || !_hasDetails;
      final m = await channel.invokeMapMethod<String, dynamic>('snapshot', {
        'queueVersion': _queueVersion,
        'full': wantFull,
      });
      if (m != null) {
        final merged = Map<String, dynamic>.from(m);
        if (!merged.containsKey('queue') && state.containsKey('queue')) {
          merged['queue'] = state['queue'];
        }
        if (!wantFull) {
          for (final k in const [
            'audioTracks',
            'subtitleTracks',
            'videoTracks',
            'audioTrack',
            'subtitleTrack',
            'videoTrack',
            'audioDelay',
            'subtitleDelay',
            'chapters',
            'eqPresets',
            'eqFrequencies',
            'mediaDetails',
          ]) {
            if (!merged.containsKey(k) && state.containsKey(k)) {
              merged[k] = state[k];
            }
          }
        } else if (merged.containsKey('eqPresets')) {
          _hasDetails = true;
        }
        final qv = (merged['queueVersion'] as num?)?.toInt();
        if (qv != null) _queueVersion = qv;
        final prev = state;
        state = merged;
        if (wantFull || _stateChanged(prev, merged)) {
          notifyListeners();
        }
      }
      if (visible &&
          duration > 0 &&
          DateTime.now().millisecondsSinceEpoch - _lastSave > 5000) {
        _lastSave = DateTime.now().millisecondsSinceEpoch;
        await DatabaseService.savePlaybackPosition(
          filePath: current!.uri,
          title: current!.title,
          positionMs: position,
          durationMs: duration,
        );
      }
    } catch (e) {
      debugPrint('Playback state: $e');
    } finally {
      _busy = false;
    }
  }

  Future<void> command(
    String name, [
    Map<String, dynamic> args = const {},
  ]) async {
    try {
      await channel.invokeMethod(name, args);
      actionError = null;
      await refresh(full: true);
      _schedulePoll();
    } catch (e) {
      actionError = e is PlatformException ? e.message : e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> open(
    List<MediaEntry> items, {
    int index = 0,
    bool shuffle = false,
  }) async {
    if (items.isEmpty) return;
    index = index.clamp(0, items.length - 1);
    final old = await DatabaseService.getPlaybackPosition(items[index].uri);
    await command('settings', MediaPreferences.instance.controls);
    await command('open', {
      'items': items.map((x) => x.toMap()).toList(),
      'index': index,
      'legacyPosition': old?['positionMs'] ?? 0,
    });
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await command('shuffle', {'value': shuffle});
  }

  Future<List<MediaEntry>> pick([String kind = 'pickMedia']) async =>
      ((await channel.invokeListMethod(kind)) ?? [])
          .map((x) => MediaEntry.fromMap(x as Map))
          .toList();
  Future<void> seek(int ms) => command('seek', {
    'position': ms.clamp(0, duration > 0 ? duration : 1 << 53),
  });
  @override
  void dispose() {
    _disposed = true;
    _poller?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
