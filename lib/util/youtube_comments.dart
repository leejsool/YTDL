import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import '../models.dart';
import 'youtube_http.dart';
import 'youtube_search.dart';
import 'youtube_url.dart';

typedef CommentCursor = InnertubeCursor;

/// 댓글을 읽을 수 있는지. 불러오기 실패와 구분하려고 따로 둔다.
enum CommentState {
  open,

  /// 채널이 댓글을 껐다.
  disabled,

  /// 시청 페이지에 댓글 영역이 아예 없다(실시간 방송 등).
  unsupported,
}

typedef WatchDetails = ({
  String? icon,
  CommentCursor? comments,
  CommentState commentState,
  List<PlaylistEntry> related,
  DateTime? published,
});
typedef VideoComment = ({
  String id,
  String author,
  String text,
  String time,
  String? avatar,
});
typedef CommentPage = ({
  List<VideoComment> items,
  CommentCursor? next,
  CommentState state,
});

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

final _publishDate = RegExp(r'"publishDate"\s*:\s*"([^"]+)"');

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
  var state = CommentState.unsupported;
  for (final row in contents.whereType<Map>()) {
    final owner =
        row['videoSecondaryInfoRenderer']?['owner']?['videoOwnerRenderer'];
    icon ??= youtubeThumbnailUrl(owner?['thumbnail']);
    final section = row['itemSectionRenderer'];
    if (section?['targetId'] != 'comments-section' &&
        section?['sectionIdentifier'] != 'comment-item-section') {
      continue;
    }
    state = CommentState.open;
    for (final item in (section['contents'] as List).whereType<Map>()) {
      // 댓글을 끈 영상은 시작점 대신 "댓글이 사용 중지되었습니다" 안내가 온다.
      if (item['messageRenderer'] != null) state = CommentState.disabled;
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
    commentState: cursor == null ? state : CommentState.open,
    related: parseRelatedVideos(
      watch?['secondaryResults']?['secondaryResults']?['results'],
    ),
    published: DateTime.tryParse(_publishDate.firstMatch(html)?.group(1) ?? '')?.toLocal(),
  );
}

Future<CommentPage> fetchComments(String id, CommentCursor? cursor) async {
  var page = cursor;
  if (page == null) {
    final details = await watchDetails(id);
    page = details.comments;
    if (page == null) {
      // 댓글 영역은 있는데 시작점을 못 찾았으면 없는 것이 아니라 읽지 못한 것이다.
      if (details.commentState == CommentState.open) {
        throw const FormatException('댓글 시작점 없음');
      }
      return (items: <VideoComment>[], next: null, state: details.commentState);
    }
  }
  final start = page;
  final json = await _request(innertubeUri('next'), start);
  return Isolate.run(() => parseComments(json, start));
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
      // 댓글이 0개면 본문 목록 없이 "댓글 0개" 머리글만 온다.
      if (_isZero(item['commentsHeaderRenderer']?['countText'])) {
        recognized = true;
      }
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
  return (items: items, next: next, state: CommentState.open);
}

/// "댓글 0개" 처럼 숫자가 0 뿐인 글자인지.
bool _isZero(Object? countText) {
  if (countText is! Map) return false;
  final runs = countText['runs'];
  final text = runs is List
      ? runs.whereType<Map>().map((run) => run['text']).join()
      : '${countText['simpleText']}';
  return RegExp(r'\d[\d.,]*').firstMatch(text)?.group(0) == '0';
}
