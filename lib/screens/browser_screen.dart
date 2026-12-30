import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../models/detected_video.dart';
import '../playback/media_entry.dart';
import '../playback/mini_player.dart';
import '../playback/playback_controller.dart';
import '../playback/player_screen.dart';
import '../services/browser_ad_blocker.dart';
import '../services/browser_state_service.dart';
import '../services/download_manager.dart';
import 'bookmarks_screen.dart';
import 'history_screen.dart';

class _LiveTab {
  BrowserTabState state;
  final GlobalKey webViewKey = GlobalKey();
  final FindInteractionController findController = FindInteractionController();
  InAppWebViewController? controller;
  double progress = 0;
  bool canGoBack = false;
  bool canGoForward = false;
  int blockedCount = 0;
  final List<DetectedVideo> detectedMedia = [];
  final Set<String> temporarilyAllowedHosts = {};

  _LiveTab(this.state);
}

class BrowserScreen extends StatefulWidget {
  final String? initialUrl;

  const BrowserScreen({super.key, this.initialUrl});

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen>
    with WidgetsBindingObserver {
  final TextEditingController _urlController = TextEditingController();
  final FocusNode _urlFocusNode = FocusNode();
  final TextEditingController _findController = TextEditingController();

  final List<_LiveTab> _tabs = [];
  String _activeTabId = '';
  bool _initialized = false;
  bool _isBookmarked = false;
  bool _showFindBar = false;
  bool _isFullscreen = false;

  // Settings (persisted)
  bool _adBlockEnabled = true;
  bool _popupBlockEnabled = true;
  bool _redirectBlockEnabled = true;
  bool _desktopMode = false;
  String _homepage = BrowserStateService.defaultHomepage;

  int _tabSeed = 0;

  _LiveTab? get _activeTab {
    if (_tabs.isEmpty) return null;
    for (final t in _tabs) {
      if (t.state.id == _activeTabId) return t;
    }
    return _tabs.first;
  }

  int get _activeTabIndex {
    final idx = _tabs.indexWhere((t) => t.state.id == _activeTabId);
    return idx >= 0 ? idx : 0;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _urlFocusNode.addListener(() {
      if (_urlFocusNode.hasFocus) {
        _urlController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _urlController.text.length,
        );
      }
    });
    _bootstrap();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      unawaited(_persistSession());
    }
  }

  String _nextTabId() =>
      'tab_${DateTime.now().microsecondsSinceEpoch}_${++_tabSeed}';

  Future<void> _bootstrap() async {
    final results = await Future.wait([
      BrowserStateService.getAdBlockEnabled(),
      BrowserStateService.getPopupBlockEnabled(),
      BrowserStateService.getRedirectBlockEnabled(),
      BrowserStateService.getDesktopModeEnabled(),
      BrowserStateService.getHomepage(),
      BrowserStateService.getSession(),
    ]);
    if (!mounted) return;

    _adBlockEnabled = results[0] as bool;
    _popupBlockEnabled = results[1] as bool;
    _redirectBlockEnabled = results[2] as bool;
    _desktopMode = results[3] as bool;
    _homepage = results[4] as String;
    final savedSession = results[5] as BrowserSession?;

    if (savedSession != null && savedSession.tabs.isNotEmpty) {
      for (final tabState in savedSession.tabs) {
        _tabs.add(_LiveTab(tabState));
      }
      _activeTabId = savedSession.activeTabId;
      if (!_tabs.any((t) => t.state.id == _activeTabId)) {
        _activeTabId = _tabs.first.state.id;
      }
    }

    if (widget.initialUrl != null && widget.initialUrl!.trim().isNotEmpty) {
      final target = _normalizeInputUrl(widget.initialUrl!);
      final existing = _tabs.where((t) => t.state.url == target).firstOrNull;
      if (existing != null) {
        _activeTabId = existing.state.id;
      } else {
        final tab = _LiveTab(
          BrowserTabState(id: _nextTabId(), url: target, title: 'Loading...'),
        );
        _tabs.add(tab);
        _activeTabId = tab.state.id;
      }
    } else if (_tabs.isEmpty) {
      final tab = _LiveTab(
        BrowserTabState(id: _nextTabId(), url: _homepage, title: 'New Tab'),
      );
      _tabs.add(tab);
      _activeTabId = tab.state.id;
    }

    final active = _activeTab!;
    _urlController.text = active.state.url;
    _initialized = true;
    setState(() {});
    unawaited(_refreshBookmarkStatus(active.state.url));
    unawaited(_persistSession());
  }

  Future<void> _persistSession() async {
    if (!_initialized) return;
    await BrowserStateService.saveSession(
      BrowserSession(
        tabs: _tabs.map((t) => t.state).toList(),
        activeTabId: _activeTabId,
      ),
    );
  }

  Future<void> _refreshBookmarkStatus(String url) async {
    final bookmarked = await BrowserStateService.isBookmarked(url);
    if (!mounted) return;
    if (_activeTab?.state.url == url && _isBookmarked != bookmarked) {
      setState(() => _isBookmarked = bookmarked);
    }
  }

  String _normalizeInputUrl(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return _homepage;
    final parsed = Uri.tryParse(value);
    if (parsed != null && parsed.hasScheme) {
      return value;
    }
    if (value.contains('.') && !value.contains(' ')) {
      return 'https://$value';
    }
    return 'https://duckduckgo.com/?q=${Uri.encodeQueryComponent(value)}';
  }

  InAppWebViewSettings _buildSettings({required bool isPrivate}) =>
      InAppWebViewSettings(
        javaScriptEnabled: true,
        javaScriptCanOpenWindowsAutomatically: true,
        supportMultipleWindows: true,
        useShouldOverrideUrlLoading: true,
        useShouldInterceptRequest: true,
        useOnDownloadStart: true,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        cacheEnabled: !isPrivate,
        thirdPartyCookiesEnabled: true,
        incognito: isPrivate,
        userAgent: _desktopMode ? BrowserAdBlocker.desktopUserAgent : '',
        preferredContentMode: _desktopMode
            ? UserPreferredContentMode.DESKTOP
            : UserPreferredContentMode.RECOMMENDED,
      );

  Future<void> _applySettingsToAllTabs({bool reloadActive = false}) async {
    for (final tab in _tabs) {
      await tab.controller?.setSettings(
        settings: _buildSettings(isPrivate: tab.state.isPrivate),
      );
    }
    if (reloadActive) {
      await _activeTab?.controller?.reload();
    }
  }

  void _openNewTab(String url, {bool isPrivate = false, bool activate = true}) {
    final normalized = _normalizeInputUrl(url);
    final tab = _LiveTab(
      BrowserTabState(
        id: _nextTabId(),
        url: normalized,
        title: isPrivate ? 'Private Tab' : 'New Tab',
        isPrivate: isPrivate,
      ),
    );
    setState(() {
      _tabs.add(tab);
      if (activate) {
        _activeTabId = tab.state.id;
        _urlController.text = normalized;
      }
    });
    if (activate) {
      unawaited(_refreshBookmarkStatus(normalized));
    }
    unawaited(_persistSession());
  }

  void _switchToTab(String id) {
    final tab = _tabs.where((t) => t.state.id == id).firstOrNull;
    if (tab == null) return;
    setState(() {
      _activeTabId = tab.state.id;
      _urlController.text = tab.state.url;
      _showFindBar = false;
    });
    unawaited(_refreshBookmarkStatus(tab.state.url));
    unawaited(_persistSession());
  }

  void _closeTab(String id) {
    final idx = _tabs.indexWhere((t) => t.state.id == id);
    if (idx == -1) return;
    final closing = _tabs[idx];
    unawaited(closing.controller?.stopLoading());
    unawaited(
      closing.controller?.loadUrl(
        urlRequest: URLRequest(url: WebUri('about:blank')),
      ),
    );
    setState(() {
      _tabs.removeAt(idx);
      if (_tabs.isEmpty) {
        final fresh = _LiveTab(
          BrowserTabState(id: _nextTabId(), url: _homepage, title: 'New Tab'),
        );
        _tabs.add(fresh);
        _activeTabId = fresh.state.id;
      } else if (_activeTabId == id) {
        final nextIdx = idx.clamp(0, _tabs.length - 1);
        _activeTabId = _tabs[nextIdx].state.id;
      }
      _urlController.text = _activeTab?.state.url ?? _homepage;
    });
    if (_activeTab != null) {
      unawaited(_refreshBookmarkStatus(_activeTab!.state.url));
    }
    unawaited(_persistSession());
  }

  void _recordMedia(_LiveTab tab, String url, {String? explicitKind}) {
    if (!mounted) return;
    final classification = BrowserAdBlocker.classifyMediaUrl(url);
    final isVideoFallback = explicitKind == 'video';
    final isAudioFallback = explicitKind == 'audio';
    final isSubFallback = explicitKind == 'subtitle';

    if (classification == null &&
        !isVideoFallback &&
        !isAudioFallback &&
        !isSubFallback) {
      return;
    }

    final mediaType =
        classification?.mediaType ??
        (isSubFallback
            ? 'Subtitles'
            : isAudioFallback
            ? 'Audio'
            : 'HTML5 Video');
    final isAudio = classification?.isAudio ?? isAudioFallback;
    final isSubtitle = classification?.isSubtitle ?? isSubFallback;
    final isSocial = classification?.isSocialPage ?? false;

    final video = DetectedVideo(
      url: url,
      mediaType: mediaType,
      name: isSocial
          ? (tab.state.title.isNotEmpty && tab.state.title != 'Loading...'
                ? tab.state.title
                : 'Page Video')
          : BrowserAdBlocker.displayNameForMedia(
              url,
              pageTitle: tab.state.title,
            ),
      pageTitle: tab.state.title,
      referer: tab.state.url,
      isAudio: isAudio,
      isSubtitle: isSubtitle,
      isSocialPage: isSocial,
    );

    if (tab.detectedMedia.contains(video)) return;

    setState(() {
      if (isSocial) {
        tab.detectedMedia.insert(0, video);
      } else {
        tab.detectedMedia.add(video);
      }
    });
    if (!tab.state.isPrivate && !isSubtitle) {
      unawaited(BrowserStateService.addVideoHistory(video));
    }
  }

  Future<void> _scanDomForMedia(_LiveTab tab, {bool showFeedback = false}) async {
    try {
      final result = await tab.controller?.evaluateJavascript(
        source: BrowserAdBlocker.domMediaScannerJs,
      );
      var added = 0;
      if (result is List) {
        final before = tab.detectedMedia.length;
        for (final item in result) {
          if (item is Map) {
            final url = (item['url'] ?? '').toString();
            final kind = (item['kind'] ?? '').toString();
            if (url.isNotEmpty) {
              _recordMedia(tab, url, explicitKind: kind);
            }
          }
        }
        added = tab.detectedMedia.length - before;
      }
      if (showFeedback && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(
              added > 0
                  ? 'Found $added additional media stream(s)'
                  : 'Page scan complete (${tab.detectedMedia.length} total)',
            ),
          ),
        );
      }
    } catch (_) {}
  }

  void _showBlockedNotice({
    required _LiveTab tab,
    required String label,
    required Uri target,
    required bool openInNewTab,
  }) {
    if (!mounted) return;
    final host = target.host.isNotEmpty ? target.host : target.scheme;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 3),
          content: Text('$label ($host)'),
          action: SnackBarAction(
            label: 'Allow',
            onPressed: () {
              if (target.host.isNotEmpty) {
                tab.temporarilyAllowedHosts.add(target.host.toLowerCase());
              }
              if (openInNewTab) {
                _openNewTab(target.toString(), isPrivate: tab.state.isPrivate);
              } else {
                tab.controller?.loadUrl(
                  urlRequest: URLRequest(url: WebUri.uri(target)),
                );
              }
            },
          ),
        ),
      );
  }

  Future<void> _handleBackPressed() async {
    if (_showFindBar) {
      await _closeFindBar();
      return;
    }
    final tab = _activeTab;
    if (tab != null && tab.controller != null) {
      final canBack = await tab.controller!.canGoBack();
      if (canBack) {
        await tab.controller!.goBack();
        return;
      }
    }
    await _persistSession();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _closeFindBar() async {
    final tab = _activeTab;
    try {
      await tab?.findController.clearMatches();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _showFindBar = false;
      _findController.clear();
    });
  }

  Future<void> _playMedia(DetectedVideo video) async {
    if (video.isSocialPage) {
      await _persistSession();
      if (mounted) Navigator.pop(context, video.url);
      return;
    }
    final entry = MediaEntry(
      uri: video.url,
      title: video.name,
      audio: video.isAudio,
      sourceUrl: video.referer,
    );
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => MediaPlayerScreen(items: [entry])),
    );
  }

  Future<void> _enqueueMedia(DetectedVideo video) async {
    if (video.isSocialPage) {
      await _persistSession();
      if (mounted) Navigator.pop(context, video.url);
      return;
    }
    final entry = MediaEntry(
      uri: video.url,
      title: video.name,
      audio: video.isAudio,
      sourceUrl: video.referer,
    );
    try {
      await PlaybackController.instance.command('enqueue', {
        'items': [entry.toMap()],
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Added to playback queue: ${video.name}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not enqueue: $e')));
    }
  }

  Future<void> _startDownload(DetectedVideo video) async {
    if (video.isSocialPage) {
      await _persistSession();
      if (mounted) Navigator.pop(context, video.url);
      return;
    }
    try {
      await DownloadManager().startGenericDownload(
        video.url,
        video.name,
        referer: video.referer,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Download queued: ${video.name}')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start download: $error')),
      );
    }
  }

  void _showDetectedMediaSheet() {
    final tab = _activeTab;
    if (tab == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) => DefaultTabController(
          length: 2,
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * 0.72,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                  child: Row(
                    children: [
                      const Icon(Icons.cast_connected, color: Colors.greenAccent),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Detected Media (${tab.detectedMedia.length})',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          await _scanDomForMedia(tab, showFeedback: true);
                          if (sheetContext.mounted) {
                            setSheetState(() {});
                          }
                        },
                        icon: const Icon(Icons.radar, size: 18),
                        label: const Text('Scan'),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(sheetContext),
                      ),
                    ],
                  ),
                ),
                const TabBar(
                  tabs: [
                    Tab(text: 'This Page'),
                    Tab(text: 'Video History'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      _buildMediaList(
                        sheetContext,
                        tab.detectedMedia,
                        emptyText:
                            'No videos detected yet.\nStart playing a video on the page or tap Scan.',
                      ),
                      FutureBuilder<List<DetectedVideo>>(
                        future: BrowserStateService.getVideoHistory(),
                        builder: (c, snap) {
                          final items = snap.data ?? const [];
                          return _buildMediaList(
                            sheetContext,
                            items,
                            emptyText: 'No previously detected videos.',
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        );
      },
    );
  }

  Widget _buildMediaList(
    BuildContext sheetContext,
    List<DetectedVideo> items, {
    required String emptyText,
  }) {
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            emptyText,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white60),
          ),
        ),
      );
    }
    return ListView.separated(
      itemCount: items.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, index) {
        final video = items[index];
        final icon = video.isSubtitle
            ? Icons.subtitles_outlined
            : video.isAudio
            ? Icons.audiotrack
            : video.isSocialPage
            ? Icons.ondemand_video
            : Icons.movie_outlined;
        return ListTile(
          leading: Icon(icon, color: Colors.greenAccent),
          title: Text(
            video.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${video.mediaType} · ${Uri.tryParse(video.url)?.host ?? ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!video.isSubtitle)
                IconButton(
                  icon: const Icon(Icons.play_arrow_rounded),
                  tooltip: video.isSocialPage
                      ? 'Choose format'
                      : 'Play in MediaStreamer',
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    _playMedia(video);
                  },
                ),
              if (!video.isSubtitle)
                IconButton(
                  icon: const Icon(Icons.download_rounded),
                  tooltip: 'Download',
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    _startDownload(video);
                  },
                ),
              PopupMenuButton<String>(
                onSelected: (action) {
                  Navigator.pop(sheetContext);
                  switch (action) {
                    case 'queue':
                      _enqueueMedia(video);
                      break;
                    case 'copy':
                      Clipboard.setData(ClipboardData(text: video.url));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Stream URL copied')),
                      );
                      break;
                  }
                },
                itemBuilder: (_) => [
                  if (!video.isSubtitle && !video.isSocialPage)
                    const PopupMenuItem(
                      value: 'queue',
                      child: Text('Add to playback queue'),
                    ),
                  const PopupMenuItem(
                    value: 'copy',
                    child: Text('Copy stream URL'),
                  ),
                ],
              ),
            ],
          ),
          onTap: () {
            Navigator.pop(sheetContext);
            if (video.isSubtitle) {
              Clipboard.setData(ClipboardData(text: video.url));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Subtitle URL copied')),
              );
            } else {
              _playMedia(video);
            }
          },
        );
      },
    );
  }

  void _showTabsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.72,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                  child: Row(
                    children: [
                      Text(
                        'Tabs (${_tabs.length})',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetContext);
                          _openNewTab(_homepage, isPrivate: true);
                        },
                        icon: const Icon(Icons.privacy_tip_outlined, size: 18),
                        label: const Text('Private'),
                      ),
                      FilledButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetContext);
                          _openNewTab(_homepage);
                        },
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('New Tab'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _tabs.length,
                    itemBuilder: (_, index) {
                      final tab = _tabs[index];
                      final isActive = tab.state.id == _activeTabId;
                      return ListTile(
                        selected: isActive,
                        leading: Icon(
                          tab.state.isPrivate
                              ? Icons.privacy_tip
                              : Icons.public,
                          color: tab.state.isPrivate
                              ? Colors.purpleAccent
                              : isActive
                              ? Theme.of(context).colorScheme.primary
                              : Colors.white60,
                        ),
                        title: Text(
                          tab.state.title.isNotEmpty
                              ? tab.state.title
                              : tab.state.url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          Uri.tryParse(tab.state.url)?.host.isNotEmpty == true
                              ? Uri.parse(tab.state.url).host
                              : tab.state.url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: () {
                            Navigator.pop(sheetContext);
                            _closeTab(tab.state.id);
                          },
                        ),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          _switchToTab(tab.state.id);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _toggleBookmark() async {
    final tab = _activeTab;
    if (tab == null) return;
    final url = tab.state.url;
    if (url.isEmpty) return;
    if (_isBookmarked) {
      await BrowserStateService.removeBookmark(url);
      if (!mounted) return;
      setState(() => _isBookmarked = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Bookmark removed')));
    } else {
      final title = tab.state.title.isNotEmpty ? tab.state.title : url;
      await BrowserStateService.addBookmark(url, title);
      if (!mounted) return;
      setState(() => _isBookmarked = true);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Bookmark added')));
    }
  }

  Future<void> _handleMenuSelection(String choice) async {
    final tab = _activeTab;
    switch (choice) {
      case 'desktop':
        setState(() => _desktopMode = !_desktopMode);
        await BrowserStateService.setDesktopModeEnabled(_desktopMode);
        await _applySettingsToAllTabs(reloadActive: true);
        break;
      case 'adblock':
        setState(() => _adBlockEnabled = !_adBlockEnabled);
        await BrowserStateService.setAdBlockEnabled(_adBlockEnabled);
        await tab?.controller?.reload();
        break;
      case 'popupblock':
        setState(() => _popupBlockEnabled = !_popupBlockEnabled);
        await BrowserStateService.setPopupBlockEnabled(_popupBlockEnabled);
        break;
      case 'redirectblock':
        setState(() => _redirectBlockEnabled = !_redirectBlockEnabled);
        await BrowserStateService.setRedirectBlockEnabled(
          _redirectBlockEnabled,
        );
        break;
      case 'bookmarks':
        final selectedUrl = await Navigator.push<String>(
          context,
          MaterialPageRoute(builder: (_) => const BookmarksScreen()),
        );
        if (selectedUrl != null && mounted) {
          _loadUrlInActiveTab(selectedUrl);
        }
        break;
      case 'history':
        final selectedUrl = await Navigator.push<String>(
          context,
          MaterialPageRoute(builder: (_) => const HistoryScreen()),
        );
        if (selectedUrl != null && mounted) {
          _loadUrlInActiveTab(selectedUrl);
        }
        break;
      case 'scan_media':
        if (tab != null) {
          await _scanDomForMedia(tab, showFeedback: true);
        }
        break;
      case 'find':
        setState(() => _showFindBar = !_showFindBar);
        break;
      case 'set_homepage':
        if (tab != null && tab.state.url.isNotEmpty) {
          _homepage = tab.state.url;
          await BrowserStateService.setHomepage(_homepage);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Homepage set to $_homepage')),
            );
          }
        }
        break;
      case 'copy_url':
        if (tab != null && tab.state.url.isNotEmpty) {
          await Clipboard.setData(ClipboardData(text: tab.state.url));
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Page URL copied')));
          }
        }
        break;
      case 'clear_cache':
        await InAppWebViewController.clearAllCache();
        await CookieManager.instance().deleteAllCookies();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Browser cache and cookies cleared')),
          );
        }
        break;
    }
  }

  void _loadUrlInActiveTab(String raw) {
    final normalized = _normalizeInputUrl(raw);
    _urlController.text = normalized;
    final tab = _activeTab;
    if (tab == null) return;
    tab.state = tab.state.copyWith(url: normalized);
    tab.controller?.loadUrl(urlRequest: URLRequest(url: WebUri(normalized)));
    unawaited(_persistSession());
  }

  Widget _buildTabWebView(_LiveTab tab) {
    return InAppWebView(
      key: tab.webViewKey,
      findInteractionController: tab.findController,
      initialUrlRequest: URLRequest(url: WebUri(tab.state.url)),
      initialSettings: _buildSettings(isPrivate: tab.state.isPrivate),
      onWebViewCreated: (controller) {
        tab.controller = controller;
      },
      shouldOverrideUrlLoading: (controller, navigationAction) async {
        final webUri = navigationAction.request.url;
        if (webUri == null) return NavigationActionPolicy.ALLOW;
        final uri = Uri.tryParse(webUri.toString());
        if (uri == null) return NavigationActionPolicy.ALLOW;

        final hostLower = uri.host.toLowerCase();
        if (!tab.temporarilyAllowedHosts.contains(hostLower)) {
          final currentUri = Uri.tryParse(tab.state.url);
          if (BrowserAdBlocker.isSuspiciousNavigation(
            uri,
            currentPage: currentUri,
            adBlockEnabled: _adBlockEnabled,
            redirectBlockEnabled: _redirectBlockEnabled,
          )) {
            tab.blockedCount++;
            if (mounted &&
                tab.state.id == _activeTabId &&
                navigationAction.isForMainFrame != false) {
              _showBlockedNotice(
                tab: tab,
                label: 'Redirect blocked',
                target: uri,
                openInNewTab: false,
              );
            }
            return NavigationActionPolicy.CANCEL;
          }
        }

        _recordMedia(tab, webUri.toString());
        return NavigationActionPolicy.ALLOW;
      },
      shouldInterceptRequest: (controller, request) async {
        final rawUrl = request.url.toString();
        final uri = Uri.tryParse(rawUrl);
        if (uri != null &&
            _adBlockEnabled &&
            !tab.temporarilyAllowedHosts.contains(uri.host.toLowerCase()) &&
            BrowserAdBlocker.shouldBlockRequest(uri)) {
          tab.blockedCount++;
          return WebResourceResponse(
            contentType: 'text/plain',
            contentEncoding: 'utf-8',
            statusCode: 204,
            reasonPhrase: 'Blocked',
            data: Uint8List(0),
          );
        }
        _recordMedia(tab, rawUrl);
        return null;
      },
      onLoadStart: (controller, url) {
        if (!mounted || url == null) return;
        final urlStr = url.toString();
        setState(() {
          tab.state = tab.state.copyWith(url: urlStr);
          tab.detectedMedia.clear();
          tab.blockedCount = 0;
          if (tab.state.id == _activeTabId && !_urlFocusNode.hasFocus) {
            _urlController.text = urlStr;
          }
        });
        _recordMedia(tab, urlStr);
        if (tab.state.id == _activeTabId) {
          unawaited(_refreshBookmarkStatus(urlStr));
        }
        unawaited(_persistSession());
      },
      onTitleChanged: (controller, title) {
        if (!mounted || title == null || title.trim().isEmpty) return;
        setState(() {
          tab.state = tab.state.copyWith(title: title.trim());
        });
        unawaited(_persistSession());
      },
      onLoadStop: (controller, url) async {
        if (_adBlockEnabled || _popupBlockEnabled) {
          try {
            await controller.evaluateJavascript(
              source: BrowserAdBlocker.popupAndOverlayShieldJs,
            );
          } catch (_) {}
        }
        await _scanDomForMedia(tab);
        if (url != null) {
          final urlStr = url.toString();
          final title = (await controller.getTitle())?.trim() ?? '';
          if (mounted) {
            setState(() {
              tab.state = tab.state.copyWith(
                url: urlStr,
                title: title.isNotEmpty ? title : tab.state.title,
              );
              if (tab.state.id == _activeTabId && !_urlFocusNode.hasFocus) {
                _urlController.text = urlStr;
              }
            });
          }
          if (!tab.state.isPrivate) {
            await BrowserStateService.addHistory(
              urlStr,
              title.isNotEmpty ? title : urlStr,
            );
          }
          await _persistSession();
        }
      },
      onProgressChanged: (controller, p) async {
        final back = await controller.canGoBack();
        final forward = await controller.canGoForward();
        if (!mounted) return;
        setState(() {
          tab.progress = p / 100.0;
          tab.canGoBack = back;
          tab.canGoForward = forward;
        });
      },
      onUpdateVisitedHistory: (controller, url, isReload) async {
        if (!mounted || url == null) return;
        final urlStr = url.toString();
        final back = await controller.canGoBack();
        final forward = await controller.canGoForward();
        if (!mounted) return;
        final changed = tab.state.url != urlStr;
        setState(() {
          tab.state = tab.state.copyWith(url: urlStr);
          tab.canGoBack = back;
          tab.canGoForward = forward;
          if (changed && tab.state.id == _activeTabId && !_urlFocusNode.hasFocus) {
            _urlController.text = urlStr;
          }
        });
        if (changed) {
          _recordMedia(tab, urlStr);
          if (tab.state.id == _activeTabId) {
            unawaited(_refreshBookmarkStatus(urlStr));
          }
          unawaited(_persistSession());
        }
      },
      onDownloadStartRequest: (controller, downloadRequest) async {
        final urlStr = downloadRequest.url.toString();
        if (urlStr.isEmpty) return;
        final name = (downloadRequest.suggestedFilename ?? '').trim().isNotEmpty
            ? downloadRequest.suggestedFilename!.trim()
            : BrowserAdBlocker.displayNameForMedia(
                urlStr,
                pageTitle: tab.state.title,
              );
        try {
          await DownloadManager().startGenericDownload(
            urlStr,
            name,
            referer: tab.state.url,
          );
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Download queued: $name')),
          );
        } catch (error) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not start download: $error')),
          );
        }
      },
      onEnterFullscreen: (controller) {
        _isFullscreen = true;
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      },
      onExitFullscreen: (controller) {
        _isFullscreen = false;
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        SystemChrome.setPreferredOrientations(const []);
      },
      onCreateWindow: (controller, createWindowAction) async {
        final targetWebUri = createWindowAction.request.url;
        final targetUri = targetWebUri != null
            ? Uri.tryParse(targetWebUri.toString())
            : null;
        if (_popupBlockEnabled) {
          tab.blockedCount++;
          if (mounted && targetUri != null && tab.state.id == _activeTabId) {
            _showBlockedNotice(
              tab: tab,
              label: 'Popup blocked',
              target: targetUri,
              openInNewTab: true,
            );
          }
          return false;
        }
        if (targetWebUri != null) {
          _openNewTab(targetWebUri.toString(), isPrivate: tab.state.isPrivate);
        }
        return false;
      },
    );
  }

  @override
  void dispose() {
    if (_isFullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(const []);
    }
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_persistSession());
    _urlController.dispose();
    _urlFocusNode.dispose();
    _findController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = _activeTab;
    final mediaCount = active?.detectedMedia.length ?? 0;
    final blockedCount = active?.blockedCount ?? 0;
    final progress = active?.progress ?? 1.0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_handleBackPressed());
        }
      },
      child: MediaScaffold(
        appBar: AppBar(
          titleSpacing: 0,
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Close browser',
            onPressed: () async {
              await _persistSession();
              if (context.mounted) Navigator.pop(context);
            },
          ),
          title: Container(
            height: 40,
            margin: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white10,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const SizedBox(width: 8),
                Icon(
                  active?.state.isPrivate == true
                      ? Icons.privacy_tip
                      : (_adBlockEnabled ? Icons.shield : Icons.public),
                  size: 16,
                  color: active?.state.isPrivate == true
                      ? Colors.purpleAccent
                      : (_adBlockEnabled ? Colors.greenAccent : Colors.white54),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _urlController,
                    focusNode: _urlFocusNode,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.go,
                    style: const TextStyle(fontSize: 14),
                    decoration: const InputDecoration(
                      hintText: 'Search or enter URL',
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(vertical: 10),
                    ),
                    onSubmitted: _loadUrlInActiveTab,
                  ),
                ),
                IconButton(
                  icon: Icon(
                    _isBookmarked ? Icons.star : Icons.star_border,
                    size: 18,
                    color: _isBookmarked ? Colors.amber : Colors.white70,
                  ),
                  tooltip: _isBookmarked ? 'Remove bookmark' : 'Add bookmark',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 34),
                  onPressed: _toggleBookmark,
                ),
                IconButton(
                  icon: Icon(
                    progress < 1.0 ? Icons.close : Icons.refresh,
                    size: 18,
                  ),
                  tooltip: progress < 1.0 ? 'Stop' : 'Reload',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 34),
                  onPressed: () {
                    if (progress < 1.0) {
                      active?.controller?.stopLoading();
                    } else {
                      active?.controller?.reload();
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              onSelected: _handleMenuSelection,
              itemBuilder: (_) => <PopupMenuEntry<String>>[
                const PopupMenuItem(
                  value: 'bookmarks',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.bookmarks),
                    title: Text('Bookmarks'),
                  ),
                ),
                const PopupMenuItem(
                  value: 'history',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.history),
                    title: Text('History'),
                  ),
                ),
                const PopupMenuItem(
                  value: 'scan_media',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.radar),
                    title: Text('Scan page for videos'),
                  ),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'adblock',
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.shield),
                    title: Text(
                      blockedCount > 0
                          ? 'Ad Blocker ($blockedCount blocked)'
                          : 'Ad Blocker',
                    ),
                    trailing: _adBlockEnabled
                        ? const Icon(Icons.check, color: Colors.greenAccent)
                        : null,
                  ),
                ),
                PopupMenuItem(
                  value: 'popupblock',
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.open_in_new_off),
                    title: const Text('Popup Blocker'),
                    trailing: _popupBlockEnabled
                        ? const Icon(Icons.check, color: Colors.greenAccent)
                        : null,
                  ),
                ),
                PopupMenuItem(
                  value: 'redirectblock',
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.block),
                    title: const Text('Redirect Blocker'),
                    trailing: _redirectBlockEnabled
                        ? const Icon(Icons.check, color: Colors.greenAccent)
                        : null,
                  ),
                ),
                PopupMenuItem(
                  value: 'desktop',
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.desktop_windows),
                    title: const Text('Desktop Site'),
                    trailing: _desktopMode
                        ? const Icon(Icons.check, color: Colors.greenAccent)
                        : null,
                  ),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: 'find',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.search),
                    title: Text('Find in page'),
                  ),
                ),
                const PopupMenuItem(
                  value: 'set_homepage',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.home_outlined),
                    title: Text('Set as homepage'),
                  ),
                ),
                const PopupMenuItem(
                  value: 'copy_url',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.link),
                    title: Text('Copy page URL'),
                  ),
                ),
                const PopupMenuItem(
                  value: 'clear_cache',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.cleaning_services_outlined),
                    title: Text('Clear cache & cookies'),
                  ),
                ),
              ],
            ),
          ],
        ),
        body: !_initialized
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  if (progress < 1.0)
                    LinearProgressIndicator(
                      minHeight: 2.5,
                      value: progress,
                      backgroundColor: Colors.transparent,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        theme.colorScheme.primary,
                      ),
                    ),
                  if (_showFindBar)
                    Material(
                      color: const Color(0xff1e1e1e),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _findController,
                                autofocus: true,
                                decoration: const InputDecoration(
                                  hintText: 'Find in page...',
                                  border: InputBorder.none,
                                  isDense: true,
                                ),
                                onChanged: (text) {
                                  if (text.isEmpty) {
                                    active?.findController.clearMatches();
                                  } else {
                                    active?.findController.findAll(find: text);
                                  }
                                },
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.keyboard_arrow_up),
                              onPressed: () => active?.findController.findNext(
                                forward: false,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.keyboard_arrow_down),
                              onPressed: () => active?.findController.findNext(
                                forward: true,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: _closeFindBar,
                            ),
                          ],
                        ),
                      ),
                    ),
                  Expanded(
                    child: IndexedStack(
                      index: _activeTabIndex,
                      children: _tabs.map(_buildTabWebView).toList(),
                    ),
                  ),
                ],
              ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Material(
            color: const Color(0xff181818),
            child: SizedBox(
              height: 52,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_ios_new, size: 19),
                    tooltip: 'Back',
                    onPressed: active?.canGoBack == true
                        ? () => active?.controller?.goBack()
                        : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.arrow_forward_ios, size: 19),
                    tooltip: 'Forward',
                    onPressed: active?.canGoForward == true
                        ? () => active?.controller?.goForward()
                        : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.home_outlined, size: 22),
                    tooltip: 'Home',
                    onPressed: () => _loadUrlInActiveTab(_homepage),
                  ),
                  InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: _showDetectedMediaSheet,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: mediaCount > 0
                            ? Colors.greenAccent.withValues(alpha: 0.2)
                            : Colors.white10,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: mediaCount > 0
                              ? Colors.greenAccent
                              : Colors.white24,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.play_circle_outline,
                            size: 18,
                            color: mediaCount > 0
                                ? Colors.greenAccent
                                : Colors.white70,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '$mediaCount',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: mediaCount > 0
                                  ? Colors.greenAccent
                                  : Colors.white70,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: _showTabsSheet,
                    child: Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.white70, width: 1.6),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${_tabs.length}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
