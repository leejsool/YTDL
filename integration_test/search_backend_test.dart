// 진짜 DesktopBackend 로 유튜브 검색을 확인한다(네트워크 필요, 창 안 띄움).
//   flutter test integration_test/search_backend_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/desktop_backend.dart';

void main() {
  test('한글·따옴표가 든 검색어로 제목·썸네일·길이를 가져온다', () async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({
      'lastUpdateCheck': DateTime.now().millisecondsSinceEpoch,
    });
    final b = DesktopBackend();
    await b.prepare((_, _) {});
    for (final q in ['아이유 밤편지', '"big buck bunny" & 60fps']) {
      final sw = Stopwatch()..start();
      final r = await b.search(q);
      // ignore: avoid_print
      print('$q: ${r.entries.length}개, ${sw.elapsedMilliseconds}ms, 첫 결과 ${r.entries.first.title}');
      expect(r.entries.length, greaterThan(10));
      expect(r.entries.every((e) => e.url.startsWith('https://') && e.thumbnail != null), isTrue);
      expect(r.entries.where((e) => e.durationSeconds != null), isNotEmpty);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
