import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/desktop_backend.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ytdl_prepare_');
    // 하루 한 번 하는 엔진 업데이트는 건너뛴다.
    SharedPreferences.setMockInitialValues({
      'lastUpdateCheck': DateTime.now().millisecondsSinceEpoch,
    });
  });

  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test(
    '엔진 준비가 한 번 실패해도 "다시 시도"(prepare 다시 부르기)는 된다',
    () async {
      final backend = DesktopBackend(appDir: dir.path);
      // 엔진 폴더 자리에 파일이 있어 폴더를 못 만든다 → 첫 준비는 실패.
      final blocker = File('${dir.path}\\bin')..writeAsStringSync('x');
      await expectLater(backend.prepare((_, _) {}), throwsA(isA<FileSystemException>()));

      // 원인을 없애고(엔진은 이미 받아 둔 것처럼 둔다) 같은 백엔드로 다시 준비한다.
      blocker.deleteSync();
      for (final f in ['ytdlp\\yt-dlp.exe', 'ffmpeg.exe', 'deno.exe']) {
        File('${dir.path}\\bin\\$f').createSync(recursive: true);
      }
      await backend.prepare((_, _) {});
      expect(Directory('${dir.path}\\bin').existsSync(), isTrue);
    },
    skip: !Platform.isWindows,
  );
}
