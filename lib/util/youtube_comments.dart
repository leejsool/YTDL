import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import '../models.dart';
import 'youtube_http.dart';
import 'youtube_search.dart';
import 'youtube_url.dart';

typedef CommentCursor = InnertubeCursor;
typedef WatchDetails = ({
  String? icon,
  CommentCursor? comments,
  List<PlaylistEntry> related,
});
typedef VideoComment = ({
  String id,
  String author,
  String text,
  String time,
  String? avatar,
});
typedef CommentPage = ({List<VideoComment> items, CommentCursor? next});

Future<String> _request(Uri uri, [CommentCursor? cursor]) => youtubeText(
  uri,
  continuation: cursor,
  timeout: const Duration(seconds: 10),
);

// 채널 사진과 댓글 시작점은 같은 공개 페이지에 있다. HTML 원문은 보관하지 않는다.
final _pages = <String, ({DateTime created, Future<WatchDetails> result})>{};
Future<WatchDetails> watchDetails(String id) {
  final cached = _pages[id];
  if (cached != null &&
      DateTime.now().difference(cached.created).inMinutes < 5) {
    return cached.result;
  }
  if (_pages.length >= 40) _pages.remove(_pages.keys.first);
  final result = _loadWatch(id);
  _pages[id] = (created: DateTime.now(), result: result);
  return result;
}

Future<WatchDetails> _loadWatch(String id) async {
  try {
    final html = await _request(
      Uri.https('www.youtube.com', '/watch', {'v': id, 'hl': 'ko'}),
    );
    return await Isolate.run(() => parseWatchDetails(html));
  } catch (_) {
    _pages.remove(id);
    rethrow;
  }
}

String? _token(Map item) {
  final token =
      item['continuationItemRenderer']?['continuationEndpoint']?['continuationCommand']?['token'];
  return token is String && token.isNotEmpty ? token : null;
}

WatchDetails parseWatchDetails(String html) {
  final data = ytInitialData(html);
  if (data is! Map) throw const FormatException('ytInitialData 없음');
  final watch = data['contents']?['twoColumnWatchNextResults'];
  final contents = watch?['results']?['results']?['contents'];
  if (contents is! List) throw const FormatException();
  String? icon;
  CommentCursor? cursor;
  for (final row in contents.whereType<Map>()) {
    final owner =
        row['videoSecondaryInfoRenderer']?['owner']?['videoOwnerRenderer'];
    icon ??= youtubeThumbnailUrl(owner?['thumbnail']);
    final section = row['itemSectionRenderer'];
    if (section?['targetId'] != 'comments-section' &&
        section?['sectionIdentifier'] != 'comment-item-section') {
      continue;
    }
    for (final item in (section['contents'] as List).whereType<Map>()) {
      final token = _token(item);
      if (token == null) continue;
      final version = innertubeClientVersion(html);
      if (version == null) throw const FormatException();
      cursor = (token: token, version: version);
      break;
    }
  }
  return (
    icon: icon,
    comments: cursor,
    related: parseRelatedVideos(
      watch?['secondaryResults']?['secondaryResults']?['results'],
    ),
  );
}

Future<CommentPage> fetchComments(String id, CommentCursor? cursor) async {
  final page = cursor ?? (await watchDetails(id)).comments;
  if (page == null) return (items: <VideoComment>[], next: null);
  final json = await _request(innertubeUri('next'), page);
  return Isolate.run(() => parseComments(json, page));
}

// 댓글 순서와 본문은 응답의 서로 다른 곳에 있다. 추천·답글의 다음 페이지는 따르지 않는다.
CommentPage parseComments(String body, CommentCursor cursor) {
  final data = jsonDecode(body);
  final mutations =
      data['frameworkUpdates']?['entityBatchUpdate']?['mutations'] as List? ??
      const [];
  final entities = <String, Map>{};
  for (final mutation in mutations.whereType<Map>()) {
    final comment = mutation['payload']?['commentEntityPayload'];
    if (comment is Map && comment['key'] is String) {
      entities[comment['key']] = comment;
    }
  }
  final items = <VideoComment>[];
  CommentCursor? next;
  var recognized = false;
  final commands =
      data['onResponseReceivedEndpoints'] ?? data['onResponseReceivedCommands'];
  if (commands is! List) throw const FormatException();
  for (final command in commands.whereType<Map>()) {
    final action =
        command['reloadContinuationItemsCommand'] ??
        command['appendContinuationItemsAction'];
    if (action == null ||
        (action['targetId'] != null &&
            action['targetId'] != 'comments-section')) {
      continue;
    }
    final rows = action['continuationItems'];
    if (rows is! List) continue;
    if (rows.isEmpty) recognized = true;
    for (final item in rows.whereType<Map>()) {
      if (item['messageRenderer'] != null) recognized = true;
      final token = _token(item);
      if (token != null && token != cursor.token) {
        next = (version: cursor.version, token: token);
      }
      final model =
          item['commentThreadRenderer']?['commentViewModel']?['commentViewModel'];
      if (model == null) continue;
      final entity = entities[model['commentKey']];
      final properties = entity?['properties'];
      final id = properties?['commentId'] ?? model['commentId'];
      final text = properties?['content']?['content'];
      if (id is! String || text is! String || text.isEmpty) continue;
      final author = entity?['author'];
      items.add((
        id: id,
        text: text,
        author: author?['displayName']?.toString() ?? '',
        time: properties['publishedTime']?.toString() ?? '',
        avatar: youtubeAvatarUrl(author?['avatarThumbnailUrl']),
      ));
    }
  }
  if (!recognized && items.isEmpty) throw const FormatException();
  return (items: items, next: next);
}
