// 재생 중에 유튜브가 주소를 거절해 새 주소로 다시 열 때, 보던 곳에서 이어지고 영상·소리가 맞는지 확인한다.
// 유튜브처럼 나눠 둔 영상·소리를 가짜 서버로 주면서 첫 주소의 뒷부분만 거절하거나(403) 계속 실패하게(503) 한다.
// 네트워크는 필요 없고, 엔진(ffmpeg)이 %LOCALAPPDATA%\YTDL\bin 에 받아져 있어야 한다. 앱 창을 띄운다.
//
//   flutter test integration_test/reopen_sync_test.dart -d windows
//
//   --dart-define=DELAY=8                      새 주소를 받는 데 걸리는 시간(초)
//   --dart-define=MPV_LOG=C:/myapp/tmp/reopen   mpv 기록을 파일로(번호와 .log 가 붙는다)
//
// 주의: Windows 에서 돌리면 Debug 의 ytdl.exe 를 테스트용으로 덮어쓴다. 앱을 직접 실행하려면 다시 빌드할 것.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/util/preview_media.dart';
import 'package:ytdl/widgets/stream_player.dart';

const _mpvLog = String.fromEnvironment('MPV_LOG');

/// 새 주소를 받는 데 걸리는 시간(초). 거절된 뒤의 전체 조회는 20초 넘게 걸리기도 한다.
const _delay = int.fromEnvironment('DELAY', defaultValue: 25);

/// /{video|audio}/{몇 번째 주소} 로 파일을 준다. [refuse] 가 상태 코드를 주면 그걸로 거절한다.
class _FakeYoutube {
  _FakeYoutube(this._server, this.files) {
    _server.listen(_handle);
  }
  final HttpServer _server;
  final Map<String, List<int>> files;
  int? Function(String kind, int generation, int from) refuse = (_, _, _) => null;

  String url(String kind, int generation) => 'http://127.0.0.1:${_server.port}/$kind/$generation';

  Future<void> _handle(HttpRequest req) async {
    final kind = req.uri.pathSegments[0];
    final range = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(req.headers.value(HttpHeaders.rangeHeader)!)!;
    final from = int.parse(range.group(1)!);
    final res = req.response;
    try {
      final refused = refuse(kind, int.parse(req.uri.pathSegments[1]), from);
      if (refused != null) {
        res.statusCode = refused;
        return;
      }
      final file = files[kind]!;
      final end = min(int.parse(range.group(2)!), file.length - 1);
      res
        ..statusCode = HttpStatus.partialContent
        ..contentLength = end - from + 1
        ..headers.set(HttpHeaders.contentRangeHeader, 'bytes $from-$end/${file.length}')
        ..add(file.sublist(from, end + 1));
    } finally {
      try {
        await res.close();
      } catch (_) {
        // 받는 쪽이 먼저 끊었다.
      }
    }
  }
}

