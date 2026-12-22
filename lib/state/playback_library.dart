import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import '../util/youtube_url.dart';
import 'video_catalog.dart';

/// 목록별로 순서를 유지한다. 스트림 주소와 yt-dlp 원문은 저장하지 않는다.
class PlaybackLibrary extends ChangeNotifier {
  static const favorites = '즐겨찾기';
  static const later = '나중에 볼 영상';
  static const _key = 'playbackLibrary.v1';
  static const _historyKey = 'playbackHistory.v1';
  static const _subscriptionsKey = 'subscriptions.v1';

  /// 재생이력에 남기는 영상 수. 추천이 오래된 취향도 볼 수 있게 넉넉히 둔다.
  static const maxHistory = 200;
  final _history = <PlaylistEntry>[];
  final _plays = <String, int>{};
  final _subscriptions = <String, String>{};
  List<PlaylistEntry> get history => List.unmodifiable(_history);
  List<YoutubeChannel> get subscriptions => [
    for (final channel in _subscriptions.entries)
      (id: channel.key, name: channel.value),
  ];

  /// 제대로 본 횟수. 열었다가 바로 닫기만 했으면 0. 횟수를 세기 전 버전의 기록은 1로 본다.
  int plays(PlaylistEntry video) => _plays[VideoCatalog.keyOf(video.url)] ?? 1;

  bool subscribed(String id) => _subscriptions.containsKey(id);

  void toggleSubscription(YoutubeChannel channel) {
    if (!loaded || youtubeChannelId(channel.id) == null) return;
    if (_subscriptions.remove(channel.id) == null) {
      _subscriptions[channel.id] = channel.name;
    }
    _changed(_subscriptionsKey);
  }

  /// 재생이 시작되면 재생이력 맨 앞에 올린다.
  void watched(PlaylistEntry video) {
    if (!loaded) return;
    final key = VideoCatalog.keyOf(video.url);
    if (!_history.any((e) => VideoCatalog.keyOf(e.url) == key)) {
      _plays[key] = 0;
    }
    _history.removeWhere((e) => VideoCatalog.keyOf(e.url) == key);
    _history.insert(0, video);
    if (_history.length > maxHistory) {
      _plays.remove(VideoCatalog.keyOf(_history.removeLast().url));
    }
    _changed(_historyKey);
    // 이전 버전으로 저장한 목록도 다시 시청하면 누락된 게시 시각과 조회수를 채운다.
    var updated = false;
    for (final list in _lists.values) {
      final index = list.indexWhere((e) => VideoCatalog.keyOf(e.url) == key);
      if (index < 0) continue;
      final saved = list[index];
      if ((video.viewCount != null && video.viewCount != saved.viewCount) ||
          (video.publishedAt != null && saved.publishedAt == null)) {
        list[index] = saved.withStatsFrom(video);
        updated = true;
      }
    }
    if (updated) _changed();
  }

  /// 충분히 봤다(추천에서 관심 있는 영상으로 친다).
  void engaged(PlaylistEntry video) {
    final key = VideoCatalog.keyOf(video.url);
    if (!_history.any((e) => VideoCatalog.keyOf(e.url) == key)) return;
    _plays[key] = plays(video) + 1;
    _changed(_historyKey);
  }

  void clearHistory() {
    _history.clear();
    _plays.clear();
    _changed(_historyKey);
  }

  final _lists = <String, List<PlaylistEntry>>{favorites: [], later: []};
  Iterable<String> get playlists => _lists.keys.skip(2);
  List<PlaylistEntry> entries(String name) =>
      List.unmodifiable(_lists[name] ?? const []);
  bool hasList(String name) => _lists.containsKey(name);
  bool contains(String name, PlaylistEntry entry) =>
      _lists[name]?.any(
        (e) => VideoCatalog.keyOf(e.url) == VideoCatalog.keyOf(entry.url),
      ) ??
      false;

