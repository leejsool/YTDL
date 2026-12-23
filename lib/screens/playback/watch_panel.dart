import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models.dart';
import '../../state/playback_library.dart';
import '../../theme.dart';
import '../../widgets/channel_avatar.dart';
import '../../widgets/discovery_sliver.dart';
import '../../widgets/pill_button.dart';
import '../../widgets/stream_player.dart';
import '../../widgets/video_metadata.dart';

/// 재생 탭의 시청 영역: 플레이어(정보를 받는 중이면 스피너, 실패하면 오류와 다시 시도),
/// 제목·채널·구독, 그리고 다운로드·즐겨찾기·재생목록·나중에 볼 영상 단추.
/// 단추는 아이콘만 보이고, 이름은 꾹 누르거나 마우스를 올리면 나온다.
class WatchPanel extends StatelessWidget {
  const WatchPanel({
    super.key,
    required this.video,
    required this.info,
    required this.playError,
    required this.playerKey,
    required this.library,
    required this.active,
    required this.resumeRequest,
    required this.wide,
    required this.theater,
    required this.height,
    required this.reload,
    required this.onTheater,
    required this.onClose,
    required this.onRetry,
    required this.onWatched,
    required this.onEngaged,
    required this.onNext,
    required this.onPrevious,
    this.onNearEnd,
    this.prepared,
    this.initialHeight,
    required this.onChannel,
    required this.onDownload,
    required this.onSaveToList,
  });

  final PlaylistEntry video;

  /// 조회가 끝난 정보(재생할 스트림 주소 포함). null 이면 아직 받는 중이다.
  final MediaInfo? info;
  final String? playError;

  /// 새 영상을 열 때마다 바꿔서 플레이어를 새로 만든다.
  final GlobalKey playerKey;
  final PlaybackLibrary library;

  /// 재생 탭이 보이는가(다른 탭으로 가면 멈춘다).
  final bool active;

  /// 같은 영상을 다시 열면 늘어난다(멈춘 곳부터 이어 재생).
  final int resumeRequest;
  final bool wide;
  final bool theater;

  /// 쓸 수 있는 높이. 플레이어가 이 높이를 넘지 않게 폭을 줄인다.
  final double height;

  final Future<MediaInfo> Function() reload;
  final VoidCallback? onTheater;
  final VoidCallback onClose;
  final VoidCallback onRetry;
  final VoidCallback onWatched;
  final VoidCallback onEngaged;
  final VoidCallback? onNext;
  final VoidCallback? onPrevious;
  final VoidCallback? onNearEnd;

  /// 정보를 조회하는 동안 미리 준비해 둔 플레이어.
  final PreparedPlayer? prepared;

  /// 옵션에서 고른 처음 화질. null 이면 기기에 맞춘다.
  final int? initialHeight;
  final VoidCallback onChannel;
  final VoidCallback onDownload;
  final VoidCallback onSaveToList;

  static ButtonStyle _actionStyle(
    Color? Function(ColorScheme colors, Set<WidgetState> states) base,
  ) => ButtonStyle(
    fixedSize: const WidgetStatePropertyAll(Size(46, 42)),
    shape: const WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: pillRadius),
    ),
    backgroundBuilder: pillBackground(base: base),
  );
  static final _primaryStyle = _actionStyle((colors, _) => colors.primary);
  static final _toggleStyle = _actionStyle(
    (colors, states) => states.contains(WidgetState.selected)
        ? colors.secondaryContainer
        : null,
  );

  @override
  Widget build(BuildContext context) {
    final info = this.info;
    final theme = Theme.of(context);
    final player = info != null && playError == null
        ? StreamPlayer(
            key: playerKey,
            info: info,
            active: active,
            resumeRequest: resumeRequest,
            reload: reload,
            theater: theater,
            onTheater: onTheater,
            onClose: onClose,
            onWatched: onWatched,
            onEngaged: onEngaged,
            onNext: onNext,
            onPrevious: onPrevious,
            onNearEnd: onNearEnd,
            prepared: prepared,
            initialHeight: initialHeight,
          )
        : Column(
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Center(
                  child: playError == null
                      ? const CircularProgressIndicator(color: Colors.white)
                      : SingleChildScrollView(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            children: [
                              Text(
                                playError!,
                                textAlign: TextAlign.center,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white),
                              ),
                              const SizedBox(height: 10),
                              PillButton(
                                onPressed: onRetry,
                                icon: const Icon(Icons.refresh),
                                label: const Text('다시 시도'),
                                accent: true,
                              ),
                            ],
                          ),
                        ),
                ),
              ),
              Container(
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.fromLTRB(10, 6, 6, 4),
                child: PillButton(
                  onPressed: onClose,
                  icon: const Icon(Icons.close),
                  label: const Text('닫기'),
                  accent: true,
                ),
              ),
            ],
          );
    Widget toggle(String name, IconData icon, IconData selected) {
      final saved = library.contains(name, video);
      return IconButton.filledTonal(
        style: _toggleStyle,
        tooltip: saved ? '$name 해제' : name,
        isSelected: saved,
        onPressed: !library.loaded ? null : () => library.toggle(name, video),
        icon: Icon(icon, size: 21),
        selectedIcon: Icon(selected, size: 21),
      );
    }

    final maxWidth = math.max(200.0, height - 54) * 16 / 9;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(theater ? 0 : 14),
            child: ColoredBox(
              color: Colors.black,
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: Theme(data: ytdlTheme(Brightness.dark), child: player),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            video.title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleLarge?.copyWith(
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (video.uploader.isNotEmpty ||
              video.viewCount != null ||
              video.publishedAt != null) ...[
            const SizedBox(height: 9),
            Row(
              children: [
                if (video.uploader.isNotEmpty) ...[
                  InkWell(
                    onTap: onChannel,
                    customBorder: const CircleBorder(),
                    child: ChannelAvatar(video: video, radius: 16),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: VideoMetadata(video: video, onChannel: onChannel),
                ),
                if (video.channel case final channel?)
                  SubscribeButton(library: library, channel: channel),
              ],
            ),
          ],
          if (info != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                IconButton.filled(
                  style: _primaryStyle,
                  tooltip: '다운로드로 보내기',
                  icon: const Icon(Icons.download_rounded, size: 21),
                  onPressed: onDownload,
                ),
                toggle(
                  PlaybackLibrary.favorites,
                  Icons.star_border,
                  Icons.star,
                ),
                IconButton.filledTonal(
                  style: _toggleStyle,
                  tooltip: '재생목록에 저장',
                  isSelected: library.playlists.any(
                    (name) => library.contains(name, video),
                  ),
                  icon: const Icon(Icons.playlist_add, size: 21),
                  selectedIcon: const Icon(Icons.playlist_add_check, size: 21),
                  onPressed: !library.loaded ? null : onSaveToList,
                ),
                toggle(
                  PlaybackLibrary.later,
                  Icons.watch_later_outlined,
                  Icons.watch_later,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
