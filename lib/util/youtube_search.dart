import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../models.dart';
import 'time_format.dart';
import 'video_metadata.dart';
import 'youtube_url.dart';

typedef SearchCursor = ({String version, String token});
typedef SearchPage = ({List<PlaylistEntry> entries, SearchCursor? next});

/// 첫 화면은 공개 검색 페이지, 이후에는 그 페이지가 지정한 다음 결과만 읽는다.
/// 직접 검색하거나 사용자가 추천을 열었을 때 호출한다.
Future<SearchPage?> fetchSearchPage(String query, SearchCursor? cursor) async {
  final client = HttpClient()..userAgent = youtubeWebAgent;
  Future<SearchPage?> load() async {
    final HttpClientRequest request;
    if (cursor == null) {
      request = await client.getUrl(
        Uri.https('www.youtube.com', '/results', {
          'search_query': query,
          'sp': 'EgIQAQ%3D%3D', // 동영상 필터 (검색 페이지에서 한 번 더 인코딩)
          'hl': 'ko',
        }),
      );
    } else {
      request = await client.postUrl(
        Uri.https('www.youtube.com', '/youtubei/v1/search', {
          'prettyPrint': 'false',
        }),
      );
      request.headers.contentType = ContentType.json;
      request.write(
        jsonEncode({
          'context': {
            'client': {
              'clientName': 'WEB',
              'clientVersion': cursor.version,
              'hl': 'ko',
            },
          },
          'continuation': cursor.token,
        }),
      );
    }
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) return null;
    final body = StringBuffer();
    await for (final chunk in response.transform(utf8.decoder)) {
      body.write(chunk);
      if (body.length > 3 * 1024 * 1024) return null;
    }
    return _parseOffThread(body.toString(), cursor?.version);
  }

  try {
    return await load().timeout(const Duration(seconds: 2));
  } catch (_) {
    // 잘린 응답이나 예상과 다른 JSON 타입도 기존 검색으로 넘긴다.
    return null;
  } finally {
    client.close(force: true);
  }
}

// 클라이언트와 응답 스트림이 isolate에 같이 넘어가지 않도록 분리한다.
Future<SearchPage?> _parseOffThread(String body, String? version) =>
    Isolate.run(() => parseSearchPage(body, version: version));

/// 추천·광고·재생목록에 딸린 영상은 제외하고 본문 검색 결과만 순서대로 읽는다.
SearchPage? parseSearchPage(String body, {String? version}) {
  final List sections;
  if (version == null) {
    final start = RegExp(r'var ytInitialData\s*=\s*').firstMatch(body)?.end;
    if (start == null) return null;
    final end = body.indexOf(';</script>', start);
    if (end < 0) return null;
    version = RegExp(r'"INNERTUBE_CLIENT_VERSION"\s*:\s*"([^"]+)"')
        .firstMatch(body)
        ?.group(1);
    final data = jsonDecode(body.substring(start, end));
    if (data is! Map) return null;
    final search = data['contents']?['twoColumnSearchResultsRenderer'];
    final items =
        search?['primaryContents']?['sectionListRenderer']?['contents'];
    if (items is! List) return null;
    sections = items;
  } else {
    final data = jsonDecode(body);
    if (data is! Map || data['onResponseReceivedCommands'] is! List) {
      return null;
    }
    sections = [
      for (final command in data['onResponseReceivedCommands'])
        if (command['appendContinuationItemsAction']?['continuationItems']
            case List items)
          ...items,
    ];
  }

  final entries = <PlaylistEntry>[];
  SearchCursor? next;
  for (final section in sections.whereType<Map>()) {
    final endpoint =
        section['continuationItemRenderer']?['continuationEndpoint'];
    final token = endpoint?['continuationCommand']?['token'];
    if (token is String && token.isNotEmpty) {
      if (version == null) return null;
      next = (version: version, token: token);
    }
    final items = section['itemSectionRenderer']?['contents'];
    if (items is! List) continue;
    for (final item in items.whereType<Map>()) {
      if (item['videoRenderer'] case Map video) {
        final entry = _video(video);
        if (entry != null) entries.add(entry);
      }
    }
  }
  if (entries.isEmpty) return null;
  return (entries: entries, next: next);
}

String _text(dynamic field) {
  if (field is! Map) return '';
  if (field['simpleText'] case String text) return text;
  if (field['runs'] case List runs) {
    return runs.whereType<Map>().map((run) => run['text'] ?? '').join();
  }
  return '';
}

final _id = RegExp(r'^[\w-]{11}$');

/// 원래 목록이 없는 영상 링크에서 공개 시청 페이지의 관련 동영상을 사용한다.
List<PlaylistEntry> parseRelatedVideos(dynamic sections) {
  if (sections is! List) return [];
  final entries = <PlaylistEntry>[];
  final seen = <String>{};
  for (final section in sections.whereType<Map>()) {
    final group = section['itemSectionRenderer'];
    final items = group is Map ? group['contents'] : [section];
    if (items is! List) continue;
    for (final item in items.whereType<Map>()) {
      try {
        final compact = item['compactVideoRenderer'];
        final video = compact is Map
            ? _video(compact)
            : _related(item['lockupViewModel']);
        if (video != null && seen.add(video.id)) entries.add(video);
      } on TypeError {
        // 일부 카드의 구조가 달라도 같은 페이지에 있는 댓글은 그대로 읽는다.
        continue;
      }
    }
  }
  return entries;
}

