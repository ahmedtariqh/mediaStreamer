import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/detected_video.dart';

class BrowserBookmark {
  final String url;
  final String title;
  final DateTime addedAt;

  BrowserBookmark({
    required this.url,
    required this.title,
    required this.addedAt,
  });

  Map<String, dynamic> toJson() => {
    'url': url,
    'title': title,
    'addedAt': addedAt.toIso8601String(),
  };

  factory BrowserBookmark.fromJson(Map<String, dynamic> json) =>
      BrowserBookmark(
        url: json['url'],
        title: json['title'],
        addedAt: DateTime.parse(json['addedAt']),
      );
}

class BrowserHistoryItem {
  final String url;
  final String title;
  final DateTime visitedAt;

  BrowserHistoryItem({
    required this.url,
    required this.title,
    required this.visitedAt,
  });

  Map<String, dynamic> toJson() => {
    'url': url,
    'title': title,
    'visitedAt': visitedAt.toIso8601String(),
  };

  factory BrowserHistoryItem.fromJson(Map<String, dynamic> json) =>
      BrowserHistoryItem(
        url: json['url'],
        title: json['title'],
        visitedAt: DateTime.parse(json['visitedAt']),
      );
}

class BrowserTabState {
  final String id;
  final String url;
  final String title;
  final bool isPrivate;

  const BrowserTabState({
    required this.id,
    required this.url,
    required this.title,
    this.isPrivate = false,
  });

  BrowserTabState copyWith({String? url, String? title, bool? isPrivate}) =>
      BrowserTabState(
        id: id,
        url: url ?? this.url,
        title: title ?? this.title,
        isPrivate: isPrivate ?? this.isPrivate,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'url': url,
    'title': title,
    'isPrivate': isPrivate,
  };

  factory BrowserTabState.fromJson(Map<String, dynamic> json) =>
      BrowserTabState(
        id: (json['id'] ?? '').toString(),
        url: (json['url'] ?? BrowserStateService.defaultHomepage).toString(),
        title: (json['title'] ?? 'New Tab').toString(),
        isPrivate: json['isPrivate'] == true,
      );
}

class BrowserSession {
  final List<BrowserTabState> tabs;
  final String activeTabId;

  const BrowserSession({required this.tabs, required this.activeTabId});

  Map<String, dynamic> toJson() => {
    'tabs': tabs.where((t) => !t.isPrivate).map((t) => t.toJson()).toList(),
    'activeTabId': activeTabId,
  };

