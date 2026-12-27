// 재생 탭에서 영상을 골라 재생이 시작되기까지 걸린 시간과, 처음 몇십 초 동안 영상과 소리가 얼마나 어긋나는지,
// 뒤로 돌아가지 않는지 잰다.
// (네트워크 필요, 앱 창을 띄운다)
//
//   flutter test integration_test/start_sync_test.dart -d windows
//
//   --dart-define=IDS=aqz-KE-bpKQ,dQw4w9WgXcQ   볼 영상들
//   --dart-define=SECONDS=25                    영상마다 볼 시간
//   --dart-define=LOOKUP=engine                 바로 묻는 조회를 끄고 yt-dlp 로만 조회한다(시작 시간 비교용)
//   --dart-define=LOOKUP=partial                바로 묻는 조회가 앞 1분만 열린 주소를 받은 상황을 흉내 낸다
//   --dart-define=MPV_LOG=C:/myapp/tmp/sync     mpv 기록을 파일로(영상 번호와 .log 가 붙는다)
//
// 주의: Windows 에서 돌리면 Debug 의 ytdl.exe 를 테스트용으로 덮어쓴다. 앱을 직접 실행하려면 다시 빌드할 것.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/backend.dart';
import 'package:ytdl/backend/desktop_backend.dart';
import 'package:ytdl/main.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/screens/playback_page.dart';
import 'package:ytdl/util/preview_media.dart';
import 'package:ytdl/util/stream_proxy.dart';
import 'package:ytdl/widgets/stream_player.dart';

const _ids = String.fromEnvironment(
  'IDS',
  defaultValue: 'aqz-KE-bpKQ,dQw4w9WgXcQ,9bZkp7q19f0,kJQP7kiw5Fk,OPf0YbXqDm0,gdZLi9oWNZg,XqZsoesa55w',
);
const _seconds = int.fromEnvironment('SECONDS', defaultValue: 25);
const _mpvLog = String.fromEnvironment('MPV_LOG');
const _lookup = String.fromEnvironment('LOOKUP');

class _EngineOnly extends DesktopBackend {
  @override
  Future<MediaInfo?> fetchDirectInfo(String url) async => null;
}

/// 유튜브가 가끔 주는, 앞 1분 안팎까지만 열린 주소를 흉내 낸다. 진짜 주소를 이 서버로 감싸 뒤쪽 요청만 거절한다.
class _Partial extends DesktopBackend {
  final _real = <Uri>[];
  late final Future<HttpServer> _server = HttpServer.bind(InternetAddress.loopbackIPv4, 0)..then((s) => s.listen(_relay));

  Future<void> _relay(HttpRequest req) async {
    final target = _real[int.parse(req.uri.pathSegments.first)];
    final range = req.headers.value(HttpHeaders.rangeHeader)!;
    final client = HttpClient();
    try {
      if (int.parse(range.split('-').last) > int.parse(req.uri.queryParameters['open']!)) {
        req.response.statusCode = HttpStatus.forbidden;
        return;
      }
      final up = await client.getUrl(target);
      up.headers.set(HttpHeaders.rangeHeader, range);
      final res = await up.close();
      req.response
        ..statusCode = res.statusCode
        ..contentLength = res.contentLength
        ..headers.set(HttpHeaders.contentRangeHeader, res.headers.value(HttpHeaders.contentRangeHeader) ?? '');
      await req.response.addStream(res);
    } on IOException {
      // 받는 쪽이 먼저 끊었다.
    } finally {
      client.close(force: true);
      await req.response.close().then<void>((_) {}, onError: (_) {});
    }
  }

  @override
  Future<MediaInfo?> fetchDirectInfo(String url) async {
    final info = await super.fetchDirectInfo(url);
    if (info == null) return null;
    final port = (await _server).port;
    String wrap(String address) {
      final uri = Uri.parse(address);
      final size = int.parse(uri.queryParameters['clen']!);
      _real.add(uri);
      return uri.replace(scheme: 'http', host: '127.0.0.1', port: port, path: '/${_real.length - 1}', queryParameters: {
        ...uri.queryParameters,
        'open': '${size * 60 ~/ info.durationSeconds}',
      }).toString();
    }

    return MediaInfo(
      id: info.id,
      title: info.title,
      uploader: info.uploader,
      url: info.url,
      durationSeconds: info.durationSeconds,
      previewAudioUrl: wrap(info.previewAudioUrl!),
      videoStreams: [
        for (final v in info.videoStreams)
          VideoStream(url: wrap(v.url), height: v.height, width: v.width, vcodec: v.vcodec, fps: v.fps),
      ],
    );
  }
}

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
    await tester.pumpWidget(YtdlApp(
      backend: switch (_lookup) {
        'engine' => _EngineOnly(),
        'partial' => _Partial(),
        _ => createBackend(),
      },
    ));
    final page = find.byType(PlaybackPage, skipOffstage: false);
    while (page.evaluate().isEmpty || find.text('재생').evaluate().isEmpty) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.text('재생').first);
    // 사용자가 영상을 고르기까지의 시간. 그사이 조회 엔진이 미리 켜진다.
    await tester.pump(const Duration(seconds: 1));
    await Future<void>.delayed(const Duration(seconds: 8));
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
      // 앱이 통째로 멈춘 가장 긴 시간. 중계 서버도 같은 흐름에서 돌아서 길면 재생이 늦게 시작된다.
      var stall = 0;
      final beat = Stopwatch()..start();
      final beats = Timer.periodic(const Duration(milliseconds: 20), (_) {
        if (beat.elapsedMilliseconds > 250) log('앱이 멈춤 ${beat.elapsedMilliseconds}ms');
        if (beat.elapsedMilliseconds > stall) stall = beat.elapsedMilliseconds;
        beat.reset();
      });
      final wait = Stopwatch()..start();
      while (!(player?.state.playing ?? false) && wait.elapsed < const Duration(seconds: 70)) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      if (!(player?.state.playing ?? false)) {
        beats.cancel();
        summary.add('결과 $id: 재생을 시작하지 못함');
        continue;
      }
      final started = wait.elapsedMilliseconds;
      // 움직이기 시작할 때까지는 mpv 에 값을 묻지 않는다. 소리 장치를 여는 동안에는 대답을 기다리느라 앱이 멈춘다.
      while (player!.state.position < const Duration(milliseconds: 50) && wait.elapsed < const Duration(seconds: 70)) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      final moving = wait.elapsedMilliseconds;
      final startStall = stall;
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
      beats.cancel();
      summary.add('결과 $id: 재생 명령까지 ${started}ms, 실제로 움직이기까지 ${moving}ms, 그사이 앱이 멈춘 최대 ${startStall}ms, 끝 위치 ${last.toStringAsFixed(1)}초, 뒤로 간 최대 ${back.toStringAsFixed(2)}초, 가장 큰 어긋남 ${(worst * 1000).round()}ms, '
          '버린 장면 ${await native.getProperty('frame-drop-count')}, 다시 연 횟수 ${StreamPlayer.debugRecoveries - recoveries}, '
          '${await native.getProperty('hwdec-current')} ${await native.getProperty('video-format')}');
      log(summary.last);
    }
    summary.forEach(log);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }, timeout: const Timeout(Duration(minutes: 9)));
}
