// 영상을 골라 재생이 시작될 때까지, 그리고 조금씩(두 번 누르기·화살표 ±5초) 건너뛸 때 기다리는 시간을 잰다.
// (네트워크 필요, 앱 창을 띄운다)
//
//   flutter test integration_test/short_seek_test.dart -d windows
//
// mpv 기록을 파일로 보려면 --dart-define=MPV_LOG=C:/myapp/tmp/mpv (번호와 .log 가 붙는다).
// 주의: Windows 에서 돌리면 Debug 의 ytdl.exe 를 테스트용으로 덮어쓴다. 앱을 직접 실행하려면 다시 빌드할 것.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/backend.dart';
import 'package:ytdl/main.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/screens/playback_page.dart';
import 'package:ytdl/util/stream_proxy.dart';
import 'package:ytdl/widgets/stream_player.dart';

// Big Buck Bunny(1080p60, 키프레임이 3~8초에 하나)
const _url = 'https://www.youtube.com/watch?v=aqz-KE-bpKQ';
const _mpvLog = String.fromEnvironment('MPV_LOG');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  PreparedPlayer.enabled = true;
  final clock = Stopwatch()..start();
  // ignore: avoid_print
  void log(String s) => print('[${clock.elapsedMilliseconds.toString().padLeft(6)}] $s');

  Player? player;
  var opened = 0;
  var seeking = false;
  var seekDone = 0;
  final summary = <String>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'lastUpdateCheck': DateTime.now().millisecondsSinceEpoch,
    });
    player = null;
    StreamPlayer.debugOnPlayer = (p) {
      player = p;
      final n = p.platform! as NativePlayer;
      if (_mpvLog.isNotEmpty) unawaited(n.setProperty('log-file', '$_mpvLog${opened++}.log'));
      unawaited(n.observeProperty('seeking', (v) async {
        seeking = v == 'yes';
        if (!seeking) seekDone = clock.elapsedMilliseconds;
      }));
    };
  });
  tearDownAll(() => summary.forEach(log));

  Future<void> waitFor(WidgetTester tester, bool Function() cond, String what) async {
    final sw = Stopwatch()..start();
    while (!cond()) {
      if (sw.elapsed > const Duration(seconds: 40)) fail('시간 초과: $what');
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  bool started() =>
      player != null &&
      player!.state.playing &&
      player!.state.position > const Duration(milliseconds: 50);

  String describe(List<int> ms) {
    final sorted = [...ms]..sort();
    return '중앙값 ${sorted[sorted.length ~/ 2]}ms, 최대 ${sorted.last}ms $ms';
  }

  testWidgets('영상을 골라 재생이 시작될 때까지', (tester) async {
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(YtdlApp(backend: createBackend()));
    final page = find.byType(PlaybackPage, skipOffstage: false);
    await waitFor(tester, () => page.evaluate().isNotEmpty, '재생 탭');
    await waitFor(tester, () => find.text('재생').evaluate().isNotEmpty, '아래 탭');
    await tester.tap(find.text('재생').first);
    final times = <int>[];
    // 조회가 끝난 시각: 플레이어가 첫 스트림 연결을 시작할 때로 본다.
    var asked = 0;
    final lookups = <int>[];
    addTearDown(() => StreamProxy.debugLog = null);
    for (final id in ['aqz-KE-bpKQ', 'dQw4w9WgXcQ', '9bZkp7q19f0', 'jNQXAC9IVRw', 'kJQP7kiw5Fk', 'OPf0YbXqDm0']) {
      // 엔진이 대기 상태가 될 시간을 준다(목록을 보다가 고르는 것처럼).
      await tester.pump(const Duration(seconds: 5));
      player = null;
      final t0 = asked = clock.elapsedMilliseconds;
      lookups.add(0);
      StreamProxy.debugLog = (line) {
        if (lookups.last == 0 && line.contains('bytes=0-4194303')) lookups.last = clock.elapsedMilliseconds - asked;
      };
      tester.state<PlaybackPageState>(page).open(PlaylistEntry(
        id: id,
        title: id,
        uploader: '',
        url: 'https://www.youtube.com/watch?v=$id',
      ));
      await waitFor(tester, started, '$id 재생 시작');
      times.add(clock.elapsedMilliseconds - t0);
      log('$id 재생 시작 ${times.last}ms (첫 스트림 응답 ${lookups.last}ms)');
      await tester.pump(const Duration(seconds: 2));
      expect(player!.state.audioParams.sampleRate ?? 0, greaterThan(0), reason: '소리도 나와야 한다');
      expect(player!.state.width, greaterThan(100));
    }
    summary.add('결과 고른 뒤 첫 스트림 응답까지: ${describe(lookups)}');
    summary.add('결과 고른 뒤 재생까지: ${describe(times)}');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }, timeout: const Timeout(Duration(minutes: 5)));

  for (final touch in [true, false]) {
    testWidgets(touch ? '두 번 눌러 건너뛰기' : '화살표로 건너뛰기', (tester) async {
      final backend = createBackend();
      await backend.prepare((_, _) {});
      final info = await backend.fetchInfo(_url);
      final t = clock.elapsedMilliseconds;
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(platform: touch ? TargetPlatform.android : TargetPlatform.windows),
        home: Scaffold(body: SizedBox(width: 640, child: StreamPlayer(info: info))),
      ));
      await waitFor(tester, started, '재생 시작');
      summary.add('결과 주소를 안 뒤 재생까지(${touch ? 1 : 2}번째): ${clock.elapsedMilliseconds - t}ms');
      final p = player!;
      await tester.pump(const Duration(seconds: 8));
      // 비교할 때마다 같은 자리에서 시작한다.
      await p.seek(const Duration(seconds: 12));
      await tester.pump(const Duration(seconds: 1));

      final video = tester.getRect(find.byType(Video).first);
      final press = Stopwatch()..start();
      Future<void> skip(int side) async {
        if (!touch) {
          await tester.sendKeyEvent(side > 0 ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft);
          return;
        }
        for (var i = 0; i < 2; i++) {
          final gesture = await tester.createGesture();
          await gesture.down(video.center + Offset(120.0 * side, 0), timeStamp: press.elapsed);
          await gesture.up(timeStamp: press.elapsed);
          if (i == 0) await tester.pump(const Duration(milliseconds: 80));
        }
      }

      const step = 5;
      for (final side in [1, -1]) {
        final times = <int>[];
        final moves = <String>[];
        for (var i = 0; i < 10; i++) {
          final from = p.state.position;
          seekDone = 0;
          final t0 = clock.elapsedMilliseconds;
          await skip(side);
          final asked = clock.elapsedMilliseconds;
          // 아주 빨리 끝나면 seeking 이 바뀐 것을 mpv 가 알리지 않을 때가 있다. 그 번은 시간을 재지 않는다.
          await waitFor(
            tester,
            () =>
                !seeking &&
                p.state.playing &&
                (seekDone >= t0 || clock.elapsedMilliseconds - asked > 3000),
            '건너뛰기',
          );
          if (seekDone < t0) {
            log('건너뛴 시각을 알 수 없음');
            continue;
          }
          times.add(seekDone - asked);
          final landed = p.state.position;
          final moved = (landed - from).inMilliseconds / 1000;
          moves.add(moved.toStringAsFixed(1));
          expect(moved, closeTo(step * side, step * .3 + .8));
          await waitFor(tester, () => p.state.position > landed, '다시 재생');
          await tester.pump(const Duration(milliseconds: 1100));
        }
        summary.add('결과 ${touch ? '두 번 누르기' : '화살표'} ${side * step}초: ${describe(times)} / 옮긴 거리 $moves');
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    }, timeout: const Timeout(Duration(minutes: 5)));
  }
}
