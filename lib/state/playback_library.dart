import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import 'video_catalog.dart';

/// 목록별로 순서를 유지한다. 스트림 주소와 yt-dlp 원문은 저장하지 않는다.
class PlaybackLibrary extends ChangeNotifier {
  static const favorites = '즐겨찾기';
  static const later = '나중에 볼 영상';
  static const _key = 'playbackLibrary.v1';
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
          final items = _lists[key] = [];
          for (final item in value) {
            try {
              final url = item['url'] as String;
              if (url.isEmpty) continue;
              items.add(
                PlaylistEntry(
                  id: item['id'] as String,
                  title: item['title'] as String,
                  uploader: item['uploader'] as String,
                  url: url,
                  thumbnail: item['thumbnail'] as String?,
                  durationSeconds: item['duration'] as int?,
                ),
              );
            } catch (_) {
              // 손상된 항목만 건너뛴다.
            }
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

  void _changed() {
    notifyListeners();
    _writes = _writes.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final ok = await prefs.setString(
          _key,
          jsonEncode({
            for (final list in _lists.entries)
              list.key: [
                for (final e in list.value)
                  {
                    'id': e.id,
                    'url': e.url,
                    'title': e.title,
                    'uploader': e.uploader,
                    'duration': e.durationSeconds,
                    'thumbnail': e.thumbnail,
                  },
              ],
          }),
        );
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
