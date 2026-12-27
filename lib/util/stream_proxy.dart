import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'keyframes.dart';
import 'youtube_http.dart';

/// 앱 안에서 영상을 볼 때 플레이어(mpv)가 유튜브 스트림을 직접 읽지 않고 거쳐 가는 작은 중계 서버(127.0.0.1).
///
/// mpv 는 스트림을 연결 하나로 길게 읽는데, 유튜브는 그런 연결을 실시간 속도로 묶거나 중간에 끊는다.
/// 끊긴 자리에서 다시 이어 받을 때 장면 몇 개가 깨져서(블록 노이즈) 화면이 잠깐 지저분해지는 것을 확인했다.
/// 이 서버는 mpv 가 달라는 범위를 유튜브에 [chunkSize] 씩 나눠 요청하고(다운로드와 같은 방법, 속도 제한 없음),
/// 중간에 끊기면 받은 데까지 이어서 다시 요청한다. 그래서 mpv 쪽에서는 끊김 없이 한 줄로 이어진 파일로 보인다.
/// 보내던 중에 유튜브가 주소를 거절하면, 같은 파일의 새 주소를 받아([RenewSource]) 그 자리부터 이어 보낸다.
class StreamProxy {
  StreamProxy._(this._server) {
    _server.listen(_handle);
  }

  static Future<StreamProxy>? _instance;

  /// 앱 전체에서 하나만 띄운다(처음 쓸 때 시작한다).
  static Future<StreamProxy> get instance =>
      _instance ??= HttpServer.bind(InternetAddress.loopbackIPv4, 0).then(StreamProxy._);

  final HttpServer _server;
  final Map<String, _Target> _targets = {};
  final _waiting = <String, _FirstRequest>{};
  final _keyframes = <String, List<Duration>>{};
  int _next = 0;
  final _refused = StreamController<String>.broadcast();

  /// 유튜브가 거절한(403 등, 대개 주소 만료나 막힘) 주소. [register] 가 돌려준 주소 그대로 알린다.
  /// mpv 는 이걸 그냥 "끝까지 못 읽음"으로만 보고 멈추므로, 플레이어가 이걸 보고 새 주소를 받아 이어 본다.
  Stream<String> get refused => _refused.stream;

  /// 테스트에서 mpv 의 요청과 유튜브의 응답을 보려고 쓴다.
  static void Function(String line)? debugLog;

  /// 한 번에 유튜브에 요청하는 크기. 작을수록 건너뛰기(seek) 때 버리는 양이 적다.
  static const chunkSize = 4 * 1024 * 1024;

  /// 파일 맨 앞에서는 작게 시작한다. 유튜브가 앞 1분 안팎(소리는 1MB 남짓)까지만 열리는 주소를 줄 때가 있는데,
  /// 그 너머까지 한 번에 달라고 하면 열린 앞부분도 못 받고 통째로 거절된다.
  static const firstChunk = 512 * 1024;

  /// 큰 요청이 거절되면 이만큼씩 나눠 열린 데까지 마저 받는다. 그동안 새 주소를 기다린다.
  static const _smallChunk = 128 * 1024;

  /// mpv 쪽으로 이만큼 보낼 때마다 다 받아 갈 때까지 기다린다(요청 하나가 메모리에 쌓아 두는 양의 한도).
  static const _flushEvery = 1024 * 1024;

  /// [register] 가 돌려준 주소의 키프레임 시각들. 플레이어가 파일 앞부분을 읽을 때 같이 읽어 둔다.
  /// 아직 모르거나 시각표가 없는 형식(webm)이면 비어 있다.
  List<Duration> keyframesOf(String url) => _keyframes[Uri.parse(url).pathSegments.first] ?? const [];

  /// 키프레임 시각표를 찾으려고 모아 볼 앞부분의 한도(3시간짜리 영상도 30KB 안팎이다).
  static const _headLimit = 256 * 1024;

  /// [url] 을 이 서버를 거쳐 읽는 주소로 바꾼다. [openAt] 은 이 주소가 열리는 시각(바로 열리면 null),
  /// [renew] 는 유튜브가 이 주소를 거절했을 때 새 주소를 구하는 방법이다.
  String register(String url, {bool preconnect = false, DateTime? openAt, RenewSource? renew}) {
    final id = '${_next++}';
    final target = _targets[id] = _Target((url: url, openAt: openAt), renew);
    if (preconnect) {
      // mpv 의 첫 GET 과 같은 범위로 연결한다. 응답 본문은 실제 요청이 올 때부터 읽는다.
      final client = _client();
      final response = _get(client, target.source, 0, firstChunk - 1);
      // mpv 가 요청하기 전에 실패해도 그 요청에서 오류를 처리한다.
      response.ignore();
      _waiting[id] = _FirstRequest(client, response,
          Timer(const Duration(seconds: 8), () => _cancel(id)));
    }
    // 오래된 주소(다른 영상·다른 화질)는 잊는다. 지금 쓰는 영상 + 소리만 있으면 된다.
    while (_targets.length > 16) {
      final old = _targets.keys.first;
      _cancel(old);
      _targets.remove(old);
      _keyframes.remove(old);
    }
    return 'http://127.0.0.1:${_server.port}/$id';
  }

