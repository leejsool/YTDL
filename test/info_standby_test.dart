// 가짜 프로세스의 스트림은 테스트마다 버린다.
// ignore_for_file: close_sinks
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/backend/info_standby.dart';

/// 답과 종료 시각을 테스트에서 정하는 가짜 yt-dlp.
class _Engine implements Process {
  final out = StreamController<List<int>>();
  final err = StreamController<List<int>>();
  final exit = Completer<int>();
  final input = StreamController<List<int>>();
  bool killed = false;

  Future<void> close(int code) async {
    await Future.wait([out.close(), err.close()]);
    exit.complete(code);
  }

  @override
  Stream<List<int>> get stdout => out.stream;
  @override
  Stream<List<int>> get stderr => err.stream;
  @override
  late final IOSink stdin = IOSink(input.sink);
  @override
  Future<int> get exitCode => exit.future;
  @override
  int get pid => 1;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => killed = true;
}

void main() {
  late List<_Engine> engines;
  late InfoStandby standby;
  setUp(() {
    engines = [];
    standby = InfoStandby((_) async {
      final engine = _Engine();
      engine.input.stream.listen((_) {});
      engines.add(engine);
      return engine;
    });
  });

  test('JSON 줄이 오면 엔진이 꺼지기를 기다리지 않고, 엔진 업데이트는 다 꺼진 뒤에 한다', () async {
    final asked = standby.run('https://youtu.be/a', playback: true);
    await pumpEventQueue();
    final engine = engines.single;
    // 한 줄이 여러 조각으로 나뉘어 온다.
    engine.out.add(utf8.encode('[youtube] 안내\n{"id": "a", '));
    await pumpEventQueue();
    engine.out.add(utf8.encode('"title": "제목"}\n'));
    final result = (await asked.timeout(const Duration(seconds: 1)))!;
    expect(result.exitCode, 0);
    expect(jsonDecode(result.stdout as String), {'id': 'a', 'title': '제목'});
    expect(engine.killed, isFalse);

    var updated = false;
    final update = standby.suspend(() async => updated = true);
    await pumpEventQueue();
    expect(updated, isFalse);
    await engine.close(0);
    await update;
    expect(updated, isTrue);
  });

  test('답 없이 끝나면 종료 코드와 오류를 그대로 돌려준다', () async {
    final asked = standby.run('https://youtu.be/a', playback: true);
    await pumpEventQueue();
    engines.single.err.add(utf8.encode('ERROR: 볼 수 없는 영상'));
    await engines.single.close(1);
    final result = (await asked)!;
    expect(result.exitCode, 1);
    expect(result.stderr, contains('볼 수 없는 영상'));
  });
}
