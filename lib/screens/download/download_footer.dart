import 'package:flutter/material.dart';

import '../../backend/backend.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../util/size_estimate.dart';
import '../../util/time_format.dart';
import '../../widgets/edit_media_icon.dart';
import '../../widgets/pill_button.dart';
import 'download_placeholders.dart';
import 'download_selection.dart';

/// 다운로드 탭 아래쪽: 진행률·결과·편집하기 단추, 저장 위치, 선택 요약(형식·예상 용량·길이), 대기열·다운로드 단추.
class DownloadFooter extends StatelessWidget {
  const DownloadFooter({
    super.key,
    required this.backend,
    required this.wide,
    required this.gutter,
    required this.info,
    required this.duration,
    required this.loading,
    required this.selection,
    required this.downloading,
    required this.fetching,
    required this.listMode,
    required this.progress,
    required this.result,
    required this.error,
    required this.saved,
    required this.savedVideo,
    required this.editController,
    required this.videoController,
    required this.onDownload,
    required this.onEnqueue,
    required this.onCancel,
  });

  final Backend backend;
  final bool wide;
  final double gutter;

  /// 조회가 끝난 영상(없으면 받기 단추를 막는다).
  final MediaInfo? info;

  /// 영상 길이(초). 조회 중이면 먼저 받은 간단 정보의 길이.
  final int duration;

  /// 영상 하나를 조회하는 중이다.
  final bool loading;
  final DownloadSelection selection;
  final bool downloading;
  final bool fetching;

  /// 재생목록·검색 결과 화면: 받기 단추가 목록 안에 있으므로 여기서는 뺀다.
  final bool listMode;

  final DownloadProgress? progress;
  final DownloadResult? result;
  final String? error;

  /// 방금 받은 음원·영상(편집 탭으로 넘길 수 있다).
  final SavedAudio? saved;
  final SavedAudio? savedVideo;
  final EditController editController;
  final EditController videoController;

  final VoidCallback onDownload;
  final VoidCallback onEnqueue;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final info = this.info;
    final sel = selection;
    final trimmed = sel.isTrimmed(duration);
    final bytes = info == null
        ? null
        : sel.kind == MediaKind.audio
        ? estimateAudioBytes(
            info,
            sel.audioFormat,
            fraction: sel.fraction(info.durationSeconds),
          )
        : estimateVideoBytes(
            info,
            sel.maxHeight,
            fraction: sel.fraction(info.durationSeconds),
          );
    final format = sel.kind == MediaKind.audio
        ? sel.audioFormat.toUpperCase()
        : 'MP4 ${sel.maxHeight == null ? '최고' : '${sel.maxHeight}p'}';
    final canSave = info != null && !downloading && !fetching;
    final button = FilledButton.icon(
      onPressed: canSave ? onDownload : null,
      icon: const Icon(Icons.download, size: 19),
      label: Text(
        downloading
            ? '다운로드 중…'
            : trimmed
            ? '구간 다운로드'
            : '다운로드',
      ),
    );
    final queueButton = PillButton(
      onPressed: canSave ? onEnqueue : null,
      tooltip: '대기열에 담기',
      icon: const Icon(Icons.playlist_add, size: 20),
      label: wide ? const Text('대기열에 담기') : null,
    );
    final summary = (info == null && !loading)
        ? null
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: wide
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              Text(
                loading
                    ? '$format · 용량 확인 중'
                    : bytes == null
                    ? format
                    : '$format · 약 ${formatBytes(bytes)}',
                maxLines: 2,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (duration > 0)
                Text(
                  trimmed
                      ? '선택 구간 · ${formatSeconds(sel.trimEnd - sel.trimStart)}'
                      : '전체 길이 · ${formatSeconds(duration)}',
                  style: theme.textTheme.labelSmall,
                )
              else if (loading)
                Text('길이 확인 중', style: theme.textTheme.labelSmall),
            ],
          );
    final location = SaveLocationRow(backend: backend, enabled: !downloading);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (downloading || result != null || error != null) ...[
                    _actionArea(),
                    const SizedBox(height: 10),
                  ],
                  if (wide)
                    Row(
                      children: [
                        Expanded(child: location),
                        if (summary != null) ...[
                          const SizedBox(width: 12),
                          Flexible(child: summary),
                        ],
                        if (!listMode) ...[
                          const SizedBox(width: 12),
                          queueButton,
                          const SizedBox(width: 8),
                          button,
                        ],
                      ],
                    )
                  else
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        location,
                        if (!listMode) const SizedBox(height: 8),
                        if (listMode)
                          const SizedBox.shrink()
                        else if (summary == null)
                          button
                        else
                          Row(
                            children: [
                              Expanded(child: summary),
                              const SizedBox(width: 8),
                              queueButton,
                              const SizedBox(width: 8),
                              button,
                            ],
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 진행률과 취소, 오류, 저장 결과와 "편집하기" 단추.
  Widget _actionArea() {
    final p = progress;
    final result = this.result;
    final error = this.error;
    final saved = this.saved;
    final savedVideo = this.savedVideo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (downloading) ...[
          LinearProgressIndicator(value: p?.percent),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  p == null
                      ? ''
                      : p.percent != null
                      ? '${p.stage} ${(p.percent! * 100).toStringAsFixed(0)}%'
                      : p.stage,
                ),
              ),
              PillButton(
                onPressed: onCancel,
                label: const Text('취소'),
                accent: true,
              ),
            ],
          ),
        ],
        if (error != null) ErrorText(error),
        if (result != null) _ResultCard(backend: backend, result: result),
        if (saved != null && !downloading)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: PillButton(
              onPressed: () => editController.open(saved),
              icon: const EditMediaIcon.audio(),
              label: const Text('편집하기 (듣고 구간 자르기)'),
            ),
          ),
        if (savedVideo != null && !downloading)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: PillButton(
              onPressed: () => videoController.open(savedVideo),
              icon: const EditMediaIcon.video(),
              label: const Text('영상 편집하기 (보면서 구간 자르기)'),
            ),
          ),
      ],
    );
  }
}

/// "저장 완료" 카드(Windows 는 폴더 열기 단추).
class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.backend, required this.result});

  final Backend backend;
  final DownloadResult result;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.check_circle),
        title: const Text('저장 완료'),
        subtitle: Tooltip(
          message: result.location,
          child: SelectableText(result.location, maxLines: 2),
        ),
        trailing: (!backend.canReveal || result.filePath == null)
            ? null
            : PillButton(
                onPressed: () => backend.reveal(result),
                label: const Text('폴더 열기'),
                accent: true,
              ),
      ),
    );
  }
}

/// 저장 위치와 "변경" 단추(폴더를 고를 수 있는 기기만).
class SaveLocationRow extends StatefulWidget {
  const SaveLocationRow({
    super.key,
    required this.backend,
    required this.enabled,
  });

  final Backend backend;
  final bool enabled;

  @override
  State<SaveLocationRow> createState() => _SaveLocationRowState();
}

class _SaveLocationRowState extends State<SaveLocationRow> {
  Future<void> _choose() async {
    await widget.backend.chooseFolder();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.backend;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(Icons.folder_outlined, size: 18, color: colors.primary),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '저장 위치',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              Text(
                b.saveLocationLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium,
              ),
            ],
          ),
        ),
        if (b.canChooseFolder)
          PillButton(
            onPressed: widget.enabled ? _choose : null,
            label: const Text('변경'),
            accent: true,
          ),
      ],
    );
  }
}
