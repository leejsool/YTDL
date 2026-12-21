import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Android는 전체 Activity를 축소한다. 기존 화면과 플레이어를 유지하면서
/// 작은 창에는 같은 디코더의 영상 텍스처만 표시한다(전체 화면 경로 포함).
class PipHost extends StatefulWidget {
  const PipHost({super.key, required this.child});
  final Widget child;

  static const _channel = MethodChannel('ytdl/pip');
  static final _state = ValueNotifier<(bool, VideoController?)>((false, null));
  static VideoController? _owner;
  static bool _enabled = false;
  static bool _small = false;

  static void _refresh() {
    _state.value = (_small, _small ? _owner : null);
  }

  static void update(
    VideoController video, {
    required bool active,
    required bool playing,
  }) {
    if (!active && _owner != video) return;
    _owner = active ? video : null;
    if (_small) WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    final enabled = active && playing;
    if (_enabled == enabled) return;
    _enabled = enabled;
    unawaited(_channel.invokeMethod<void>('playing', enabled));
  }

  static Future<bool> enter() async {
    return await _channel.invokeMethod<bool>('enter') ?? false;
  }

  @override
  State<PipHost> createState() => _PipHostState();
}

class _PipHostState extends State<PipHost> {
  MediaQueryData? _normal;

  @override
  void initState() {
    super.initState();
    PipHost._channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') {
        PipHost._small = call.arguments == true;
        PipHost._refresh();
      }
    });
  }

  @override
  void dispose() {
    PipHost._channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: PipHost._state,
    child: widget.child,
    builder: (context, state, child) {
      final (small, video) = state;
      final media = MediaQuery.of(context);
      if (!small && media.size.shortestSide >= 280) _normal = media;
      final layout = small || media.size.shortestSide < 180
          ? _normal ?? media
          : media;
      return Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: small,
            child: OverflowBox(
              minWidth: layout.size.width,
              maxWidth: layout.size.width,
              minHeight: layout.size.height,
              maxHeight: layout.size.height,
              child: MediaQuery(data: layout, child: child!),
            ),
          ),
          if (small)
            ColoredBox(
              color: Colors.black,
              child: video == null
                  ? const Center(child: CircularProgressIndicator())
                  : ListenableBuilder(
                      listenable: Listenable.merge([video.id, video.rect]),
                      builder: (context, _) {
                        final id = video.id.value;
                        final size = video.rect.value?.size;
                        if (id == null || size == null || size.isEmpty) {
                          return const SizedBox.shrink();
                        }
                        return FittedBox(
                          fit: BoxFit.contain,
                          child: SizedBox.fromSize(
                            size: size,
                            child: Texture(textureId: id),
                          ),
                        );
                      },
                    ),
            ),
        ],
      );
    },
  );
}
