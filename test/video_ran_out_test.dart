import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/widgets/stream_player.dart';

void main() {
  bool ranOut(Map<String, dynamic> cache, double at, {int duration = 60}) => videoRanOut(
    cache,
    position: Duration(milliseconds: (at * 1000).round()),
    duration: Duration(seconds: duration),
  );

  test('끊긴 영상을 받아 둔 끝까지 다 봤을 때만 알린다', () {
    // 유튜브가 뒷부분을 거절한 뒤 mpv 가 알려 준 값.
    const cut = {'eof': true, 'cache-end': 12.5};
    expect(ranOut(cut, 11), isFalse, reason: '받아 둔 영상이 남았다');
    expect(ranOut(cut, 12.6), isTrue);
    expect(ranOut(cut, 21), isTrue, reason: '끊긴 뒤쪽으로 건너뛰었다');
    expect(ranOut({'eof': true}, 30), isTrue, reason: '받아 둔 것이 없다');
  });

  test('아직 다시 연결하는 중이거나 진짜 끝이면 아니다', () {
    expect(ranOut({'eof': false, 'cache-end': 12.466}, 12.4), isFalse);
    expect(ranOut({'eof': true, 'cache-end': 59.966}, 59.95), isFalse);
    // 소리보다 조금 일찍 끝나는 영상.
    expect(ranOut({'eof': true, 'cache-end': 58.2}, 59), isFalse);
  });
}
