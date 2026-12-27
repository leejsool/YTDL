/// 구간 자르기 미리보기에 쓰는 자료를 yt-dlp 가 준 포맷 목록에서 뽑는다.
///  - 스토리보드: 유튜브가 영상 전체를 일정 간격(약 5초)으로 찍어 놓은 작은 장면 모음 그림.
///  - 소리 주소: 영상 전체를 받지 않고 원하는 위치부터 바로 들어 볼 수 있는 소리 전용 스트림.
library;

import 'dart:math' as math;

/// 스토리보드 그림 한 장(여러 장면이 격자로 모여 있다) 안에서 장면 하나의 위치.
class StoryboardFrame {
  const StoryboardFrame({
    required this.url,
    required this.column,
    required this.row,
    required this.columns,
    required this.rows,
  });

  final String url;

  /// 이 장면의 칸 위치(0부터).
  final int column;
  final int row;

  /// 이 그림 한 장에 실제로 들어 있는 칸 수. 마지막 그림은 잘려 있어서 위쪽 설정값보다 작을 수 있다.
  final int columns;
  final int rows;
}

class Storyboard {
  const Storyboard({
    required this.urls,
    required this.frameWidth,
    required this.frameHeight,
    required this.columns,
    required this.rows,
    required this.fps,
    required this.totalFrames,
  });

  /// 그림 한 장씩의 주소(시간 순서).
  final List<String> urls;
  final int frameWidth;
  final int frameHeight;
  final int columns;
  final int rows;

  /// 초당 장면 수(약 0.2 = 5초마다 한 장면).
  final double fps;
  final int totalFrames;

  int get framesPerSheet => columns * rows;
  double get aspectRatio => frameWidth / frameHeight;

  /// 장면 사이 간격(초).
  double get intervalSeconds => fps > 0 ? 1 / fps : 0;

  /// [seconds] 시각의 장면.
  StoryboardFrame frameAt(double seconds) {
    final k = (seconds * fps).floor().clamp(0, totalFrames - 1);
    final sheet = math.min(k ~/ framesPerSheet, urls.length - 1);
    final within = k - sheet * framesPerSheet;
    final inSheet = math.min(framesPerSheet, totalFrames - sheet * framesPerSheet);
    return StoryboardFrame(
      url: urls[sheet],
      column: within % columns,
      row: within ~/ columns,
      columns: math.min(columns, inSheet),
      rows: (inSheet / columns).ceil(),
    );
  }

  /// yt-dlp 의 `formats` 에서 스토리보드(프로토콜 mhtml)를 찾는다. 없으면 null.
  /// 화면에 크게 보여도 흐리지 않도록 가로 320 이상 중 가장 작은 것을 고른다. 없으면 가장 큰 것.
  /// (그림은 보이는 장면의 것만 그때그때 내려받는다.)
  static Storyboard? fromFormats(List<dynamic>? formats, int durationSeconds) {
    if (formats == null) return null;
    final boards = <Map<String, dynamic>>[
      for (final f in formats)
        if (f is Map<String, dynamic> &&
            f['protocol'] == 'mhtml' &&
            f['fragments'] is List &&
            (f['fragments'] as List).isNotEmpty &&
            (f['columns'] as num? ?? 0) > 0 &&
            (f['rows'] as num? ?? 0) > 0 &&
            (f['fps'] as num? ?? 0) > 0 &&
            (f['width'] as num? ?? 0) > 0 &&
            (f['height'] as num? ?? 0) > 0)
          f,
    ]..sort((a, b) => (a['width'] as num).compareTo(b['width'] as num));
    if (boards.isEmpty) return null;
    final f = boards.firstWhere(
      (b) => (b['width'] as num) >= 320,
      orElse: () => boards.last,
    );

    final fragments = (f['fragments'] as List).whereType<Map<String, dynamic>>().toList();
    final urls = [for (final x in fragments) (x['url'] ?? '').toString()];
    if (urls.isEmpty || urls.any((u) => u.isEmpty)) return null;
    final fps = (f['fps'] as num).toDouble();
    final seconds = fragments.fold<double>(
      0,
      (sum, x) => sum + ((x['duration'] as num?)?.toDouble() ?? 0),
    );
    final total = ((seconds > 0 ? seconds : durationSeconds) * fps).round();
    if (total <= 0) return null;
    return Storyboard(
      urls: urls,
      frameWidth: (f['width'] as num).round(),
      frameHeight: (f['height'] as num).round(),
      columns: (f['columns'] as num).round(),
      rows: (f['rows'] as num).round(),
      fps: fps,
      totalFrames: total,
    );
  }
}

