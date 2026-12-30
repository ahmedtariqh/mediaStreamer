import 'media_url.dart';

class MediaClassification {
  final String mediaType;
  final bool isAudio;
  final bool isSubtitle;
  final bool isSocialPage;

  const MediaClassification({
    required this.mediaType,
    this.isAudio = false,
    this.isSubtitle = false,
    this.isSocialPage = false,
  });
}

/// Multi-layer ad, tracker, popup, and redirect blocker modeled after
/// Web Video Caster's browser protection, plus media/subtitle URL classification.
class BrowserAdBlocker {
  BrowserAdBlocker._();

  static const String desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  /// CAPTCHA & essential auth hosts that must never be blocked.
  static const Set<String> _captchaAllowHosts = {
    'recaptcha.net',
    'gstatic.com',
    'hcaptcha.com',
    'challenges.cloudflare.com',
    'turnstile.cloudflare.com',
    'arkoselabs.com',
    'funcaptcha.com',
  };

  /// Ad, tracker, popunder, and streaming-site redirect networks.
  static const Set<String> _blockedHosts = {
    // Major ad & tracking networks
    'doubleclick.net',
    'googleadservices.com',
    'googlesyndication.com',
    'adservice.google.com',
    'pagead2.googlesyndication.com',
    'tpc.googlesyndication.com',
    'google-analytics.com',
    'googletagmanager.com',
    'googletagservices.com',
    'amazon-adsystem.com',
    'adnxs.com',
    'adsrvr.org',
    'advertising.com',
    'adform.net',
    'criteo.com',
    'criteo.net',
    'taboola.com',
    'outbrain.com',
    'rubiconproject.com',
    'pubmatic.com',
    'openx.net',
    'moatads.com',
    'moat.com',
    'scorecardresearch.com',
    'quantserve.com',
    'casalemedia.com',
    'indexww.com',
    'smartadserver.com',
    'yieldmo.com',
    'sharethrough.com',
    'teads.tv',
    'bidswitch.net',
    'rlcdn.com',
    'demdex.net',
    'krxd.net',
    'bluekai.com',
    'exelator.com',
    'mathtag.com',
    'serving-sys.com',
    'flashtalking.com',
    'adroll.com',
    'zemanta.com',
    'mgid.com',
    'revcontent.com',
    'adskeeper.com',
    'adskeeper.co.uk',
    'bidvertiser.com',
    'infolinks.com',
    'media.net',
    'zedo.com',
    'undertone.com',
    'spotxchange.com',
    'springserve.com',
    'imasdk.googleapis.com',
    // Streaming-site popunder, push-ad & redirect networks
    'popads.net',
    'popcash.net',
    'propellerads.com',
    'propellerclick.com',
    'propu.sh',
    'monetag.com',
    'alwingulla.com',
    'glizauvo.net',
    'onmarshtompor.com',
    'exoclick.com',
    'exosrv.com',
    'realsrv.com',
    'juicyads.com',
    'adsterra.com',
    'highperformanceformat.com',
    'profitablegatecpm.com',
    'topcreativeformat.com',
    'effectivegatecpm.com',
    'hilltopads.net',
    'hilltopads.com',
    'onclicka.com',
    'onclickalgo.com',
    'onclickmax.com',
    'clickadu.com',
    'clickadilla.com',
    'galaksion.com',
    'admaven.com',
    'dolohen.com',
    'pushame.com',
    'richpush.co',
    'richads.com',
    'trafficjunky.net',
    'trafficstars.com',
    'tsyndicate.com',
    'adspyglass.com',
    'a-ads.com',
    'acscdn.com',
    'adtng.com',
    'adxpansion.com',
    'bebi.com',
    'betteradsystem.com',
    'bidgear.com',
    'cleverwebserver.com',
    'ero-advertising.com',
    'evadav.com',
    'go2cloud.org',
    'histats.com',
    'inpagepush.com',
    'kadam.net',
    'maidenhead.io',
    'mellowads.com',
    'notifpush.com',
    'o333o.com',
    'oclasrv.com',
    'popmyads.com',
    'popunder.net',
    'pushground.com',
    'pushhouse.com',
    'rtmark.net',
    'runative-syndicate.com',
    'syndication.exdynsrv.com',
    'exdynsrv.com',
    'trackvoluum.com',
    'voluumtrk.com',
    'zeropark.com',
    'mc.yandex.ru',
    'an.yandex.ru',
    'connect.facebook.net',
    'ads-twitter.com',
    'analytics.tiktok.com',
    'bat.bing.com',
    'hotjar.com',
    'fullstory.com',
    'clarity.ms',
  };

  /// Path/query fragments strongly indicative of ad scripts or popunder loaders.
  static final RegExp _blockedPathPattern = RegExp(
    r'(/pagead/|/adserver/|/adsystem/|/popunder|/popads|/vast\.xml|/vpaid|'
    r'doubleclick\.net|googlesyndication\.com|ad_status|adframe\.js|'
    r'prebid\.js|pop\.min\.js|show_ads\.js)',
    caseSensitive: false,
  );

