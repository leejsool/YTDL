import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../theme.dart';
import '../util/time_format.dart';
import 'delayed_spinner.dart';
import 'pill_button.dart';

/// 플랫폼에 맞는 조작 막대. 폰은 [TouchVideoControls], PC 는 media_kit 의 것을 쓴다.
/// 보통 화면에서는 손가락으로 위로 쓸면 전체 화면이 된다.
///
/// media_kit 의 폰용 조작 막대(MaterialVideoControls)는 숨어 있을 때 아래쪽(단추 줄 높이만큼)과 가장자리에서
/// 누르기를 받지 않는다. 폰 세로 화면에서는 영상의 아래 1/3 이 그 자리라, 전체 화면 단추가 있던 곳을
/// 눌러도 아무 일이 없다. 그 범위는 바꿀 수 없어서 폰용은 직접 그린다.
///
/// [onSkip] 은 두 번 눌러 조금 건너뛸 때 부른다(없으면 정확한 위치로 옮긴다).
/// 영상이 끝나면 [VideoEndCover] 를 보여 준다. 다음 영상으로 바로 넘어가는 중이면([hasNext]) 보이지 않는다.
Widget videoControls(
  VideoState state, {
  bool Function()? hasNext,
  ValueChanged<Duration>? onSkip,
}) => Builder(
  builder: (context) {
    final touch = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    final player = state.widget.controller.player;
    final controls = StreamBuilder<bool>(
      stream: player.stream.completed,
      initialData: player.state.completed,
      builder: (context, snapshot) {
        final ended = (snapshot.data ?? false) && !(hasNext?.call() ?? false);
        return VideoEndCover(
          ended: ended,
          // 끝난 뒤의 play 는 처음부터 다시 재생한다.
          onReplay: () => unawaited(player.play()),
          child: touch
              ? _PlayerTouchControls(state: state, ended: ended, onSkip: onSkip)
              : AdaptiveVideoControls(state),
        );
      },
    );
    if (isFullscreen(context)) return controls;
    return SwipeUpDetector(
      onSwipeUp: () => unawaited(enterFullscreen(context)),
      child: controls,
    );
  },
);

/// 영상이 끝나면([ended]) 화면을 어둡게 하고 끝났다는 글과 다시 보기 단추를 보여 준다.
/// 어두운 막은 조작 막대([child]) 뒤에 깔아서 진행바와 전체 화면 단추는 그대로 쓸 수 있다.
class VideoEndCover extends StatelessWidget {
  const VideoEndCover({
    super.key,
    required this.ended,
    required this.onReplay,
    required this.child,
  });