/// 미리듣기에 쓸 소리 전용 스트림 주소. 없으면 null.
/// 어느 기기에서나 재생되는 AAC(m4a)를 먼저 고르고, 없으면 다른 소리 전용 스트림을 쓴다.
/// 조각 목록(m3u8/dash)이나 자동 음량 보정(-drc) 버전은 쓰지 않는다.
///
/// 여러 언어 더빙이 있는 영상은 yt-dlp 가 실제 다운로드에 고르는 소리([requestedFormats] 의 소리 전용 항목,
/// 보통 원래 언어)를 그대로 쓴다. 그래야 미리듣기와 저장되는 소리가 같다.
String? pickPreviewAudioUrl(List<dynamic>? formats, [List<dynamic>? requestedFormats]) {
  if (requestedFormats != null) {
    for (final f in requestedFormats) {
      if (f is Map<String, dynamic> &&
          (f['vcodec'] == null || f['vcodec'] == 'none') &&
          f['acodec'] != null &&
          f['acodec'] != 'none' &&
          (f['protocol'] == 'https') &&
          (f['url'] ?? '').toString().isNotEmpty) {
        return f['url'].toString();
      }
    }
  }
  if (formats == null) return null;
  final candidates = <Map<String, dynamic>>[
    for (final f in formats)
      if (f is Map<String, dynamic> &&
          f['protocol'] == 'https' &&
          (f['url'] ?? '').toString().isNotEmpty &&
          (f['vcodec'] == null || f['vcodec'] == 'none') &&
          f['acodec'] != null &&
          f['acodec'] != 'none' &&
          !(f['format_id'] ?? '').toString().contains('drc'))
        f,
  ];
  if (candidates.isEmpty) return null;
  int rank(Map<String, dynamic> f) {
    final codec = (f['acodec'] ?? '').toString();
    if (codec == 'mp4a.40.2') return 0;
    if (codec.startsWith('mp4a')) return 1;
    return 2;
  }

  candidates.sort((a, b) {
    // 더빙(번역) 소리보다 원래 언어 소리를 먼저.
    double lang(Map<String, dynamic> f) => (f['language_preference'] as num?)?.toDouble() ?? -1;
    final l = lang(b).compareTo(lang(a));
    if (l != 0) return l;
    final r = rank(a).compareTo(rank(b));
    if (r != 0) return r;
    // 같은 종류면 가벼운 쪽(비트레이트가 낮은 쪽)이 먼저 열린다.
    return ((a['abr'] as num?) ?? 1e9).compareTo((b['abr'] as num?) ?? 1e9);
  });
  return candidates.first['url'].toString();
}

/// 재시도할 때 더빙 언어가 바뀌지 않게 처음 선택한 트랙과 같은 언어로 한정한다.
String? pickAlternateAudioUrl(List<dynamic>? formats, String? primary) {
  if (primary == null || formats == null) return null;
  final tracks = formats.whereType<Map<String, dynamic>>();
  final selected = tracks.where((f) => f['url'] == primary).firstOrNull;
  if (selected == null) return null;
  final others = tracks.where((f) =>
      f['url'] != primary && f['language'] == selected['language']).toList();
  return pickAudioUrlByCodec(others, 'mp4a') ?? pickAudioUrlByCodec(others, 'opus');
}

/// [codec] ('mp4a' 또는 'opus') 로 된 소리 전용 스트림 중 가장 좋은 것의 주소. 없으면 null.
/// 그 형식으로 저장할 때 다시 인코딩하지 않고 그대로 담으려고 쓴다(빠르고 음질 손실이 없다).
/// 원래 언어 소리를 먼저, 그 안에서는 비트레이트가 높은 쪽을 고른다(yt-dlp 의 bestaudio 와 같은 기준).
String? pickAudioUrlByCodec(List<dynamic>? formats, String codec) {
  if (formats == null) return null;
  Map<String, dynamic>? best;
  double lang(Map<String, dynamic> f) => (f['language_preference'] as num?)?.toDouble() ?? -1;
  double rate(Map<String, dynamic> f) => ((f['abr'] ?? f['tbr']) as num?)?.toDouble() ?? 0;
  for (final f in formats) {
    if (f is! Map<String, dynamic> ||
        f['protocol'] != 'https' ||
        (f['url'] ?? '').toString().isEmpty ||
        !(f['vcodec'] == null || f['vcodec'] == 'none') ||
        !(f['acodec'] ?? '').toString().startsWith(codec) ||
        (f['format_id'] ?? '').toString().contains('drc')) {
      continue;
    }
    if (best == null ||
        lang(f) > lang(best) ||
        (lang(f) == lang(best) && rate(f) > rate(best))) {
      best = f;
    }
  }
  return best?['url'].toString();
}