  static const Set<String> _blockedSchemes = {
    'intent',
    'market',
    'tel',
    'sms',
    'whatsapp',
    'tg',
    'fb',
    'instagram',
    'mailto',
  };

  /// Returns true if [host] matches any entry in [domains] (exact or subdomain).
  static bool matchesDomainSet(String host, Set<String> domains) {
    final normalized = host.toLowerCase().trim();
    if (normalized.isEmpty) return false;
    if (domains.contains(normalized)) return true;
    var dot = normalized.indexOf('.');
    while (dot != -1 && dot + 1 < normalized.length) {
      final parent = normalized.substring(dot + 1);
      if (domains.contains(parent)) return true;
      dot = normalized.indexOf('.', dot + 1);
    }
    return false;
  }

  /// Extracts a registrable-like base domain (e.g. "sub.example.com" -> "example.com").
  static String baseDomain(String host) {
    final h = host.toLowerCase().trim();
    if (h.isEmpty) return '';
    final parts = h.split('.').where((p) => p.isNotEmpty).toList();
    if (parts.length <= 2) return h;
    // Handle common 2-part ccTLDs like co.uk, com.br, com.eg
    final lastTwo = '${parts[parts.length - 2]}.${parts.last}';
    const multiPartTlds = {
      'co.uk',
      'org.uk',
      'com.au',
      'com.br',
      'com.eg',
      'co.jp',
      'co.kr',
      'com.mx',
      'com.tr',
    };
    if (multiPartTlds.contains(lastTwo) && parts.length >= 3) {
      return '${parts[parts.length - 3]}.$lastTwo';
    }
    return lastTwo;
  }

  static bool isBlockedHost(String host) {
    if (matchesDomainSet(host, _captchaAllowHosts)) return false;
    return matchesDomainSet(host, _blockedHosts);
  }

  /// Checks whether a sub-resource network request should be blocked.
  static bool shouldBlockRequest(Uri uri) {
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    if (matchesDomainSet(host, _captchaAllowHosts)) return false;
    if (matchesDomainSet(host, _blockedHosts)) return true;

    // Never block actual media streams or subtitle files by path heuristic.
    if (classifyMediaUrl(uri.toString()) != null) return false;

    final pathAndQuery = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
    return _blockedPathPattern.hasMatch(pathAndQuery);
  }

  /// Checks whether a top-level navigation looks like an ad/popup/hijack redirect.
  static bool isSuspiciousNavigation(
    Uri target, {
    Uri? currentPage,
    required bool adBlockEnabled,
    required bool redirectBlockEnabled,
  }) {
    final scheme = target.scheme.toLowerCase();
    if (scheme == 'about' || scheme == 'data' || scheme == 'blob') {
      return false;
    }
    if (redirectBlockEnabled && _blockedSchemes.contains(scheme)) {
      return true;
    }
    if (scheme != 'http' && scheme != 'https') {
      return redirectBlockEnabled;
    }
    final host = target.host.toLowerCase();
    if (matchesDomainSet(host, _captchaAllowHosts)) return false;
    if (adBlockEnabled && isBlockedHost(host)) {
      return true;
    }
    if (redirectBlockEnabled &&
        currentPage != null &&
        currentPage.host.isNotEmpty) {
      final pathAndQuery = target.hasQuery
          ? '${target.path}?${target.query}'
          : target.path;
      if (_blockedPathPattern.hasMatch(pathAndQuery) &&
          baseDomain(host) != baseDomain(currentPage.host)) {
        return true;
      }
    }
    return false;
  }

