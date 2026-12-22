import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models.dart';
import '../../state/playback_library.dart';
import '../../widgets/pill_button.dart';

/// 영상 카드를 폭에 맞춰 여러 열(최대 5열)로 놓는 sliver. [compact] 면 한 열 목록이다.
class VideoGridSliver extends StatelessWidget {
  const VideoGridSliver({
    super.key,
    required this.entries,
    required this.compact,
    required this.itemBuilder,
  });

  final List<PlaylistEntry> entries;
  final bool compact;

  /// [index] 번째 영상의 카드를 만든다.
  final Widget Function(PlaylistEntry entry, int index) itemBuilder;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.crossAxisExtent;
      final columns = compact ? 1 : (width / 275).floor().clamp(1, 5);
      const gap = 18.0;
      final cardWidth = (width - gap * (columns - 1)) / columns;
      return SliverList.builder(
        itemCount: (entries.length / columns).ceil(),
        itemBuilder: (context, row) => Padding(
          padding: EdgeInsets.only(bottom: compact ? 14 : 24),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (
                int i = row * columns;
                i < math.min((row + 1) * columns, entries.length);
                i++
              ) ...[
                if (i % columns != 0) const SizedBox(width: gap),
                SizedBox(width: cardWidth, child: itemBuilder(entries[i], i)),
              ],
            ],
          ),
        ),
      );
    },
  );
}

/// 보여 줄 영상이 없을 때의 안내. 검색 화면([explore])에서는 검색어 칩도 보여 준다.
class PlaybackEmptyState extends StatelessWidget {
  const PlaybackEmptyState({
    super.key,
    required this.explore,
    required this.managing,
    required this.collection,
    required this.history,
    required this.roomy,
    required this.onTopic,
  });

  final bool explore;

  /// "내 재생목록" 목록 화면이다.
  final bool managing;

  /// 즐겨찾기·나중에 볼 영상·재생목록 이름(보관함을 보는 중일 때).
  final String? collection;

  /// 재생이력을 보는 중이다.
  final bool history;

  /// 재생 중인 영상이 없어 위아래 여백을 넉넉히 둔다.
  final bool roomy;
  final ValueChanged<String> onTopic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final message = explore
        ? '보고 싶은 영상을 찾아보세요'
        : managing
        ? '새 재생목록을 만들어 보세요'
        : collection != null
        ? '영상의 ⋮ 메뉴에서 이 목록에 저장할 수 있어요.'
        : history
        ? '재생한 영상이 여기에 쌓여요.'
        : '표시할 영상이 없어요.';
    return Padding(
      padding: EdgeInsets.symmetric(vertical: roomy ? 52 : 12),
      child: Column(
        children: [
          Icon(
            explore
                ? Icons.smart_display_rounded
                : Icons.video_library_outlined,
            color: explore
                ? const Color(0xFFFF0033)
                : theme.colorScheme.primary,
            size: 54,
          ),
          const SizedBox(height: 12),
          Text(
            message,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
            textAlign: TextAlign.center,
          ),
          if (explore) ...[
            const SizedBox(height: 8),
            Text(
              '검색어, 영상·재생목록 링크 또는 채널 @핸들을 입력하세요.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 18),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final topic in ['음악', '여행', '과학', '요리', '스포츠'])
                  PillButton(
                    label: Text(topic),
                    onPressed: () => onTopic(topic),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 영상 카드의 ⋮ 메뉴: 채널 보기·구독, 다운로드로 보내기, 보관함에 넣고 빼기,
/// 보관함 안에서는 순서 바꾸기(직접 만든 재생목록이면 이 목록에서 삭제도).
class VideoMenu extends StatelessWidget {
  const VideoMenu({
    super.key,
    required this.video,
    required this.library,
    required this.collection,
    required this.removable,
    required this.index,
    required this.count,
    required this.onChannel,
    required this.onDownload,
    required this.onSaveToList,
  });

  final PlaylistEntry video;
  final PlaybackLibrary library;

  /// 지금 보는 보관함 이름. 보관함이 아니면 null.
  final String? collection;

  /// 직접 만든 재생목록이라 "이 목록에서 삭제" 를 보여 준다.
  final bool removable;
  final int index;
  final int count;
  final VoidCallback onChannel;
  final VoidCallback onDownload;
  final VoidCallback onSaveToList;

  @override
  Widget build(BuildContext context) {
    final collection = this.collection;
    PopupMenuItem<VoidCallback> item(
      IconData icon,
      String label,
      VoidCallback action,
    ) => PopupMenuItem(
      value: action,
      child: Row(
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 10),
          Flexible(child: Text(label)),
        ],
      ),
    );
    PopupMenuItem<VoidCallback> toggle(String name, IconData icon) => item(
      icon,
      library.contains(name, video) ? '$name 해제' : '$name에 추가',
      () => library.toggle(name, video),
    );
    return PopupMenuButton<VoidCallback>(
      tooltip: '영상 메뉴',
      padding: EdgeInsets.zero,
      iconSize: 20,
      constraints: const BoxConstraints(minWidth: 200, maxWidth: 260),
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        item(Icons.account_circle_outlined, '채널 보기', onChannel),
        if (library.loaded && video.channel != null)
          item(
            Icons.subscriptions_outlined,
            library.subscribed(video.channelId!) ? '구독 취소' : '구독',
            () => library.toggleSubscription(video.channel!),
          ),
        item(Icons.download_outlined, '다운로드로 보내기', onDownload),
        if (library.loaded) ...[
          toggle(PlaybackLibrary.favorites, Icons.star_border),
          item(Icons.playlist_add, '재생목록에 저장', onSaveToList),
          toggle(PlaybackLibrary.later, Icons.watch_later_outlined),
          if (collection != null) ...[
            if (removable)
              item(
                Icons.remove_circle_outline,
                '이 목록에서 삭제',
                () => library.toggle(collection, video),
              ),
            if (index > 0)
              item(
                Icons.arrow_upward,
                '위로 이동',
                () => library.move(collection, index, index - 1),
              ),
            if (index + 1 < count)
              item(
                Icons.arrow_downward,
                '아래로 이동',
                () => library.move(collection, index, index + 1),
              ),
          ],
        ],
      ],
    );
  }
}
