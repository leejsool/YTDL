// 음원 편집기를 빠르게 바꿔 끼워도(파일을 연 직후·재생 중에 다른 파일 열기) 앱이 죽지 않는지 확인한다.
// audioplayers_windows 는 로딩·seek 중인 플레이어를 dispose 하면 네이티브에서 접근 위반으로 죽은 적이 있다.
// 네트워크는 필요 없고, 엔진(ffmpeg)이 %LOCALAPPDATA%\YTDL\bin 에 받아져 있어야 한다.
//
//   flutter test integration_test/audio_editor_swap_test.dart -d windows
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ytdl/backend/desktop_backend.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/widgets/audio_editor.dart';

const _dir = r'C:\myapp\tmp\ytdl_it_swap';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('편집기를 빠르게 바꿔 끼워도 죽지 않는다', (t) async {
    final ffmpeg =
        '${Platform.environment['LOCALAPPDATA']}\\YTDL\\bin\\ffmpeg.exe';
    expect(
      File(ffmpeg).existsSync(),
      isTrue,
      reason: '엔진(ffmpeg) 준비 필요: $ffmpeg',
    );
    Directory(_dir).createSync(recursive: true);
    final paths = <String>[];
    for (final hz in [440, 660]) {
      final p = '$_dir\\tone_$hz.mp3';
      if (!File(p).existsSync()) {
        final r = Process.runSync(ffmpeg, [
          '-nostdin',
          '-y',
          '-loglevel',
          'error',
          '-f',
          'lavfi',
          '-i',
          'sine=frequency=$hz:duration=6',
          p,
        ]);
        expect(r.exitCode, 0, reason: '${r.stderr}');
      }
      paths.add(p);
    }

    final backend = DesktopBackend();
    Widget editor(String path) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AudioEditor(
            key: ValueKey(path),
            backend: backend,
            audio: SavedAudio(
              title: path,
              path: path,
              location: _dir,
              srcStart: 0,
              srcEnd: 6,
            ),
            onSaved: (_) {},
          ),
        ),
      ),
    );

    // 바꿔 끼우는 간격을 0ms(로딩 시작 직후)부터 수백 ms(로딩·재생 중)까지 고루 섞는다.
    const gaps = [0, 16, 40, 80, 150, 300, 600];
    for (var i = 0; i < 42; i++) {
      await t.pumpWidget(editor(paths[i % 2]));
      final gap = gaps[i % gaps.length];
      if (gap > 0) await t.pump(Duration(milliseconds: gap));
      // 절반은 재생을 눌러 재생·seek 중에 바꿔 끼운다.
      final play = find.byTooltip('선택 구간 재생');
      if (i.isOdd && play.evaluate().isNotEmpty) {
        await t.tap(play);
        await t.pump(Duration(milliseconds: gap));
      }
    }
    // 마지막 편집기까지 정리되도록 잠시 둔다(늦게 오는 네이티브 콜백에서 죽는지까지 본다).
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  });
}
