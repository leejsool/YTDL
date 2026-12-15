import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../models.dart';
import 'time_format.dart';

typedef SearchCursor = ({String version, String token});
typedef SearchPage = ({List<PlaylistEntry> entries, SearchCursor? next});

/// 첫 화면은 공개 검색 페이지, 이후에는 그 페이지가 지정한 다음 결과만 읽는다.
/// 검색어는 사용자가 제출한 뒤에만 보낸다.
Future<SearchPage?> fetchSearchPage(String query, SearchCursor? cursor) async {
  final client = HttpClient();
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
final _views = RegExp(r'^(?:조회수\s*)?([\d,]+)(?:회| views?)?$');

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
  final views = _views.firstMatch(_text(video['viewCountText']))?.group(1);
  return PlaylistEntry(
    id: id,
    title: title,
    uploader: _text(video['ownerText'] ?? video['longBylineText']),
    url: 'https://www.youtube.com/watch?v=$id',
    thumbnail: 'https://i.ytimg.com/vi/$id/mqdefault.jpg',
    durationSeconds: duration,
    viewCount: views == null ? null : int.tryParse(views.replaceAll(',', '')),
  );
}
