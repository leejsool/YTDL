import 'dart:math' show max;

import '../models.dart';
import '../util/youtube_search.dart';

/// 유튜브 공개 검색 페이지 한 쪽을 읽는다. 읽지 못하면 null.
typedef SearchPageLoader = Future<SearchPage?> Function(
  String query,
  SearchCursor? cursor,
);

/// 공개 페이지를 못 읽을 때 쓰는 yt-dlp 검색(`ytsearch<limit>:<검색어>`).
typedef SearchFallback = Future<PlaylistInfo> Function(String url, int limit);

typedef _CachedSearch = ({
  SearchResults results,
  SearchCursor? next,
  DateTime created,
});

/// 유튜브 검색 결과를 메모리에 잠깐 두고 "결과 더 보기" 를 이어 붙인다.
///
/// - 같은 검색을 연달아 제출해도 요청은 하나만 보낸다.
/// - 최근 검색 [maxQueries] 개를 [ttl] 동안 재사용한다. 디스크에는 남기지 않는다.
/// - 더 보기는 지난번 페이지의 다음 쪽 표시(cursor)로 이어 읽는다.
/// - 공개 페이지를 못 읽으면 [fallback] 으로 처음부터 [limit] 개를 검색한다.
class SearchCache {
  SearchCache({
    required this.loadPage,
    required this.fallback,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final SearchPageLoader loadPage;
  final SearchFallback fallback;
  final DateTime Function() _now;

  static const ttl = Duration(minutes: 5);
  static const maxQueries = 12;

  final _cache = <String, _CachedSearch>{};
  final _pending = <(String, int), Future<SearchResults>>{};

  Future<SearchResults> search(
    String query, {
    int limit = SearchResults.pageSize,
  }) {
    final key = (query, limit);
    return _pending[key] ??= _search(query, limit).whenComplete(() {
      _pending.remove(key);
    });
  }

  Future<SearchResults> _search(String query, int limit) async {
    final now = _now();
    _cache.removeWhere((_, value) => now.difference(value.created) >= ttl);
    final cached = _cache[query];
    final previous = cached?.results;
    // 유튜브가 한 번에 여러 페이지를 보내거나 생방송을 제외해 개수가 적을 수 있다.
    final loaded = max(previous?.limit ?? 0, previous?.entries.length ?? 0);
    if (previous != null && (loaded >= limit || !previous.hasMore)) {
      return _visible(previous, limit);
    }

    SearchPage? page;
    if (limit == SearchResults.pageSize) {
      page = await loadPage(query, null);
    } else if (cached != null &&
        cached.next != null &&
        loaded + SearchResults.pageSize >= limit) {
      page = await loadPage(query, cached.next);
    }

    final List<PlaylistEntry> entries;
    final bool hasMore;
    if (page != null) {
      entries = page.entries;
      hasMore = page.next != null;
    } else {
      // 공개 페이지가 느리거나 형식이 바뀌었으면 기존 검색으로 복구한다.
      final p = await fallback('ytsearch$limit:$query', limit);
      entries = p.entries;
      hasMore = entries.length + p.skipped >= limit;
    }
    final seen = <String>{};
    final result = SearchResults(
      query: query,
      limit: limit,
      entries: [
        for (final e in [...?previous?.entries, ...entries])
          if (!e.isLive && seen.add(e.id)) e,
      ],
      hasMore: hasMore,
    );
    if (result.entries.isNotEmpty &&
        (_cache[query]?.results.limit ?? 0) < limit) {
      _cache[query] = (
        results: result,
        next: page?.next,
        created: cached?.created ?? now,
      );
      if (_cache.length > maxQueries) _cache.remove(_cache.keys.first);
    }
    return _visible(result, limit);
  }

  // 유튜브가 한 번에 20개를 넘겨 보내도 남은 항목은 다음 화면에 이어서 보여 준다.
  SearchResults _visible(SearchResults result, int limit) {
    return SearchResults(
      query: result.query,
      limit: limit,
      entries: result.entries.take(limit).toList(),
      hasMore:
          limit < SearchResults.maxResults &&
          (result.entries.length > limit || result.hasMore),
    );
  }
}