PlaylistEntry? _related(dynamic video) {
  if (video is! Map || video['contentType'] != 'LOCKUP_CONTENT_TYPE_VIDEO') {
    return null;
  }
  final id = video['contentId'];
  final meta = video['metadata']?['lockupMetadataViewModel'];
  final title = meta?['title']?['content'];
  if (id is! String || !_id.hasMatch(id) || title is! String || title.isEmpty) {
    return null;
  }
  final rows = meta?['metadata']?['contentMetadataViewModel']?['metadataRows'];
  if (rows is! List || rows.isEmpty) return null;
  final byline = rows.first['metadataParts'];
  final stats = rows.length > 1 ? rows[1]['metadataParts'] : null;
  final avatar = meta?['image']?['decoratedAvatarViewModel'];
  final images = avatar?['avatar']?['avatarViewModel']?['image']?['sources'];
  final overlays = video['contentImage']?['thumbnailViewModel']?['overlays'];
  int? duration;
  if (overlays is List) {
    for (final overlay in overlays.whereType<Map>()) {
      final badges = overlay['thumbnailBottomOverlayViewModel']?['badges'];
      if (badges is! List || badges.isEmpty) continue;
      duration = parseSeconds(
        badges.first['thumbnailBadgeViewModel']?['text'] ?? '',
      );
      if (duration != null) break;
    }
  }
  if (duration == null || duration <= 0) return null;
  int? views;
  DateTime? published;
  if (stats is List) {
    for (final part in stats.whereType<Map>()) {
      final label =
          part['text']?['content'] ?? part['accessibilityLabel'] ?? '';
      views ??= parseViewCount(label);
      published ??= parsePublishedTime(label);
    }
  }
  return PlaylistEntry(
    id: id,
    title: title,
    url: 'https://www.youtube.com/watch?v=$id',
    thumbnail: 'https://i.ytimg.com/vi/$id/mqdefault.jpg',
    uploader: byline is List && byline.isNotEmpty
        ? (byline.first['text']?['content'] ?? '')
        : '',
    channelId: youtubeChannelId(
      avatar?['rendererContext']?['commandContext']?['onTap']?['innertubeCommand']?['browseEndpoint']?['browseId'],
    ),
    channelIcon: images is List && images.isNotEmpty
        ? youtubeAvatarUrl(images.last['url'])
        : null,
    durationSeconds: duration,
    viewCount: views,
    publishedAt: published,
  );
}

PlaylistEntry? _video(Map video) {
  final id = video['videoId'];
  final title = _text(video['title']).trim();
  final duration = parseSeconds(_text(video['lengthText']));
  if (id is! String ||
      !_id.hasMatch(id) ||
      title.isEmpty ||
      title == '[Private video]' ||
      title == '[Deleted video]' ||
      duration == null ||
      duration <= 0 ||
      video['upcomingEventData'] != null) {
    return null;
  }
  for (final badge in video['badges'] ?? const []) {
    if (badge['metadataBadgeRenderer']?['style'] ==
        'BADGE_STYLE_TYPE_LIVE_NOW') {
      return null;
    }
  }
  for (final overlay in video['thumbnailOverlays'] ?? const []) {
    final style = overlay['thumbnailOverlayTimeStatusRenderer']?['style'];
    if (style == 'LIVE' || style == 'UPCOMING') return null;
  }
  final owner =
      video['ownerText'] ?? video['longBylineText'] ?? video['shortBylineText'];
  final runs = owner is Map ? owner['runs'] : null;
  final byline = runs is List ? runs.whereType<Map>().firstOrNull : null;
  final linked =
      video['channelThumbnailSupportedRenderers']?['channelThumbnailWithLinkRenderer'];
  return PlaylistEntry(
    id: id,
    title: title,
    uploader: _text(owner),
    channelId: youtubeChannelId(
      byline?['navigationEndpoint']?['browseEndpoint']?['browseId'] ??
          linked?['navigationEndpoint']?['browseEndpoint']?['browseId'],
    ),
    channelIcon: youtubeThumbnailUrl(
      linked?['thumbnail'] ?? video['channelThumbnail'],
    ),
    url: 'https://www.youtube.com/watch?v=$id',
    thumbnail: 'https://i.ytimg.com/vi/$id/mqdefault.jpg',
    durationSeconds: duration,
    viewCount:
        parseViewCount(_text(video['viewCountText'])) ??
        parseViewCount(_text(video['shortViewCountText'])),
    publishedAt: parsePublishedTime(_text(video['publishedTimeText'])),
  );
}
