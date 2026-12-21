// Windows에서 flutter test --dart-define=LOOKUP_BENCH=true test/lookup_latency_test.dart 로 실행한다.
// 인터넷 연결이 필요하다. 실제 영상을 내려받지 않고 조회 시간만 비교한다.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/desktop_backend.dart';
import 'package:ytdl/models.dart';

void main() {
  test(
    '일반 조회와 미리 실행한 조회의 영상 정보 비교',
    () async {
      const url = 'https://www.youtube.com/watch?v=jNQXAC9IVRw';
      SharedPreferences.setMockInitialValues({
        'lastUpdateCheck': DateTime.now().millisecondsSinceEpoch,
      });
      final backend = DesktopBackend();
      final watch = Stopwatch()..start();
      final quick = Completer<MediaInfo>();
      int? titleMs;
      int? durationMs;
      backend.loadQuickInfo(url, (info) {
        titleMs ??= watch.elapsedMilliseconds;
        if (info.durationSeconds > 0 && !quick.isCompleted) {
          durationMs = watch.elapsedMilliseconds;
          quick.complete(info);
        }
      });
      await backend.prepare((_, _) {});
      addTearDown(() => backend.setInfoStandby(false));

      final preparedMs = watch.elapsedMilliseconds;
      final cold = await backend.fetchInfo(url);
      final fullMs = watch.elapsedMilliseconds;
      final coldMs = fullMs - preparedMs;
      // ignore: avoid_print
      print('시작 후 제목 ${titleMs}ms / 길이 ${durationMs}ms / 상세 ${fullMs}ms');
      final early = await quick.future.timeout(const Duration(seconds: 3));
      expect(early.id, cold.id);
      expect(early.title, cold.title);
      expect(early.durationSeconds, cold.durationSeconds);
      await backend.setInfoStandby(true);
      // 사용자가 앱을 열고 주소를 입력하기까지의 간격을 흉내 낸다.
      await Future<void>.delayed(const Duration(seconds: 6));
      watch.reset();
      final warm = await backend.fetchInfo(url);
      final warmMs = watch.elapsedMilliseconds;
      // 네트워크 상태에 따라 달라지는 시간은 참고용으로만 출력한다.
      // ignore: avoid_print
      print('일반 ${coldMs}ms / 준비 후 ${warmMs}ms');
      expect(warm.id, cold.id);
      expect(warm.title, cold.title);
      expect(warm.durationSeconds, cold.durationSeconds);
      expect(
        warm.formats.map((f) => f.id),
        unorderedEquals(cold.formats.map((f) => f.id)),
      );
      expect(warm.reusableJson, isNotNull);
      expect(warm.previewAudioUrl, isNotNull);
      await backend.setInfoStandby(true, playback: true);
      await Future<void>.delayed(const Duration(seconds: 6));
      watch.reset();
      final playback = await backend.fetchPlaybackInfo(url);
      // ignore: avoid_print
      print('같은 영상 준비 후 전체 조회 ${warmMs}ms / 재생용 조회 ${watch.elapsedMilliseconds}ms');
      expect(playback?.id, cold.id);
      expect(playback?.canPlay, isTrue);
      expect(playback?.reusableJson, isNull);
    },
    skip: !Platform.isWindows || !const bool.fromEnvironment('LOOKUP_BENCH'),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