/// ffmpeg 이 mp4 끝에 붙인 색인(`mfra`)을 뗀다. 유튜브 파일에는 없는데, 있으면 mpv 가 열 때 파일 끝부터 읽는다.
Uint8List _withoutTailIndex(Uint8List mp4) {
  final data = ByteData.sublistView(mp4);
  for (var at = 0; at + 8 <= mp4.length; at += data.getUint32(at)) {
    if (String.fromCharCodes(mp4, at + 4, at + 8) == 'mfra') return mp4.sublist(0, at);
  }
  return mp4;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  PreparedPlayer.enabled = true;
  // ignore: avoid_print
  void log(String s) => print(s);
  var opened = 0;
  late Directory dir;
  late Map<String, List<int>> files;

  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('ytdl_reopen');
    final ffmpeg = '${Platform.environment['LOCALAPPDATA']}\\YTDL\\bin\\ffmpeg.exe';
    expect(File(ffmpeg).existsSync(), isTrue, reason: '엔진(ffmpeg) 준비 필요: $ffmpeg');
    Uint8List make(String name, List<String> args) {
      final path = '${dir.path}\\$name';
      final r = Process.runSync(ffmpeg, ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', ...args, path]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      return File(path).readAsBytesSync();
    }

    files = {
      // 첫 조각(4MB)이 10초 안팎이고 키프레임이 5초에 하나인, 유튜브와 비슷한 mp4.
      'video': _withoutTailIndex(make('v.mp4', [
        '-i', 'testsrc2=s=1280x720:r=30:d=90', '-c:v', 'libx264', '-preset', 'veryfast', '-pix_fmt', 'yuv420p', //
        '-b:v', '3M', '-g', '150', '-sc_threshold', '0', '-movflags', '+dash+global_sidx+default_base_moof+frag_keyframe',
      ])),
      // 첫 조각만으로 끝나지 않게 압축하지 않은 소리를 쓴다.
      'audio': make('a.mkv', ['-i', 'sine=440:d=90:r=48000', '-ac', '2', '-c:a', 'pcm_s16le']),
    };
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  for (final (kind, status) in [('video', 403), ('video', 503), ('audio', 403)]) {
    testWidgets('재생 중 $kind $status 뒤에도 보던 곳에서 맞춰 이어진다', (tester) async {
      final relay = _FakeYoutube(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), files);
      // 첫 주소는 첫 조각(4MB)만 주고 그 뒤는 거절한다.
      relay.refuse = (k, generation, from) => k == kind && generation == 1 && from > 0 ? status : null;
      MediaInfo info(int generation) => MediaInfo(
        id: 'test',
        title: '시험',
        uploader: '',
        url: 'https://www.youtube.com/watch?v=test',
        durationSeconds: 90,
        previewAudioUrl: relay.url('audio', generation),
        videoStreams: [
          VideoStream(
            url: relay.url('video', generation),
            height: 720,
            width: 1280,
            vcodec: 'avc1.64001f',
            fps: 30,
          ),
        ],
      );
      Player? player;
      StreamPlayer.debugOnPlayer = (p) {
        player = p;
        if (_mpvLog.isNotEmpty) {
          unawaited((p.platform! as NativePlayer).setProperty('log-file', '$_mpvLog${opened++}.log'));
        }
      };
      final before = StreamPlayer.debugRecoveries;
      final clock = Stopwatch()..start();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 640,
            child: StreamPlayer(
              info: info(1),
              reload: () async {
                log('${clock.elapsedMilliseconds} 새 주소 요청 (위치 ${player!.state.position})');
                await Future<void>.delayed(const Duration(seconds: _delay));
                log('${clock.elapsedMilliseconds} 새 주소 받음 (위치 ${player!.state.position})');
                return info(2);
              },
            ),
          ),
        ),
      ));
      final native = player!.platform! as NativePlayer;
      var highest = 0.0;
      var back = 0.0;
      var worst = 0.0;
      // 받아 둔 영상은 다 봤는데 소리만 계속 난 시간.
      var alone = 0;
      int? aloneFrom;
      while (clock.elapsedMilliseconds < (_delay + 35) * 1000) {
        final sync = double.tryParse(await native.getProperty('avsync'));
        final video = double.tryParse(await native.getProperty('time-pos'));
        final audio = double.tryParse(await native.getProperty('audio-pts'));
        final drop = await native.getProperty('frame-drop-count');
        final cache = await native.getProperty('paused-for-cache');
        log('${clock.elapsedMilliseconds} 영상=${video?.toStringAsFixed(2)} 소리=${audio?.toStringAsFixed(2)} '
            'avsync=${sync?.toStringAsFixed(3)} 버림=$drop 대기=$cache 재생=${player!.state.playing} '
            '화면위치=${player!.state.position.inMilliseconds}');
        if (video != null) {
          if (video > highest) highest = video;
          if (highest - video > back) back = highest - video;
        }
        final raw = await native.getProperty('demuxer-cache-state');
        final cacheState = raw.isEmpty ? const <String, dynamic>{} : jsonDecode(raw) as Map<String, dynamic>;
        final end = cacheState['cache-end'] as num?;
        if (cacheState['eof'] == true && end != null && audio != null && audio > end + .1 && player!.state.playing) {
          aloneFrom ??= clock.elapsedMilliseconds;
          alone = max(alone, clock.elapsedMilliseconds - aloneFrom);
        } else {
          aloneFrom = null;
        }
        if (sync != null && player!.state.playing && sync.abs() > worst.abs()) worst = sync;
        await tester.pump(const Duration(milliseconds: 100));
      }
      log('결과 $kind $status: 소리만 난 시간 ${alone}ms, 다시 연 횟수 ${StreamPlayer.debugRecoveries - before}, '
          '뒤로 돌아간 최대 ${back.toStringAsFixed(2)}초, 가장 큰 어긋남 ${(worst * 1000).round()}ms');
      expect(StreamPlayer.debugRecoveries - before, 1, reason: '새 주소로 한 번 다시 열어야 한다');
      expect(player!.state.playing, isTrue);
      expect(alone, lessThan(700), reason: '영상 없이 소리만 가면 안 된다');
      expect(back, lessThan(1), reason: '보던 곳에서 이어야 한다');
      expect(worst.abs(), lessThan(.1));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
