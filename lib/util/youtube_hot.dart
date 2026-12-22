import 'dart:isolate';
import 'dart:math' as math;

import '../models.dart';
import 'youtube_http.dart';
import 'youtube_search.dart';

/// 지금 한국에서 많이 보는 영상. 시청 기록은 쓰지 않으므로 누가 열어도 같은 목록이 나온다.
///
/// 유튜브의 "인기 급상승" 페이지(`/feed/trending`)는 없어져서 빈 화면만 온다. 대신
/// - 아직 남아 있는 게임 인기 급상승 페이지
/// - 유튜브가 갱신하는 "한국 인기곡 Top100" 재생목록
/// - 넓은 낱말로 "이번 주에 올라온 동영상, 조회수순" 을 찾은 결과
/// 를 섞는다.
const _topMusic = 'PL4fGSI1pDJn6jXS_Tv_N9B8Z0HTRVJE0m';

/// '이' 와 'EP' 는 뜻이 없어서 분야를 가리지 않고 조회수가 높은 영상·웹예능이 걸린다.
const _topics = ['이', 'EP', '영화', '먹방', '여행', '축구', '뉴스', '과학'];

/// 조회수순 · 이번 주 · 동영상 (검색 페이지에서 한 번 더 인코딩)
const _weeklyTop = 'CAMSBAgDEAE%3D';

const _region = {'hl': 'ko', 'gl': 'KR'};

/// 목록을 하나도 읽지 못하면 예외를 던진다. 일부만 실패하면 나머지로 만든다.
Future<List<PlaylistEntry>> fetchHotVideos() async {
  Future<List<PlaylistEntry>> read(
    String path,
    Map<String, String> query, {
    bool ranked = false,
  }) async {
    try {
      final body = await youtubeText(
        Uri.https('www.youtube.com', path, {...query, ..._region}),
        timeout: const Duration(seconds: 10),
      );
      final now = DateTime.now();
      return await Isolate.run(() {
        final videos = parseVideoCards(ytInitialData(body));
        return ranked ? videos : sortByHotness(videos, now);
      });
    } catch (_) {
      return const [];
    }
  }

  final pages = await Future.wait([
    for (final topic in _topics)
      read('/results', {'search_query': topic, 'sp': _weeklyTop}),
    read('/gaming/trending', const {}),
    read('/playlist', const {'list': _topMusic}, ranked: true),
  ]);
  final videos = mixHotVideos(pages);
  if (videos.isEmpty) throw const FormatException('인기 영상 없음');
  return videos;
}

final _hangul = RegExp(r'[가-힣]');

/// 하루에 늘어난 조회수가 많은 순. 광고가 대부분인 1분 미만 영상과 외국 영상은 뺀다.
List<PlaylistEntry> sortByHotness(List<PlaylistEntry> videos, DateTime now) {
  double heat(PlaylistEntry video) {
    final age = video.publishedAt == null
        ? 7 * 24
        : math.max(0, now.difference(video.publishedAt!).inHours);
    // 갓 올라온 영상이 몇 시간 치 조회수만으로 맨 앞에 오지 않게 하루를 더한다.
    return (video.viewCount ?? 0) / (age + 24);
  }

  return [
    for (final video in videos)
      if ((video.durationSeconds ?? 0) >= 60 && _hangul.hasMatch(video.title))
        video,
  ]..sort((a, b) => heat(b).compareTo(heat(a)));
}

/// 분야별 순위를 한 줄씩 번갈아 놓는다. 같은 영상은 한 번, 같은 채널은 두 번까지만 넣는다.
List<PlaylistEntry> mixHotVideos(
  List<List<PlaylistEntry>> pages, {
  int limit = 60,
}) {
  final videos = <PlaylistEntry>[];
  final seen = <String>{};
  final channels = <String, int>{};
  final longest = pages.fold(0, (n, page) => math.max(n, page.length));
  for (var row = 0; row < longest; row++) {
    for (final page in pages) {
      if (row >= page.length) continue;
      final video = page[row];
      if (video.isLive || seen.contains(video.id)) continue;
      final channel = video.channelId ?? video.uploader;
      if (channel.isNotEmpty) {
        final count = channels[channel] ?? 0;
        if (count >= 2) continue;
        channels[channel] = count + 1;
      }
      seen.add(video.id);
      videos.add(video);
      if (videos.length == limit) return videos;
    }
  }
  return videos;
}
