// 재생 탭에서 영상을 골라 처음 몇십 초 동안 영상과 소리가 얼마나 어긋나는지, 뒤로 돌아가지 않는지 잰다.
// (네트워크 필요, 앱 창을 띄운다)
//
//   flutter test integration_test/start_sync_test.dart -d windows
//
//   --dart-define=IDS=aqz-KE-bpKQ,dQw4w9WgXcQ   볼 영상들
//   --dart-define=SECONDS=25                    영상마다 볼 시간
//   --dart-define=MPV_LOG=C:/myapp/tmp/sync     mpv 기록을 파일로(영상 번호와 .log 가 붙는다)
//
// 주의: Windows 에서 돌리면 Debug 의 ytdl.exe 를 테스트용으로 덮어쓴다. 앱을 직접 실행하려면 다시 빌드할 것.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/backend.dart';
import 'package:ytdl/main.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/screens/playback_page.dart';
import 'package:ytdl/util/stream_proxy.dart';
import 'package:ytdl/widgets/stream_player.dart';

const _ids = String.fromEnvironment(
  'IDS',
  defaultValue: 'aqz-KE-bpKQ,dQw4w9WgXcQ,9bZkp7q19f0,kJQP7kiw5Fk,OPf0YbXqDm0,gdZLi9oWNZg,XqZsoesa55w',
);
const _seconds = int.fromEnvironment('SECONDS', defaultValue: 25);
const _mpvLog = String.fromEnvironment('MPV_LOG');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  PreparedPlayer.enabled = true;
  final clock = Stopwatch()..start();
  // ignore: avoid_print
  void log(String s) => print('[${clock.elapsedMilliseconds.toString().padLeft(6)}] $s');

  testWidgets('처음 몇십 초 동안 영상과 소리가 맞고 뒤로 돌아가지 않는다', (tester) async {
    SharedPreferences.setMockInitialValues({
      'lastUpdateCheck': DateTime.now().millisecondsSinceEpoch,
    });
    Player? player;
    var opened = 0;
    StreamPlayer.debugOnPlayer = (p) {
      player = p;
      if (_mpvLog.isNotEmpty) {
        unawaited((p.platform! as NativePlayer).setProperty('log-file', '$_mpvLog${opened++}.log'));
      }
    };
    StreamProxy.debugLog = log;
    addTearDown(() => StreamProxy.debugLog = null);
    await tester.pumpWidget(YtdlApp(backend: createBackend()));
    final page = find.byType(PlaybackPage, skipOffstage: false);
    while (page.evaluate().isEmpty || find.text('재생').evaluate().isEmpty) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.text('재생').first);
    final summary = <String>[];
    for (final id in _ids.split(',')) {
      await tester.pump(const Duration(seconds: 3));
      player = null;
      final recoveries = StreamPlayer.debugRecoveries;
      log('=== $id');
      tester.state<PlaybackPageState>(page).open(PlaylistEntry(
        id: id,
        title: id,
        uploader: '',
        url: 'https://www.youtube.com/watch?v=$id',
      ));
      final wait = Stopwatch()..start();
      while (!(player?.state.playing ?? false) && wait.elapsed < const Duration(seconds: 70)) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      if (!(player?.state.playing ?? false)) {
        summary.add('결과 $id: 재생을 시작하지 못함');
        continue;
      }
      final native = player!.platform! as NativePlayer;
      Future<double?> number(String name) async => double.tryParse(await native.getProperty(name));
      final watched = Stopwatch()..start();
      var last = 0.0;
      var back = 0.0;
      var worst = 0.0;
      var shown = -1000;
      while (watched.elapsed.inSeconds < _seconds) {
        final sync = await number('avsync');
        final video = await number('time-pos');
        final audio = await number('audio-pts');
        final jumped = video != null && last - video > .1;
        if (jumped && last - video > back) back = last - video;
        if (sync != null && player!.state.playing && sync.abs() > worst.abs()) worst = sync;
        if (jumped || (sync ?? 0).abs() > .06 || watched.elapsedMilliseconds - shown > 1000) {
          shown = watched.elapsedMilliseconds;
          log('${jumped ? '뒤로 감! ' : ''}영상=${video?.toStringAsFixed(2)} 소리=${audio?.toStringAsFixed(2)} '
              'avsync=${sync?.toStringAsFixed(3)} 버림=${await native.getProperty('frame-drop-count')} '
              '영상끝=${await native.getProperty('eof-reached')} 대기=${await native.getProperty('paused-for-cache')} '
              '재생=${player!.state.playing}');
        }
        if (video != null) last = video;
        await tester.pump(const Duration(milliseconds: 40));
      }
      summary.add('결과 $id: 뒤로 간 최대 ${back.toStringAsFixed(2)}초, 가장 큰 어긋남 ${(worst * 1000).round()}ms, '
          '버린 장면 ${await native.getProperty('frame-drop-count')}, 다시 연 횟수 ${StreamPlayer.debugRecoveries - recoveries}, '
          '${await native.getProperty('hwdec-current')} ${await native.getProperty('video-format')}');
      log(summary.last);
    }
    summary.forEach(log);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }, timeout: const Timeout(Duration(minutes: 9)));
}
