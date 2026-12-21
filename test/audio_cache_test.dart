import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/backend/audio_cache.dart';

const _page = 'https://www.youtube.com/watch?v=abcdefghijk';

/// Range 요청을 받아 [body] 의 일부를 206 으로 돌려주는 가짜 스트림 서버.
/// [status] 를 바꾸면 그 코드로 거절한다.
class _FakeStream {
  _FakeStream(this.body);

  final Uint8List body;
  int status = 206;
  final ranges = <String?>[];
  late final HttpServer _server;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((req) async {
      final range = req.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      final res = req.response;
      if (status != 206) {
        res.statusCode = status;
        await res.close();
        return;
      }
      final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range ?? '')!;
      final start = int.parse(m[1]!);
      final end = (int.parse(m[2]!) + 1).clamp(0, body.length);
      res.statusCode = 206;
      res.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-${end - 1}/${body.length}',
      );
      res.add(body.sublist(start, end));
      await res.close();
    });
  }

  String url(String itag, {String mime = 'audio/mp4'}) =>
      'http://127.0.0.1:${_server.port}/videoplayback?itag=$itag&mime=$mime';

  Future<void> stop() => _server.close(force: true);
}

void main() {
  late Directory dir;
  late _FakeStream stream;
  late List<String> ytDlpCalls;
  late AudioCache cache;

  final body = Uint8List.fromList(List.generate(2500, (i) => i % 251));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('ytdl_audio_cache_test_');
    stream = _FakeStream(body);
    await stream.start();
    ytDlpCalls = [];
    cache = AudioCache(
      directory: () => dir,
      chunkBytes: 1000,
      ytDlp: (url) async {
        ytDlpCalls.add(url);
        final f = File('${dir.path}${Platform.pathSeparator}ytdlp.opus');
        await f.writeAsBytes([1, 2, 3]);
        return f.path;
      },
    );
  });

  tearDown(() async {
    await stream.stop();
    await dir.delete(recursive: true);
  });

  test('스트림 주소가 있으면 조각으로 나눠 받아 영상ID_itag 이름으로 둔다', () async {
    final path = await cache.full(_page, audioUrl: stream.url('140'));
    expect(path, endsWith('abcdefghijk_140.m4a'));
    expect(await File(path).readAsBytes(), body);
    expect(stream.ranges, [
      'bytes=0-999',
      'bytes=1000-1999',
      'bytes=2000-2999',
    ]);
    expect(ytDlpCalls, isEmpty);
    // 받다 만 조각 파일은 남기지 않는다.
    expect(dir.listSync().where((e) => e.path.endsWith('.part')), isEmpty);
  });

  test('같은 영상을 동시에 여러 번 요청해도 한 번만 받는다', () async {
    final paths = await Future.wait([
      for (var i = 0; i < 3; i++)
        cache.full(_page, audioUrl: stream.url('140')),
    ]);
    expect(paths.toSet(), hasLength(1));
    expect(stream.ranges, hasLength(3)); // 2500바이트 = 조각 3개, 한 번만
  });

  test('앱을 다시 켜도(새 캐시) 받아 둔 파일을 다시 쓴다', () async {
    await cache.full(_page, audioUrl: stream.url('140'));
    final again = AudioCache(
      directory: () => dir,
      ytDlp: (_) => throw StateError('yt-dlp'),
    );
    final path = await again.full(_page, audioUrl: stream.url('140'));
    expect(await File(path).readAsBytes(), body);
    expect(stream.ranges, hasLength(3));
  });

  test('스트림이 거절되면 yt-dlp 로 받는다', () async {
    stream.status = 403;
    final path = await cache.full(_page, audioUrl: stream.url('140'));
    expect(ytDlpCalls, [_page]);
    expect(path, endsWith('ytdlp.opus'));
  });

  test('미리듣기는 다른 스트림이라도 이미 받은 소리를 쓰고, 저장(exact)은 고른 스트림을 받는다', () async {
    final m4a = await cache.full(_page, audioUrl: stream.url('140'));
    expect(await cache.cached(_page), m4a);

    final preview = await cache.full(
      _page,
      audioUrl: stream.url('251', mime: 'audio/webm'),
    );
    expect(preview, m4a);
    expect(stream.ranges, hasLength(3));

    final exact = await cache.full(
      _page,
      audioUrl: stream.url('251', mime: 'audio/webm'),
      exact: true,
    );
    expect(exact, endsWith('abcdefghijk_251.webm'));
    expect(stream.ranges, hasLength(6));
  });

  test('보관 기간이 지난 파일과 한 시간 지난 .part 를 지운다', () async {
    File name(String n) => File('${dir.path}${Platform.pathSeparator}$n');
    final now = DateTime.now();
    final old = name('old_140.m4a')..writeAsBytesSync([1]);
    old.setLastModifiedSync(
      now.subtract(const Duration(days: AudioCache.keepDays, hours: 1)),
    );
    final fresh = name('fresh_140.m4a')..writeAsBytesSync([1]);
    final stalePart = name('x_140.m4a.1.part')..writeAsBytesSync([1]);
    stalePart.setLastModifiedSync(now.subtract(const Duration(hours: 2)));
    final activePart = name('y_140.m4a.2.part')..writeAsBytesSync([1]);

    cache.clean();
    expect(old.existsSync(), isFalse);
    expect(stalePart.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
    expect(activePart.existsSync(), isTrue);
  });

  test('itag 는 주소에서 읽고, 없으면 빈 문자열이다', () {
    expect(
      AudioCache.streamTag(
        'https://x/videoplayback?itag=251&mime=audio%2Fwebm',
      ),
      '251',
    );
    expect(AudioCache.streamTag('https://x/videoplayback'), '');
    expect(AudioCache.streamTag(null), '');
  });
}
