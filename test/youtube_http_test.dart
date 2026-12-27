import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/util/youtube_http.dart';

/// 받은 요청을 기록하고 [handler] 대로 답하는 가짜 서버.
class _Server {
  late final HttpServer _server;
  final requests =
      <({String method, String? agent, String? type, String? client, String body})>[];
  Future<void> Function(HttpResponse response) handler = (res) async {
    res.write('ok');
    await res.close();
  };

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((req) async {
      requests.add((
        method: req.method,
        agent: req.headers.value(HttpHeaders.userAgentHeader),
        type: req.headers.contentType?.mimeType,
        client: req.headers.value('X-YouTube-Client-Name'),
        body: await utf8.decoder.bind(req).join(),
      ));
      await handler(req.response);
    });
  }

  Uri get uri => Uri.parse('http://127.0.0.1:${_server.port}/page');

  Future<void> stop() => _server.close(force: true);
}

void main() {
  group('ytInitialData', () {
    test('페이지 안의 객체를 읽는다', () {
      const html =
          '<script>var ytInitialData = {"contents":{"a":[1,2]}};</script>'
          '<script>ytcfg.set({"INNERTUBE_CLIENT_VERSION": "2.20261220.01.00"});</script>';
      expect(ytInitialData(html), {
        'contents': {
          'a': [1, 2],
        },
      });
      expect(innertubeClientVersion(html), '2.20261220.01.00');
    });

    test('없으면 null, 깨졌으면 FormatException', () {
      expect(ytInitialData('<html></html>'), isNull);
      expect(innertubeClientVersion('<html></html>'), isNull);
      expect(
        () => ytInitialData('<script>var ytInitialData = {"a":;</script>'),
        throwsFormatException,
      );
    });
  });

  test('내부 API 본문에 웹 클라이언트 버전과 이어 읽을 표시를 넣는다', () {
    final body = jsonDecode(innertubeBody((version: '2.1', token: 'TOKEN')));
    expect(body['continuation'], 'TOKEN');
    expect(body['context']['client'], {
      'clientName': 'WEB',
      'clientVersion': '2.1',
      'hl': 'ko',
    });
    expect(
      innertubeUri('next').toString(),
      'https://www.youtube.com/youtubei/v1/next?prettyPrint=false',
    );
  });

  group('youtubeText', () {
    late _Server server;
    setUp(() async {
      server = _Server();
      await server.start();
    });
    tearDown(() => server.stop());

    test('기본은 PC 브라우저 User-Agent 로 GET 한다', () async {
      final body = await youtubeText(
        server.uri,
        timeout: const Duration(seconds: 5),
      );
      expect(body, 'ok');
      expect(server.requests.single.method, 'GET');
      expect(server.requests.single.agent, youtubeWebAgent);
    });

    test('이어 읽기는 JSON 본문으로 POST 한다', () async {
      await youtubeText(
        server.uri,
        continuation: (version: '2.1', token: 'TOKEN'),
        timeout: const Duration(seconds: 5),
      );
      final req = server.requests.single;
      expect(req.method, 'POST');
      expect(req.type, 'application/json');
      expect(jsonDecode(req.body)['continuation'], 'TOKEN');
    });

    test('직접 만든 본문과 머리말로도 POST 한다', () async {
      await youtubeText(
        server.uri,
        body: '{"videoId":"x"}',
        headers: {'X-YouTube-Client-Name': '101'},
        userAgent: 'agent',
        timeout: const Duration(seconds: 5),
      );
      final req = server.requests.single;
      expect(req.method, 'POST');
      expect(req.type, 'application/json');
      expect(req.agent, 'agent');
      expect(req.client, '101');
      expect(req.body, '{"videoId":"x"}');
    });

    test('User-Agent 를 null 로 주면 Dart 기본값을 쓴다', () async {
      await youtubeText(
        server.uri,
        userAgent: null,
        timeout: const Duration(seconds: 5),
      );
      expect(server.requests.single.agent, isNot(youtubeWebAgent));
    });

    test('200 이 아니면 HttpException', () async {
      server.handler = (res) async {
        res.statusCode = 429;
        res.write('too many');
        await res.close();
      };
      await expectLater(
        youtubeText(server.uri, timeout: const Duration(seconds: 5)),
        throwsA(isA<HttpException>()),
      );
    });

    test('너무 큰 응답은 FormatException', () async {
      server.handler = (res) async {
        res.write('x' * 2000);
        await res.close();
      };
      await expectLater(
        youtubeText(
          server.uri,
          maxChars: 1000,
          timeout: const Duration(seconds: 5),
        ),
        throwsFormatException,
      );
    });

    test('응답이 늦으면 TimeoutException', () async {
      server.handler = (res) async {
        await Future<void>.delayed(const Duration(seconds: 2));
        await res.close();
      };
      await expectLater(
        youtubeText(server.uri, timeout: const Duration(milliseconds: 200)),
        throwsA(isA<TimeoutException>()),
      );
    });
  });
}
