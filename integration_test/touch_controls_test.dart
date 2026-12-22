// 폰 화면의 조작 막대: 실제 영상을 재생하면서 영상 어디를 눌러도 단추가 보이는지, 두 번 누르면 5초 건너뛰는지, 위로 드래그하면 전체 화면이 되는지 본다.
// Windows 에서 돌리며 테마만 Android 로 바꿔 폰용 조작 막대를 쓴다. 영상은 앱이 받아 둔 ffmpeg 로 만들어
// 이 컴퓨터 안에서 내보내므로 네트워크는 필요 없다. (앱 창을 띄운다)
//
//   flutter test integration_test/touch_controls_test.dart -d windows
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/util/preview_media.dart';
import 'package:ytdl/widgets/stream_player.dart';

/// 60초짜리 영상·소리를 만들어 유튜브 스트림처럼 범위 요청에 답하는 서버로 내보낸다.
Future<MediaInfo> _localVideo() async {
  final dir = await Directory.systemTemp.createTemp('ytdl-touch');
  addTearDown(() => dir.delete(recursive: true));
  Future<void> make(String name, List<String> args) async {
    final result = await Process.run(
      '${Platform.environment['LOCALAPPDATA']}\\YTDL\\bin\\ffmpeg.exe',
      ['-v', 'error', '-f', 'lavfi', ...args, '-t', '60', '${dir.path}\\$name'],
    );
    if (result.exitCode != 0) fail('$name 만들기 실패: ${result.stderr}');
  }

  await Future.wait([
    make('v.mp4', [
      '-i', 'testsrc=size=640x360:rate=30', //
      '-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p',
      '-movflags', '+faststart',
    ]),
    make('a.m4a', [
      '-i',
      'anullsrc=r=44100',
      '-c:a',
      'aac',
      '-movflags',
      '+faststart',
    ]),
  ]);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    final bytes = await File('${dir.path}\\${request.uri.pathSegments.last}')
        .readAsBytes();
    final range = RegExp(r'bytes=(\d+)-(\d*)')
        .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
    final start = int.parse(range?.group(1) ?? '0');
    final asked = int.tryParse(range?.group(2) ?? '') ?? bytes.length - 1;
    final end = asked < bytes.length ? asked : bytes.length - 1;
    request.response
      ..statusCode = HttpStatus.partialContent
      ..contentLength = end - start + 1
      ..headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${bytes.length}',
      )
      ..add(bytes.sublist(start, end + 1));
    await request.response.close();
  });
  final base = 'http://127.0.0.1:${server.port}';
  return MediaInfo(
    id: 'local',
    title: '시험 영상',
    uploader: '',
    url: base,
    durationSeconds: 60,
    videoStreams: [
      VideoStream(url: '$base/v.mp4', height: 360, vcodec: 'avc1'),
    ],
    previewAudioUrl: '$base/a.m4a',
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  testWidgets('재생 중 영상 어디를 눌러도 조작 단추가 보이고, 위로 드래그하면 전체 화면이 된다', (tester) async {
    final info = await tester.runAsync(_localVideo);
    Player? player;
    StreamPlayer.debugOnPlayer = (p) => player = p;
    addTearDown(() => StreamPlayer.debugOnPlayer = null);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 380,
              child: SingleChildScrollView(child: StreamPlayer(info: info!)),
            ),
          ),
        ),
      ),
    );
    Future<void> pumpFor(int ms) async {
      for (var i = 0; i < ms; i += 50) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    // tester.tapAt 은 누른 시각을 항상 0 으로 보내서 따로 누른 것도 두 번 누르기가 된다.
    final clock = Stopwatch()..start();
    Future<void> tapAt(Offset at) async {
      final gesture = await tester.createGesture();
      await gesture.down(at, timeStamp: clock.elapsed);
      await gesture.up(timeStamp: clock.elapsed);
    }

    final wait = Stopwatch()..start();
    while (!(player!.state.playing &&
        player!.state.position > const Duration(seconds: 1))) {
      if (wait.elapsed > const Duration(seconds: 40)) fail('재생이 시작되지 않음');
      await pumpFor(100);
    }

    final button = find.byType(MaterialFullscreenButton);
    final video = tester.getRect(find.byType(Video).first);
    final missed = <String>[];
    for (final (name, at) in [
      ('가운데', video.center),
      ('오른쪽 아래', video.bottomRight - const Offset(30, 25)),
      ('아래 가운데', video.bottomCenter - const Offset(0, 50)),
      ('왼쪽 위 모서리', video.topLeft + const Offset(8, 8)),
    ]) {
      expect(button, findsNothing, reason: '$name 누르기 전에는 숨어 있어야 한다');
      await tapAt(at);
      await pumpFor(500);
      if (button.evaluate().isEmpty) missed.add(name);
      await pumpFor(3600);
    }
    expect(missed, isEmpty, reason: '눌러도 단추가 안 보인 자리');

    // 가운데보다 오른쪽 두 번 누르기는 +5초, 왼쪽은 -5초.
    for (final (dx, seconds) in [(60.0, 5), (-60.0, -5)]) {
      final before = player!.state.position;
      final elapsed = Stopwatch()..start();
      await tapAt(video.center + Offset(dx, 0));
      await pumpFor(100);
      await tapAt(video.center + Offset(dx, 0));
      await pumpFor(1500);
      final moved = player!.state.position - before - elapsed.elapsed;
      expect(moved.inMilliseconds / 1000, closeTo(seconds, 1.5));
      expect(player!.state.playing, isTrue);
    }

    await tester.dragFrom(video.center, const Offset(0, -90));
    await pumpFor(800);
    expect(find.byType(FullscreenInheritedWidget), findsOneWidget);
    expect(player!.state.playing, isTrue);

    await tapAt(tester.getCenter(find.byType(Video).last));
    await pumpFor(500);
    await tester.tap(button);
    await pumpFor(800);
    expect(find.byType(FullscreenInheritedWidget), findsNothing);

    // 끝나면 표시가 나오고, 다시 보기를 누르면 소리까지 처음부터 다시 재생된다.
    expect(find.text('재생이 끝났어요'), findsNothing);
    await player!.seek(const Duration(seconds: 58));
    final ending = Stopwatch()..start();
    while (find.text('재생이 끝났어요').evaluate().isEmpty) {
      if (ending.elapsed > const Duration(seconds: 15)) fail('끝난 표시가 안 나옴');
      await pumpFor(100);
    }
    for (var i = 0; i < 2; i++) {
      await tapAt(video.center + const Offset(150, 0));
      await pumpFor(100);
    }
    await pumpFor(1000);
    expect(find.text('재생이 끝났어요'), findsOneWidget);
    await tester.tap(find.text('다시 보기'));
    await pumpFor(2500);
    expect(find.text('재생이 끝났어요'), findsNothing);
    expect(player!.state.playing, isTrue);
    expect(player!.state.position.inSeconds, inInclusiveRange(1, 5));
    final native = player!.platform! as NativePlayer;
    expect(await native.getProperty('current-tracks/audio/id'), isNotEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
