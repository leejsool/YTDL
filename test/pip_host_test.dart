import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:ytdl/widgets/pip_host.dart';

class _Controller implements VideoController {
  @override
  final id = ValueNotifier<int?>(42);
  @override
  final rect = ValueNotifier<Rect?>(const Rect.fromLTWH(0, 0, 1280, 720));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('작은 창에서는 재생 화면만 보이고 돌아오면 같은 화면을 복원한다', (tester) async {
    const channel = MethodChannel('ytdl/pip');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'playing') calls.add(call.arguments);
      return call.method == 'enter' ? true : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> mode(bool on) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('changed', on)),
        (_) {},
      );
      await tester.pump();
    }

    final player = _Controller();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    tester.view.physicalSize = const Size(390, 810);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => PipHost(child: child!),
        home: const Scaffold(body: Text('재생 목록')),
      ),
    );
    final before = tester.element(find.text('재생 목록'));
    PipHost.update(player, active: true, playing: true);
    expect(await PipHost.enter(), isTrue);
    tester.view.physicalSize = const Size(224, 126);
    await mode(true);
    expect(find.text('재생 목록'), findsNothing);
    expect(tester.widget<Texture>(find.byType(Texture)).textureId, 42);
    player.id.value = 55;
    await tester.pump();
    expect(tester.widget<Texture>(find.byType(Texture)).textureId, 55);
    tester.view.physicalSize = const Size(390, 810);
    await mode(false);
    expect(tester.element(find.text('재생 목록')), same(before));
    expect(find.byType(Texture), findsNothing);
    PipHost.update(player, active: true, playing: false);
    PipHost.update(player, active: false, playing: false);
    expect(calls, [true, false]);
  });
}