  HttpClient _client() => HttpClient()..connectionTimeout = const Duration(seconds: 10);

  void cancelPreconnect(String url) => _cancel(Uri.parse(url).pathSegments.first);

  void _cancel(String id) {
    final waiting = _waiting.remove(id);
    waiting?.timer.cancel();
    waiting?.client.close(force: true);
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final id = req.uri.pathSegments.isEmpty ? '' : req.uri.pathSegments.first;
    final target = _targets[id];
    final self = 'http://127.0.0.1:${_server.port}/$id';
    debugLog?.call('mpv ${req.method} /$id ${req.headers.value(HttpHeaders.rangeHeader) ?? '(범위 없음)'}');
    if (target == null || (req.method != 'GET' && req.method != 'HEAD')) {
      res.statusCode = target == null ? HttpStatus.notFound : HttpStatus.methodNotAllowed;
      await res.close();
      return;
    }
    // mpv 가 연결을 끊으면(건너뛰기·닫기) 받던 것도 바로 멈추도록 요청마다 따로 만든다.
    final header = req.headers.value(HttpHeaders.rangeHeader);
    final reuse = req.method == 'GET' && (header == null || header == 'bytes=0-');
    final waiting = reuse ? _waiting.remove(id) : null;
    waiting?.timer.cancel();
    if (!reuse && req.method == 'GET') _cancel(id);
    final client = waiting?.client ?? _client();
    final took = Stopwatch()..start();
    var sent = 0;
    var gone = false;
    unawaited(res.done.then((_) {}, onError: (_) {}).whenComplete(() {
      gone = true;
      client.close(force: true);
    }));
    try {
      final range = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(req.headers.value(HttpHeaders.rangeHeader) ?? '');
      final ranged = range != null && range.group(1)!.isNotEmpty;
      final start = ranged ? int.parse(range.group(1)!) : 0;
      final askedEnd = ranged && range.group(2)!.isNotEmpty ? int.parse(range.group(2)!) : null;

      var source = target.source;
      // 첫 조각을 먼저 받아 본 뒤에 답한다. 주소가 만료됐으면(403) 그 코드를 그대로 mpv 에 알려야
      // 재생 실패로 바로 처리된다(머리말을 먼저 보내면 바꿀 수 없다).
      var firstEnd = _chunkEnd(start);
      if (askedEnd != null && askedEnd < firstEnd) firstEnd = askedEnd;
      HttpClientResponse? first = await (waiting?.response ?? _get(client, source, start, firstEnd));
      if (!gone && _expired(first.statusCode) && await target.renewFrom(source, started: false)) {
        // 앞부분만 열린 주소에서 뒤쪽으로 건너뛰었다. 새 주소를 받아 그 자리부터 보낸다.
        await first.drain<void>();
        source = target.source;
        first = await _get(client, source, start, firstEnd);
      }
      if (first.statusCode != HttpStatus.partialContent && first.statusCode != HttpStatus.ok) {
        if (!gone && _expired(first.statusCode)) _refused.add(self);
        await _reject(res, first);
        return;
      }
      // 전체 크기: 주소의 clen, 없으면 첫 응답의 Content-Range.
      final total =
          int.tryParse(source.uri.queryParameters['clen'] ?? '') ??
          int.tryParse(first.headers.value(HttpHeaders.contentRangeHeader)?.split('/').last ?? '') ??
          (first.statusCode == HttpStatus.ok && first.contentLength > 0 ? first.contentLength : null);
      if (total == null || start >= total) {
        await first.drain<void>();
        res.statusCode = total == null ? HttpStatus.badGateway : HttpStatus.requestedRangeNotSatisfiable;
        if (total != null) res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
        await res.close();
        return;
      }
      final end = (askedEnd ?? total - 1).clamp(start, total - 1);

      res.statusCode = ranged ? HttpStatus.partialContent : HttpStatus.ok;
      res.headers
        ..contentType = ContentType.parse(source.uri.queryParameters['mime'] ?? 'application/octet-stream')
        ..contentLength = end - start + 1
        ..set(HttpHeaders.acceptRangesHeader, 'bytes');
      if (ranged) res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
      if (req.method == 'HEAD') {
        await first.drain<void>();
        await res.close();
        return;
      }

      var pos = start;
      var failures = 0;
      var unflushed = 0;
      var step = chunkSize;
      Future<bool>? renewing;
      // 파일 앞부분을 지나보내면서 키프레임 시각표를 읽는다.
      var head = start == 0 && !_keyframes.containsKey(id) ? BytesBuilder(copy: false) : null;
      while (pos <= end && !gone) {
        if (!identical(source, target.source)) {
          source = target.source;
          step = chunkSize;
          renewing = null;
        }
        final chunkEnd = _chunkEnd(pos, step).clamp(pos, end);
        final HttpClientResponse up;
        if (first != null) {
          up = first;
          first = null;
        } else {
          up = await _get(client, source, pos, chunkEnd);
        }
        if (up.statusCode != HttpStatus.partialContent && up.statusCode != HttpStatus.ok) {
          await up.drain<void>();
          if (!gone && _expired(up.statusCode)) {
            // 새 주소를 청해 두고, 기다리는 동안 이 주소로 받을 수 있는 데까지 작게 나눠 마저 받는다.
            // 새 주소가 오기 전에 여기까지 다 보내면 mpv 를 기다리게 한다(받아 둔 만큼은 계속 재생된다).
            renewing ??= target.renewFrom(source, started: true);
            if (step > _smallChunk && target.canRenew) {
              step = _smallChunk;
              continue;
            }
            if (await renewing) continue;
            if (!gone) _refused.add(self);
          }
          // 이미 보내기 시작했으므로 오류 코드를 줄 수 없다. 연결을 끊어 mpv 가 다시 요청하게 한다.
          throw HttpException('HTTP ${up.statusCode}');
        }
        final before = pos;
        // 200 이면 범위를 무시하고 처음부터 보낸 것이라 앞부분을 버리며 맞춘다.
        var skip = up.statusCode == HttpStatus.ok ? pos : 0;
        try {
          await for (final data in up.timeout(_stalled)) {
            List<int> part = data;
            if (skip > 0) {
              if (skip >= part.length) {
                skip -= part.length;
                continue;
              }
              part = part.sublist(skip);
              skip = 0;
            }
            final room = chunkEnd - pos + 1;
            if (part.length > room) part = part.sublist(0, room);
            res.add(part);
            if (head != null) {
              head.add(part);
              final frames = readKeyframes(head.toBytes());
              if (frames != null && _targets.containsKey(id)) _keyframes[id] = frames;
              if (frames != null || head.length > _headLimit) head = null;
            }
            pos += part.length;
            sent += part.length;
            unflushed += part.length;
            // mpv 가 다 받아 갈 때까지 기다린다(mpv 버퍼가 차면 여기서 멈춘다). 유튜브에서 오는 조각은
            // 5KB 남짓이라 조각마다 기다리면 초당 3MB 안팎으로 느려져(건너뛰기가 1초 넘게 걸림) 모아서 기다린다.
            if (pos == start + part.length || unflushed >= _flushEvery) {
              unflushed = 0;
              await res.flush();
            }
            if (pos > chunkEnd || gone) break;
          }
        } on TimeoutException {
          // 유튜브가 응답을 멈췄다. 아래에서 이어 요청한다.
        } on IOException {
          if (gone) rethrow;
        }
        if (pos > before) {
          failures = 0;
        } else if (++failures >= 4) {
          throw const HttpException('유튜브가 응답하지 않습니다');
        }
        // 조각이 덜 왔으면(유튜브가 끊음) 받은 데까지에서 이어 요청한다.
      }
      await res.close();
    } catch (_) {
      // mpv 가 먼저 끊었거나 유튜브가 계속 실패하면 연결을 끊는다(mpv 는 필요하면 다시 요청한다).
      try {
        await res.close();
      } catch (_) {}
    } finally {
      client.close(force: true);
      debugLog?.call('mpv /$id 끝: ${sent ~/ 1024}KB 보냄, ${took.elapsedMilliseconds}ms${gone ? ' (mpv 가 끊음)' : ''}');
    }
  }

