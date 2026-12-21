import 'package:flutter/material.dart';

import '../models.dart';
import '../util/video_metadata.dart';
import 'channel_avatar.dart';

/// 제목 아래의 채널·조회수·업로드 시기. 좁은 목록에서는 통계를 다음 줄로 보낸다.
class VideoMetadata extends StatelessWidget {
  const VideoMetadata({
    super.key,
    required this.video,
    this.onChannel,
    this.showAvatar = false,
    this.stacked = false,
  });

  final PlaylistEntry video;
  final VoidCallback? onChannel;
  final bool showAvatar;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    final channel = video.uploader.isNotEmpty
        ? InkWell(
            onTap: onChannel,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showAvatar && video.channelIcon != null) ...[
                  ChannelAvatar(video: video, radius: 10),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(
                    video.uploader,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          )
        : null;
    final stats = Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (video.viewCount case final count?)
          Semantics(
            label: '조회수 $count회',
            excludeSemantics: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.play_arrow_outlined, size: 16, color: color),
                Text(formatViews(count)),
              ],
            ),
          ),
        if (video.publishedAt case final date?) Text(formatPublishedTime(date)),
      ],
    );
    final parts = [
      ?channel,
      if (video.viewCount != null || video.publishedAt != null) stats,
    ];
    return DefaultTextStyle(
      style: theme.textTheme.bodySmall!.copyWith(color: color, fontSize: 13),
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: parts,
            )
          : Wrap(
              spacing: 8,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: parts,
            ),
    );
  }
}
