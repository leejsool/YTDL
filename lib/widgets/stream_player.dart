import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models.dart';
import '../util/preview_media.dart';
import '../util/stream_proxy.dart';
import 'pill_button.dart';
import 'pip_host.dart';
import 'touch_video_controls.dart';

/// 유튜브 영상을 받지 않고 앱 안에서 바로 보여 주는 플레이어.
///
/// 유튜브는 높은 화질을 소리 없는 영상 스트림과 소리 스트림으로 나눠서 준다(둘이 합쳐진 360p 스트림은
/// 이제 거의 없다). 조회 때 받은 두 주소를 mpv(media_kit) 에 영상 + 바깥 소리 트랙으로 같이 열어
/// 맞춰 재생한다. 그래서 따로 조회하지 않고 바로 시작하며 광고도 없다.
class StreamPlayer extends StatefulWidget {
  const StreamPlayer({
    super.key,
    required this.info,
    this.active = true,
    this.onClose,
    this.onWatched,
    this.onEngaged,
    this.onNext,
    this.onPrevious,
    this.resumeRequest = 0,
    this.reload,
    this.theater = false,
    this.onTheater,
  });

  final MediaInfo info;

  /// 영화관 모드(플레이어를 화면 너비만큼 크게)로 보이는 중인지. 단추 모양만 바꾼다.
  final bool theater;

  /// 있으면 조작 막대의 전체 화면 단추 옆에 영화관 모드 단추를 둔다(넓은 화면에서만 준다).
  final VoidCallback? onTheater;

  /// 유튜브가 스트림 주소를 거절하면(만료·막힘) 영상 정보를 새로 받아 오는 함수. 있으면 새 주소로 보던 곳부터 이어 본다.
  final Future<MediaInfo> Function()? reload;

  /// 이 플레이어가 있는 탭이 보이는 중인지. 다른 탭으로 가면 멈춘다.
  final bool active;
  final VoidCallback? onClose;

  /// 재생이 시작됐다.
  final VoidCallback? onWatched;

  /// 1분(짧은 영상은 길이의 40%) 넘게 실제로 봤다. 건너뛴 부분은 세지 않는다.
  final VoidCallback? onEngaged;
  final VoidCallback? onNext;
  final VoidCallback? onPrevious;
  final int resumeRequest;

  /// 테스트에서 재생 상태(위치·소리 트랙)를 확인하려고 새로 만든 플레이어를 넘겨받는다.
  @visibleForTesting
  static void Function(Player player)? debugOnPlayer;

  /// 처음 고르는 화질. 폰은 데이터·배터리를 생각해 720p, PC 는 1080p.
  static int get defaultHeight => Platform.isAndroid ? 720 : 1080;

  /// mpv 가 알리는 기록의 수준. 테스트에서 원인을 볼 때만 올린다.
  @visibleForTesting
  static MPVLogLevel debugLogLevel = MPVLogLevel.error;

  /// 새 주소를 받아 다시 연 횟수(테스트에서 재생 시간을 잴 때 다시 열린 구간을 빼려고 쓴다).
  @visibleForTesting
  static int debugRecoveries = 0;

  @override
  State<StreamPlayer> createState() => _StreamPlayerState();
}

class _StreamPlayerState extends State<StreamPlayer> {
  late final Player _player = Player(
    configuration: PlayerConfiguration(
      title: widget.info.title,
      logLevel: StreamPlayer.debugLogLevel,
    ),
  );
  late final VideoController _video = VideoController(_player);
  StreamSubscription<String>? _errors;
  StreamSubscription<String>? _refused;
  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<Duration>? _watchSub;
  final _videoKey = GlobalKey<VideoState>();

  /// mpv 가 받아 둔 게 모자라 기다리는 중(건너뛴 직후 등). 스피너는 [_opening] 과 합쳐 하나만 보인다.
  bool _buffering = false;

  /// 지금 재생에 쓰는 정보. 주소를 새로 받으면 바뀐다.
  late MediaInfo _info = widget.info;
  late int _height = StreamPlayer.defaultHeight;
  VideoStream? _stream;
  bool _opening = true;
  String? _error;

