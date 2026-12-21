import 'dart:async';

import 'package:flutter/material.dart';

import '../../backend/backend.dart';
import '../../models.dart';
import '../../state/settings.dart';
import '../../util/preview_renderer.dart';
import '../../util/size_estimate.dart';
import '../../util/time_format.dart';
import '../../widgets/edit_media_icon.dart';
import '../../widgets/gain_selector.dart';
import '../../widgets/range_preview.dart';
import '../../widgets/sliding_choice.dart';
import '../../widgets/trim_selector.dart';
import 'download_selection.dart';

/// "저장 옵션" 카드: 음원/영상, 형식·화질(예상 용량), 구간 자르기와 미리듣기, 음량 조절.
/// 고른 값은 [selection] 으로 받아 그리고, 바꿀 때는 [onUpdate] 에 바꾸는 방법을 넘긴다.
/// (새 값이 아니라 바꾸는 방법을 넘겨서, 한 프레임에 여러 번 바뀌어도 앞의 변경을 덮어쓰지 않는다.)
class DownloadOptionsCard extends StatelessWidget {
  const DownloadOptionsCard({
    super.key,
    required this.info,
    required this.selection,
    required this.onUpdate,
    required this.backend,
    required this.preview,
    this.loading = false,
    this.busy = false,
  });

  final MediaInfo info;
  final DownloadSelection selection;
  final void Function(DownloadSelection Function(DownloadSelection) change)
  onUpdate;
  final Backend backend;
  final PreviewRenderer preview;

  /// 상세 정보를 받는 중: 형식·화질은 고를 수 있지만 값이 필요한 조작부는 흐리게 막는다.
  final bool loading;

