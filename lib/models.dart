/// 앱 전체에서 쓰는 데이터 모델.
library;

import 'util/preview_media.dart';
import 'util/video_metadata.dart';
import 'util/youtube_url.dart';

enum MediaKind { audio, video }

/// yt-dlp 가 알려 주는 스트림(포맷) 하나. 예상 용량 계산에만 쓴다.
class FormatInfo {
  const FormatInfo({
    this.id = '',
    this.height,
    this.vcodec = 'none',
    this.acodec = 'none',
    this.tbr,
    this.filesize,
    this.audioChannels,
  });

  final String id;
  final int? height;
  final String vcodec;
  final String acodec;

  /// 총 비트레이트(kbps)
  final double? tbr;

  /// 바이트. filesize 가 없으면 filesize_approx.
  final int? filesize;
  final int? audioChannels;

  bool get hasVideo => vcodec != 'none' && vcodec.isNotEmpty;
  bool get hasAudio => acodec != 'none' && acodec.isNotEmpty;

  factory FormatInfo.fromJson(Map<String, dynamic> j) {
    String codec(Object? v) => (v == null || v == '') ? 'none' : v.toString();
    return FormatInfo(
      id: (j['format_id'] ?? '').toString(),
      height: (j['height'] as num?)?.round(),
      vcodec: codec(j['vcodec']),
      acodec: codec(j['acodec']),
      tbr: (j['tbr'] as num?)?.toDouble(),
      filesize: ((j['filesize'] ?? j['filesize_approx']) as num?)?.round(),
      audioChannels: (j['audio_channels'] as num?)?.round(),
    );
  }
}

class MediaInfo {
  MediaInfo({
    this.channelId,
    this.channelIcon,
    required this.id,
    required this.title,
    required this.uploader,
    required this.url,
    required this.durationSeconds,
    this.thumbnail,
    this.formats = const [],
    this.storyboard,
    this.previewAudioUrl,
    this.alternateAudioUrl,
    this.m4aAudioUrl,
    this.opusAudioUrl,
    this.videoStreams = const [],
    this.uploadDate,
    this.publishedAt,
    this.viewCount,
    this.availableAt,
    this.rawJson,
    DateTime? fetchedAt,
  }) : fetchedAt = fetchedAt ?? DateTime.now();

  final String id;
  final String title;
  final String uploader;
  final String? channelId;
  final String? channelIcon;
  final String url;
  final int durationSeconds;
  final String? thumbnail;
  final List<FormatInfo> formats;

  /// 구간 자르기 미리보기용 장면 모음(없으면 장면 미리보기를 숨긴다).
  final Storyboard? storyboard;

  /// 구간 미리듣기용 소리 전용 스트림 주소(없으면 미리듣기를 숨긴다). 몇 시간 뒤에는 만료된다.
  final String? previewAudioUrl;

  /// 재생 중 소리 연결이 실패할 때만 쓰는 같은 언어의 다른 스트림.
  final String? alternateAudioUrl;

  /// 재인코딩 없이 그대로 m4a / opus 로 저장할 수 있는 소리 스트림 주소(없으면 null).
  final String? m4aAudioUrl;
  final String? opusAudioUrl;

  /// 앱 안에서 바로 볼 때 쓰는 영상 전용 스트림들(소리는 [previewAudioUrl] 을 따로 붙인다). 몇 시간 뒤 만료된다.
  final List<VideoStream> videoStreams;

  /// 앱 안에서 재생할 수 있는지(영상 스트림과 소리 스트림이 둘 다 있어야 한다).
  bool get canPlay => videoStreams.isNotEmpty && previewAudioUrl != null;

  /// 스트림 주소가 열리는 시각. 유튜브가 광고 길이(5초 안팎)만큼 지나야 열리는 주소를 줄 때가 있고, 그 전에는 403 이다.
  final DateTime? availableAt;

