import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/util/stream_proxy.dart';

/// 유튜브처럼 범위 요청을 받되, 응답마다 [cutAfter] 바이트만 보내고 연결을 끊는 가짜 서버.
Future<HttpServer> _fakeYoutube(Uint8List data, {int cutAfter = 1536 * 1024, List<String>? ranges}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    if (req.uri.path == '/expired') {
      res.statusCode = HttpStatus.forbidden;
      await res.close();
      return;
    }
    final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(req.headers.value('range') ?? '')!;
    ranges?.add(m.group(0)!);
    final from = int.parse(m.group(1)!);
    final to = m.group(2)!.isEmpty ? data.length - 1 : int.parse(m.group(2)!).clamp(0, data.length - 1);
    final length = to - from + 1;
    final send = length.clamp(0, cutAfter);
    // 다 보내지 않고 끊으려면 HTTP 응답을 직접 써야 한다.
    final socket = await res.detachSocket(writeHeaders: false);
    socket.add(ascii.encode(
      'HTTP/1.1 206 Partial Content\r\n'
      'Content-Range: bytes $from-$to/${data.length}\r\n'
      'Content-Length: $length\r\n'
      'Connection: close\r\n\r\n',
    ));
    socket.add(data.sublist(from, from + send));
    await socket.flush();
    if (send < length) {
      socket.destroy();
    } else {
      await socket.close();
    }
  });
  return server;
}

Future<(int, Map<String, String>, Uint8List)> _get(String url, {String? range, String method = 'GET'}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, Uri.parse(url));
    if (range != null) req.headers.set('range', range);
    final res = await req.close();
    final body = BytesBuilder(copy: false);
    await for (final d in res) {
      body.add(d);
    }
    final headers = <String, String>{};
    res.headers.forEach((k, v) => headers[k] = v.join(','));
    return (res.statusCode, headers, body.takeBytes());
  } finally {
    client.close(force: true);
  }
}