  /// 다운로드 중: 모든 선택을 막는다.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final sel = selection;
    final duration = info.durationSeconds;
    final canTrim = duration > 1;
    final trimmed = sel.isTrimmed(duration);
    final fraction = sel.fraction(duration);
    final audioUrl = info.audioUrlFor(sel.audioFormat);
    String size(int? bytes) => loading
        ? '계산 중'
        : bytes == null
        ? '—'
        : '약 ${formatBytes(bytes)}';
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final sectionDivider = Border(
      top: BorderSide(color: colors.outlineVariant),
    );
    // 조회 중에는 값이 필요한 조작부만 흐리게 하고 누를 수 없게 한다(펼치기 줄은 눌러도 된다).
    Widget dim(Widget w) =>
        loading ? IgnorePointer(child: Opacity(opacity: .45, child: w)) : w;
    final trimBox = BoxDecoration(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(11),
      border: Border.all(color: colors.outlineVariant),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(13, 13, 13, 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '저장 옵션',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            SegmentedButton<MediaKind>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                backgroundColor: colors.surfaceContainerHighest,
                selectedBackgroundColor: colors.secondaryContainer,
                selectedForegroundColor: colors.primary,
                side: BorderSide(color: colors.outlineVariant),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              segments: const [
                ButtonSegment(
                  value: MediaKind.audio,
                  icon: Icon(Icons.headphones, size: 17),
                  label: Text('음원'),
                ),
                ButtonSegment(
                  value: MediaKind.video,
                  icon: EditMediaIcon.video(size: 17),
                  label: Text('영상'),
                ),
              ],
              selected: {sel.kind},
              onSelectionChanged: busy
                  ? null
                  : (s) => onUpdate((c) => c.copyWith(kind: s.first)),
            ),
            const SizedBox(height: 12),
            if (sel.kind == MediaKind.audio)
              SlidingChoice<String>(
                values: AppSettings.audioFormats,
                value: sel.audioFormat,
                labelBuilder: (format) => format.toUpperCase(),
                detailBuilder: (format) =>
                    size(estimateAudioBytes(info, format, fraction: fraction)),
                onChanged: busy
                    ? null
                    : (format) =>
                          onUpdate((c) => c.copyWith(audioFormat: format)),
              )
            else
              SlidingChoice<int?>(
                values: AppSettings.videoHeights,
                value: sel.maxHeight,
                labelBuilder: (height) => height == null ? '최고' : '${height}p',
                detailBuilder: (height) =>
                    size(estimateVideoBytes(info, height, fraction: fraction)),
                onChanged: busy
                    ? null
                    : (height) =>
                          onUpdate((c) => c.copyWith(maxHeight: height)),
              ),
            const SizedBox(height: 10),
            ExpansionTile(
              // 접혀 있으면 처음부터 끝까지, 펼치면 구간만 저장한다(펼침 = 구간 자르기 켜짐).
              key: ValueKey('trim-${info.url}'),
              initiallyExpanded: sel.trimOn,
              enabled: (canTrim || loading) && !busy,
              onExpansionChanged: (open) {
                onUpdate((c) => c.copyWith(trimOn: open));
                // 구간 자르기를 펼치면 미리듣기에 쓸 소리를 미리 받아 둔다(너무 긴 영상은 제외).
                if (open && !loading && canTrim && duration <= 1800) {
                  unawaited(preview.prefetch(info.url, audioUrl: audioUrl));
                }
              },
              dense: true,
              tilePadding: EdgeInsets.zero,
              shape: sectionDivider,
              collapsedShape: sectionDivider,
              leading: Icon(Icons.content_cut, size: 17, color: colors.primary),
              title: const Text('구간 자르기'),
              subtitle: loading && !canTrim
                  ? const Text('영상 길이를 확인하는 중…')
                  : !canTrim
                  ? const Text('길이를 알 수 없는 영상은 자를 수 없습니다.')
                  : trimmed
                  ? Text(
                      '${formatSeconds(sel.trimStart)}–${formatSeconds(sel.trimEnd)}',
                    )
                  : const Text('필요한 부분만 저장하려면 펼치세요'),
              childrenPadding: const EdgeInsets.only(bottom: 12),
              children: [
                if (loading && !canTrim)
                  IgnorePointer(
                    child: Opacity(
                      opacity: .45,
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: trimBox,
                        child: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TrimSelectorSkeleton(),
                            RangePreviewSkeleton(),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (trimmed)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: trimBox,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TrimSelector(
                          duration: duration,
                          start: sel.trimStart,
                          end: sel.trimEnd,
                          enabled: !busy,
                          onChanged: (s, e) => onUpdate(
                            (c) => c.copyWith(trimStart: s, trimEnd: e),
                          ),
                        ),
                        if (loading)
                          const Text('상세 조회가 끝나면 미리 들을 수 있어요.')
                        else
                          RangePreview(
                            // 다른 영상을 조회하면 미리듣기 플레이어도 새로 만든다.
                            key: ValueKey(info.url),
                            start: sel.trimStart,
                            end: sel.trimEnd,
                            storyboard: info.storyboard,
                            render: (s, e) => preview.render(
                              info.url,
                              s,
                              e,
                              sel.gain,
                              audioUrl: audioUrl,
                            ),
                            enabled: !busy,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
            if (sel.kind == MediaKind.audio)
              ExpansionTile(
                initiallyExpanded: false,
                maintainState: true,
                dense: true,
                tilePadding: EdgeInsets.zero,
                shape: sectionDivider,
                collapsedShape: sectionDivider,
                leading: Icon(
                  Icons.volume_up_outlined,
                  size: 17,
                  color: colors.primary,
                ),
                title: const Text('음량 조절'),
                childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                children: [
                  dim(
                    GainSelector(
                      value: sel.gain,
                      enabled: !busy,
                      onPreview: () {
                        // 음량을 비교해 듣기 좋게, 선택한 곳(또는 곡 앞쪽 30% 지점)에서 15초만 들려 준다.
                        final s0 = trimmed ? sel.trimStart : 0;
                        final e0 = trimmed ? sel.trimEnd : duration;
                        final s1 = e0 - s0 > 30
                            ? s0 + ((e0 - s0) * 0.3).floor()
                            : s0;
                        final e1 = e0 - s1 > 15 ? s1 + 15 : e0;
                        return preview.render(
                          info.url,
                          s1,
                          e1,
                          sel.gain,
                          audioUrl: audioUrl,
                        );
                      },
                      analysisSource: (
                        info.url,
                        trimmed ? sel.trimStart : null,
                        trimmed ? sel.trimEnd : null,
                      ),
                      onAuto: (token) async {
                        // 소리를 한 번에 받아 두면(보통 1초 안팎) yt-dlp 로 다시 받는 것보다 분석이 훨씬 빠르다.
                        // 너무 긴 영상은 전체를 받는 게 낭비라 기존 방식(필요한 구간만 yt-dlp 로)을 쓴다.
                        if (duration <= 1800) {
                          await preview.prefetch(info.url, audioUrl: audioUrl);
                        }
                        return backend.measureGain(
                          info.url,
                          token,
                          remote: true,
                          startSec: trimmed ? sel.trimStart.toDouble() : null,
                          endSec: trimmed ? sel.trimEnd.toDouble() : null,
                        );
                      },
                      onChanged: (g) => onUpdate((c) => c.copyWith(gain: g)),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