  /// 이 정보에서 [url] 과 같은 파일(화질·언어까지 같은 스트림)을 가리키는 주소. 없으면 null.
  String? addressLike(String url) => [
    for (final v in videoStreams) v.url,
    ?previewAudioUrl,
    ?alternateAudioUrl,
    ?m4aAudioUrl,
    ?opusAudioUrl,
  ].where((other) => isSameStream(url, other)).firstOrNull;

  /// 올린 날짜(YYYYMMDD). 저장하는 파일의 태그에 적는다.
  final String? uploadDate;
  final DateTime? publishedAt;
  final int? viewCount;

  /// [format] (mp3 | m4a | opus) 으로 저장할 때 받을 소리 스트림 주소.
  /// 같은 코덱의 스트림이 있으면 그걸 골라 다시 인코딩하지 않게 하고, 없으면 가장 좋은 소리를 쓴다.
  String? audioUrlFor(String format) => switch (format) {
    'm4a' => m4aAudioUrl ?? previewAudioUrl,
    'opus' => opusAudioUrl ?? previewAudioUrl,
    _ => previewAudioUrl,
  };

  /// yt-dlp 가 준 JSON 원문과 받은 시각. 다운로드할 때 yt-dlp 가 같은 분석을 처음부터 다시 하지 않도록
  /// 이걸 넘겨 준다(`--load-info-json`, 다운로드 한 번에 약 3초 절약).
  final String? rawJson;
  final DateTime fetchedAt;

  /// 스트림 주소는 몇 시간 뒤 만료된다. 넉넉히 2시간 안일 때만 다시 쓴다.
  static const _reuseWindow = Duration(hours: 2);

  /// 다운로드에 다시 쓸 수 있는 JSON. 없거나 오래됐으면 null(그러면 yt-dlp 가 새로 분석한다).
  String? get reusableJson => rawJson != null && isFresh ? rawJson : null;

  /// 조회한 지 얼마 안 돼서 스트림 주소를 아직 쓸 수 있는지.
  bool get isFresh => DateTime.now().difference(fetchedAt) < _reuseWindow;

  factory MediaInfo.fromJson(
    Map<String, dynamic> j,
    String url, {
    String? raw,
  }) {
    final rawFormats = j['formats'] as List?;
    final duration = (j['duration'] as num?)?.round() ?? 0;
    final audio = pickPreviewAudioUrl(rawFormats, j['requested_formats'] as List?);
    return MediaInfo(
      rawJson: raw,
      storyboard: Storyboard.fromFormats(rawFormats, duration),
      previewAudioUrl: audio,
      alternateAudioUrl: pickAlternateAudioUrl(rawFormats, audio),
      m4aAudioUrl: pickAudioUrlByCodec(rawFormats, 'mp4a'),
      opusAudioUrl: pickAudioUrlByCodec(rawFormats, 'opus'),
      videoStreams: VideoStream.fromFormats(rawFormats),
      uploadDate: j['upload_date'] as String?,
      publishedAt: videoPublishedAt(j),
      viewCount: (j['view_count'] as num?)?.round(),
      availableAt: streamsAvailableAt(rawFormats),
      id: (j['id'] ?? '').toString(),
      title: (j['title'] ?? '(제목 없음)').toString(),
      uploader: (j['uploader'] ?? j['channel'] ?? '').toString(),
      channelId: youtubeChannelId(j['channel_id']),
      url: url,
      durationSeconds: (j['duration'] as num?)?.round() ?? 0,
      thumbnail: j['thumbnail'] as String?,
      formats: [
        for (final f in (j['formats'] as List? ?? const []))
          if (f is Map<String, dynamic> && f['protocol'] != 'mhtml') FormatInfo.fromJson(f),
      ],
    );
  }
}

typedef YoutubeChannel = ({String id, String name});

/// 재생목록 안의 영상 하나(목록에서 읽은 가벼운 정보). 길이를 모를 수도 있다.
class PlaylistEntry {
  const PlaylistEntry({
    required this.id,
    required this.title,
    required this.url,
    this.uploader = '',
    this.channelId,
    this.channelIcon,
    this.durationSeconds,
    this.thumbnail,
    this.viewCount,
    this.publishedAt,
    this.isLive = false,
  });

