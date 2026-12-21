import 'dart:async';
import 'dart:io';

import '../util/names.dart';
import '../util/oembed.dart';

/// yt-dlp 로 [url] 의 소리 전체를 받아 파일 경로를 돌려준다(스트림 주소로 못 받을 때 쓴다).
typedef YtDlpAudioFetch = Future<String> Function(String url);

/// 영상의 소리 전체를 기기에 받아 두는 곳. 미리듣기·자동 음량 분석·음원 저장이 같은 파일을 쓴다.
///
/// - 같은 영상·같은 스트림은 한 번만 받는다(동시에 여러 번 요청해도 하나로 합친다).
/// - 파일은 [directory] 에 두고, 앱을 다시 켜도 [keepDays] 일 동안 다시 쓴다.
/// - 조회 때 알아 둔 소리 스트림 주소가 있으면 10MB 씩 나눠(Range) 직접 받는다.
///   유튜브는 한 줄로 길게 읽는 연결은 속도를 실시간으로 묶지만, 나눠 받으면 15분짜리가 1초 남짓이다.
///   주소가 만료됐거나 막혀 있으면 [ytDlp] 로 받는다.
class AudioCache {
  AudioCache({
    required this.directory,
    required this.ytDlp,
    this.chunkBytes = defaultChunkBytes,
  });

  /// 받아 둔 소리를 두는 폴더(플랫폼마다 다르다).
  final Directory Function() directory;
  final YtDlpAudioFetch ytDlp;

  /// 받아 둔 소리를 보관하는 날 수.
  static const keepDays = 3;

  /// 나눠 받을 때 한 번에 요청하는 크기(테스트에서는 작게 바꾼다).
  final int chunkBytes;
  static const defaultChunkBytes = 10 * 1024 * 1024;

  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130 Mobile Safari/537.36';

  /// '영상 주소|스트림 번호' → 받는 중이거나 받아 둔 파일.
  final Map<String, Future<String>> _full = {};
  bool _cleaned = false;

  /// 오래된 받아 둔 소리를 지운다(앱을 켠 뒤 처음 한 번). 받다 만 조각(.part)은 한 시간 지나면 지운다.
  void clean({bool force = false}) {
    if (_cleaned && !force) return;
    _cleaned = true;
    try {
      final dir = directory();
      if (!dir.existsSync()) return;
      final now = DateTime.now();
      for (final e in dir.listSync()) {
        try {
          final age = now.difference(e.statSync().modified);
          final limit = e.path.endsWith('.part')
              ? const Duration(hours: 1)
              : const Duration(days: keepDays);
          if (age > limit) e.deleteSync(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// 스트림 주소의 itag(같은 영상의 다른 음질을 구분한다). 없으면 빈 문자열.
  static String streamTag(String? audioUrl) {
    if (audioUrl == null) return '';
    try {
      return Uri.parse(audioUrl).queryParameters['itag'] ?? '';
    } catch (_) {
      return '';
    }
  }

  /// [url] 영상의 소리 전체 파일. [exact] 가 false 면(미리듣기·음량 분석) 어떤 스트림으로든 이미 있으면 그걸 쓰고,
  /// true 면(저장) 꼭 [audioUrl] 의 스트림을 받는다.
  Future<String> full(
    String url, {
    String? audioUrl,
    bool exact = false,
  }) async {
    if (!exact) {
      final any = await cached(url);
      if (any != null) return any;
    }
    final key = '$url|${streamTag(audioUrl)}';
    for (var attempt = 0; ; attempt++) {
      final pending = _full[key] ??= _fetch(url, audioUrl);
      try {
        final path = await pending;
        // 받아 둔 뒤 파일이 지워졌으면(임시 폴더 정리 등) 한 번 다시 받는다.
        if (attempt > 0 || File(path).existsSync()) return path;
      } catch (_) {
        if (identical(_full[key], pending)) _full.remove(key);
        rethrow;
      }
      if (identical(_full[key], pending)) _full.remove(key);
    }
  }

  /// 이 영상의 소리로 이미 받아 둔(또는 받는 중인) 파일. 없거나 받기에 실패했으면 null.
  Future<String?> cached(String url) async {
    final prefix = '$url|';
    for (final key in _full.keys.where((k) => k.startsWith(prefix)).toList()) {
      try {
        final path = await _full[key];
        if (path != null && File(path).existsSync()) return path;
      } catch (_) {}
    }
    return null;
  }

  Future<String> _fetch(String url, String? audioUrl) async {
    if (audioUrl != null) {
      try {
        return await _downloadChunked(url, audioUrl);
      } catch (_) {
        // 아래 yt-dlp 로 다시 시도한다.
      }
    }
    return ytDlp(url);
  }

  Future<String> _downloadChunked(String pageUrl, String url) async {
    final uri = Uri.parse(url);
    final mime = uri.queryParameters['mime'] ?? '';
    final ext = mime.contains('webm')
        ? 'webm'
        : (mime.contains('mp4') ? 'm4a' : 'audio');
    final dir = await directory().create(recursive: true);
    clean();
    final name =
        '${youtubeVideoId(pageUrl) ?? stableHash(pageUrl)}_${streamTag(url)}.$ext';
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    // 전에 받아 둔 게 있으면 그대로 쓴다(보관 기간이 다시 시작되게 시각만 고친다).
    if (file.existsSync() && file.lengthSync() > 0) {
      try {
        file.setLastModifiedSync(DateTime.now());
      } catch (_) {}
      return file.path;
    }
    // 다 받은 뒤에 제 이름으로 바꿔서, 받다가 끊긴 반쪽짜리를 쓰는 일이 없게 한다.
    final part = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.part',
    );
    final sink = part.openWrite();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      var pos = 0;
      int? total;
      while (total == null || pos < total) {
        final req = await client.getUrl(uri);
        req.headers
          ..set(HttpHeaders.rangeHeader, 'bytes=$pos-${pos + chunkBytes - 1}')
          ..set(HttpHeaders.userAgentHeader, _userAgent);
        final res = await req.close().timeout(const Duration(seconds: 30));
        if (res.statusCode != 206 && res.statusCode != 200) {
          await res.drain<void>();
          throw HttpException('HTTP ${res.statusCode}');
        }
        // 예: bytes 0-10485759/20525388
        final cr = res.headers.value(HttpHeaders.contentRangeHeader);
        total ??=
            int.tryParse(cr?.split('/').last ?? '') ??
            (res.statusCode == 200 ? res.contentLength : null);
        var got = 0;
        await for (final data in res.timeout(const Duration(seconds: 30))) {
          sink.add(data);
          got += data.length;
        }
        pos += got;
        // 한 번에 다 받았거나 끝
        if (got == 0 || res.statusCode == 200 || total == null) break;
      }
      await sink.close();
      if (pos == 0) throw const HttpException('빈 응답');
      if (total != null && total > 0 && pos < total) {
        throw const HttpException('받다가 끊겼습니다');
      }
      if (file.existsSync()) file.deleteSync();
      return (await part.rename(file.path)).path;
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      if (part.existsSync()) part.deleteSync();
      rethrow;
    } finally {
      client.close(force: true);
    }
  }
}
