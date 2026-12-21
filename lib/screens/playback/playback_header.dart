import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../state/playback_library.dart';

/// 재생 탭 아래쪽 목록에 무엇을 보여 줄지.
enum PlaybackSection {
  browse,
  recommendations,
  subscriptions,
  favorites,
  later,
  playlists,
}

/// 재생 탭 위쪽: 검색칸과 섹션 단추(둘러보기·추천·구독·즐겨찾기·재생목록·나중에 볼 영상).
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
    required this.browseLabel,
    required this.onSelect,
  });

  final double width;
  final double height;
  final TextEditingController query;
  final VoidCallback onSearch;

  /// 지금 고른 섹션. 채널을 보는 중이면([channelOpen]) 어느 단추도 선택되지 않는다.
  final PlaybackSection section;
  final bool channelOpen;

  /// 둘러보기 단추 글자(검색 중이면 "검색 결과").
  final String browseLabel;
  final ValueChanged<PlaybackSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final narrow = width < 1120;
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
    Widget button(PlaybackSection value, IconData icon, String title) {
      final selected = !channelOpen && value == section;
      final fg = selected ? colors.surface : colors.onSurface;
      if (width < 720) {
        return Expanded(
          flex: switch (value) {
            PlaybackSection.later => 6,
            PlaybackSection.recommendations ||
            PlaybackSection.subscriptions => 3,
            _ => 5,
          },
          child: TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              foregroundColor: fg,
              backgroundColor: selected ? colors.onSurface : null,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => onSelect(value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18),
                const SizedBox(height: 3),
                FittedBox(
                  child: Text(title, style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
        );
      }
      return TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: fg,
          backgroundColor: selected
              ? colors.onSurface
              : colors.surfaceContainerHighest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          minimumSize: const Size(36, 38),
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        onPressed: () => onSelect(value),
        icon: Icon(icon, size: 18),
        label: Text(title),
      );
    }

    final buttons = [
      button(PlaybackSection.browse, Icons.explore_outlined, browseLabel),
      button(
        PlaybackSection.recommendations,
        Icons.auto_awesome_outlined,
        '추천',
      ),
      button(PlaybackSection.subscriptions, Icons.subscriptions_outlined, '구독'),
      button(
        PlaybackSection.favorites,
        Icons.star_outline,
        PlaybackLibrary.favorites,
      ),
      button(PlaybackSection.playlists, Icons.playlist_play, '재생목록'),
      button(
        PlaybackSection.later,
        Icons.watch_later_outlined,
        PlaybackLibrary.later,
      ),
    ];
    final sections = width < 720
        ? Row(children: buttons)
        : Wrap(spacing: 6, children: buttons);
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
                sections,
              ],
            ),
    );
  }
}