  /// 여는 중에 스피너 아래에 보여 줄 설명(새 주소를 받는 중 등).
  String? _status;
  int _openGen = 0;
  bool _disposed = false;

  /// 지금 mpv 에 준 (중계 서버) 주소. 유튜브가 이 주소를 거절하면 새 주소를 받는다.
  String? _videoUrl;
  String? _audioUrl;
  VoidCallback? _cancelPreconnect;

  /// 영상과 소리를 순서대로 열며 현재 단계의 실패만 받는다.
  Completer<String>? _openFailed;

  /// 새 주소 받기는 1분에 한 번까지만(계속 거절되면 되풀이하지 않고 알린다).
  bool _recovering = false;
  DateTime? _lastRecovery;

  /// 전체 화면의 화질 단추가 보는 값. 전체 화면은 다른 화면(route)에 따로 그려져서 이 위젯을 다시 그려도
  /// 따라 바뀌지 않으므로, 상태가 바뀔 때마다([setState]) 여기에 알린다.
  late final _quality = ValueNotifier<_Quality>(_currentQuality);

  _Quality get _currentQuality => (
    heights: playbackHeights(_info.videoStreams),
    current: _stream?.height,
    enabled: !_opening,
  );

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _quality.value = _currentQuality;
  }

  @override
  void initState() {
    super.initState();
    StreamPlayer.debugOnPlayer?.call(_player);
    if (Platform.isAndroid) {
      _syncPip();
      _playingSub = _player.stream.playing.listen((_) => _syncPip());
    }
    if (widget.onWatched != null) {
      var started = false;
      var last = Duration.zero;
      var seen = Duration.zero;
      _watchSub = _player.stream.position.listen((position) {
        final step = position - last;
        last = position;
        if (_disposed || !widget.active || !_player.state.playing ||
            position <= Duration.zero) {
          return;
        }
        if (!started) {
          started = true;
          widget.onWatched?.call();
        }
        if (step > Duration.zero && step < const Duration(seconds: 3)) {
          seen += step;
        }
        final length = _player.state.duration * .4;
        const enough = Duration(minutes: 1);
        if (seen < (length > Duration.zero && length < enough ? length : enough)) {
          return;
        }
        unawaited(_watchSub?.cancel());
        widget.onEngaged?.call();
      });
    }
    _completedSub = _player.stream.completed.listen((done) async {
      if (!done || _disposed || _opening || _recovering || _error != null ||
          !widget.active || widget.onNext == null) {
        return;
      }
      // 전체 화면은 현재 Video에 연결된 별도 경로이므로 교체 전에 먼저 닫는다.
      final video = _videoKey.currentState;
      if (video != null && video.isFullscreen()) await video.exitFullscreen();
      if (!_disposed && widget.active) widget.onNext?.call();
    });
    _bufferingSub = _player.stream.buffering.listen((b) {
      if (mounted && b != _buffering) setState(() => _buffering = b);
    });
    _errors = _player.stream.error.listen((e) {
      if (_disposed || _recovering || _error != null) return;
      // 소리 트랙을 못 붙이면 영상만 소리 없이 재생되므로 실패로 본다.
      if (e.contains('external file')) {
        if (_audioUrl == null || (e.contains('127.0.0.1:') && !e.contains(_audioUrl!))) return;
        _streamFailed('소리를 불러오지 못했어요.', sound: true);
        return;
      }
      final failed = _openFailed;
      if (failed != null && !failed.isCompleted) {
        failed.complete(e);
        return;
      }
      // mpv 는 장면 하나를 못 푼 것 같은 가벼운 오류도 보낸다. 재생이 멈췄을 때만 알린다.
      if (!mounted || _opening || _player.state.playing) return;
      setState(() => _error = '재생이 멈췄어요. ($e)');
    });
    unawaited(_open());
  }

  @override
  void didUpdateWidget(StreamPlayer old) {
    super.didUpdateWidget(old);
    if (widget.active != old.active) _syncPip();
    if (old.active && !widget.active) unawaited(_player.pause());
    if (widget.active && old.resumeRequest != widget.resumeRequest && !_opening && _error == null) {
      unawaited(_player.play());
    }
  }

  void _syncPip() {
    if (!Platform.isAndroid || _disposed) return;
    PipHost.update(_video, active: widget.active, playing: _player.state.playing);
  }

  Future<void> _enterPip() async {
    if (_opening || !widget.active || _error != null) return;
    if (!_player.state.playing) await _player.play();
    if (!mounted || !widget.active) return;
    _syncPip();
    final entered = await PipHost.enter();
    if (!entered && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('작은 창을 열 수 없어요. Android 설정에서 YTDL의 화면 속 화면 허용 여부를 확인해 주세요.'),
      ));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelPreconnect?.call();
    unawaited(_playingSub?.cancel());
    if (Platform.isAndroid) PipHost.update(_video, active: false, playing: false);
    final failed = _openFailed;
    if (failed != null && !failed.isCompleted) failed.complete('재생 종료');
    unawaited(_errors?.cancel());
    unawaited(_refused?.cancel());
    unawaited(_completedSub?.cancel());
    unawaited(_watchSub?.cancel());
    unawaited(_bufferingSub?.cancel());
    unawaited(_player.dispose());
    _quality.dispose();
    super.dispose();
  }

  /// 유튜브가 지금 쓰는 스트림을 거절했거나 소리를 못 붙였다.
  /// 소리 쪽이면([sound]) 소리 없이 계속 재생되지 않게 새 주소를 받는 동안 멈춘다.
  /// 영상 쪽이면 받아 둔 만큼(수십 초)은 그대로 보다가 새 주소로 이어 본다.
  void _streamFailed(String message, {bool sound = false}) {
    if (_disposed || _recovering || _error != null) return;
    final failed = _openFailed;
    if (failed != null) {
      if (!failed.isCompleted) failed.complete(message);
    } else if (!_opening) {
      unawaited(_fail(message, pause: sound));
    }
  }

  /// 새 주소로 다시 열어 보고, 그럴 수 없으면 [message] 를 보여 준다.
  Future<void> _fail(String message, {bool pause = true, Duration? resumeAt}) async {
    final reload = widget.reload;
    final last = _lastRecovery;
    if (reload == null ||
        _recovering ||
        (last != null && DateTime.now().difference(last) < const Duration(minutes: 1))) {
      if (_recovering) return;
      unawaited(_player.pause());
      if (mounted) {
        setState(() {
          _opening = false;
          _error = message;
        });
      }
      return;
    }
    _recovering = true;
    _lastRecovery = DateTime.now();
    StreamPlayer.debugRecoveries++;
    if (pause) unawaited(_player.pause());
    if (mounted) {
      setState(() {
        _opening = pause || _opening;
        _status = '유튜브에서 새 주소를 받는 중…';
      });
    }
    try {
      // 새 정보를 받는 동안에도 받아 둔 만큼은 계속 재생된다. 다 받은 뒤의 위치부터 이어 본다.
      final fresh = await reload();
      if (_disposed) return;
      _info = fresh;
      final at = resumeAt ?? _player.state.position;
      _recovering = false;
      await _open(at: at > Duration.zero ? at : null);
    } catch (e) {
      if (mounted) {
        unawaited(_player.pause());
        setState(() {
          _opening = false;
          _error = '$message 새 주소도 받지 못했어요: ${e.toString().replaceFirst('Exception: ', '')}';
        });
      }
    } finally {
      _recovering = false;
      if (mounted) setState(() => _status = null);
    }
  }

  // setAudioTrack이 끝나도 mpv가 실제로 소리를 열지 못할 수 있다.
  // 명령 완료와 실제 트랙 목록을 모두 확인하고 실패한 시도의 리스너는 즉시 해제한다.
  Future<void> _loadTrack(Future<void> Function() load, {required bool audio}) async {
    final failed = _openFailed = Completer<String>();
    final ready = Completer<void>();
    final sub = _player.stream.tracks.listen((tracks) {
      final available = audio ? tracks.audio : tracks.video;
      if (!ready.isCompleted && available.any((t) => t.id != 'auto' && t.id != 'no')) {
        ready.complete();
      }
    });
    try {
      await Future.any<void>([
        load().then((_) => ready.future),
        failed.future.then<void>((message) => throw Exception(message)),
      ]).timeout(Duration(seconds: audio ? 15 : 30));
    } finally {
      if (identical(_openFailed, failed)) _openFailed = null;
      await sub.cancel();
    }
  }

  /// [_height] 화질로 연다. [at] 이 있으면 그 위치부터(화질을 바꿀 때 보던 곳에서 이어 보기).
  Future<void> _open({Duration? at}) async {
    final gen = ++_openGen;
    _videoUrl = _audioUrl = null;
    final info = _info;
    final stream = pickPlaybackVideo(info.videoStreams, _height);
    final audio = info.previewAudioUrl;
    if (stream == null || audio == null) {
      setState(() {
        _opening = false;
        _error = '이 영상은 앱에서 재생할 수 없어요.';
      });
      return;
    }
    setState(() {
      _stream = stream;
      _opening = true;
      _error = null;
    });
    String? failure;
    VoidCallback? cancel;
    try {
      // 유튜브를 직접 읽지 않고 앱 안의 중계 서버를 거친다(끊김·속도 제한 대비, [StreamProxy]).
      final proxy = await StreamProxy.instance;
      if (_disposed || gen != _openGen) return;
      _refused ??= proxy.refused.listen((url) {
        if (url == _videoUrl || url == _audioUrl) {
          _streamFailed('유튜브가 영상 주소를 받아 주지 않아요(주소 만료 등).', sound: url == _audioUrl);
        }
      });
      // mpv 에는 순서대로 붙이지만 두 연결의 DNS·TLS·첫 응답은 동시에 준비한다.
      final videoUrl = _videoUrl = proxy.register(stream.url, preconnect: true);
      final firstAudio = proxy.register(audio, preconnect: true);
      cancel = _cancelPreconnect = () {
        proxy.cancelPreconnect(videoUrl);
        proxy.cancelPreconnect(firstAudio);
      };
      final native = _player.platform;
      if (native is NativePlayer) {
        // media_kit 은 받은 스트림을 디스크에도 쌓게 해 두는데(cache-on-disk), 미리 보기에는 메모리 버퍼(32MB)면 된다.
        await native.setProperty('cache-on-disk', 'no');
        // 진행바로 건너뛰면 mpv 는 앞쪽 키프레임부터 누른 자리까지 풀어 간다. 유튜브 영상은 키프레임이 5~6초에
        // 하나라 1080p60 이면 300장 넘게 풀어야 하는데, 그 사이 장면은 버려도 되게 해서 20~30% 빨리 다시 재생한다.
        await native.setProperty('hr-seek-framedrop', 'yes');
      }
      if (_disposed || gen != _openGen) return;
      // 영상 파일이 열린 뒤에야 바깥 소리 트랙을 붙일 수 있다(mpv 의 audio-add).
      await _loadTrack(
        () => _player.open(Media(videoUrl, start: at), play: false),
        audio: false,
      );
      final sources = [audio, info.alternateAudioUrl ?? audio];
      for (var attempt = 0; attempt < sources.length; attempt++) {
        if (_disposed || gen != _openGen) return;
        final audioUrl = _audioUrl = attempt == 0 ? firstAudio : proxy.register(sources[attempt]);
        try {
          await _loadTrack(
            () => _player.setAudioTrack(AudioTrack.uri(audioUrl, title: '소리')),
            audio: true,
          );
          break;
        } catch (_) {
          _audioUrl = null;
          if (_disposed || gen != _openGen) return;
          if (attempt == sources.length - 1) throw Exception('소리를 불러오지 못했어요.');
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
      }
      if (_disposed || gen != _openGen) return;
      if (widget.active) await _player.play();
      if (mounted && gen == _openGen) setState(() => _opening = false);
    } on TimeoutException {
      failure = '영상을 여는 데 너무 오래 걸려요. 잠시 뒤 다시 시도해 주세요.';
    } catch (e) {
      failure = '재생하지 못했어요: ${e.toString().replaceFirst('Exception: ', '')}';
    } finally {
      cancel?.call();
      if (gen == _openGen) _cancelPreconnect = null;
    }
    if (failure != null) {
      if (!_disposed && gen == _openGen) await _fail(failure, resumeAt: at);
    }
  }

  Future<void> _changeHeight(int height) async {
    if (height == _height || _opening || _recovering) return;
    final at = _player.state.position;
    setState(() => _height = height);
    await _open(at: at > Duration.zero ? at : null);
  }

  /// 보통 화면에서는 조작 막대의 받는 중 스피너 대신 [build] 의 스피너 하나만 보인다(겹쳐 두 개가 뜨지 않게).
  /// 전체 화면은 다른 화면이라 이 위젯의 스피너가 안 보이므로 조작 막대 것을 그대로 쓴다.
  static Widget _noIndicator(BuildContext context) => const SizedBox.shrink();

  /// 영상 아래쪽 조작 막대(PC 는 마우스를 올리면, 폰은 누르면 보인다)에 단추를 더한다.
  ///  - 보통 화면: 영화관 모드 단추([StreamPlayer.onTheater] 가 있을 때). 화질은 플레이어 아래 줄에서 고른다.
  ///  - 전체 화면: 화질 단추(아래 줄이 안 보이므로).
  Widget _withControlBars(Widget video) {
    final onTheater = widget.onTheater;
    final theaterLabel = widget.theater ? '기본 보기' : '영화관 모드';
    final theaterIcon = Icon(
      widget.theater ? Icons.width_normal_outlined : Icons.width_wide_outlined,
      semanticLabel: theaterLabel,
    );
    final quality = _QualityButton(quality: _quality, onSelected: _changeHeight);
    const desktopLeft = [
      MaterialDesktopSkipPreviousButton(),
      MaterialDesktopPlayOrPauseButton(),
      MaterialDesktopSkipNextButton(),
      MaterialDesktopVolumeButton(),
      MaterialDesktopPositionIndicator(),
      Spacer(),
    ];
    const desktopFullscreen = Tooltip(message: '전체 화면', child: MaterialDesktopFullscreenButton());
    const mobileFullscreen = Tooltip(message: '전체 화면', child: MaterialFullscreenButton());
    final pip = Tooltip(
      message: '작은 창으로 재생',
      child: MaterialCustomButton(
        onPressed: _enterPip,
        icon: const Icon(Icons.picture_in_picture_alt_outlined),
      ),
    );
    return MaterialVideoControlsTheme(
      normal: kDefaultMaterialVideoControlsThemeData.copyWith(
        bufferingIndicatorBuilder: _noIndicator,
        bottomButtonBar: [
          const MaterialPositionIndicator(),
          const Spacer(),
          if (onTheater != null)
            Tooltip(
              message: theaterLabel,
              child: MaterialCustomButton(onPressed: onTheater, icon: theaterIcon),
            ),
          if (Platform.isAndroid) pip,
          mobileFullscreen,
        ],
      ),
      fullscreen: kDefaultMaterialVideoControlsThemeDataFullscreen.copyWith(
        bottomButtonBar: [
          const MaterialPositionIndicator(),
          const Spacer(),
          quality,
          if (Platform.isAndroid) pip,
          mobileFullscreen,
        ],
      ),
      child: MaterialDesktopVideoControlsTheme(
        normal: kDefaultMaterialDesktopVideoControlsThemeData.copyWith(
          bufferingIndicatorBuilder: _noIndicator,
          bottomButtonBar: [
            ...desktopLeft,
            if (onTheater != null)
              Tooltip(
                message: theaterLabel,
                child: MaterialDesktopCustomButton(onPressed: onTheater, icon: theaterIcon),
              ),
            desktopFullscreen,
          ],
        ),
        fullscreen: kDefaultMaterialDesktopVideoControlsThemeDataFullscreen.copyWith(
          bottomButtonBar: [...desktopLeft, quality, desktopFullscreen],
        ),
        child: video,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final heights = playbackHeights(_info.videoStreams);
    final current = _stream?.height;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                color: Colors.black,
                child: AbsorbPointer(
                  absorbing: _opening || _error != null,
                  child: _withControlBars(
                    Video(
                      key: _videoKey,
                      controller: _video,
                      controls: (state) => videoControls(
                        state,
                        hasNext: () => widget.active && widget.onNext != null,
                      ),
                    ),
                  ),
                ),
              ),
              // 여는 중(새 주소 받기 포함)과 받는 중의 스피너를 하나로 그린다. 조작 막대의 스피너는 꺼 두었다.
              if ((_opening || _buffering || _status != null) && _error == null)
                IgnorePointer(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_opening || _buffering) const CircularProgressIndicator(color: Colors.white),
                        if (_status != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: const Color(0xB3000000),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                child: Text(
                                  _status!,
                                  style: const TextStyle(color: Colors.white, fontSize: 12),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              if (_error != null)
                ColoredBox(
                  color: const Color(0xD9000000),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white),
                          ),
                          const SizedBox(height: 10),
                          PillButton(
                            onPressed: () {
                              _lastRecovery = null; // 직접 누르면 새 주소 받기도 다시 허용한다
                              _open(at: _player.state.position);
                            },
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const Text('다시 시도'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 4),
          child: Row(
            spacing: 6,
            children: [
              Icon(Icons.hd_outlined, size: 18, color: colors.onSurfaceVariant),
              if (heights.length > 1)
                DropdownButton<int>(
                  value: current,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  style: theme.textTheme.labelLarge,
                  items: [
                    for (final h in heights)
                      DropdownMenuItem(value: h, child: Text('${h}p')),
                  ],
                  onChanged: _opening ? null : (h) => _changeHeight(h!),
                )
              else if (current != null)
                Text('${current}p', style: theme.textTheme.labelLarge),
              const Spacer(),
              if (widget.onPrevious != null)
                PillButton(
                  tooltip: '이전 영상',
                  onPressed: widget.onPrevious,
                  icon: const Icon(Icons.skip_previous_rounded, size: 20),
                ),
              if (widget.onNext != null)
                PillButton(
                  tooltip: '다음 영상',
                  onPressed: widget.onNext,
                  icon: const Icon(Icons.skip_next_rounded, size: 20),
                ),
              if (widget.onClose != null)
                PillButton(
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close, size: 18),
                  label: const Text('닫기'),
                  accent: true,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 화질 단추가 보는 값: 고를 수 있는 높이들, 지금 높이, 지금 고를 수 있는지(여는 중이면 못 고른다).
typedef _Quality = ({List<int> heights, int? current, bool enabled});

/// 전체 화면 조작 막대의 화질 단추. 지금 화질을 보여 주고, 누르면 목록에서 고른다.
class _QualityButton extends StatelessWidget {
  const _QualityButton({required this.quality, required this.onSelected});

  final ValueListenable<_Quality> quality;
  final ValueChanged<int> onSelected;

  /// 단추 바로 위에 목록을 띄운다. 목록을 여는 사이 조작 막대가 숨으면서 이 단추가 화면에서 빠질 수 있는데,
  /// 그러면 PopupMenuButton 은 고른 값을 버리므로 메뉴를 직접 띄우고 결과도 직접 넘긴다.
  Future<void> _pick(BuildContext context, _Quality q) async {
    final button = context.findRenderObject()! as RenderBox;
    final overlay = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        button.localToGlobal(Offset.zero, ancestor: overlay),
        button.localToGlobal(button.size.bottomRight(Offset.zero), ancestor: overlay),
      ),
      Offset.zero & overlay.size,
    );
    final picked = await showMenu<int>(
      context: context,
      position: position,
      initialValue: q.current,
      items: [
        for (final h in q.heights)
          CheckedPopupMenuItem<int>(
            value: h,
            checked: h == q.current,
            child: Text('${h}p'),
          ),
      ],
    );
    if (picked != null && picked != q.current) onSelected(picked);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<_Quality>(
      valueListenable: quality,
      builder: (context, q, _) {
        final current = q.current;
        if (current == null && q.heights.isEmpty) return const SizedBox.shrink();
        final enabled = q.enabled && q.heights.length > 1;
        return Tooltip(
          message: '화질',
          child: Builder(
            builder: (context) => InkWell(
              onTap: enabled ? () => _pick(context, q) : null,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.settings,
                      color: enabled ? Colors.white : Colors.white54,
                      size: 22,
                      semanticLabel: '화질',
                    ),
                    if (current != null) ...[
                      const SizedBox(width: 6),
                      Text(
                        '${current}p',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
