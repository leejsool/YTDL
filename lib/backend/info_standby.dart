import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// yt-dlp 초기화는 미리 하되 주소는 사용자가 고른 뒤에만 전달한다.
/// 재생용과 다운로드용 인자가 달라 탭을 바꿀 때 대기 프로세스 하나만 교체한다.
class InfoStandby {
  InfoStandby(this.start);

  final Future<Process> Function(List<String> args) start;
  Future<Process?>? _pending;
  bool? _playback;
  int _updating = 0;

  /// 답은 냈지만 아직 꺼지는 중인 프로세스들. 엔진 파일을 바꾸기 전에 다 꺼질 때까지 기다린다.
  final _closing = <Future<void>>{};

  static List<String> args(bool playback) => [
    '--no-playlist',
    '--extractor-args',
    // 재생은 한 클라이언트의 영상·소리만 먼저 찾는다. 전체 형식은 일반 조회에서 받는다.
    playback ? 'youtube:skip=hls;player_client=visionos' : 'youtube:skip=hls',
    '--dump-single-json',
    if (playback) ...['--retries', '0', '--extractor-retries', '0'],
  ];

  Future<void> configure(bool? playback) async {
    if (_playback != playback) {
      _playback = playback;
      if (_pending != null) await _release();
    }
    _prepare();
  }

  void _prepare() {
    final mode = _playback;
    if (mode != null && _updating == 0) _pending ??= _start(mode);
  }

  Future<Process?> _start(bool playback) async {
    try {
      return await start([...args(playback), '--batch-file', '-']);
    } on Exception {
      return null;
    }
  }

  Future<Process?>? _take() {
    final pending = _pending;
    _pending = null;
    return pending;
  }

  Future<void> _release() async {
    final process = await _take();
    if (process != null) {
      process.kill();
      try {
        await Future.wait([
          process.stdin.close(),
          process.stdout.drain<void>(),
          process.stderr.drain<void>(),
          process.exitCode,
        ]);
      } on IOException {
        // 대기 중에 이미 끝난 프로세스의 파이프일 수 있다.
      }
    }
  }

  Future<T> suspend<T>(Future<T> Function() update) async {
    _updating++;
    try {
      await _release();
      await Future.wait(_closing.toList());
      return await update();
    } finally {
      _updating--;
      _prepare();
    }
  }

  /// 준비된 엔진이 없을 때 일반 조회는 플랫폼에 맡기고, 재생용은 즉시 실행한다.
  Future<ProcessResult?> run(String url, {required bool playback}) async {
    if (url.contains(RegExp(r'\s'))) return null;
    final pending = _playback == playback ? _take() : null;
    final process = await (pending ?? (playback ? _start(true) : null));
    if (process == null) return null;
    // 느린 재생용 조회는 중단하고 원래의 전체 조회로 돌아간다.
    final timer = playback
        ? Timer(const Duration(seconds: 10), process.kill)
        : null;
    try {
      process.stdin.add(utf8.encode('$url\n'));
      const decoder = Utf8Decoder(allowMalformed: true);
      final out = StringBuffer();
      final answered = Completer<String>();
      final stdoutDone = process.stdout.transform(decoder).transform(const LineSplitter()).forEach((line) {
        out.writeln(line);
        if (line.startsWith('{') && !answered.isCompleted) answered.complete(line);
      });
      final finished = Future.wait<Object?>([
        stdoutDone,
        process.stderr.transform(decoder).join(),
        process.stdin.close(),
      ], eagerError: true).then((logs) async =>
          ProcessResult(process.pid, await process.exitCode, out.toString(), logs[1]! as String));
      // yt-dlp 는 JSON 한 줄을 내놓은 뒤 꺼지는 데 1초 가까이 걸린다. 그 줄이 오면 기다리지 않고 바로 쓴다.
      final result = await Future.any([
        finished,
        answered.future.then((line) => ProcessResult(process.pid, 0, line, '')),
      ]);
      late final Future<void> closing;
      closing = finished
          .then<void>((_) {}, onError: (_) {})
          .whenComplete(() => _closing.remove(closing));
      _closing.add(closing);
      return result;
    } on IOException {
      process.kill();
      await process.exitCode;
      return null;
    } finally {
      timer?.cancel();
      _prepare();
    }
  }
}
