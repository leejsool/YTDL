import '../models.dart';
import '../util/oembed.dart';

final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);
const _noise = {
  'the',
  'and',
  'for',
  'with',
  'official',
  'video',
  'mv',
  'hd',
  '4k',
  'full',
  'shorts',
  'youtube',
  '영상',
  '공식',
  '다시보기',
  '모음',
  '최신',
};

Set<String> _keywords(String title) => {
  for (final match in _word.allMatches(title.toLowerCase()))
    if (match[0]!.length > 1 && !_noise.contains(match[0])) match[0]!,
};

/// 최근 영상에서 서로 다른 검색어 두 개만 사용한다. 주소나 시청 목록을 보내지 않는다.
List<String> recommendationQueries(List<PlaylistEntry> history) {
  final queries = <String>{};
  for (final video in history) {
    if (youtubeVideoId(video.url) == null) continue;
    final words = _keywords(video.title);
    final query = words.isEmpty
        ? video.uploader.trim()
        : words.take(4).join(' ');
    if (query.isNotEmpty) queries.add(query);
    if (queries.length == 2) break;
  }
  return queries.toList();
}

/// 제목 단어와 채널이 반복될수록, 최근에 봤을수록 높은 점수를 준다.
/// 동점이면 유튜브 검색 결과의 순위를 따른다.
List<PlaylistEntry> rankRecommendations(
  List<PlaylistEntry> history,
  List<List<PlaylistEntry>> results,
) {
  final seen = {for (final e in history) youtubeVideoId(e.url) ?? e.id};
  final topics = <String, double>{};
  final channels = <String, double>{};
  for (final (i, video) in history.indexed) {
    if (youtubeVideoId(video.url) == null) continue;
    final weight = 1 / (1 + i * .25);
    for (final word in _keywords(video.title)) {
      topics[word] = (topics[word] ?? 0) + weight;
    }
    final channel = video.channelId ?? video.uploader;
    if (channel.isNotEmpty) {
      channels[channel] = (channels[channel] ?? 0) + weight;
    }
  }
  final scored = <({PlaylistEntry video, double score, int order})>[];
  for (final (pageIndex, page) in results.indexed) {
    for (final (i, video) in page.indexed) {
      if (video.isLive || !seen.add(youtubeVideoId(video.url) ?? video.id)) {
        continue;
      }
      var score = (channels[video.channelId ?? video.uploader] ?? 0) * 2;
      for (final word in _keywords(video.title)) {
        score += topics[word] ?? 0;
      }
      // 검색 순위도 반영하고, 같은 점수에서는 두 검색어의 결과를 섞는다.
      scored.add((
        video: video,
        score: score + 1 / (i + 1),
        order: i * results.length + pageIndex,
      ));
    }
  }
  scored.sort(
    (a, b) => a.score == b.score
        ? a.order.compareTo(b.order)
        : b.score.compareTo(a.score),
  );
  return [for (final item in scored.take(24)) item.video];
}
