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
                  center: const SizedBox.shrink(),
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

  testWidgets('건너뛰기를 켜면 양옆 두 번 누르기와 옆으로 쓸기로 건너뛴다', (tester) async {
    final seeks = <int>[];
    await tester.pumpWidget(screen(onSeek: (to) => seeks.add(to.inSeconds)));
    final area = tester.getRect(find.byKey(video));
    final right = area.centerRight - const Offset(40, 0);
    for (var i = 0; i < 3; i++) {
      await tester.tapAt(right);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(seeks, [70, 80]);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(button, findsNothing, reason: '두 번 누르기는 단추를 남기지 않는다');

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
