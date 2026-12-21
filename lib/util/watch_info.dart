import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models.dart';
import 'oembed.dart';
import 'youtube_url.dart';

/// 공개 영상 페이지에서 제목과 길이만 먼저 읽는다. 실패하면 상세 조회에 맡긴다.
Future<MediaInfo?> fetchWatchInfo(String url) async {
  final id = youtubeVideoId(url);
  if (id == null) return null;
  final client = HttpClient();
  Future<MediaInfo?> load() async {
    final uri = Uri.https('www.youtube.com', '/watch', {'v': id});
    final request = await client.getUrl(uri);
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) return null;
    return readWatchInfo(response.transform(utf8.decoder), url);
  }

  try {
    return await load().timeout(const Duration(seconds: 3));
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// 페이지 전체를 모으지 않고 videoDetails 객체가 끝나는 즉시 읽기를 중단한다.
/// 문자열 안의 괄호와 이스케이프, 네트워크 조각 사이에서 끊긴 키도 처리한다.
Future<MediaInfo?> readWatchInfo(Stream<String> html, String url) async {
  final id = youtubeVideoId(url);
  if (id == null) return null;
  final marker = RegExp(r'"videoDetails"\s*:\s*\{');
  var tail = '';
  var read = 0;
  final object = StringBuffer();
  var depth = 0;
  var quoted = false;
  var escaped = false;
  await for (final chunk in html) {
    read += chunk.length;
    if (read > 1536 * 1024) return null;
    var part = chunk;
    if (depth == 0) {
      part = tail + chunk;
      final match = marker.firstMatch(part);
      if (match == null) {
        tail = part.length > 64 ? part.substring(part.length - 64) : part;
        continue;
      }
      part = part.substring(match.end - 1);
    }
    for (var i = 0; i < part.length; i++) {
      final c = part[i];
      if (escaped) {
        escaped = false;
      } else if (quoted && c == '\\') {
        escaped = true;
      } else if (c == '"') {
        quoted = !quoted;
      } else if (!quoted && c == '{') {
        depth++;
      } else if (!quoted && c == '}') {
        depth--;
        if (depth > 0) continue;
        object.write(part.substring(0, i + 1));
        if (object.length > 64 * 1024) return null;
        final Map<String, dynamic> data;
        try {
          data = jsonDecode(object.toString()) as Map<String, dynamic>;
        } on FormatException {
          return null;
        }
        final seconds = int.tryParse(data['lengthSeconds'].toString()) ?? 0;
        final title = data['title'];
        if (data['videoId'] != id ||
            title is! String ||
            title.isEmpty ||
            seconds <= 0 ||
            data['isLive'] == true ||
            data['isUpcoming'] == true) {
          return null;
        }
        return MediaInfo(
          id: id,
          url: url,
          title: title,
          uploader: data['author']?.toString() ?? '',
          channelId: youtubeChannelId(data['channelId']),
          viewCount: int.tryParse(data['viewCount'].toString()),
          durationSeconds: seconds,
          thumbnail: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
        );
      }
    }
    object.write(part);
    if (object.length > 64 * 1024) return null;
  }
  return null;
}