  /// [pos] 가 들어 있는 조각의 끝(조각 경계에 맞춰 요청해야 건너뛰기 뒤에도 같은 경계로 이어진다).
  static int _chunkEnd(int pos, [int step = chunkSize]) {
    final size = pos < firstChunk && step > firstChunk ? firstChunk : step;
    return pos - pos % size + size - 1;
  }

  /// 유튜브가 이만큼 아무것도 보내지 않으면 새로 요청한다. mpv 도 원래 5초면 끊고 다시 요청했는데, 새 주소를
  /// 기다리는 동안 끊지 않도록 mpv 의 제한([mpvTimeout])을 늘려서 멈춘 연결은 여기서 알아챈다.
  static const _stalled = Duration(seconds: 6);

  /// 이 서버를 읽는 mpv 에 줄 `network-timeout`(초). 새 주소를 받는 데 걸리는 시간보다 길어야 한다.
  static const mpvTimeout = 90;

  // 끝을 확인하는 범위 요청(416) 등은 주소가 만료됐다는 뜻이 아니다.
  static bool _expired(int status) => const {401, 403, 404, 410}.contains(status);

  Future<HttpClientResponse> _get(HttpClient client, _Source source, int from, int to) async {
    // 일시적인 거절이나 연결 끊김은 전체 정보를 다시 조회하기 전에 같은 범위로 한 번 더 확인한다.
    // 아직 열릴 시각이 안 된 주소는 열릴 때까지 되풀이한다(알려 준 시각보다 일찍 열리기도 한다).
    bool early;
    do {
      try {
        final first = await _rangeRequest(client, source.uri, from, to);
        if (first.statusCode != 403 && first.statusCode < 500) return first;
        await first.drain<void>().timeout(const Duration(seconds: 2));
      } on IOException {
        // 연결을 새로 열어 같은 위치에서 다시 시도한다.
      } on TimeoutException {
        // 첫 요청이 응답하지 않았다.
      }
      early = source.openAt?.isAfter(DateTime.now()) ?? false;
      await Future<void>.delayed(Duration(milliseconds: early ? 500 : 200));
    } while (early);
    return _rangeRequest(client, source.uri, from, to);
  }

