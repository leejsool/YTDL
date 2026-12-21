import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/backend/search_cache.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/util/youtube_search.dart';

PlaylistEntry _video(String id, {bool live = false}) => PlaylistEntry(
  id: id,
  title: '영상 $id',
  url: 'https://www.youtube.com/watch?v=$id',
  isLive: live,
);

List<PlaylistEntry> _videos(int from, int count) => [
  for (var i = from; i < from + count; i++)
    _video('v${i.toString().padLeft(9, '0')}'),
];

void main() {
  late DateTime now;
  late List<(String, SearchCursor?)> pageCalls;
  late List<String> fallbackCalls;
  late Map<String?, SearchPage?> pages; // cursor token → 응답
  late SearchCache cache;

  setUp(() {
    now = DateTime(2026, 12, 21, 9);
    pageCalls = [];
    fallbackCalls = [];
    pages = {};
    cache = SearchCache(
      now: () => now,
      loadPage: (query, cursor) async {
        pageCalls.add((query, cursor));
        await Future<void>.delayed(Duration.zero);
        return pages[cursor?.token];
      },
      fallback: (url, limit) async {
        fallbackCalls.add(url);
        return PlaylistInfo(
          title: '',
          uploader: '',
          url: url,
          entries: _videos(0, limit),
        );
      },
    );
  });

  test('같은 검색을 동시에 여러 번 해도 요청은 하나만 보낸다', () async {
    pages[null] = (entries: _videos(0, 20), next: null);
    final results = await Future.wait([
      cache.search('고양이'),
      cache.search('고양이'),
      cache.search('고양이'),
    ]);
    expect(pageCalls, hasLength(1));
    expect(results.map((r) => r.entries.length), everyElement(20));
  });

  test('5분 안에는 메모리의 결과를 다시 쓰고, 지나면 새로 요청한다', () async {
    pages[null] = (entries: _videos(0, 20), next: null);
    await cache.search('고양이');
    now = now.add(const Duration(minutes: 4, seconds: 59));
    await cache.search('고양이');
    expect(pageCalls, hasLength(1));

    now = now.add(const Duration(seconds: 1));
    await cache.search('고양이');
    expect(pageCalls, hasLength(2));
  });

  test('더 보기는 다음 쪽 표시로 이어 읽고, 중복과 생방송은 뺀다', () async {
    const cursor = (version: '1', token: 'p2');
    pages[null] = (entries: _videos(0, 20), next: cursor);
    pages['p2'] = (
      entries: [
        ..._videos(15, 10), // 앞쪽과 5개 겹친다
        _video('liveliveliv', live: true),
        ..._videos(25, 10),
      ],
      next: null,
    );

    final first = await cache.search('고양이');
    expect(first.entries, hasLength(20));
    expect(first.hasMore, isTrue);

    final more = await cache.search('고양이', limit: 40);
    expect(pageCalls.last, ('고양이', cursor));
    expect(
      more.entries.map((e) => e.id).toSet(),
      hasLength(more.entries.length),
    );
    expect(more.entries.any((e) => e.isLive), isFalse);
    expect(more.entries, hasLength(35)); // 0~34
    expect(more.hasMore, isFalse);
  });

  test('공개 페이지를 못 읽으면 yt-dlp 검색으로 바꾼다', () async {
    pages[null] = null;
    final r = await cache.search('고양이');
    expect(fallbackCalls, ['ytsearch20:고양이']);
    expect(r.entries, hasLength(20));
    expect(r.hasMore, isTrue); // 요청한 만큼 다 왔으면 더 있을 수 있다
  });

  test('한 번에 더 많이 왔으면 남은 것은 다음 더 보기에서 요청 없이 보여 준다', () async {
    pages[null] = (entries: _videos(0, 30), next: null);
    final first = await cache.search('고양이');
    expect(first.entries, hasLength(20));
    expect(first.hasMore, isTrue);

    final more = await cache.search('고양이', limit: 40);
    expect(pageCalls, hasLength(1));
    expect(more.entries, hasLength(30));
    expect(more.hasMore, isFalse);
  });

  test('최근 검색은 12개까지만 기억한다', () async {
    for (var i = 0; i < 13; i++) {
      pages[null] = (entries: _videos(i * 20, 20), next: null);
      await cache.search('검색$i');
    }
    expect(pageCalls, hasLength(13));
    await cache.search('검색12'); // 남아 있다
    expect(pageCalls, hasLength(13));
    await cache.search('검색0'); // 가장 오래된 것은 밀려났다
    expect(pageCalls, hasLength(14));
  });
}
