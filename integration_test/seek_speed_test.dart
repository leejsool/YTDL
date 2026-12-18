// 진행바로 건너뛸 때 다시 재생되기까지 걸리는 시간을 잰다. (네트워크 필요, 앱 창을 띄운다)
//
//   flutter test integration_test/seek_speed_test.dart -d windows
//
// 주의: Windows 에서 돌리면 Debug 의 ytdl.exe 를 테스트용으로 덮어쓴다. 앱을 직접 실행하려면 다시 빌드할 것.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/backend.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/util/stream_proxy.dart';
import 'package:ytdl/widgets/stream_player.dart';

// Big Buck Bunny(10분 35초)
const _url = 'https://www.youtube.com/watch?v=aqz-KE-bpKQ';

/// 플레이어 기본 설정과 비교할 mpv 설정들(쉼표로 나눔, 한 변형 안은 + 로 이음). 비우면 기본 설정만 잰다.
///   --dart-define=VARIANTS=,hr-seek-framedrop=no,hwdec=no
const _variants = String.fromEnvironment('VARIANTS');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final clock = Stopwatch()..start();
  // ignore: avoid_print
  void log(String s) => print('[${clock.elapsedMilliseconds.toString().padLeft(6)}] $s');
  StreamProxy.debugLog = (l) => log('proxy $l');

  late Backend backend;
  late MediaInfo info;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({
      'lastUpdateCheck': DateTime.now().millisecondsSinceEpoch,
    });
    backend = createBackend();
    await backend.prepare((_, _) {});
    info = await backend.fetchInfo(_url);
  });

  for (final variant in _variants.split(',')) {
    final props = [
      for (final kv in variant.split('+'))
        if (kv.contains('=')) kv.split('='),
    ];
    testWidgets('건너뛰기 속도 (${variant.isEmpty ? '기본' : variant})', (tester) async {
      Player? player;
      int? seekDone; // mpv 가 건너뛰기를 마치고(누른 자리의 장면을 풀어) 다시 재생하기 시작한 시각
      StreamPlayer.debugOnPlayer = (p) {
        player = p;
        final n = p.platform as NativePlayer;
        for (final [key, value] in props) {
          unawaited(n.setProperty(key, value));
        }
        unawaited(
          n.observeProperty('seeking', (v) async {
            log('mpv seeking=$v');
            if (v == 'no') seekDone = clock.elapsedMilliseconds;
          }),
        );
        p.stream.error.listen((e) => log('mpv error: $e'));
      };
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 640,
              child: StreamPlayer(info: info, reload: () => backend.fetchInfo(_url)),
            ),
          ),
        ),
      );
      final p = player!;

      Future<int> waitFor(bool Function() cond, String what) async {
        final sw = Stopwatch()..start();
        while (!cond()) {
          if (sw.elapsed > const Duration(seconds: 30)) {
            fail('시간 초과: $what (pos=${p.state.position} playing=${p.state.playing})');
          }
          await tester.pump(const Duration(milliseconds: 20));
        }
        return sw.elapsedMilliseconds;
      }

      await waitFor(
        () => p.state.playing && p.state.position > const Duration(seconds: 1) && (p.state.audioParams.sampleRate ?? 0) > 0,
        '재생 시작',
      );
      final n = p.platform as NativePlayer;
      // 플레이어가 열면서 정하는 값(hwdec, hr-seek-framedrop 등)을 덮어쓰도록 한 번 더 넣는다.
      for (final [key, value] in props) {
        await n.setProperty(key, value);
      }
      await tester.pump(const Duration(seconds: 1));
      log('hwdec-current=${await n.getProperty('hwdec-current')} '
          'hr-seek=${await n.getProperty('hr-seek')} hr-seek-framedrop=${await n.getProperty('hr-seek-framedrop')}');
      // 사람이 조금 보다가 누르는 것처럼 몇 초 본다(그 사이 앞쪽을 미리 받아 둔다).
      await tester.pump(const Duration(seconds: 4));

      // 멀리(받아 두지 않은 곳) · 가까이 앞(받아 둔 곳일 수 있음) · 조금 뒤로.
      const targets = [
        Duration(minutes: 3),
        Duration(minutes: 6, seconds: 30),
        Duration(minutes: 1, seconds: 30),
        Duration(minutes: 9),
        Duration(minutes: 9, seconds: 6),
        Duration(minutes: 9, seconds: 2),
      ];
      final results = <String>[];
      for (final target in targets) {
        log('---- 건너뛰기 -> $target');
        seekDone = null;
        final t0 = clock.elapsedMilliseconds;
        await p.seek(target);
        // 누른 자리부터 0.1초 넘게 흘러가면 다시 재생된 것으로 본다.
        await waitFor(
          () => p.state.playing && p.state.position >= target + const Duration(milliseconds: 100),
          '$target 로 건너뛴 뒤 재생',
        );
        final resumed = clock.elapsedMilliseconds - t0;
        final done = seekDone == null ? '?' : '${seekDone! - t0}';
        log('---- $target: 건너뛰기 ${done}ms, 0.1초 재생까지 ${resumed}ms');
        results.add('${target.inMinutes}:${(target.inSeconds % 60).toString().padLeft(2, '0')} ${done}ms');
        await tester.pump(const Duration(seconds: 3));
      }
      log('결과 [${variant.isEmpty ? '기본' : variant}] 건너뛰기에 걸린 시간 ${results.join(' / ')}');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
