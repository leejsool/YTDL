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
  final _playback = <String, MediaInfo>{};
  final _opening = <String, Future<MediaInfo>>{};
  bool _prepared = false;
  bool? _standby;

  /// 바로 묻는 조회가 되고 있는지(마지막 결과).
  bool _direct = true;

  Future<void> prepare(SetupCallback onStatus) =>
      ready = backend.prepare(onStatus).then((_) {
        _prepared = true;
        _applyStandby();
      });

  /// 화면이 보이고 엔진 준비가 끝난 뒤에만 현재 탭용 프로세스를 둔다.
  void setStandby(bool? playback) {
    _standby = playback;
    _applyStandby();
  }

  /// 재생 탭에서도 바로 묻는 조회가 되면 엔진은 시작에 쓰이지 않는다. 그때는 재생 중에 새 주소를 받는
  /// 전체 조회를 기다리게 두고, 안 되면 재생용 조회를 기다리게 둔다.
  void _applyStandby() {
    if (_prepared) {
      unawaited(
        backend.setInfoStandby(_standby != null, playback: _standby == true && !_direct),
      );
    }
  }

  static String keyOf(String url) => youtubeVideoId(url) ?? url;

  MediaInfo? cached(String url) {
    final info = _cache[keyOf(url)];
    if (info == null ||
        DateTime.now().difference(info.fetchedAt).inMinutes >= 30) {
      return null;
    }
    return info;
  }

  /// 재생할 정보. 바로 묻는 조회는 엔진이 필요 없어서, 엔진 준비나 진행 중인 전체 조회를 기다리지 않는다.
  Future<MediaInfo> play(String url) async {
    final key = keyOf(url);
    final full = cached(url);
    if (full != null) return full;
    final info = _playback[key];
    if (info != null &&
        DateTime.now().difference(info.fetchedAt).inMinutes < 30) {
      return info;
    }
    return _opening[key] ??= _open(key, url);
  }

  Future<MediaInfo> _open(String key, String url) async {
    try {
      var info = await _tryLookup(key, () => backend.fetchDirectInfo(url));
      if (_direct != (info != null)) {
        _direct = info != null;
        _applyStandby();
      }
      if (info == null) {
        await ready;
        if (cached(url) != null || _pending.containsKey(key)) return await fetch(url);
        info = await _tryLookup(key, () => backend.fetchPlaybackInfo(url));
        if (info == null) return await fetch(url);
      }
      // 다운로드의 화질·언어 선택에 필요한 전체 형식 목록을 덮어쓰지 않는다.
      _playback.remove(key);
      if (_playback.length >= 20) _playback.remove(_playback.keys.first);
      return _playback[key] = info;
    } finally {
      unawaited(_opening.remove(key));
    }
  }

  /// 재생할 수 있는 결과만 돌려준다. 일부 영상이나 엔진 버전은 간소화한 조회를 지원하지 않는다.
  Future<MediaInfo?> _tryLookup(String key, Future<MediaInfo?> Function() load) async {
    try {
      final info = await load();
      return info != null && info.canPlay && info.id == key ? info : null;
    } on Exception {
      return null;
    }
  }

  Future<MediaInfo> fetch(String url, {bool refresh = false}) async {
    await ready;
    final key = keyOf(url);
    if (refresh) {
      _cache.remove(key);
      _playback.remove(key);
    }
    final info = cached(url);
    if (info != null) return info;
    return _pending[key] ??= _load(key, url);
  }

  Future<MediaInfo> _load(String key, String url) async {
    try {
      final info = await backend.fetchInfo(url);
      _playback.remove(key);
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
