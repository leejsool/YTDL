import 'package:flutter/material.dart';

import '../models.dart';
import '../state/download_queue.dart';
import '../state/settings.dart';
import '../util/time_format.dart';
import 'edit_media_icon.dart';
import 'loading_stripes.dart';
import 'pill_button.dart';

/// 조회수를 유튜브처럼 짧게 적는다(1234 → 1.2천, 187만, 1.1억).
String formatViews(int n) {
  String short(double v, String unit) {
    // 10 보다 작을 때만 소수 한 자리. 반올림하지 않고 버린다(9.99만 → 9.9만).
    final s = v < 10
        ? ((v * 10).floor() / 10).toStringAsFixed(1).replaceFirst('.0', '')
        : v.floor().toString();
    return '$s$unit';
  }

  if (n >= 100000000) return short(n / 100000000, '억');
  if (n >= 10000) return short(n / 10000, '만');
  if (n >= 1000) return short(n / 1000, '천');
  return '$n';
}

/// 유튜브 검색 결과 목록. 썸네일·제목을 보고 고른다.
/// - 줄을 누르면 그 영상을 열어 형식·구간·음량을 정해서 받는다.
/// - 음원/영상 버튼은 옵션 탭의 기본 형식으로 바로 대기열에 담는다.
class SearchResultsPanel extends StatelessWidget {
  const SearchResultsPanel({
    super.key,
    required this.results,
    required this.settings,
    required this.queue,
    required this.wide,
    required this.loadingMore,
    required this.onOpen,
    required this.onAdd,
    required this.onPlay,
    required this.onMore,
  });

  final SearchResults results;
  final AppSettings settings;
  final ValueChanged<PlaylistEntry> onPlay;
  final DownloadQueue queue;
  final bool wide;
  final bool loadingMore;
  final void Function(PlaylistEntry entry) onOpen;
  final void Function(PlaylistEntry entry, MediaKind kind) onAdd;
  final VoidCallback onMore;

  String get _audioLabel => settings.audioFormat.toUpperCase();
  String get _videoLabel =>
      settings.maxHeight == null ? '최고 화질' : '${settings.maxHeight}p';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "'${results.query}' 검색 결과",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '영상을 누르면 구간·음량까지 정해서 받을 수 있고, '
                  '음원($_audioLabel)·영상($_videoLabel) 버튼은 바로 받아요.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          // 대기열에 담기면 버튼이 체크 표시로 바뀐다.
          ListenableBuilder(
            listenable: queue,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final e in results.entries) ...[
                  Divider(height: 1, color: colors.outlineVariant),
                  _tile(theme, e),
                ],
              ],
            ),
          ),
          if (results.hasMore) ...[
            Divider(height: 1, color: colors.outlineVariant),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Center(
                child: TextButton(
                  onPressed: loadingMore ? null : onMore,
                  child: Text(loadingMore ? '더 찾는 중…' : '결과 더 보기'),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _tile(ThemeData theme, PlaylistEntry e) {
    final colors = theme.colorScheme;
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: '재생 탭에서 보기',
          visualDensity: VisualDensity.compact,
          onPressed: () => onPlay(e),
          icon: const Icon(Icons.play_circle_outline),
        ),
        _addButton(e, MediaKind.audio),
        const SizedBox(width: 6),
        _addButton(e, MediaKind.video),
      ],
    );
    return InkWell(
      onTap: () => onOpen(e),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: wide ? 14 : 10, vertical: 10),
        child: Row(
          crossAxisAlignment: wide
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            SizedBox(width: wide ? 176 : 124, child: _thumbnail(colors, e)),
            SizedBox(width: wide ? 14 : 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style:
                        (wide
                                ? theme.textTheme.titleSmall
                                : theme.textTheme.bodyMedium)
                            ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    [
                      if (e.uploader.isNotEmpty) e.uploader,
                      if (e.viewCount != null)
                        '조회수 ${formatViews(e.viewCount!)}회',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (!wide) ...[const SizedBox(height: 6), buttons],
                ],
              ),
            ),
            if (wide) ...[const SizedBox(width: 12), buttons],
          ],
        ),
      ),
    );
  }

  Widget _addButton(PlaylistEntry e, MediaKind kind) {
    final video = kind == MediaKind.video;
    // 이미 담았거나 받은 것은 실수로 두 번 담지 않게 막는다(실패·취소한 것은 다시 담을 수 있다).
    final added = queue.items.any(
      (i) =>
          i.url == e.url &&
          i.isVideo == video &&
          (i.isActive || i.status == QueueStatus.done),
    );
    final name = video ? '영상' : '음원';
    return PillButton(
      onPressed: added ? null : () => onAdd(e, kind),
      tooltip: added
          ? '$name: 대기열에 담았어요'
          : '$name(${video ? _videoLabel : _audioLabel})으로 바로 받기',
      icon: added
          ? const Icon(Icons.check, size: 18)
          : video
          ? const EditMediaIcon.video(size: 18)
          : const Icon(Icons.headphones, size: 18),
      label: wide ? Text(name) : null,
    );
  }

  Widget _thumbnail(ColorScheme colors, PlaylistEntry e) {
    final blank = ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Icon(Icons.movie_outlined, color: colors.primary),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (e.thumbnail == null)
              blank
            else
              Image.network(
                e.thumbnail!,
                fit: BoxFit.cover,
                cacheWidth: 360,
                loadingBuilder: (context, child, progress) =>
                    progress == null ? child : const LoadingStripes(),
                errorBuilder: (_, _, _) => blank,
              ),
            if (e.durationSeconds != null)
              Positioned(
                right: 4,
                bottom: 4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xE621192F),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    child: Text(
                      formatSeconds(e.durationSeconds!),
                      style: const TextStyle(fontSize: 11, color: Colors.white),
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
