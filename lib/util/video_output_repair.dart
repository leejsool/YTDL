import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
// 화면(Surface)이 바뀌는 때는 플러그인 안쪽에서만 알 수 있다.
// ignore: implementation_imports
import 'package:media_kit_video/src/video_controller/android_video_controller/android_video_controller.dart';

/// Android 에서 그림을 그릴 화면(Surface)이 바뀔 때마다 [repair] 를 부른다. 다른 플랫폼에서는 아무것도 하지 않는다.
///
/// 화면은 영상 크기를 처음 알았을 때, 크기가 다른 화질로 바꿨을 때, 앱이 백그라운드에서 메모리를
/// 내놓았다가 돌아왔을 때 바뀐다. 그때마다 media_kit 은 mpv 의 화면 출력(`vo`)을 껐다 켜고, mpv 는 영상 트랙만
/// 지금 위치부터 다시 읽는다. 그런데 이미 받아 둔 장면을 비우지 않고 그 뒤에 이어 붙여서, 받아 둔 만큼 보고 나면
/// 소리는 그대로인데 화면만 처음으로 돌아갔다([restartFromHere] 로 바로잡는다).
///
/// 열기 전에 [prepare] 로 화면을 만들어 두면 여는 중에는 바뀌지 않아서, 다시 읽느라 시작이 늦어지지도 않는다.
class VideoOutputWatcher {
  VideoOutputWatcher(VideoController video, Future<void> Function() repair)
    : _controller = Platform.isAndroid ? _find(video) : Future.value() {
    unawaited(_controller.then((controller) {
      if (controller == null) return;
      // media_kit 도 같은 신호를 받아 같은 잠금 안에서 화면을 바꾼다. 먼저 등록된 그쪽이 끝난 뒤에 차례가 온다.
      controller.wid.addListener(() {
        if (!_preparing) _settled = controller.lock.synchronized(repair);
      });
    }));
  }

  static const _channel = MethodChannel('com.alexmercerind/media_kit_video');

  final Future<AndroidVideoController?> _controller;
  bool _preparing = false;

  static Future<AndroidVideoController?> _find(VideoController video) async {
    try {
      final controller = await video.platform.future;
      return controller is AndroidVideoController ? controller : null;
    } catch (_) {
      return null; // 영상을 그릴 수 없는 기기다. 여는 쪽에서 실패를 알린다.
    }
  }

  /// 영상을 열기 전에 그 크기([width] x [height])의 화면을 미리 만든다.
  ///
  /// media_kit 은 영상을 연 뒤에야 크기를 알고 화면을 만든다. 크기가 이미 같으면 그때 아무것도 하지 않는다.
  /// 만들지 못했거나 크기가 다르면 전처럼 연 뒤에 바뀌고 [repair] 가 정리한다.
  Future<void> prepare({required int? width, required int height}) async {
    final controller = await _controller;
    if (controller == null || width == null) return;
    final now = controller.rect.value;
    if (now != null && now.width.toInt() == width && now.height.toInt() == height) return;
    _preparing = true;
    try {
      final handle = await controller.player.handle;
      // 답이 오기 전에 새 화면(wid)이 먼저 전달되고, media_kit 이 잠금 안에서 mpv 에 건다. 그게 끝날 때까지 기다린다.
      await _channel.invokeMethod<void>('VideoOutputManager.SetSurfaceSize', {
        'handle': '$handle',
        'width': '$width',
        'height': '$height',
      });
      await controller.lock.synchronized(() {});
    } on PlatformException {
      // 영상을 연 뒤에 media_kit 이 다시 만든다.
    } on AssertionError {
      // 기다리는 사이에 플레이어를 닫았다.
    } finally {
      _preparing = false;
    }
  }

  /// 지금까지 바뀐 화면의 정리가 모두 끝나는 때.
  Future<void> get settled => _settled;
  Future<void> _settled = Future.value();
}

/// 받아 둔 영상을 모두 버리고 [at] 부터 다시 읽는다.
///
/// 그냥 옮기기만 하면(seek) mpv 가 순서가 꼬인 채로 받아 둔 것을 그대로 써서 나중에 다시 되돌아간다.
Future<void> restartFromHere(Player player, Duration at) async {
  final native = player.platform;
  if (native is! NativePlayer) return;
  await native.command(const ['drop-buffers']);
  await player.seek(at);
}
