import '../../models.dart';

/// 다운로드 탭에서 지금 고른 저장 옵션(형식·화질·구간·음량). 바꿀 때는 [copyWith] 로 새로 만든다.
class DownloadSelection {
  const DownloadSelection({
    this.kind = MediaKind.audio,
    required this.audioFormat,
    required this.maxHeight,
    this.trimOn = false,
    this.trimStart = 0,
    this.trimEnd = 0,
    this.gain = const AudioGain.none(),
  });

  final MediaKind kind;
  final String audioFormat;

  /// null 이면 가장 높은 화질.
  final int? maxHeight;

  /// 구간 자르기를 펼쳤는가(펼침 = 구간만 저장).
  final bool trimOn;
  final int trimStart;
  final int trimEnd;
  final AudioGain gain;

  /// 길이가 [duration] 초인 영상에서 구간만 저장하는가. 길이를 모르거나 1초 이하면 자를 수 없다.
  bool isTrimmed(int duration) => trimOn && duration > 1;

  /// 전체 길이 중 저장할 비율(예상 용량 계산용).
  double fraction(int duration) =>
      isTrimmed(duration) ? (trimEnd - trimStart) / duration : 1.0;

  /// 다운로드·대기열에 넘길 옵션. 음량은 음원일 때만 적용한다.
  DownloadOptions toOptions(int duration) {
    final trim = trimOn && duration > 0;
    return DownloadOptions(
      kind: kind,
      audioFormat: audioFormat,
      maxHeight: maxHeight,
      trimStart: trim ? trimStart : null,
      trimEnd: trim ? trimEnd : null,
      gain: kind == MediaKind.audio ? gain : const AudioGain.none(),
    );
  }

  static const _keep = Object();

  /// [maxHeight] 는 null(최고 화질)도 값이라, 넘기지 않으면 그대로 둔다.
  DownloadSelection copyWith({
    MediaKind? kind,
    String? audioFormat,
    Object? maxHeight = _keep,
    bool? trimOn,
    int? trimStart,
    int? trimEnd,
    AudioGain? gain,
  }) => DownloadSelection(
    kind: kind ?? this.kind,
    audioFormat: audioFormat ?? this.audioFormat,
    maxHeight: identical(maxHeight, _keep) ? this.maxHeight : maxHeight as int?,
    trimOn: trimOn ?? this.trimOn,
    trimStart: trimStart ?? this.trimStart,
    trimEnd: trimEnd ?? this.trimEnd,
    gain: gain ?? this.gain,
  );
}