  final bool ended;
  final VoidCallback onReplay;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      IgnorePointer(
        child: AnimatedOpacity(
          opacity: ended ? 1 : 0,
          duration: const Duration(milliseconds: 250),
          child: const ColoredBox(color: Color(0xB3000000)),
        ),
      ),
      child,
      if (ended)
        Center(
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IgnorePointer(
                  child: Semantics(
                    liveRegion: true,
                    child: const Text(
                      '재생이 끝났어요',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                // 전체 화면은 앱의 밝은 테마를 받으므로 어두운 단추를 직접 정한다.
                Theme(
                  data: ytdlTheme(Brightness.dark),
                  child: PillButton(
                    onPressed: onReplay,
                    icon: const Icon(Icons.replay, size: 20),
                    label: const Text('다시 보기'),
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

/// 손가락으로 위로 쓸면 [onSwipeUp] 을 부른다. 아래로 쓰는 것은 받지 않아 바깥 목록이 그대로 스크롤된다.
class SwipeUpDetector extends StatelessWidget {
  const SwipeUpDetector({
    super.key,
    required this.onSwipeUp,
    required this.child,
  });

  final VoidCallback onSwipeUp;
  final Widget child;

  /// 이만큼 올리거나 이보다 빨리 튕겨야 한다(살짝 스친 것은 무시).
  static const _distance = 40.0;
  static const _velocity = 300.0;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    gestures: {
      _UpwardDragRecognizer:
          GestureRecognizerFactoryWithHandlers<_UpwardDragRecognizer>(
            _UpwardDragRecognizer.new,
            (recognizer) {
              var moved = 0.0;
              recognizer
                ..dragStartBehavior = DragStartBehavior.down
                ..onStart = ((_) => moved = 0)
                ..onUpdate = ((details) => moved += details.delta.dy)
                ..onEnd = (details) {
                  final velocity = details.primaryVelocity ?? 0;
                  // 올렸다가 도로 내리면 취소한 것으로 본다.
                  if (velocity > _velocity) return;
                  if (moved <= -_distance || velocity < -_velocity) onSwipeUp();
                };
            },
          ),
    },
    child: child,
  );
}

/// 위쪽으로 움직일 때만 이기는 세로 드래그. 영상은 스크롤 목록 안에 있으므로 아래쪽은 목록에 양보한다.
class _UpwardDragRecognizer extends VerticalDragGestureRecognizer {
  _UpwardDragRecognizer()
    : super(
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
        },
      );

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) =>
      globalDistanceMoved < 0 &&
      super.hasSufficientGlobalDistanceToAccept(
        pointerDeviceKind,
        deviceTouchSlop,
      );
}

/// [TouchVideoControls] 에 플레이어와 단추([MaterialVideoControlsTheme])를 연결한다.
class _PlayerTouchControls extends StatelessWidget {
  const _PlayerTouchControls({
    required this.state,
    required this.ended,
    this.onSkip,
  });

  final VideoState state;
  final ValueChanged<Duration>? onSkip;

  /// 끝난 화면에는 가운데에 다시 보기 단추가 있으므로 재생 단추를 뺀다.
  final bool ended;

  @override
  Widget build(BuildContext context) {
    final fullscreen = isFullscreen(context);
    final themes = MaterialVideoControlsTheme.of(context);
    final theme = fullscreen ? themes.fullscreen : themes.normal;
    final player = state.widget.controller.player;
    return StreamBuilder<bool>(
      stream: player.stream.buffering,
      initialData: player.state.buffering,
      builder: (context, snapshot) {
        final buffering = snapshot.data ?? false;
        return Stack(
          fit: StackFit.expand,
          children: [
            TouchVideoControls(
              padding: fullscreen
                  ? MediaQuery.paddingOf(context)
                  : EdgeInsets.zero,
              position: () => player.state.position,
              duration: () => player.state.duration,
              onSeek: (to) {
                // 이미 끝난 영상을 끝으로 옮기면 끝났다는 표시만 사라진다.
                if (ended && to >= player.state.duration) return;
                unawaited(player.seek(to));
              },
              onSkip: onSkip == null
                  ? null
                  : (to) {
                      if (ended && to >= player.state.duration) return;
                      onSkip!(to);
                    },
              // 보통 화면에서는 쓸어서 건너뛰지 않는다(스크롤하다 잘못 건너뛰지 않게).
              swipeSeek: fullscreen,
              center: buffering || ended
                  ? const SizedBox.shrink()
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: theme.primaryButtonBar,
                    ),
              bottom: Stack(
                alignment: Alignment.bottomCenter,
                children: [
                  const MaterialSeekBar(),
                  Container(
                    height: theme.buttonBarHeight,
                    margin: theme.bottomButtonBarMargin,
                    child: Row(children: theme.bottomButtonBar),
                  ),
                ],
              ),
            ),
            if (buffering)
              IgnorePointer(
                child: Center(
                  child:
                      theme.bufferingIndicatorBuilder?.call(context) ??
                      const DelayedSpinner(),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 손가락용 조작 막대의 틀: 영상 어디를 눌러도 단추를 보이거나 숨기고, 3초 뒤 저절로 숨긴다.
/// [onSeek] 이 있으면 가운데보다 오른쪽을 두 번 눌러 +5초, 왼쪽을 두 번 눌러 -5초로 간다.
/// [swipeSeek] 도 켜면 옆으로 쓸어서도 건너뛴다.
class TouchVideoControls extends StatefulWidget {
  const TouchVideoControls({
    super.key,
    required this.center,
    required this.bottom,
    this.padding = EdgeInsets.zero,
    this.position,
    this.duration,
    this.onSeek,
    this.onSkip,
    this.swipeSeek = false,
  });

  final Widget center;
  final Widget bottom;
  final EdgeInsets padding;
  final Duration Function()? position;
  final Duration Function()? duration;
  final ValueChanged<Duration>? onSeek;

  /// 두 번 눌러 건너뛸 때 [onSeek] 대신 부른다.
  final ValueChanged<Duration>? onSkip;
  final bool swipeSeek;

  static const hideAfter = Duration(seconds: 3);

  @override
  State<TouchVideoControls> createState() => _TouchVideoControlsState();
}

class _TouchVideoControlsState extends State<TouchVideoControls> {
  static const _fade = Duration(milliseconds: 300);
  static const _step = Duration(seconds: 5);

  /// 화면 끝에서 시작한 쓸기는 시스템의 뒤로 가기이므로 건너뛰기로 보지 않는다.
  static const _edge = 24.0;

  /// 옆으로 1000px 쓸면 영상 전체 길이(media_kit 과 같은 감도).
  static const _dragWidth = 1000.0;

  bool _visible = false;

  /// 다 숨은 뒤에는 단추를 화면에서 빼 눌리지 않게 한다.
  bool _mounted = false;
  Timer? _hide;

  /// 두 번 누르기를 기다리는 중. 첫 번째 누르기로 막 나타난 단추가 두 번째 누르기를 가로채지 않게 한다.
  Timer? _tapHold;

  Duration? _lastTap;
  int _lastSide = 0;

  /// 건너뛰는 중인 목표 위치. 플레이어 위치는 늦게 바뀌므로 이어서 누를 때 여기에 더한다.
  Duration? _target;
  bool _dragging = false;
  double _dragged = 0;
  Duration _dragFrom = Duration.zero;
  Timer? _targetTimer;

  @override
  void dispose() {
    _hide?.cancel();
    _tapHold?.cancel();
    _targetTimer?.cancel();
    super.dispose();
  }

  void _toggle() {
    setState(() {
      _visible = !_visible;
      if (_visible) _mounted = true;
    });
    _restartHide();
    _holdButtons();
  }

  void _holdButtons() {
    if (widget.onSeek == null) return;
    _tapHold?.cancel();
    _tapHold = Timer(kDoubleTapTimeout, () {
      if (mounted) setState(() => _tapHold = null);
    });
  }

  void _restartHide() {
    _hide?.cancel();
    if (!_visible) return;
    _hide = Timer(TouchVideoControls.hideAfter, () {
      if (mounted) setState(() => _visible = false);
    });
  }

  Duration _clamp(Duration at) {
    final end = widget.duration?.call() ?? Duration.zero;
    if (at < Duration.zero) return Duration.zero;
    return at > end ? end : at;
  }

  Duration get _now => widget.position?.call() ?? Duration.zero;

  void _clearTargetSoon() {
    _targetTimer?.cancel();
    _targetTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _target = null);
    });
  }

  // GestureDetector 의 onDoubleTap 을 쓰면 한 번 누르기가 0.3초 늦어지므로 직접 센다.
  Duration _clock = Duration.zero;
  void _onTapUp(TapUpDetails details, double width) {
    final side = details.localPosition.dx < width / 2 ? -1 : 1;
    final last = _lastTap;
    final again =
        widget.onSeek != null &&
        side == _lastSide &&
        last != null &&
        _clock - last < kDoubleTapTimeout;
    _lastTap = _clock;
    _lastSide = side;
    if (!again) {
      _toggle();
      return;
    }
    // 첫 번째 누르기로 바뀐 것을 되돌린다. 세 번째부터는 건너뛰기만 이어진다.
    if (_target == null) _toggle();
    final to = _clamp((_target ?? _now) + _step * side);
    setState(() => _target = to);
    _holdButtons();
    (widget.onSkip ?? widget.onSeek!)(to);
    _clearTargetSoon();
  }

  void _onDragStart(DragStartDetails details, double width) {
    final x = details.localPosition.dx;
    if (x < _edge || x > width - _edge) return;
    _targetTimer?.cancel();
    _dragging = true;
    _dragged = 0;
    _dragFrom = _now;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    _dragged += details.delta.dx;
    final total = widget.duration?.call() ?? Duration.zero;
    setState(
      () => _target = _clamp(_dragFrom + total * (_dragged / _dragWidth)),
    );
  }

  void _onDragEnd() {
    if (!_dragging) return;
    _dragging = false;
    final to = _target;
    if (to != null) widget.onSeek?.call(to);
    _clearTargetSoon();
  }

  @override
  Widget build(BuildContext context) {
    final target = _target;
    final seek = widget.onSeek != null && widget.swipeSeek;
    return LayoutBuilder(
      builder: (context, box) => Material(
        type: MaterialType.transparency,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Listener(
              onPointerDown: (event) => _clock = event.timeStamp,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // 쓸기 시작 위치를 손가락이 처음 닿은 곳으로 본다([_edge] 판단).
                dragStartBehavior: DragStartBehavior.down,
                onTapUp: (details) => _onTapUp(details, box.maxWidth),
                onHorizontalDragStart: seek
                    ? (details) => _onDragStart(details, box.maxWidth)
                    : null,
                onHorizontalDragUpdate: seek ? _onDragUpdate : null,
                onHorizontalDragEnd: seek ? (_) => _onDragEnd() : null,
              ),
            ),
            AnimatedOpacity(
              opacity: _visible ? 1 : 0,
              duration: _fade,
              curve: Curves.easeInOut,
              onEnd: () {
                if (!_visible && _mounted) setState(() => _mounted = false);
              },
              child: !_mounted
                  ? const SizedBox.expand()
                  : IgnorePointer(
                      // 사라지는 중에 누르면 단추가 눌리지 않고 다시 나타난다.
                      ignoring: !_visible || _tapHold != null,
                      child: Listener(
                        // 단추나 진행바를 만지는 동안에는 숨기지 않는다.
                        onPointerDown: (_) => _hide?.cancel(),
                        onPointerUp: (_) => _restartHide(),
                        onPointerCancel: (_) => _restartHide(),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            const IgnorePointer(
                              child: ColoredBox(color: Color(0x66000000)),
                            ),
                            Padding(
                              padding: widget.padding,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Center(child: widget.center),
                                  Align(
                                    alignment: Alignment.bottomCenter,
                                    child: widget.bottom,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
            if (target != null)
              IgnorePointer(
                child: Align(
                  alignment: const Alignment(0, -.6),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xB3000000),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: Text(
                        formatSeconds(target.inSeconds),
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
