import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:media_streamer/models/detected_video.dart';
import 'package:media_streamer/services/browser_ad_blocker.dart';
import 'package:media_streamer/services/browser_state_service.dart';

void main() {
  group('BrowserAdBlocker', () {
    test('blocks known ad and streaming popunder domains', () {
      expect(
        BrowserAdBlocker.shouldBlockRequest(
          Uri.parse('https://ads.doubleclick.net/pagead/view'),
        ),
        isTrue,
      );
      expect(
        BrowserAdBlocker.shouldBlockRequest(
          Uri.parse('https://cdn.popads.net/pop.js'),
        ),
        isTrue,
      );
      expect(
        BrowserAdBlocker.shouldBlockRequest(
          Uri.parse('https://s1.adsterra.com/banner.js'),
        ),
        isTrue,
      );
    });

    test('never blocks CAPTCHA hosts or legitimate video streams', () {
      expect(
        BrowserAdBlocker.shouldBlockRequest(
          Uri.parse('https://challenges.cloudflare.com/turnstile/v0/api.js'),
        ),
        isFalse,
      );
      expect(
        BrowserAdBlocker.shouldBlockRequest(
          Uri.parse('https://cdn.example.com/hls/master.m3u8?token=abc'),
        ),
        isFalse,
      );
    });

    test('flags intent and cross-domain ad redirects', () {
      final current = Uri.parse('https://movies.example.com/watch/1');
      expect(
        BrowserAdBlocker.isSuspiciousNavigation(
          Uri.parse('intent://open/#Intent;scheme=app;end'),
          currentPage: current,
          adBlockEnabled: true,
          redirectBlockEnabled: true,
        ),
        isTrue,
      );
      expect(
        BrowserAdBlocker.isSuspiciousNavigation(
          Uri.parse('https://go.propellerclick.com/click?id=1'),
          currentPage: current,
          adBlockEnabled: true,
          redirectBlockEnabled: true,
        ),
        isTrue,
      );
      expect(
        BrowserAdBlocker.isSuspiciousNavigation(
          Uri.parse('https://movies.example.com/watch/2'),
          currentPage: current,
          adBlockEnabled: true,
          redirectBlockEnabled: true,
        ),
        isFalse,
      );
    });

    test('classifies HLS, DASH, MP4, audio, subtitles and ignores segments', () {
      expect(
        BrowserAdBlocker.classifyMediaUrl(
          'https://cdn.example.com/video/master.m3u8?token=1',
        )?.mediaType,
        'HLS (m3u8)',
      );
      expect(
        BrowserAdBlocker.classifyMediaUrl(
          'https://cdn.example.com/video/manifest.mpd',
        )?.mediaType,
        'DASH (mpd)',
      );
      expect(
        BrowserAdBlocker.classifyMediaUrl(
          'https://cdn.example.com/video/episode.mp4',
        )?.mediaType,
        'MP4',
      );
      expect(
        BrowserAdBlocker.classifyMediaUrl(
          'https://cdn.example.com/audio/track.mp3',
        )?.isAudio,
        isTrue,
      );
      expect(
        BrowserAdBlocker.classifyMediaUrl(
          'https://cdn.example.com/subs/en.vtt',
        )?.isSubtitle,
        isTrue,
      );
      expect(
        BrowserAdBlocker.classifyMediaUrl(
          'https://cdn.example.com/hls/seg-001.ts',
        ),
        isNull,
      );
    });
  });

  group('BrowserStateService session and video history', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('persists non-private tabs and excludes private tabs', () async {
      await BrowserStateService.saveSession(
        const BrowserSession(
          tabs: [
            BrowserTabState(
              id: 't1',
              url: 'https://example.com',
              title: 'Example',
            ),
            BrowserTabState(
              id: 't2',
              url: 'https://secret.example.com',
              title: 'Private',
              isPrivate: true,
            ),
          ],
          activeTabId: 't2',
        ),
      );
      final restored = await BrowserStateService.getSession();
      expect(restored, isNotNull);
      expect(restored!.tabs.length, 1);
      expect(restored.tabs.first.id, 't1');
      expect(restored.activeTabId, 't1');
    });

    test('persists and deduplicates detected video history', () async {
      await BrowserStateService.addVideoHistory(
        DetectedVideo(
          url: 'https://cdn.example.com/a.m3u8',
          mediaType: 'HLS (m3u8)',
          name: 'Stream A',
        ),
      );
      await BrowserStateService.addVideoHistory(
        DetectedVideo(
          url: 'https://cdn.example.com/a.m3u8',
          mediaType: 'HLS (m3u8)',
          name: 'Stream A Updated',
        ),
      );
      final history = await BrowserStateService.getVideoHistory();
      expect(history.length, 1);
      expect(history.first.name, 'Stream A Updated');
    });
  });
}
