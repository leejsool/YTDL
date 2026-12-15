// flutter test --dart-define=SEARCH_BENCH=true test/search_latency_test.dart
// 실제 검색만 수행하고 영상은 내려받지 않는다.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/desktop_backend.dart';
import 'package:ytdl/util/youtube_search.dart';

class _MeasuredBackend extends DesktopBackend {
  int pages = 0;
  int received = 0;

  @override
  Future<SearchPage?> searchPage(String query, SearchCursor? cursor) async {
    final page = await super.searchPage(query, cursor);
    if (page != null) {
      pages++;
      received += page.entries.length;
    }
    return page;
  }
}

void main() {
  test(
    '검색 첫 화면·다음 페이지·재검색과 기존 엔진의 소요 시간 비교',
    () async {
      SharedPreferences.setMockInitialValues({
        'lastUpdateCheck': DateTime.now().millisecondsSinceEpoch,
      });
      final backend = _MeasuredBackend();
      await backend.prepare((_, _) {});
      for (final query in ['아이유 밤편지', '"big buck bunny" & 60fps']) {
        backend.pages = 0;
        backend.received = 0;
        final timer = Stopwatch()..start();
        final first = await backend.search(query);
        final firstMs = timer.elapsedMilliseconds;
        timer.reset();
        final more = await backend.search(query, limit: 40);
        final moreMs = timer.elapsedMilliseconds;
        timer.reset();
        final again = await backend.search(query);
        final againMs = timer.elapsedMilliseconds;
        timer.reset();
        final old = await backend.fetchPlaylist('ytsearch20:$query', limit: 20);
        // ignore: avoid_print
        print(
          '$query  기존 ${timer.elapsedMilliseconds}ms / 첫 검색 ${firstMs}ms / '
          '더 보기 ${moreMs}ms / 재검색 ${againMs}ms / '
          '${first.entries.length} → ${more.entries.length}개 / 직접 조회 ${backend.pages}회',
        );
        expect(backend.pages, inInclusiveRange(1, 2));
        if (backend.pages == 1) {
          expect(backend.received, greaterThanOrEqualTo(40));
        }
        expect(first.entries.length, greaterThan(10));
        expect(first.entries.first.uploader, isNotEmpty);
        expect(first.entries.first.viewCount, isNotNull);
        expect(first.entries.first.durationSeconds, greaterThan(0));
        expect(first.hasMore, isTrue);
        expect(more.entries.length, greaterThan(first.entries.length));
        expect(more.entries.take(first.entries.length), first.entries);
        expect(again.entries, first.entries);
        expect(
          first.entries.any((e) => old.entries.any((o) => o.id == e.id)),
          isTrue,
        );
      }
    },
    skip: !Platform.isWindows || !const bool.fromEnvironment('SEARCH_BENCH'),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