  final String id;
  final String title;
  final String url;
  final String uploader;
  final String? channelId;
  final String? channelIcon;
  YoutubeChannel? get channel {
    final id = youtubeChannelId(channelId);
    return id == null ? null : (id: id, name: uploader.isEmpty ? id : uploader);
  }
  final int? durationSeconds;
  final String? thumbnail;
  final int? viewCount;
  final DateTime? publishedAt;

  /// 지금 생방송 중이거나 아직 시작하지 않은 방송(끝이 없어서 받을 수 없다).
  final bool isLive;

  PlaylistEntry withPublished(DateTime time) => withStatsFrom(
    PlaylistEntry(id: id, title: title, url: url, publishedAt: time),
  );

  PlaylistEntry withStatsFrom(PlaylistEntry video) => PlaylistEntry(
    id: id,
    title: title,
    url: url,
    uploader: uploader,
    channelId: channelId,
    channelIcon: channelIcon,
    durationSeconds: durationSeconds,
    thumbnail: thumbnail,
    isLive: isLive,
    viewCount: video.viewCount ?? viewCount,
    publishedAt: video.publishedAt ?? publishedAt,
  );
}

/// 유튜브 검색 결과.
class SearchResults {
  const SearchResults({
    required this.query,
    required this.limit,
    required this.entries,
    this.hasMore = false,
  });

  /// 한 번에 더 불러오는 개수와, 최대로 불러오는 개수.
  static const pageSize = 20;
  static const maxResults = 100;

  final String query;

  /// 지금까지 요청한 개수("더 보기"는 여기에 [pageSize]를 더한다).
  final int limit;
  final List<PlaylistEntry> entries;
  final bool hasMore;

  /// 이미 보이는 순서는 그대로 두고 [more] 에서 새로 나온 영상만 뒤에 붙인다.
  SearchResults merge(SearchResults more) {
    final seen = {for (final e in entries) e.id};
    return SearchResults(
      query: query,
      limit: more.limit,
      entries: [
        ...entries,
        for (final e in more.entries)
          if (seen.add(e.id)) e,
      ].take(more.limit).toList(),
      hasMore: more.hasMore,
    );
  }
}

class PlaylistInfo {
  const PlaylistInfo({
    this.channelId,
    required this.title,
    required this.uploader,
    required this.url,
    required this.entries,
    this.totalCount,
    this.skipped = 0,
  });

  final String title;
  final String uploader;
  final String url;
  final List<PlaylistEntry> entries;
  final String? channelId;

  /// 재생목록에 들어 있는 영상 수(유튜브가 알려 준 값). 앞부분만 읽었으면 [entries] 보다 크다.
  final int? totalCount;

  /// 비공개·삭제돼서 건너뛴 항목 수.
  final int skipped;

  bool get truncated => totalCount != null && totalCount! > entries.length + skipped;

