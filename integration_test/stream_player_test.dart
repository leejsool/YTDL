// 앱 안에서 바로 보기: 진짜 yt-dlp 로 조회한 영상 스트림 + 소리 스트림을 media_kit 으로 같이 재생한다.
// (네트워크 필요, 앱 창을 띄운다)
//
//   flutter test integration_test/stream_player_test.dart -d windows
//   flutter test integration_test/stream_player_test.dart -d <안드로이드 기기>
//
// 주의: Windows 에서 돌리면 Debug 의 ytdl.exe 를 테스트용으로 덮어쓴다. 앱을 직접 실행하려면 다시 빌드할 것.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/backend.dart';
import 'package:ytdl/main.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/util/stream_proxy.dart';
import 'package:ytdl/widgets/stream_player.dart';

// Big Buck Bunny(10분 35초, 4K 까지 있음)
const _url = 'https://www.youtube.com/watch?v=aqz-KE-bpKQ';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  StreamPlayer.debugLogLevel = MPVLogLevel.warn;
  // ignore: avoid_print
  StreamProxy.debugLog = (line) => print('proxy $line');

  late Backend backend;
  late MediaInfo info;
  Player? player;

  setUp(() {
    // 이전 테스트에서 열었던 재생 탭을 다음 테스트가 복원하지 않게 한다.
    SharedPreferences.setMockInitialValues({
      'lastUpdateCheck': DateTime.now().millisecondsSinceEpoch,
    });
    player = null;
    StreamPlayer.debugOnPlayer = (p) {
      player = p;
      // ignore: avoid_print
      p.stream.log.listen((l) => print('mpv ${l.level} ${l.prefix}: ${l.text}'));
      // ignore: avoid_print
      p.stream.error.listen((e) => print('mpv error: $e'));
    };
  });

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({
      'lastUpdateCheck': DateTime.now().millisecondsSinceEpoch,
    });
    backend = createBackend();
    await backend.prepare((_, _) {});
    info = await backend.fetchInfo(_url);
  });

  /// 실패했을 때 원인을 볼 수 있게 플레이어 상태와 화면의 오류 문구를 적는다.
  String describe() {
    final p = player;
    if (p == null) {
      final texts = find
          .byType(Text)
          .evaluate()
          .map((e) => (e.widget as Text).data ?? '')
          .where((t) => t.isNotEmpty)
          .take(30)
          .join(' | ');
      return '플레이어 없음, 화면 글자: $texts';
    }
    final s = p.state;
    final shown = find
        .byType(Text)
        .evaluate()
        .map((e) => (e.widget as Text).data ?? '')
        .where((t) => t.contains('못했') || t.contains('오래') || t.contains('없어요'))
        .join(' / ');
    return 'playing=${s.playing} buffering=${s.buffering} pos=${s.position} dur=${s.duration} '
        'size=${s.width}x${s.height} videoTracks=${s.tracks.video.length} audioTracks=${s.tracks.audio.length} '
        'audio=${s.track.audio.id.length > 40 ? 'uri' : s.track.audio.id} rate=${s.audioParams.sampleRate} 화면="$shown"';
  }

  /// [cond] 가 참이 될 때까지 화면을 돌리며 기다린다. 걸린 시간(ms)을 돌려준다.
  Future<int> waitFor(
    WidgetTester tester,
    bool Function() cond, {
    Duration limit = const Duration(seconds: 40),
    String what = '',
  }) async {
    final sw = Stopwatch()..start();
    var next = 3000;
    while (!cond()) {
      if (sw.elapsed > limit) fail('시간 초과: $what (${describe()})');
      if (sw.elapsedMilliseconds > next) {
        next += 3000;
        // ignore: avoid_print
        print('[$what ${sw.elapsedMilliseconds ~/ 1000}s] ${describe()}');
      }
      await tester.pump(const Duration(milliseconds: 100));
    }
    return sw.elapsedMilliseconds;
  }

  testWidgets('첫 오디오 주소가 실패해도 영상 재조회 없이 대체 트랙으로 시작한다', (tester) async {
    final brokenAudio = MediaInfo(
      id: info.id,
      title: info.title,
      uploader: info.uploader,
      url: info.url,
      durationSeconds: info.durationSeconds,
      videoStreams: info.videoStreams,
      previewAudioUrl: 'http://127.0.0.1:1/unavailable',
      alternateAudioUrl: info.previewAudioUrl,
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: StreamPlayer(info: brokenAudio))),
    ));
    await waitFor(tester, () => player!.state.playing &&
        (player!.state.audioParams.sampleRate ?? 0) > 0 &&
        player!.state.position > Duration.zero, what: '대체 소리 재생');
    expect(find.textContaining('소리를 불러오지 못했어요'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('영상과 소리를 같이 재생하고, 화질을 바꾸면 보던 곳에서 이어 본다', (tester) async {
    expect(info.canPlay, isTrue, reason: '영상·소리 스트림이 둘 다 있어야 한다');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 640,
              child: StreamPlayer(info: info, reload: () => backend.fetchInfo(_url)),
            ),
          ),
        ),
      ),
    );
    expect(player, isNotNull);
    final p = player!;

    final start = await waitFor(
      tester,
      () => p.state.playing && p.state.position > const Duration(milliseconds: 500),
      what: '재생 시작',
    );
    // 소리가 바깥 트랙(소리 스트림)으로 붙어서 실제로 풀리고 있는지.
    // 소리를 못 붙여 새 주소로 다시 여는 중일 수도 있으니, 소리·화면이 다 나오고 재생 중일 때까지 기다린다.
    await waitFor(
      tester,
      () => (p.state.audioParams.sampleRate ?? 0) > 0 && (p.state.width ?? 0) > 0 && p.state.playing,
      what: '소리 풀기',
    );
    expect(p.state.track.audio.uri, isTrue);
    final firstHeight = p.state.height;

    // 끊기지 않고 실제 시간만큼 흘러가는지. PLAY_SECONDS 로 길게 볼 수 있다(기본 6초).
    const playSec = int.fromEnvironment('PLAY_SECONDS', defaultValue: 6);
    // 그 사이 유튜브가 주소를 거절해 새 주소로 다시 열었으면(재생이 잠깐 멈춤) 한 번 더 잰다.
    var before = p.state.position;
    var advanced = Duration.zero;
    for (var attempt = 0; attempt < 2; attempt++) {
      final recoveries = StreamPlayer.debugRecoveries;
      await waitFor(tester, () => p.state.playing, what: '다시 재생');
      before = p.state.position;
      final sw = Stopwatch()..start();
      await waitFor(
        tester,
        () => sw.elapsed >= const Duration(seconds: playSec),
        limit: const Duration(seconds: playSec + 10),
        what: '$playSec초 재생',
      );
      advanced = p.state.position - before;
      if (StreamPlayer.debugRecoveries == recoveries) break;
    }
    expect(
      advanced,
      greaterThan(const Duration(milliseconds: playSec * 1000 - 1000)),
      reason: '재생이 멈칫거렸다: $advanced',
    );
    expect(find.textContaining('재생하지 못했어요'), findsNothing);

    // 멀리 건너뛰기: 중계 서버가 그 위치의 범위를 새로 받아 와야 한다.
    await p.seek(const Duration(minutes: 5));
    final seeked = await waitFor(
      tester,
      () => p.state.playing && p.state.position > const Duration(minutes: 5, seconds: 1),
      what: '5분으로 건너뛴 뒤 재생',
    );

    // 화질 바꾸기: 360p 로 내리면 그 위치부터 다시 연다.
    final at = p.state.position;
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('360p').last);
    final switched = await waitFor(
      tester,
      () => p.state.height == 360 && p.state.playing && p.state.position > at,
      what: '화질 바꾼 뒤 재생',
    );
    expect(p.state.position, greaterThanOrEqualTo(at));
    expect(p.state.track.audio.uri, isTrue);

    // ignore: avoid_print
    print('처음 화질 ${firstHeight}p, 재생 시작까지 ${start}ms, $playSec초 동안 ${advanced.inMilliseconds}ms 재생, '
        '5분으로 건너뛰고 다시 재생까지 ${seeked}ms, 360p 로 바꾸고 다시 재생까지 ${switched}ms (위치 ${at.inSeconds}s -> ${p.state.position.inSeconds}s), '
        '새 주소 받기 ${StreamPlayer.debugRecoveries}번');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('재생 탭에서 준비된 엔진으로 링크를 열고 영상과 소리가 나온다', (tester) async {
    await tester.pumpWidget(YtdlApp(backend: createBackend()));
    await waitFor(tester, () => find.text('재생').evaluate().isNotEmpty);
    await tester.tap(find.text('재생').first);
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, _url);
    // 사용자가 링크를 입력하는 동안 엔진이 준비될 시간을 준다.
    await tester.pump(const Duration(seconds: 6));
    final watch = Stopwatch()..start();
    await tester.tap(find.byTooltip('검색').first);
    await waitFor(tester, () => player != null, what: '재생용 정보 조회');
    final lookup = watch.elapsedMilliseconds;
    await waitFor(tester, () => player!.state.playing &&
        (player!.state.width ?? 0) > 0 &&
        (player!.state.audioParams.sampleRate ?? 0) > 0 &&
        player!.state.position > Duration.zero, what: '재생 탭 첫 영상·소리');
    final first = watch.elapsedMilliseconds;
    await waitFor(tester, () => player!.state.position > const Duration(seconds: 1));
    // ignore: avoid_print
    print('재생 탭: 조회 ${lookup}ms, 영상·소리 ${first}ms, 1초 통과 ${watch.elapsedMilliseconds}ms');
    expect(player!.state.track.audio.uri, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('앱 화면: 링크를 넣고 정보가 오기 전에 ▶ 를 눌러도 정보가 오면 바로 재생한다', (tester) async {
    // 엔진 준비(prepare)는 백엔드마다 한 번만 하므로 앱은 새 백엔드로 띄운다.
    await tester.pumpWidget(YtdlApp(backend: createBackend()));
    await waitFor(tester, () => find.byType(TextField).evaluate().isNotEmpty, what: '메인 화면');
    await tester.enterText(find.byType(TextField).first, _url);
    await tester.tap(find.byTooltip('검색'));
    // 썸네일은 영상 ID 만으로 바로 뜨고, 그 위에 ▶ 가 있다.
    await waitFor(tester, () => find.byTooltip('앱에서 바로 보기').evaluate().isNotEmpty, what: '재생 버튼');
    final tappedEarly = player == null && find.byType(StreamPlayer).evaluate().isEmpty;
    await tester.tap(find.byTooltip('앱에서 바로 보기').first);
    await tester.pump();
    expect(find.text('닫기'), findsOneWidget, reason: '플레이어 자리(닫기 버튼)가 먼저 뜬다');

    final start = await waitFor(
      tester,
      () => player != null && player!.state.playing && player!.state.position > const Duration(seconds: 1),
      what: '앱 화면에서 재생 시작',
    );
    expect(player!.state.track.audio.uri, isTrue);

    // 다른 탭으로 가면 멈춘다.
    await tester.tap(find.text('옵션').first);
    await waitFor(tester, () => !player!.state.playing, what: '다른 탭에서 멈춤');

    // 재생 탭으로 돌아와 닫아도 다운로드 탭의 카드는 남는다.
    await tester.tap(find.text('재생').first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('닫기'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(StreamPlayer), findsNothing);
    await tester.tap(find.text('다운로드').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('앱에서 바로 보기'), findsWidgets);

    // ignore: avoid_print
    print('앱 화면: ${tappedEarly ? '정보 오기 전에 눌러서' : '정보가 온 뒤 눌러서'} 재생 시작까지 ${start}ms');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('앱 화면: 영화관 모드로 크게 보고, 전체 화면에서도 화질을 바꾼다', (tester) async {
    await tester.pumpWidget(YtdlApp(backend: createBackend()));
    await waitFor(tester, () => find.byType(TextField).evaluate().isNotEmpty, what: '메인 화면');
    await tester.enterText(find.byType(TextField).first, _url);
    await tester.tap(find.byTooltip('검색'));
    await waitFor(tester, () => find.byTooltip('앱에서 바로 보기').evaluate().isNotEmpty, what: '재생 버튼');
    await tester.tap(find.byTooltip('앱에서 바로 보기').first);
    await waitFor(
      tester,
      () => player != null && player!.state.playing && player!.state.position > const Duration(seconds: 1),
      what: '재생 시작',
    );
    final first = player!;
    final normalWidth = tester.getSize(find.byType(StreamPlayer)).width;

    // 조작 막대는 마우스를 영상 위에서 움직여야 보인다.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    Future<void> hover() async {
      final c = tester.getCenter(find.byType(Video).first);
      await mouse.moveTo(c);
      await mouse.moveTo(c + const Offset(3, 3));
      await tester.pump(const Duration(milliseconds: 400));
    }

    await mouse.addPointer(location: Offset.zero);

    // 영화관 띠(영상과 그 아래 화질·닫기 줄)가 스크롤 영역 안에 다 보이는지. 안 보이면 위치를 알려 준다.
    String bandInView() {
      final view = tester.getRect(
        find.ancestor(of: find.byType(StreamPlayer), matching: find.byType(CustomScrollView)).first,
      );
      final video = tester.getRect(find.byType(Video).first);
      final close = tester.getRect(find.descendant(of: find.byType(StreamPlayer), matching: find.text('닫기')));
      final ok = video.top >= view.top - 0.5 && close.bottom <= view.bottom + 0.5;
      final where = '보이는 곳 ${view.top.round()}~${view.bottom.round()}, 영상 ${video.top.round()}~${video.bottom.round()}, '
          '닫기 줄 아래 끝 ${close.bottom.round()}';
      expect(ok, isTrue, reason: '영화관 띠가 한 화면에 다 보여야 한다: $where');
      expect(video.top, closeTo(view.top, 1), reason: '재생 탭의 검색창 바로 아래부터 보인다');
      return where;
    }
    await hover();
    await tester.tap(find.byTooltip('영화관 모드'));
    await tester.pump(const Duration(milliseconds: 600));
    final theaterWidth = tester.getSize(find.byType(StreamPlayer)).width;
    expect(theaterWidth, greaterThan(normalWidth), reason: '영화관 모드면 화면 너비만큼 커진다');
    expect(identical(player, first), isTrue, reason: '자리를 옮겨도 다시 열지 않고 같은 플레이어로 이어 본다');
    await waitFor(tester, () => first.state.playing, what: '영화관 모드에서 계속 재생');
    await tester.pump(const Duration(milliseconds: 400)); // 가운데로 스크롤(0.25초)
    final onToggle = bandInView();

    // 전체 화면에서 화질 바꾸기(아래 화질 줄이 안 보이므로 조작 막대에 단추가 있다).
    await hover();
    await tester.tap(find.byTooltip('전체 화면').first);
    await tester.pump(const Duration(milliseconds: 800));
    await hover();
    expect(find.byTooltip('화질'), findsOneWidget, reason: '전체 화면 조작 막대에 화질 단추');
    final at = first.state.position;
    await tester.tap(find.byTooltip('화질'));
    await tester.pump(const Duration(milliseconds: 500));
    // 목록 항목은 글자가 아니라 항목 전체가 눌림을 받는다(글자 위를 눌러도 항목이 눌린다).
    await tester.tap(find.text('360p').last, warnIfMissed: false);
    final switched = await waitFor(
      tester,
      () => first.state.height == 360 && first.state.playing && first.state.position > at,
      what: '전체 화면에서 화질 바꾼 뒤 재생',
    );
    expect(first.state.track.audio.uri, isTrue);

    // 전체 화면을 끝내고 기본 보기로 돌려 둔다.
    await hover();
    await tester.tap(find.byTooltip('전체 화면').first);
    await tester.pump(const Duration(milliseconds: 800));
    await hover();
    await tester.tap(find.byTooltip('기본 보기'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.getSize(find.byType(StreamPlayer)).width, lessThan(theaterWidth));
    expect(identical(player, first), isTrue);

    // ignore: avoid_print
    print('영화관 모드: 폭 ${normalWidth.round()} -> ${theaterWidth.round()}, 전체 화면에서 360p 로 바꾸고 다시 재생까지 ${switched}ms');
    // ignore: avoid_print
    print('영화관 모드로 바꿀 때 $onToggle');

    // 닫았다가 다운로드 탭의 ▶ 로 열어도 영화관 모드를 유지한다.
    await hover();
    await tester.tap(find.byTooltip('영화관 모드'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.descendant(of: find.byType(StreamPlayer), matching: find.text('닫기')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('다운로드').first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('앱에서 바로 보기').first, warnIfMissed: false);
    await waitFor(
      tester,
      () => player != null && !identical(player, first) && player!.state.playing &&
          player!.state.position > const Duration(seconds: 1) &&
          (player!.state.audioParams.sampleRate ?? 0) > 0,
      what: '영화관 모드에서 다시 재생',
    );
    await tester.pump(const Duration(milliseconds: 400));
    final onPlay = bandInView();
    // ignore: avoid_print
    print('영화관 모드에서 ▶ 누를 때 $onPlay');

    // 기본 보기로 돌려 두고 닫는다(설정에 남지 않게).
    await hover();
    await waitFor(tester, () => find.byTooltip('기본 보기').evaluate().isNotEmpty,
        what: '영화관 모드에서 다시 연 뒤 조작 막대 표시');
    await tester.tap(find.byTooltip('기본 보기'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('닫기'));
    await tester.pump(const Duration(seconds: 1));
  });
}
