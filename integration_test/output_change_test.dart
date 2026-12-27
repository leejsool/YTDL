// 재생 중 화면 출력이 바뀐 뒤에 영상만 처음으로 돌아가지 않는지 확인한다(Android 에서 나던 문제).
// Android 의 media_kit 은 영상 크기를 알게 되면 mpv 의 vo 를 껐다 켜고 지금 위치로 seek 한다. 그 순서를 그대로 흉내 낸다.
// 네트워크는 필요 없고, 엔진(ffmpeg)이 %LOCALAPPDATA%\YTDL\bin 에 받아져 있어야 한다.
//
//   flutter test integration_test/output_change_test.dart -d windows
//
// 주의: Windows 에서 돌리면 Debug 의 ytdl.exe 를 테스트용으로 덮어쓴다. 앱을 직접 실행하려면 다시 빌드할 것.
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:ytdl/util/stream_proxy.dart';
import 'package:ytdl/util/video_output_repair.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  late Directory dir;
  late HttpServer server;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('ytdl_output');
    final ffmpeg = '${Platform.environment['LOCALAPPDATA']}\\YTDL\\bin\\ffmpeg.exe';
    expect(File(ffmpeg).existsSync(), isTrue, reason: '엔진(ffmpeg) 준비 필요: $ffmpeg');
    Future<void> make(String name, List<String> args) async {
      final r = await Process.run(ffmpeg, ['-v', 'error', '-f', 'lavfi', ...args, '${dir.path}\\$name']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
    }

    await Future.wait([
      make('v.mp4', [
        '-i', 'testsrc2=s=1280x720:r=30:d=40', '-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p', //
        '-b:v', '4M', '-g', '150', '-sc_threshold', '0', '-movflags', '+dash+global_sidx+default_base_moof+frag_keyframe',
      ]),
      make('a.m4a', ['-i', 'sine=440:d=40', '-c:a', 'aac', '-movflags', '+faststart']),
    ]);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final file = File('${dir.path}\\${req.uri.pathSegments.last}');
      final length = file.lengthSync();
      final range = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(req.headers.value(HttpHeaders.rangeHeader)!)!;
      final from = int.parse(range.group(1)!);
      final end = min(int.parse(range.group(2)!), length - 1);
      try {
        req.response
          ..statusCode = HttpStatus.partialContent
          ..contentLength = end - from + 1
          ..headers.set(HttpHeaders.contentRangeHeader, 'bytes $from-$end/$length');
        await req.response.addStream(file.openRead(from, end + 1));
        await req.response.close();
      } catch (_) {
        // 받는 쪽이 먼저 끊었다.
      }
    });
  });
  tearDownAll(() async {
    await server.close(force: true);
    dir.deleteSync(recursive: true);
  });

  /// [after] 만큼 받은 뒤(null 이면 열기 전에) 화면을 바꾸고 끝까지 본 다음 다시 보기까지 한다. 영상이 뒤로 간 가장 큰 폭(초)을 돌려준다.
  Future<double> watch({required Duration? after, required bool repair, Duration? start}) async {
    final player = Player(configuration: const PlayerConfiguration(vo: 'null'));
    try {
      final native = player.platform! as NativePlayer;
      for (final e in {'vid': 'auto', 'ao': 'null', 'cache-on-disk': 'no', 'speed': '4'}.entries) {
        await native.setProperty(e.key, e.value);
      }
      // AndroidVideoController.widListener 와 같은 순서.
      Future<void> changeOutput() async {
        await native.setProperty('vo', 'null');
        await native.setProperty('vo', 'null,');
        await player.seek(start ?? player.state.position);
      }

      if (after == null) await changeOutput();
      final proxy = await StreamProxy.instance;
      final base = 'http://127.0.0.1:${server.port}';
      final opened = player.stream.tracks.firstWhere((t) => t.video.any((v) => v.id != 'auto' && v.id != 'no'));
      await player.open(Media(proxy.register('$base/v.mp4'), start: start), play: false);
      await opened;
      await player.setAudioTrack(AudioTrack.uri(proxy.register('$base/a.m4a')));
      if (after != null) {
        await Future<void>.delayed(after);
        await changeOutput();
      }
      if (repair) await restartFromHere(player, start ?? player.state.position);

      var back = 0.0;
      for (var round = 0; round < 2; round++) {
        await player.play();
        await Future<void>.delayed(const Duration(milliseconds: 500));
        var last = -1.0;
        final clock = Stopwatch()..start();
        while (!player.state.completed && clock.elapsed < const Duration(seconds: 15)) {
          final at = double.tryParse(await native.getProperty('time-pos'));
          if (at != null) {
            if (round == 0 && start != null) expect(at, greaterThan(start.inSeconds - 1));
            back = max(back, last - at);
            last = at;
          }
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
      }
      return back;
    } finally {
      await player.dispose();
    }
  }

  testWidgets('화면 출력이 바뀌어도 영상이 처음으로 돌아가지 않는다(다시 보기 포함)', (tester) async {
    await tester.runAsync(() async {
      const moments = [Duration.zero, Duration(milliseconds: 150), Duration(milliseconds: 600)];
      final results = await Future.wait([
        for (final after in moments) watch(after: after, repair: true),
        watch(after: moments.last, repair: true, start: const Duration(seconds: 12)),
      ]);
      // ignore: avoid_print
      print('뒤로 간 최대(초): $results');
      expect(results, everyElement(lessThan(1)));
    });
  }, timeout: const Timeout(Duration(minutes: 1)));

  // VideoOutputWatcher.prepare 가 기대는 동작.
  testWidgets('열기 전에 화면을 바꾸면 정리하지 않아도 되돌아가지 않는다', (tester) async {
    await tester.runAsync(() async {
      final results = await Future.wait([
        watch(after: null, repair: false),
        watch(after: null, repair: false, start: const Duration(seconds: 12)),
      ]);
      // ignore: avoid_print
      print('열기 전에 바꿨을 때 뒤로 간 최대(초): $results');
      expect(results, everyElement(lessThan(1)));
    });
  }, timeout: const Timeout(Duration(minutes: 1)));

  // 이 테스트가 깨지면 mpv 가 고쳐진 것이니 VideoOutputWatcher 를 없애도 된다.
  testWidgets('정리하지 않으면 영상만 되돌아간다(mpv 의 문제가 아직 있다)', (tester) async {
    await tester.runAsync(() async {
      final back = await watch(after: const Duration(milliseconds: 600), repair: false);
      // ignore: avoid_print
      print('정리하지 않았을 때 뒤로 간 최대(초): $back');
      expect(back, greaterThan(3));
    });
  }, timeout: const Timeout(Duration(minutes: 1)));
}