  /// `yt-dlp --flat-playlist --dump-single-json` 결과를 읽는다.
  factory PlaylistInfo.fromJson(Map<String, dynamic> j, String url) {
    // 채널 동영상 탭의 flat 결과에는 영상마다 채널 정보가 붙지 않는다.
    // 일반 재생목록의 소유자는 영상의 게시자와 다를 수 있다.
    final fromChannel = url.endsWith('/videos') && channelVideosUrl(url) == url;
    final owner = (j['channel'] ?? j['uploader'] ?? '').toString();
    final channelId = youtubeChannelId(j['channel_id']) ??
        (fromChannel ? youtubeChannelId(j['id']) : null);
    final entries = <PlaylistEntry>[];
    var skipped = 0;
    for (final e in (j['entries'] as List? ?? const [])) {
      if (e is! Map<String, dynamic>) continue;
      final id = (e['id'] ?? '').toString();
      final title = (e['title'] ?? '').toString();
      // 비공개·삭제된 영상은 제목이 "[Private video]" 처럼 오고 받을 수도 없다.
      if (id.isEmpty || title == '[Private video]' || title == '[Deleted video]') {
        skipped++;
        continue;
      }
      final rawUrl = (e['url'] ?? '').toString();
      String? thumb;
      final thumbs = e['thumbnails'];
      if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
        thumb = (thumbs.last as Map)['url'] as String?;
      }
      entries.add(
        PlaylistEntry(
          id: id,
          title: title.isEmpty ? id : title,
          url: rawUrl.startsWith('http') ? rawUrl : 'https://www.youtube.com/watch?v=$id',
          uploader: (e['uploader'] ?? e['channel'] ?? (fromChannel ? owner : ''))
              .toString(),
          channelId: youtubeChannelId(e['channel_id']) ??
              (fromChannel ? channelId : null),
          durationSeconds: (e['duration'] as num?)?.round(),
          thumbnail: thumb ?? 'https://i.ytimg.com/vi/$id/mqdefault.jpg',
          viewCount: (e['view_count'] as num?)?.round(),
          publishedAt: videoPublishedAt(e),
          isLive: e['live_status'] == 'is_live' || e['live_status'] == 'is_upcoming',
        ),
      );
    }
    return PlaylistInfo(
      channelId: channelId,
      title: (j['title'] ?? '(제목 없음)').toString(),
      uploader: owner,
      url: url,
      entries: entries,
      totalCount: (j['playlist_count'] as num?)?.round(),
      skipped: skipped,
    );
  }
}

enum GainMode { none, manual, auto }

/// 음량 조절. 소리가 작은 음원을 키우는 데 주로 쓴다.
/// 음량을 바꾸려면 소리를 다시 인코딩해야 하므로(복사 불가) 약간의 음질 변화와 시간이 든다.
class AudioGain {
  const AudioGain.none()
      : mode = GainMode.none,
        db = 0;

  /// [db] 만큼 키운다(음수면 줄인다). 0 이면 조절 없음.
  const AudioGain.manual(this.db) : mode = GainMode.manual;

  /// 유튜브 표준 음량(-14 LUFS)에 맞춰 자동으로 키우거나 줄인다.
  const AudioGain.auto()
      : mode = GainMode.auto,
        db = 0;

  final GainMode mode;
  final double db;

  bool get isActive => switch (mode) {
        GainMode.none => false,
        GainMode.manual => db != 0,
        GainMode.auto => true,
      };

  /// 파일 이름에 붙일 표시. " (vol +6dB)" / " (vol auto)" / 조절 없으면 "".
  /// 원본 파일과 이름이 겹치지 않게 하고, 어떻게 만든 파일인지 알아보게 한다.
  String get nameTag {
    if (!isActive) return '';
    if (mode == GainMode.auto) return ' (vol auto)';
    return ' (vol ${db > 0 ? '+' : ''}${db.toStringAsFixed(0)}dB)';
  }

  @override
  bool operator ==(Object other) =>
      other is AudioGain && other.mode == mode && other.db == db;

  @override
  int get hashCode => Object.hash(mode, db);
}

class DownloadOptions {
  const DownloadOptions({
    required this.kind,
    this.audioFormat = 'mp3',
    this.maxHeight,
    this.trimStart,
    this.trimEnd,
    this.gain = const AudioGain.none(),
    this.infoJson,
    this.info,
  });

  final MediaKind kind;

  /// 조회 때 받아 둔 yt-dlp JSON. 있으면 분석을 건너뛰고 바로 받는다(실패하면 백엔드가 새로 분석해서 다시 시도).
  final String? infoJson;

  /// 조회해 둔 영상 정보(아직 신선할 때만 넣는다). 있으면 음원은 소리 스트림을 직접 받아
  /// 기기 안에서 자르고 변환하고, 영상 구간은 전체를 받아 기기 안에서 자른다.
  final MediaInfo? info;

  /// 영상 구간을 "전체를 받아서 기기 안에서 자르기"로 처리할지.
  /// 구간만 받기(--download-sections)는 유튜브가 실시간 속도로 묶어서, 영상이 아주 길지 않으면
  /// 전체를 받는 쪽이 훨씬 빠르다. 대신 다시 인코딩하지 않으므로 시작이 앞쪽 키프레임으로 조금 당겨질 수 있다.
  bool get cutsVideoLocally {
    final total = info?.durationSeconds ?? 0;
    if (kind != MediaKind.video || !hasTrim || total <= 0) return false;
    final length = trimEnd! - trimStart!;
    return total <= 900 || total <= length * 8;
  }