  bool _disposed = false;
  bool loaded = false;
  String? error;
  Future<void> _writes = Future.value();
  Future<void> get saved => _writes;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final lists = jsonDecode(raw) as Map<String, dynamic>;
        for (final MapEntry(:key, :value) in lists.entries) {
          if (value is! List || key.trim().isEmpty) continue;
          _lists[key] = _decodeEntries(value);
        }
      }
      final history = _readOptional(prefs, _historyKey);
      if (history is List) {
        _history.addAll(_decodeEntries(history).take(maxHistory));
        for (final item in history.whereType<Map>()) {
          if (item case {'url': final String url, 'plays': final int count}) {
            _plays[VideoCatalog.keyOf(url)] = count;
          }
        }
      }
      final channels = _readOptional(prefs, _subscriptionsKey);
      if (channels is Map) {
        for (final entry in channels.entries) {
          final id = youtubeChannelId(entry.key);
          if (id != null && entry.value is String) {
            _subscriptions[id] = entry.value;
          }
        }
      }
      loaded = true;
      error = null;
    } catch (_) {
      error = '보관함을 불러오지 못했어요.';
    }
    if (!_disposed) notifyListeners();
  }

  bool create(String name, {PlaylistEntry? first}) {
    name = name.trim();
    if (!loaded || name.isEmpty || hasList(name)) return false;
    _lists[name] = [?first];
    _changed();
    return true;
  }

  void delete(String name) {
    if (!playlists.contains(name)) return;
    _lists.remove(name);
    _changed();
  }

  void toggle(String name, PlaylistEntry video) {
    final items = _lists[name];
    if (!loaded || items == null) return;
    final key = VideoCatalog.keyOf(video.url);
    final index = items.indexWhere((e) => VideoCatalog.keyOf(e.url) == key);
    if (index >= 0) {
      items.removeAt(index);
    } else {
      items.add(video);
    }
    _changed();
  }

  void move(String name, int from, int to) {
    final items = _lists[name];
    if (items == null ||
        from < 0 ||
        to < 0 ||
        from >= items.length ||
        to >= items.length) {
      return;
    }
    items.insert(to, items.removeAt(from));
    _changed();
  }

  Object? _readOptional(SharedPreferences prefs, String key) {
    try {
      return jsonDecode(prefs.getString(key) ?? 'null');
    } catch (_) {
      return null;
    }
  }

  List<PlaylistEntry> _decodeEntries(List values) {
    final items = <PlaylistEntry>[];
    for (final item in values) {
      try {
        final url = item['url'] as String;
        if (url.isEmpty) continue;
        items.add(
          PlaylistEntry(
            id: item['id'] as String,
            title: item['title'] as String,
            uploader: item['uploader'] as String,
            channelId: youtubeChannelId(item['channelId']),
            channelIcon: youtubeAvatarUrl(item['channelIcon']),
            url: url,
            thumbnail: item['thumbnail'] as String?,
            durationSeconds: item['duration'] as int?,
            viewCount: item['viewCount'] as int?,
            publishedAt: DateTime.tryParse(item['publishedAt'] ?? ''),
          ),
        );
      } catch (_) {
        // 손상된 항목만 건너뛴다.
      }
    }
    return items;
  }

  List<Map<String, Object?>> _encodeEntries(List<PlaylistEntry> entries) => [
    for (final e in entries)
      {
        'id': e.id,
        'url': e.url,
        'title': e.title,
        'uploader': e.uploader,
        'channelId': e.channelId,
        if (e.channelIcon != null) 'channelIcon': e.channelIcon,
        'duration': e.durationSeconds,
        if (e.viewCount != null) 'viewCount': e.viewCount,
        if (e.publishedAt != null)
          'publishedAt': e.publishedAt!.toUtc().toIso8601String(),
        'thumbnail': e.thumbnail,
      },
  ];

  void _changed([String key = _key]) {
    notifyListeners();
    _writes = _writes.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final value = switch (key) {
          _historyKey => [
            for (final item in _encodeEntries(_history))
              {
                ...item,
                'plays': ?_plays[VideoCatalog.keyOf(item['url']! as String)],
              },
          ],
          _subscriptionsKey => _subscriptions,
          _ => {
            for (final list in _lists.entries)
              list.key: _encodeEntries(list.value),
          },
        };
        final ok = await prefs.setString(key, jsonEncode(value));
        if (!ok) throw StateError('save');
        if (error == null) return;
        error = null;
      } catch (_) {
        error = '변경 사항을 기기에 저장하지 못했어요.';
      }
      if (!_disposed) notifyListeners();
    });
  }
}
