import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/widgets/touch_video_controls.dart';

void main() {
  const video = Key('video');
  var pressed = 0;
  Widget screen({
    VoidCallback? onSwipeUp,
    ValueChanged<Duration>? onSeek,
    bool swipeSeek = false,
    Widget center = const SizedBox.shrink(),
    ScrollController? scroll,
  }) => MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        controller: scroll,
        child: Column(
          children: [
            const SizedBox(height: 200),
            SizedBox(
              key: video,
              width: 360,
              height: 202,
              child: SwipeUpDetector(
                onSwipeUp: onSwipeUp ?? () {},
                child: TouchVideoControls(
                  center: center,
                  bottom: Align(
                    alignment: Alignment.bottomRight,
                    heightFactor: 1,
                    child: IconButton(
                      onPressed: () => pressed++,
                      icon: const Icon(Icons.fullscreen),
                    ),
                  ),
                  position: () => const Duration(minutes: 1),
                  duration: () => const Duration(minutes: 10),
                  onSeek: onSeek,
                  swipeSeek: swipeSeek,
                ),
              ),
            ),
            const SizedBox(height: 2000),
          ],
        ),
      ),
    ),
  );
  final button = find.byIcon(Icons.fullscreen);

  /// tester.tapAt 은 누른 시각을 항상 0 으로 보내서, 간격을 재는 두 번 누르기에는 시각을 직접 넣는다.
  Future<void> tapAt(WidgetTester tester, Offset at) async {
    final now = Duration(
      microseconds: tester.binding.clock.now().microsecondsSinceEpoch,
    );
    final gesture = await tester.createGesture();
    await gesture.down(at, timeStamp: now);
    await gesture.up(timeStamp: now);
  }

  testWidgets('영상 어디를 눌러도 단추가 보이고 3초 뒤 숨는다', (tester) async {
    pressed = 0;
    await tester.pumpWidget(screen());
    final area = tester.getRect(find.byKey(video));
    for (final at in [
      area.center,
      area.bottomRight - const Offset(20, 20),
      area.bottomLeft + const Offset(4, -4),
      area.topLeft + const Offset(4, 4),
    ]) {
      expect(button, findsNothing);
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(button, findsOneWidget, reason: '$at');
      await tester.pump(TouchVideoControls.hideAfter);
      await tester.pumpAndSettle();
    }
    expect(pressed, 0, reason: '숨은 단추는 눌리지 않는다');

    // 보이는 동안 누르면 단추가 눌리고, 만진 뒤로 다시 3초를 센다.
    await tester.tapAt(area.center);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(button);
    await tester.pump(const Duration(seconds: 2));
    expect(pressed, 1);
    expect(button, findsOneWidget);
    // 빈 곳을 다시 누르면 바로 숨는다.
    await tester.tapAt(area.center);
    await tester.pumpAndSettle();
    expect(button, findsNothing);
  });

  testWidgets('사라지는 중에 눌러도 다시 나타난다', (tester) async {
    await tester.pumpWidget(screen());
    final area = tester.getRect(find.byKey(video));
    await tester.tapAt(area.center);
    await tester.pumpAndSettle();
    await tester.pump(TouchVideoControls.hideAfter);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(area.center);
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    await tester.pump(TouchVideoControls.hideAfter);
    await tester.pumpAndSettle();
  });

  testWidgets('위로 쓸 때만 전체 화면을 부르고 아래로 쓸면 목록이 스크롤된다', (tester) async {
    var swipes = 0;
    final scroll = ScrollController(initialScrollOffset: 100);
    addTearDown(scroll.dispose);
    await tester.pumpWidget(screen(onSwipeUp: () => swipes++, scroll: scroll));
    final at = tester.getCenter(find.byKey(video));
    await tester.dragFrom(at, const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(swipes, 1);
    expect(scroll.offset, 100);

    await tester.dragFrom(at, const Offset(0, 80));
    await tester.pumpAndSettle();
    expect(swipes, 1);
    expect(scroll.offset, lessThan(100));

    // 조금 올리다 만 것, 옆으로 쓴 것, 마우스로 끈 것은 무시한다.
    final center = tester.getCenter(find.byKey(video));
    await tester.timedDragFrom(
      center,
      const Offset(0, -30),
      const Duration(seconds: 1),
    );
    await tester.dragFrom(center, const Offset(80, -10));
    await tester.dragFrom(
      center,
      const Offset(0, -80),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(swipes, 1);
  });

  testWidgets('가운데보다 오른쪽을 두 번 누르면 +5초, 왼쪽은 -5초', (tester) async {
    final seeks = <int>[];
    var played = 0;
    await tester.pumpWidget(
      screen(
        onSeek: (to) => seeks.add(to.inSeconds),
        center: IconButton(
          onPressed: () => played++,
          icon: const Icon(Icons.play_arrow),
        ),
      ),
    );
    final area = tester.getRect(find.byKey(video));
    Future<void> tapTwice(Offset at) async {
      seeks.clear();
      for (var i = 0; i < 2; i++) {
        await tapAt(tester, at);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle(const Duration(seconds: 1));
    }

    // 가운데 바로 옆도 된다. 첫 번째 누르기로 나타난 재생 단추가 두 번째를 가로채지 않는다.
    for (final dx in [10.0, 90.0, 170.0]) {
      await tapTwice(area.center + Offset(dx, 0));
      expect(seeks, [65], reason: '오른쪽 $dx');
      await tapTwice(area.center - Offset(dx, 0));
      expect(seeks, [55], reason: '왼쪽 $dx');
    }
    expect(played, 0);
    expect(button, findsNothing, reason: '두 번 누르기는 단추를 남기지 않는다');

    // 왼쪽과 오른쪽을 번갈아 누른 것은 두 번 누르기가 아니다.
    seeks.clear();
    await tapAt(tester, area.center - const Offset(90, 0));
    await tester.pump(const Duration(milliseconds: 100));
    await tapAt(tester, area.center + const Offset(90, 0));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(seeks, isEmpty);

    // 한 번 눌러 나온 단추는 잠시 뒤부터 눌린다.
    await tapAt(tester, area.center + const Offset(90, 0));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    await tapAt(tester, area.center);
    await tester.pump();
    expect(played, 1);
    await tester.pump(TouchVideoControls.hideAfter);
    await tester.pumpAndSettle();

    // 옆으로 쓸기는 따로 켜야 한다.
    await tester.dragFrom(area.center, const Offset(-50, 0));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(seeks, isEmpty);
  });

  testWidgets('끝나면 표시와 다시 보기가 나오고 아래 단추도 눌린다', (tester) async {
    var replays = 0, presses = 0;
    Widget cover(bool ended) => MaterialApp(
      home: VideoEndCover(
        ended: ended,
        onReplay: () => replays++,
        child: Material(
          type: MaterialType.transparency,
          child: Align(
            alignment: Alignment.bottomRight,
            child: IconButton(
              onPressed: () => presses++,
              icon: const Icon(Icons.fullscreen),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(cover(false));
    expect(find.text('재생이 끝났어요'), findsNothing);
    await tester.pumpWidget(cover(true));
    await tester.pumpAndSettle();
    expect(find.text('재생이 끝났어요'), findsOneWidget);
    await tester.tap(find.text('다시 보기'));
    await tester.tap(button);
    expect((replays, presses), (1, 1));
    await tester.pumpWidget(cover(false));
    await tester.pumpAndSettle();
    expect(find.text('다시 보기'), findsNothing);
  });

  testWidgets('이어서 누르면 더 건너뛰고, 쓸기를 켜면 옆으로 쓸어서도 건너뛴다', (tester) async {
    final seeks = <int>[];
    await tester.pumpWidget(
      screen(onSeek: (to) => seeks.add(to.inSeconds), swipeSeek: true),
    );
    final area = tester.getRect(find.byKey(video));
    for (var i = 0; i < 3; i++) {
      await tapAt(tester, area.centerRight - const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(seeks, [65, 70]);
    await tester.pumpAndSettle(const Duration(seconds: 1));

    seeks.clear();
    await tester.dragFrom(area.center, const Offset(-50, 0));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(seeks.single, inInclusiveRange(30, 45));
    // 화면 끝에서 시작한 쓸기는 뒤로 가기 동작이다.
    seeks.clear();
    await tester.dragFrom(
      area.centerLeft + const Offset(5, 0),
      const Offset(80, 0),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(seeks, isEmpty);
  });
}