/// 두 주소가 같은 파일인지. 유튜브는 조회할 때마다 다른 주소를 주지만 형식 번호·크기·만든 시각이 같으면
/// 내용이 한 바이트도 다르지 않아서, 읽던 자리부터 다른 주소로 이어 받을 수 있다.
bool isSameStream(String a, String b) {
  final x = Uri.parse(a).queryParameters, y = Uri.parse(b).queryParameters;
  return x['clen'] != null && ['itag', 'clen', 'lmt'].every((key) => x[key] == y[key]);
}

/// yt-dlp 의 `formats` 에 적힌, 주소가 열리는 시각(가장 늦은 것). 바로 열리면 null.
DateTime? streamsAvailableAt(List<dynamic>? formats) {
  final times = [
    for (final f in formats ?? const [])
      if (f is Map && f['available_at'] is num) f['available_at'] as num,
  ];
  if (times.isEmpty) return null;
  return DateTime.fromMillisecondsSinceEpoch((times.reduce(math.max) * 1000).round());
}

/// 앱 안에서 바로 볼 때 쓰는 영상 전용 스트림 하나(소리는 따로 붙인다).
class VideoStream {
  const VideoStream({
    required this.url,
    required this.height,
    required this.vcodec,
    this.width,
    this.fps,
  });

  final String url;
  final int height;
  final int? width;
  final String vcodec;
  final double? fps;

  /// 어느 기기에서나 하드웨어로 푸는 H.264 를 먼저, 다음 VP9, AV1 은 마지막(오래된 폰은 버벅인다).
  int get codecRank {
    if (vcodec.startsWith('avc1')) return 0;
    if (vcodec.startsWith('vp9') || vcodec.startsWith('vp09')) return 1;
    return 2;
  }

  /// yt-dlp 의 `formats` 에서 소리 없는 영상 스트림(일반 https, 주소가 있는 것)만 뽑는다.
  static List<VideoStream> fromFormats(List<dynamic>? formats) => [
    for (final f in formats ?? const [])
      if (f is Map<String, dynamic> &&
          f['protocol'] == 'https' &&
          (f['url'] ?? '').toString().isNotEmpty &&
          (f['height'] as num? ?? 0) > 0 &&
          f['vcodec'] != null &&
          f['vcodec'] != 'none' &&
          (f['acodec'] == null || f['acodec'] == 'none'))
        VideoStream(
          url: f['url'].toString(),
          height: (f['height'] as num).round(),
          width: (f['width'] as num?)?.round(),
          vcodec: f['vcodec'].toString(),
          fps: (f['fps'] as num?)?.toDouble(),
        ),
  ];
}

/// 바로 보기에 쓸 영상 스트림: [maxHeight] 이하에서 가장 높은 화질, 같은 화질이면 잘 풀리는 코덱.
/// [maxHeight] 이하가 하나도 없으면 가장 낮은 화질을 고른다. 스트림이 없으면 null.
VideoStream? pickPlaybackVideo(List<VideoStream> streams, int maxHeight) {
  if (streams.isEmpty) return null;
  int byQuality(VideoStream a, VideoStream b) {
    final h = b.height.compareTo(a.height);
    if (h != 0) return h;
    final c = a.codecRank.compareTo(b.codecRank);
    if (c != 0) return c;
    return (b.fps ?? 0).compareTo(a.fps ?? 0);
  }

  // AV1 만 있는 화질보다 한 단계 낮아도 H.264/VP9 를 고른다(AV1 은 대안이 없을 때만).
  final usable = [for (final s in streams) if (s.codecRank < 2) s];
  final pool = usable.isNotEmpty ? usable : streams;
  final fit = [for (final s in pool) if (s.height <= maxHeight) s]..sort(byQuality);
  if (fit.isNotEmpty) return fit.first;
  return ([...pool]..sort((a, b) => a.height.compareTo(b.height))).first;
}

/// 앱에서 바로 볼 때 처음 고르는 화질. 폰은 데이터·배터리를 생각해 720p, 태블릿과 PC 는 1080p.
/// [shortestSide] 는 기기 화면의 짧은 쪽(dp). Android 는 600dp 부터 태블릿으로 본다.
int autoPlaybackHeight({required bool android, required double shortestSide}) =>
    android && shortestSide < 600 ? 720 : 1080;

/// 화질 선택 메뉴에 보여 줄 높이 목록(높은 순, 중복 없음). AV1 만 있는 높이는 빼되 다른 게 없으면 넣는다.
List<int> playbackHeights(List<VideoStream> streams) {
  final usable = [for (final s in streams) if (s.codecRank < 2) s];
  final pool = usable.isNotEmpty ? usable : streams;
  return ({for (final s in pool) s.height}.toList()..sort((a, b) => b.compareTo(a)));
}
