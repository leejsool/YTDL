import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../state/playback_library.dart';
import '../../widgets/pill_button.dart';

/// 재생 탭 아래쪽 목록에 무엇을 보여 줄지.
enum PlaybackSection {
  recommendations,
  explore,
  subscriptions,
  favorites,
  playlists,
  later,
  history,

  /// 검색 결과, 링크로 연 재생목록, 링크로 연 영상의 관련 영상. 위쪽 단추는 없다.
  search,
}

/// 재생 탭 위쪽: 검색칸과 섹션 단추(추천·둘러보기·구독·즐겨찾기·재생목록·나중에 볼 영상·재생이력).
/// 화면이 아주 낮으면 검색칸만, 좁으면 두 줄, 넓으면 한 줄로 놓는다.
class PlaybackHeader extends StatelessWidget {
  const PlaybackHeader({
    super.key,
    required this.width,
    required this.height,
    required this.query,
    required this.onSearch,
    required this.section,
    required this.channelOpen,
    required this.onSelect,
  });

  final double width;
  final double height;
  final TextEditingController query;
  final VoidCallback onSearch;

  /// 지금 고른 섹션. 검색 결과나 채널을 보는 중이면([channelOpen]) 어느 단추도 선택되지 않는다.
  final PlaybackSection section;
  final bool channelOpen;

  final ValueChanged<PlaybackSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final narrow = width < 1240;
    final search = SizedBox(
      height: 46,
      child: TextField(
        controller: query,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => onSearch(),
        decoration: InputDecoration(
          isDense: true,
          hintText: 'YouTube 검색 또는 링크 입력',
          hintStyle: TextStyle(fontSize: 14, color: colors.onSurfaceVariant),
          contentPadding: const EdgeInsets.only(left: 18, top: 14, bottom: 14),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(25),
            borderSide: BorderSide(color: colors.outlineVariant),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(25),
            borderSide: BorderSide(color: colors.primary),
          ),
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder(
                valueListenable: query,
                builder: (context, value, _) => value.text.isEmpty
                    ? IconButton(
                        tooltip: '붙여넣기',
                        icon: const Icon(Icons.content_paste, size: 18),
                        onPressed: () async {
                          final data = await Clipboard.getData(
                            Clipboard.kTextPlain,
                          );
                          if (!context.mounted || data?.text == null) return;
                          query.text = data!.text!;
                          onSearch();
                        },
                      )
                    : IconButton(
                        tooltip: '지우기',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: query.clear,
                      ),
              ),
              IconButton.filledTonal(
                style: ButtonStyle(
                  shape: const WidgetStatePropertyAll(
                    RoundedRectangleBorder(borderRadius: pillRadius),
                  ),
                  backgroundBuilder: pillBackground(
                    base: (colors, _) => colors.secondaryContainer,
                  ),
                ),
                tooltip: '검색',
                onPressed: onSearch,
                icon: const Icon(Icons.search),
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
    final sections = _SectionBar(
      stacked: width < 720,
      selected: channelOpen ? null : section,
      onSelect: onSelect,
    );
    if (height < 185) {
      return SizedBox(height: math.min(height, 46), child: search);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: narrow
          ? Column(children: [search, const SizedBox(height: 6), sections])
          : Row(
              children: [
                Expanded(child: search),
                const SizedBox(width: 24),
                SizedBox(width: 700, child: sections),
              ],
            ),
    );
  }
}

/// 섹션 단추를 하나의 막대에 같은 폭으로 나란히 놓는다. 고른 칸만 짙게 칠한다.
class _SectionBar extends StatelessWidget {
  const _SectionBar({
    required this.stacked,
    required this.selected,
    required this.onSelect,
  });

  /// 좁은 화면에서는 아이콘 아래에, 넓은 화면에서는 아이콘 옆에 글자를 놓는다.
  final bool stacked;
  final PlaybackSection? selected;
  final ValueChanged<PlaybackSection> onSelect;

  /// 칸마다 (이름, 좁은 화면용 두 글자, 넓은 화면용). 글자 수를 맞춰 칸이 고르게 보이게 한다.
  static const _items = [
    (
      PlaybackSection.recommendations,
      Icons.auto_awesome_outlined,
      '추천',
      '추천',
      '추천',
    ),
    (PlaybackSection.explore, Icons.explore_outlined, '둘러보기', '탐색', '둘러보기'),
    (
      PlaybackSection.subscriptions,
      Icons.subscriptions_outlined,
      '구독',
      '구독',
      '구독',
    ),
    (
      PlaybackSection.favorites,
      Icons.star_outline,
      PlaybackLibrary.favorites,
      '즐찾',
      '즐겨찾기',
    ),
    (PlaybackSection.playlists, Icons.playlist_play, '재생목록', '목록', '재생목록'),
    (
      PlaybackSection.later,
      Icons.watch_later_outlined,
      PlaybackLibrary.later,
      '나중',
      '나중에',
    ),
    (PlaybackSection.history, Icons.history, '재생이력', '이력', '재생이력'),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final barRadius = BorderRadius.circular(12);
    final cellRadius = BorderRadius.circular(8);
    const barPadding = 4.0;
    const iconGap = 6.0;
    final iconSize = stacked ? 20.0 : 18.0;
    final style = Theme.of(context).textTheme.labelLarge!
        .copyWith(fontSize: stacked ? 13 : 14, letterSpacing: 0);

    return LayoutBuilder(
      builder: (context, box) {
        // 글자가 칸보다 넓으면 단추마다 따로가 아니라 모두 같은 크기로 줄인다.
        final cell = (box.maxWidth - barPadding * 2) / _items.length;
        final room = cell - 4 - (stacked ? 0 : iconSize + iconGap);
        final measure = TextPainter(
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        );
        var longest = 1.0;
        for (final (_, _, _, short, long) in _items) {
          measure
            ..text = TextSpan(text: stacked ? short : long, style: style)
            ..layout();
          longest = math.max(longest, measure.width);
        }
        measure.dispose();
        final fitted = style.copyWith(
          fontSize: style.fontSize! * math.min(1, room / longest),
        );

        Widget item(
          PlaybackSection value,
          IconData icon,
          String name,
          String title,
        ) {
          final on = value == selected;
          final label = Text(
            title,
            semanticsLabel: name,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
          );
          return Expanded(
            child: Semantics(
              selected: on,
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.symmetric(vertical: stacked ? 5 : 0),
                  minimumSize: Size(0, stacked ? 50 : 38),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: on ? colors.surface : colors.onSurface,
                  textStyle: fitted,
                  shape: RoundedRectangleBorder(borderRadius: cellRadius),
                  backgroundBuilder: on
                      ? pillBackground(
                          base: (colors, _) => colors.onSurface,
                          radius: cellRadius,
                        )
                      : null,
                ),
                onPressed: () => onSelect(value),
                child: Flex(
                  direction: stacked ? Axis.vertical : Axis.horizontal,
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: stacked ? 3 : iconGap,
                  children: [
                    Icon(icon, size: iconSize),
                    label,
                  ],
                ),
              ),
            ),
          );
        }

        return DecoratedBox(
          decoration: pillDecoration(colors, radius: barRadius),
          child: Material(
            type: MaterialType.transparency,
            child: Padding(
              padding: const EdgeInsets.all(barPadding),
              child: Row(
                children: [
                  for (final (value, icon, name, short, long) in _items)
                    item(value, icon, name, stacked ? short : long),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