  Future<HttpClientResponse> _rangeRequest(HttpClient client, Uri url, int from, int to) async {
    final sw = Stopwatch()..start();
    final req = await client.getUrl(url);
    req.headers
      ..set(HttpHeaders.rangeHeader, 'bytes=$from-$to')
      ..set(HttpHeaders.userAgentHeader, youtubeStreamAgent);
    final res = await req.close().timeout(_stalled);
    debugLog?.call(
      '유튜브 itag=${url.queryParameters['itag']} bytes=$from-$to -> ${res.statusCode} '
      '${sw.elapsedMilliseconds}ms ${res.statusCode == HttpStatus.partialContent ? '' : res.headers.value(HttpHeaders.contentRangeHeader) ?? ''}',
    );
    return res;
  }

  Future<void> _reject(HttpResponse res, HttpClientResponse up) async {
    await up.drain<void>();
    res.statusCode = up.statusCode;
    await res.close();
  }
}

/// 스트림 주소와 그 주소가 열리는 시각(바로 열리면 null).
typedef StreamSource = ({String url, DateTime? openAt});

/// 유튜브가 [refused] 를 거절했을 때 부른다. 같은 파일의 새 주소를 돌려주면 연결을 끊지 않고 이어 보내고,
/// null 이면 거절됐다고 알린다([StreamProxy.refused]). [started] 는 mpv 에 이미 보내던 중이었는지.
typedef RenewSource = Future<StreamSource?> Function(String refused, {required bool started});

class _Source {
  _Source(StreamSource source) : url = source.url, uri = Uri.parse(source.url), openAt = source.openAt;
  final String url;
  final Uri uri;
  final DateTime? openAt;
}

/// mpv 에 준 주소 하나가 가리키는 유튜브 주소. 재생 중에 새 주소로 바뀔 수 있다.
class _Target {
  _Target(StreamSource source, this._renew) : source = _Source(source);
  _Source source;
  final RenewSource? _renew;
  bool get canRenew => _renew != null;

  /// [refused] 대신 쓸 주소로 바꾼다. 쓸 수 있는 주소가 생겼으면 true.
  Future<bool> renewFrom(_Source refused, {required bool started}) async {
    if (!identical(source, refused)) return true; // 다른 요청이 그사이 바꿨다.
    try {
      final fresh = await _renew?.call(refused.url, started: started);
      if (!identical(source, refused)) return true;
      if (fresh == null) return false;
      source = _Source(fresh);
      return true;
    } catch (_) {
      return false;
    }
  }
}

class _FirstRequest {
  _FirstRequest(this.client, this.response, this.timer);
  final HttpClient client;
  final Future<HttpClientResponse> response;
  final Timer timer;
}