  factory BrowserSession.fromJson(Map<String, dynamic> json) {
    final rawTabs = (json['tabs'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(BrowserTabState.fromJson)
        .where((t) => t.id.isNotEmpty && t.url.isNotEmpty)
        .toList();
    return BrowserSession(
      tabs: rawTabs,
      activeTabId: (json['activeTabId'] ?? '').toString(),
    );
  }
}

class BrowserStateService {
  static const String defaultHomepage = 'https://duckduckgo.com/';

  static const String _bookmarksKey = 'browser_bookmarks';
  static const String _historyKey = 'browser_history';
  static const String _videoHistoryKey = 'browser_video_history';
  static const String _sessionKey = 'browser_session_v1';
  static const String _homepageKey = 'browser_homepage';
  static const String _adBlockKey = 'browser_ad_block';
  static const String _popupBlockKey = 'browser_popup_block';
  static const String _redirectBlockKey = 'browser_redirect_block';
  static const String _desktopModeKey = 'browser_desktop_mode';

  static Future<List<BrowserBookmark>> getBookmarks() async {
    final prefs = await SharedPreferences.getInstance();
    final String? data = prefs.getString(_bookmarksKey);
    if (data == null) return [];
    try {
      final List<dynamic> jsonList = jsonDecode(data);
      return jsonList
          .whereType<Map<String, dynamic>>()
          .map(BrowserBookmark.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> addBookmark(String url, String title) async {
    final bookmarks = await getBookmarks();
    if (!bookmarks.any((b) => b.url == url)) {
      bookmarks.insert(
        0,
        BrowserBookmark(url: url, title: title, addedAt: DateTime.now()),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _bookmarksKey,
        jsonEncode(bookmarks.map((b) => b.toJson()).toList()),
      );
    }
  }

  static Future<void> removeBookmark(String url) async {
    final bookmarks = await getBookmarks();
    bookmarks.removeWhere((b) => b.url == url);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _bookmarksKey,
      jsonEncode(bookmarks.map((b) => b.toJson()).toList()),
    );
  }

  static Future<bool> isBookmarked(String url) async {
    final bookmarks = await getBookmarks();
    return bookmarks.any((b) => b.url == url);
  }

  static Future<List<BrowserHistoryItem>> getHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final String? data = prefs.getString(_historyKey);
    if (data == null) return [];
    try {
      final List<dynamic> jsonList = jsonDecode(data);
      return jsonList
          .whereType<Map<String, dynamic>>()
          .map(BrowserHistoryItem.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> addHistory(String url, String title) async {
    if (url.isEmpty || url.startsWith('about:')) return;
    final history = await getHistory();
    history.removeWhere((item) => item.url == url);
    history.insert(
      0,
      BrowserHistoryItem(url: url, title: title, visitedAt: DateTime.now()),
    );

    if (history.length > 200) {
      history.removeRange(200, history.length);
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _historyKey,
      jsonEncode(history.map((h) => h.toJson()).toList()),
    );
  }

  static Future<void> clearHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_historyKey);
  }

  static Future<List<DetectedVideo>> getVideoHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final data = prefs.getString(_videoHistoryKey);
    if (data == null) return [];
    try {
      final list = jsonDecode(data) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(DetectedVideo.fromJson)
          .where((v) => v.url.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> addVideoHistory(DetectedVideo video) async {
    if (video.url.isEmpty || video.isSubtitle) return;
    final items = await getVideoHistory();
    items.removeWhere((v) => v.url == video.url);
    items.insert(0, video);
    if (items.length > 100) {
      items.removeRange(100, items.length);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _videoHistoryKey,
      jsonEncode(items.map((v) => v.toJson()).toList()),
    );
  }

  static Future<void> clearVideoHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_videoHistoryKey);
  }

  static Future<BrowserSession?> getSession() async {
    final prefs = await SharedPreferences.getInstance();
    final data = prefs.getString(_sessionKey);
    if (data == null) return null;
    try {
      final session = BrowserSession.fromJson(
        jsonDecode(data) as Map<String, dynamic>,
      );
      if (session.tabs.isEmpty) return null;
      return session;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveSession(BrowserSession session) async {
    final prefs = await SharedPreferences.getInstance();
    final persistentTabs = session.tabs.where((t) => !t.isPrivate).toList();
    if (persistentTabs.isEmpty) {
      await prefs.remove(_sessionKey);
      return;
    }
    final activeId = persistentTabs.any((t) => t.id == session.activeTabId)
        ? session.activeTabId
        : persistentTabs.first.id;
    await prefs.setString(
      _sessionKey,
      jsonEncode(
        BrowserSession(tabs: persistentTabs, activeTabId: activeId).toJson(),
      ),
    );
  }

  static Future<String> getHomepage() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_homepageKey);
    return (saved != null && saved.trim().isNotEmpty)
        ? saved.trim()
        : defaultHomepage;
  }

  static Future<void> setHomepage(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_homepageKey, url.trim());
  }

  static Future<bool> getAdBlockEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_adBlockKey) ?? true;
  }

  static Future<void> setAdBlockEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_adBlockKey, value);
  }

  static Future<bool> getPopupBlockEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_popupBlockKey) ?? true;
  }

  static Future<void> setPopupBlockEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_popupBlockKey, value);
  }

  static Future<bool> getRedirectBlockEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_redirectBlockKey) ?? true;
  }

  static Future<void> setRedirectBlockEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_redirectBlockKey, value);
  }

  static Future<bool> getDesktopModeEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_desktopModeKey) ?? false;
  }

  static Future<void> setDesktopModeEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_desktopModeKey, value);
  }
}
