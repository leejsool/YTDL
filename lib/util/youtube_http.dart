import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 유튜브 공개 페이지(검색·시청·oEmbed)와 내부 API(youtubei) 요청을 한 곳에서 한다.
/// 유튜브가 응답 형식이나 요구 사항을 바꾸면 이 파일과 각 파서(`youtube_search.dart`,
/// `youtube_comments.dart`, `watch_info.dart`, `youtube_player.dart`)만 보면 된다.

/// 공개 페이지를 읽을 때 쓰는 PC 브라우저 User-Agent. 이게 없으면 유튜브가 다른 형태의 페이지를 준다.
const youtubeWebAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36';

/// 영상·소리 스트림(googlevideo.com)을 받을 때 쓰는 User-Agent.
const youtubeStreamAgent =
    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/130 Mobile Safari/537.36';

/// 내부 API 로 "다음 결과" 를 이어 읽을 때 필요한 값. 첫 페이지 HTML 에서 얻는다.
typedef InnertubeCursor = ({String version, String token});

/// 내부 API 주소(`/youtubei/v1/<endpoint>`).
Uri innertubeUri(String endpoint) => Uri.https(
  'www.youtube.com',
  '/youtubei/v1/$endpoint',
  {'prettyPrint': 'false'},
);

/// 내부 API 에 보낼 본문. 첫 페이지와 같은 웹 클라이언트 버전으로 보내야 받아 준다.
String innertubeBody(InnertubeCursor cursor) => jsonEncode({
  'context': {
    'client': {
      'clientName': 'WEB',
      'clientVersion': cursor.version,
      'hl': 'ko',
    },
  },
  'continuation': cursor.token,
});

/// [uri] 를 요청하고 응답을 [read] 로 읽는다. [continuation] 이나 [body](JSON)가 있으면 내부 API 에 POST 한다.
///
/// - 200 이 아니면 [HttpException]
/// - 연결부터 다 읽을 때까지 [timeout] 을 넘으면 [TimeoutException]
/// - [userAgent] 가 null 이면 Dart 기본값을 쓴다
Future<T> youtubeResponse<T>(
  Uri uri,
  Future<T> Function(HttpClientResponse response) read, {
  required Duration timeout,
  InnertubeCursor? continuation,
  String? body,
  Map<String, String> headers = const {},
  String? userAgent = youtubeWebAgent,
}) async {
  final post = body ?? (continuation == null ? null : innertubeBody(continuation));
  final client = HttpClient();
  if (userAgent != null) client.userAgent = userAgent;
  Future<T> load() async {
    final HttpClientRequest request;
    if (post == null) {
      request = await client.getUrl(uri);
      headers.forEach(request.headers.set);
    } else {
      request = await client.postUrl(uri);
      headers.forEach(request.headers.set);
      request.headers.contentType = ContentType.json;
      request.write(post);
    }
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>().catchError((_) {});
      throw HttpException('HTTP ${response.statusCode}', uri: uri);
    }
    return read(response);
  }

  try {
    return await load().timeout(timeout);
  } finally {
    client.close(force: true);
  }
}

/// [youtubeResponse] 로 본문을 글자로 읽는다. [maxChars] 글자를 넘으면 [FormatException]
/// (잘못된 페이지를 끝없이 받지 않게 한다).
Future<String> youtubeText(
  Uri uri, {
  required Duration timeout,
  int maxChars = 5 * 1024 * 1024,
  InnertubeCursor? continuation,
  String? body,
  Map<String, String> headers = const {},
  String? userAgent = youtubeWebAgent,
}) => youtubeResponse(
  uri,
  (response) async {
    final text = StringBuffer();
    await for (final part in response.transform(utf8.decoder)) {
      text.write(part);
      if (text.length > maxChars) {
        throw FormatException('응답이 너무 큽니다', uri.toString());
      }
    }
    return text.toString();
  },
  timeout: timeout,
  continuation: continuation,
  body: body,
  headers: headers,
  userAgent: userAgent,
);

final _initialData = RegExp(r'var ytInitialData\s*=\s*');
final _clientVersion = RegExp(r'"INNERTUBE_CLIENT_VERSION"\s*:\s*"([^"]+)"');

/// 공개 페이지 HTML 안의 `ytInitialData` 객체를 읽는다. 없으면 null, JSON 이 깨졌으면 [FormatException].
Object? ytInitialData(String html) {
  final start = _initialData.firstMatch(html)?.end;
  if (start == null) return null;
  final end = html.indexOf(';</script>', start);
  if (end < 0) return null;
  return jsonDecode(html.substring(start, end));
}

/// 공개 페이지 HTML 에 적힌 웹 클라이언트 버전(내부 API 로 이어 읽을 때 필요). 없으면 null.
String? innertubeClientVersion(String html) =>
    _clientVersion.firstMatch(html)?.group(1);
