import 'dart:async';

import '../backend/backend.dart';
import '../models.dart';
import '../util/oembed.dart';

/// 두 탭에서 같은 영상을 열어도 진행 중인 조회와 최근 결과를 공유한다.
class VideoCatalog {
  VideoCatalog(this.backend);
  final Backend backend;
  late Future<void> ready;
  final _cache = <String, MediaInfo>{};
  final _pending = <String, Future<MediaInfo>>{};

  Future<void> prepare(SetupCallback onStatus) =>
      ready = backend.prepare(onStatus);

  static String keyOf(String url) => youtubeVideoId(url) ?? url;

  MediaInfo? cached(String url) {
    final info = _cache[keyOf(url)];
    if (info == null ||
        DateTime.now().difference(info.fetchedAt).inMinutes >= 30) {
      return null;
    }
    return info;
  }

  Future<MediaInfo> fetch(String url, {bool refresh = false}) async {
    await ready;
    final key = keyOf(url);
    if (refresh) _cache.remove(key);
    final info = cached(url);
    if (info != null) return info;
    return _pending[key] ??= _load(key, url);
  }

  Future<MediaInfo> _load(String key, String url) async {
    try {
      final info = await backend.fetchInfo(url);
      // 원본 JSON에 스트림 정보가 많아 오래 재생해도 메모리가 계속 늘지 않도록 한다.
      _cache.remove(key);
      if (_cache.length >= 20) _cache.remove(_cache.keys.first);
      return _cache[key] = info;
    } finally {
      // 맵에서 빼기만 한다. 이 Future 는 부른 쪽이 기다린다.
      unawaited(_pending.remove(key));
    }
  }
}

extension VideoEntry on MediaInfo {
  PlaylistEntry get entry => asEntry();

  PlaylistEntry asEntry({PlaylistEntry? fallback}) => PlaylistEntry(
    id: id,
    title: title,
    uploader: uploader.isEmpty ? fallback?.uploader ?? '' : uploader,
    channelId: channelId ?? fallback?.channelId,
    channelIcon: channelIcon ?? fallback?.channelIcon,
    url: url,
    durationSeconds: durationSeconds,
    thumbnail: thumbnail ?? fallback?.thumbnail,
    viewCount: viewCount ?? fallback?.viewCount,
    publishedAt: publishedAt ?? fallback?.publishedAt,
  );
}

extension EntryPreview on PlaylistEntry {
  MediaInfo get preview => MediaInfo(
    channelId: channelId,
    channelIcon: channelIcon,
    id: id,
    title: title,
    uploader: uploader,
    url: url,
    durationSeconds: durationSeconds ?? 0,
    thumbnail: thumbnail,
    viewCount: viewCount,
    publishedAt: publishedAt,
  );
}