  /// Classifies a URL as a playable/downloadable media or subtitle resource.
  static MediaClassification? classifyMediaUrl(String url) {
    if (url.isEmpty || url.startsWith('data:') || url.startsWith('blob:')) {
      return null;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return null;
    final host = uri.host.toLowerCase();
    if (isBlockedHost(host)) return null;

    if (MediaUrl.isSocialVideo(url)) {
      return const MediaClassification(
        mediaType: 'Web Video',
        isSocialPage: true,
      );
    }

    final lowerPath = uri.path.toLowerCase();
    final lowerFull = url.toLowerCase();

    // Ignore HLS/DASH segment chunks to avoid flooding the detected media list
    if (lowerPath.endsWith('.ts') ||
        lowerPath.endsWith('.m4s') ||
        lowerPath.endsWith('.cmfv') ||
        lowerPath.endsWith('.cmfa')) {
      return null;
    }

    if (lowerPath.endsWith('.m3u8') || lowerFull.contains('.m3u8?')) {
      return const MediaClassification(mediaType: 'HLS (m3u8)');
    }
    if (lowerPath.endsWith('.mpd') || lowerFull.contains('.mpd?')) {
      return const MediaClassification(mediaType: 'DASH (mpd)');
    }
    if (lowerPath.endsWith('.mp4') ||
        lowerPath.endsWith('.m4v') ||
        lowerFull.contains('.mp4?')) {
      return const MediaClassification(mediaType: 'MP4');
    }
    if (lowerPath.endsWith('.mkv') || lowerFull.contains('.mkv?')) {
      return const MediaClassification(mediaType: 'MKV');
    }
    if (lowerPath.endsWith('.webm') || lowerFull.contains('.webm?')) {
      return const MediaClassification(mediaType: 'WEBM');
    }
    if (lowerPath.endsWith('.mov') || lowerFull.contains('.mov?')) {
      return const MediaClassification(mediaType: 'MOV');
    }
    if (lowerPath.endsWith('.mp3') || lowerFull.contains('.mp3?')) {
      return const MediaClassification(mediaType: 'MP3', isAudio: true);
    }
    if (lowerPath.endsWith('.m4a') || lowerFull.contains('.m4a?')) {
      return const MediaClassification(mediaType: 'M4A', isAudio: true);
    }
    if (lowerPath.endsWith('.aac') ||
        lowerPath.endsWith('.ogg') ||
        lowerPath.endsWith('.flac') ||
        lowerPath.endsWith('.opus')) {
      final ext = lowerPath.split('.').last.toUpperCase();
      return MediaClassification(mediaType: ext, isAudio: true);
    }
    if (lowerPath.endsWith('.vtt') ||
        lowerPath.endsWith('.srt') ||
        lowerPath.endsWith('.ass') ||
        lowerFull.contains('.vtt?') ||
        lowerFull.contains('.srt?')) {
      return const MediaClassification(mediaType: 'Subtitles', isSubtitle: true);
    }
    return null;
  }

  /// Derives a clean display name from a media URL or fallback page title.
  static String displayNameForMedia(String url, {String? pageTitle}) {
    final uri = Uri.tryParse(url);
    final segment = uri?.pathSegments.lastWhere(
      (s) => s.isNotEmpty,
      orElse: () => '',
    );
    if (pageTitle != null && pageTitle.trim().isNotEmpty) {
      if (segment == null ||
          segment.isEmpty ||
          segment == 'master.m3u8' ||
          segment == 'index.m3u8' ||
          segment == 'playlist.m3u8' ||
          segment.length < 5) {
        return pageTitle.trim();
      }
    }
    if (segment != null && segment.isNotEmpty) {
      return Uri.decodeComponent(segment);
    }
    return pageTitle?.trim().isNotEmpty == true
        ? pageTitle!.trim()
        : 'Video Stream';
  }

  /// Injected at document end when ad/popup blocking is enabled:
  /// suppresses unrequested window.open popups and transparent click-hijack overlays
  /// while leaving video players and CAPTCHAs untouched.
  static const String popupAndOverlayShieldJs = r'''
(function() {
  if (window.__msShieldInstalled) return;
  window.__msShieldInstalled = true;
  try {
    const origOpen = window.open;
    window.open = function(url, target, features) {
      if (!url || typeof url !== 'string') return null;
      try {
        const parsed = new URL(url, window.location.href);
        if (parsed.hostname && parsed.hostname !== window.location.hostname) {
          return null;
        }
      } catch (_) {
        return null;
      }
      return origOpen ? origOpen.apply(window, arguments) : null;
    };
  } catch (_) {}

  function cleanOverlays() {
    try {
      const selectors = [
        'iframe[src*="doubleclick"]',
        'iframe[src*="googlesyndication"]',
        'iframe[src*="popads"]',
        'iframe[src*="exoclick"]',
        'iframe[src*="adsterra"]',
        'iframe[src*="propeller"]',
        'ins.adsbygoogle',
        '[id*="google_ads_iframe"]',
        '.popunder',
        '.ad-overlay'
      ];
      document.querySelectorAll(selectors.join(',')).forEach(el => {
        el.style.setProperty('display', 'none', 'important');
      });
    } catch (_) {}
  }
  cleanOverlays();
  setTimeout(cleanOverlays, 1500);
})();
''';

  /// Scans the active DOM for HTML5 <video>, <audio>, <source>, and <track> URLs.
  static const String domMediaScannerJs = r'''
(function() {
  const found = [];
  const seen = new Set();
  function add(url, kind) {
    if (!url || typeof url !== 'string') return;
    if (url.startsWith('blob:') || url.startsWith('data:')) return;
    try {
      const abs = new URL(url, window.location.href).href;
      if (!seen.has(abs)) {
        seen.add(abs);
        found.push({ url: abs, kind: kind });
      }
    } catch (_) {}
  }
  document.querySelectorAll('video').forEach(v => {
    add(v.currentSrc || v.src, 'video');
    v.querySelectorAll('source').forEach(s => add(s.src, 'video'));
    v.querySelectorAll('track').forEach(t => add(t.src, 'subtitle'));
  });
  document.querySelectorAll('audio').forEach(a => {
    add(a.currentSrc || a.src, 'audio');
    a.querySelectorAll('source').forEach(s => add(s.src, 'audio'));
  });
  return found;
})();
''';
}