  /// 음원일 때만 쓴다(영상은 무시).
  final AudioGain gain;

  /// mp3 | m4a | opus
  final String audioFormat;

  /// 영상 최대 세로 해상도. null이면 최고 화질.
  final int? maxHeight;

  /// 잘라내기 구간(초). 둘 다 null이면 전체를 받는다.
  final int? trimStart;
  final int? trimEnd;

  bool get hasTrim => trimStart != null && trimEnd != null;

  /// 같은 옵션에 [infoJson] 만 바꾼 복사본.
  DownloadOptions withInfoJson(String? json) => DownloadOptions(
    kind: kind,
    audioFormat: audioFormat,
    maxHeight: maxHeight,
    trimStart: trimStart,
    trimEnd: trimEnd,
    gain: gain,
    infoJson: json,
    info: info,
  );

  /// 같은 옵션에 조회해 둔 정보를 붙인 복사본. 오래된 정보(주소 만료)는 붙이지 않는다.
  DownloadOptions withInfo(MediaInfo? i) {
    final fresh = i != null && i.isFresh ? i : null;
    return DownloadOptions(
      kind: kind,
      audioFormat: audioFormat,
      maxHeight: maxHeight,
      trimStart: trimStart,
      trimEnd: trimEnd,
      gain: gain,
      infoJson: fresh?.rawJson,
      info: fresh,
    );
  }
}

class DownloadProgress {
  const DownloadProgress({this.percent, required this.stage});

  /// 0.0 ~ 1.0, 알 수 없으면 null(진행바 무한 표시).
  final double? percent;
  final String stage;
}

class DownloadResult {
  const DownloadResult({required this.location, this.filePath});

  /// 사용자에게 보여줄 저장 위치 문자열.
  final String location;

  /// 실제 파일 경로(데스크톱에서만 의미 있음).
  final String? filePath;
}

/// 편집 대상 음원 파일(방금 받은 것, 이전에 자른 것, 컴퓨터/폰에서 연 것).
class SavedAudio {
  const SavedAudio({
    required this.title,
    required this.path,
    required this.location,
    required this.srcStart,
    required this.srcEnd,
    this.sourceLabel,
  });

  /// 잘린 구간 표기를 뺀 기본 이름. 다시 자를 때 이름 앞부분으로 쓴다.
  final String title;

  /// 재생·재편집에 쓰는 실제 파일 경로.
  final String path;

  /// 사용자에게 보여 줄 저장 위치.
  final String location;

  /// 이 파일의 0초가 "원본"의 몇 초인지, 끝이 몇 초인지. (원본 = 유튜브 영상, 또는 처음 연 파일)
  final double srcStart;
  final double srcEnd;

  /// "원본 영상" / "원본 파일". null 이면 원본과의 대응을 따로 보여 주지 않는다(처음 연 일반 파일).
  final String? sourceLabel;

  Map<String, Object?> toJson() => {
        'title': title,
        'path': path,
        'location': location,
        'srcStart': srcStart,
        'srcEnd': srcEnd,
        'sourceLabel': sourceLabel,
      };

  factory SavedAudio.fromJson(Map<String, dynamic> j) => SavedAudio(
        title: j['title'] as String,
        path: j['path'] as String,
        location: (j['location'] as String?) ?? (j['path'] as String),
        srcStart: (j['srcStart'] as num?)?.toDouble() ?? 0,
        srcEnd: (j['srcEnd'] as num?)?.toDouble() ?? 0,
        sourceLabel: j['sourceLabel'] as String?,
      );
}

class CancelledException implements Exception {
  @override
  String toString() => '취소되었습니다.';
}

class CancelToken {
  bool cancelled = false;
  void Function()? onCancel;

  void cancel() {
    cancelled = true;
    onCancel?.call();
  }
}
