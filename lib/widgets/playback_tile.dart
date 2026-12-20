import 'package:flutter/material.dart';

import '../models.dart';
import '../util/time_format.dart';
import 'search_results_panel.dart' show formatViews;

class PlaybackTile extends StatelessWidget {
  const PlaybackTile({
    super.key,
    required this.video,
    required this.compact,
    required this.selected,
    required this.onPlay,
    required this.menu,
  });

  final PlaylistEntry video;
  final bool compact;
  final bool selected;
  final VoidCallback onPlay;
  final Widget menu;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fallback = ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Icon(Icons.smart_display_outlined, color: colors.onSurfaceVariant),
    );
    final thumbnail = ClipRRect(
      borderRadius: BorderRadius.circular(compact ? 9 : 14),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (video.thumbnail == null)
              fallback
            else
              Image.network(
                video.thumbnail!,
                fit: BoxFit.cover,
                cacheWidth: compact ? 320 : 640,
                errorBuilder: (_, _, _) => fallback,
              ),
            if (selected)
              const ColoredBox(
                color: Colors.black54,
                child: Icon(Icons.equalizer_rounded, color: Colors.white),
              ),
            if ((video.durationSeconds ?? 0) > 0)
              Positioned(
                right: 5,
                bottom: 5,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    formatSeconds(video.durationSeconds!),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    final details = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!compact && video.uploader.isNotEmpty) ...[
          CircleAvatar(
            radius: 17,
            backgroundColor: colors.secondaryContainer,
            child: Text(
              video.uploader.characters.first,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: colors.primary,
              ),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                video.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style:
                    (compact
                            ? theme.textTheme.titleSmall
                            : theme.textTheme.titleMedium)
                        ?.copyWith(
                          height: 1.3,
                          fontWeight: FontWeight.w700,
                          color: selected ? colors.primary : null,
                        ),
              ),
              const SizedBox(height: 4),
              Text(
                [
                  if (video.uploader.isNotEmpty) video.uploader,
                  if (video.viewCount != null)
                    '조회수 ${formatViews(video.viewCount!)}회',
                ].join(' · '),
                maxLines: compact ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        menu,
      ],
    );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onPlay,
        child: compact
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(flex: 4, child: thumbnail),
                  const SizedBox(width: 10),
                  Expanded(flex: 6, child: details),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [thumbnail, const SizedBox(height: 10), details],
              ),
      ),
    );
  }
}
