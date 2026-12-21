import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models.dart';
import '../../state/playback_library.dart';
import '../../theme.dart';
import '../../widgets/channel_avatar.dart';
import '../../widgets/discovery_sliver.dart';
import '../../widgets/stream_player.dart';
import '../../widgets/video_metadata.dart';

/// 재생 탭의 시청 영역: 플레이어(정보를 받는 중이면 스피너, 실패하면 오류와 다시 시도),
/// 제목·채널·구독, 그리고 다운로드·즐겨찾기·재생목록·나중에 볼 영상 단추.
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
    required this.onNext,
    required this.onPrevious,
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
  final VoidCallback? onNext;
  final VoidCallback? onPrevious;
  final VoidCallback onChannel;
  final VoidCallback onDownload;
  final VoidCallback onSaveToList;

  static final _actionStyle = FilledButton.styleFrom(
    shape: const StadiumBorder(),
    minimumSize: const Size(40, 40),
    padding: const EdgeInsets.symmetric(horizontal: 14),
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
            onNext: onNext,
            onPrevious: onPrevious,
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
                              TextButton.icon(
                                onPressed: onRetry,
                                icon: const Icon(Icons.refresh),
                                label: const Text('다시 시도'),
                              ),
                            ],
                          ),
                        ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onClose,
                  icon: const Icon(Icons.close),
                  label: const Text('닫기'),
                ),
              ),
            ],
          );
    Widget toggle(String name, IconData icon, IconData selected) {
      final saved = library.contains(name, video);
      return FilledButton.tonalIcon(
        style: _actionStyle,
        onPressed: !library.loaded ? null : () => library.toggle(name, video),
        icon: Icon(saved ? selected : icon, size: 19),
        label: Text(saved ? '$name 해제' : name),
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
                FilledButton.icon(
                  style: _actionStyle,
                  icon: const Icon(Icons.download_rounded, size: 19),
                  label: const Text('다운로드로 보내기'),
                  onPressed: onDownload,
                ),
                toggle(
                  PlaybackLibrary.favorites,
                  Icons.star_border,
                  Icons.star,
                ),
                FilledButton.tonalIcon(
                  style: _actionStyle,
                  icon: const Icon(Icons.playlist_add, size: 19),
                  onPressed: !library.loaded ? null : onSaveToList,
                  label: const Text('재생목록에 저장'),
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
