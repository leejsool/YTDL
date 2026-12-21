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
      final logs = await Future.wait([
        process.stdout.transform(decoder).join(),
        process.stderr.transform(decoder).join(),
        process.stdin.close().then((_) => ''),
      ], eagerError: true);
      final code = await process.exitCode;
      return ProcessResult(process.pid, code, logs[0], logs[1]);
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