void main() {
  final data = Uint8List.fromList(List.generate(10 * 1024 * 1024 + 12345, (i) => (i * 31 + (i >> 13)) & 0xff));
  late HttpServer upstream;
  late StreamProxy proxy;
  final ranges = <String>[];

  setUpAll(() async {
    upstream = await _fakeYoutube(data, ranges: ranges);
    proxy = await StreamProxy.instance;
  });

  tearDownAll(() => upstream.close(force: true));

  String up(String query) => 'http://127.0.0.1:${upstream.port}/videoplayback?$query';

  test('영상·소리 연결은 플레이어 요청 전 시작하며 같은 범위를 다시 받지 않는다', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <String>[];
    final both = Completer<void>();
    server.listen((req) async {
      seen.add(req.uri.path);
      if (seen.length == 2) both.complete();
      await both.future;
      req.response.contentLength = 3;
      req.response.add([1, 2, 3]);
      await req.response.close();
    });
    String start(String path) => proxy.register(
      'http://127.0.0.1:${server.port}/$path',
      preconnect: true,
    );
    final video = start('video');
    final audio = start('audio');
    await both.future.timeout(const Duration(seconds: 3));
    expect((await _get(video, range: 'bytes=0-')).$3, [1, 2, 3]);
    expect((await _get(audio)).$3, [1, 2, 3]);
    expect(seen, unorderedEquals(['/video', '/audio']));
  });

  test('미리 연결한 뒤 다른 위치를 요청하거나 취소해도 정확한 범위를 보낸다', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final range = req.headers.value('range');
      if (range == 'bytes=128-512') {
        req.response.statusCode = 206;
        req.response.headers.set('content-range', 'bytes 128-512/1024');
        req.response.add(data.sublist(128, 513));
      } else {
        req.response.statusCode = 403;
      }
      await req.response.close();
    });
    for (final cancel in [false, true]) {
      final url = proxy.register('http://127.0.0.1:${server.port}/seek', preconnect: true);
      if (cancel) proxy.cancelPreconnect(url);
      final result = await _get(url, range: 'bytes=128-512');
      expect(result.$3, data.sublist(128, 513));
    }
  });

  test('유튜브가 중간에 끊어도 이어 받아 처음부터 끝까지 똑같이 보낸다', () async {
    ranges.clear();
    final url = proxy.register(up('clen=${data.length}&mime=video%2Fmp4'));
    final (status, headers, body) = await _get(url, range: 'bytes=0-');
    expect(status, HttpStatus.partialContent);
    expect(headers['content-type'], startsWith('video/mp4'));
    expect(headers['content-range'], 'bytes 0-${data.length - 1}/${data.length}');
    expect(body.length, data.length);
    expect(body, data);
    // 4MB 씩 나눠 요청하고, 끊긴 곳에서는 받은 데까지에서 이어 요청했다.
    expect(ranges.first, 'bytes=0-${StreamProxy.chunkSize - 1}');
    expect(ranges, contains('bytes=${1536 * 1024}-${StreamProxy.chunkSize - 1}'));
    expect(ranges, contains('bytes=${StreamProxy.chunkSize}-${2 * StreamProxy.chunkSize - 1}'));
  });

  test('영상 앞부분을 지나보내며 키프레임 시각을 읽어 둔다', () async {
    final head = File('test/fixtures/bbb_299_head.mp4').readAsBytesSync();
    final video = Uint8List.fromList([...head, ...data.sublist(0, 200000)]);
    final server = await _fakeYoutube(video);
    addTearDown(() => server.close(force: true));
    final url = proxy.register('http://127.0.0.1:${server.port}/videoplayback?clen=${video.length}');
    expect(proxy.keyframesOf(url), isEmpty);
    expect((await _get(url, range: 'bytes=0-')).$3, video);
    expect(proxy.keyframesOf(url), hasLength(123));
    // mp4 가 아니면 비어 있다.
    final other = proxy.register(up('clen=${data.length}'));
    await _get(other, range: 'bytes=0-');
    expect(proxy.keyframesOf(other), isEmpty);
  });

  test('건너뛰기(중간부터 범위 요청)와 크기 모를 때(clen 없음)', () async {
    final url = proxy.register(up('mime=audio%2Fwebm'));
    const from = 5 * 1024 * 1024 + 7;
    const to = from + 3 * 1024 * 1024;
    final (status, headers, body) = await _get(url, range: 'bytes=$from-$to');
    expect(status, HttpStatus.partialContent);
    expect(headers['content-range'], 'bytes $from-$to/${data.length}');
    expect(body, data.sublist(from, to + 1));
  });

  test('범위 없이 요청하면 200 으로 전체, HEAD 는 크기만', () async {
    final url = proxy.register(up('clen=${data.length}'));
    final (status, _, body) = await _get(url);
    expect(status, HttpStatus.ok);
    expect(body, data);
    final (headStatus, headers, headBody) = await _get(url, method: 'HEAD');
    expect(headStatus, HttpStatus.ok);
    expect(headers['content-length'], '${data.length}');
    expect(headers['accept-ranges'], 'bytes');
    expect(headBody, isEmpty);
  });

  test('주소가 만료되면(403) 그대로 알린다, 모르는 주소는 404', () async {
    final url = proxy.register('http://127.0.0.1:${upstream.port}/expired');
    final refused = proxy.refused.first;
    expect((await _get(url, range: 'bytes=0-')).$1, HttpStatus.forbidden);
    expect(await refused, url);
    expect((await _get('http://127.0.0.1:${Uri.parse(url).port}/nope')).$1, HttpStatus.notFound);
  });

  test('일시적인 403은 같은 범위로 재시도하고 범위 오류는 만료로 알리지 않는다', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <String?>[];
    server.listen((request) async {
      seen.add(request.headers.value('range'));
      final response = request.response;
      if (seen.length == 1) {
        response.statusCode = 403;
      } else if (seen.length == 2) {
        response.contentLength = 5;
        response.add([1, 2, 3, 4, 5]);
      } else {
        response.statusCode = 416;
      }
      await response.close();
    });
    final refused = <String>[];
    final sub = proxy.refused.listen(refused.add);
    addTearDown(sub.cancel);
    final url = proxy.register('http://127.0.0.1:${server.port}/audio');
    expect((await _get(url, range: 'bytes=1-3')).$3, [2, 3, 4]);
    expect(seen, ['bytes=1-3', 'bytes=1-3']);
    expect((await _get(url, range: 'bytes=10-')).$1, 416);
    expect(refused, isEmpty);
  });
}
