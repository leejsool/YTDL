import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

/// audioplayers_windows(4.4.1)는 플레이어를 dispose 하면 네이티브 플레이어 객체를 바로 지운다.
/// 그런데 소스 열기는 그 객체를 붙든 별도 스레드에서 돌고, 미디어 엔진 콜백도 지운 뒤에 올 수 있어서
/// 파일을 연 직후나 재생·seek 중에 dispose 하면 앱이 접근 위반으로 죽는다
/// (편집기에서 파일을 연 직후 다른 파일을 열 때 재현됨: integration_test/audio_editor_swap_test.dart).
/// 그래서 소스를 여는 일은 [trackPlayerWork] 로 기록해 두고, 버릴 때는 [retireAudioPlayer] 로
/// 그 일이 끝나길 기다렸다가 소스를 놓고, 늦게 오는 엔진 이벤트가 지나갈 시간을 둔 뒤 dispose 한다.

final _work = Expando<Future<void>>('audioPlayerWork');

/// [player] 에서 소스를 여는 일([work])을 기록한다. [work] 를 그대로 돌려준다.
Future<T> trackPlayerWork<T>(AudioPlayer player, Future<T> work) {
  final prev = _work[player] ?? Future<void>.value();
  final done = work.then<void>((_) {}, onError: (Object _) {});
  _work[player] = Future.wait([prev, done]).then<void>((_) {});
  return work;
}

/// 늦게 오는 미디어 엔진 이벤트가 지나가도록 소스를 놓은 뒤 dispose 까지 기다리는 시간.
const retireSettle = Duration(milliseconds: 500);

Future<void> _waitWork(AudioPlayer player) async {
  try {
    await _work[player]?.timeout(const Duration(seconds: 15));
  } catch (_) {
    // 소스 열기가 끝나지 않아도 언젠가는 버린다.
  }
}

/// 화면이 사라질 때 플레이어를 안전하게 버린다. 기다리지 않아도 된다(unawaited 로 부른다).
Future<void> retireAudioPlayer(AudioPlayer? player) async {
  if (player == null) return;
  await _waitWork(player);
  try {
    await player.release();
  } catch (_) {}
  await Future<void>.delayed(retireSettle);
  // 기다리는 사이에 시작된 일(화면이 사라지기 직전에 누른 재생 등)이 있으면 그것도 끝나길 기다린다.
  await _waitWork(player);
  try {
    await player.dispose();
  } catch (_) {}
}
