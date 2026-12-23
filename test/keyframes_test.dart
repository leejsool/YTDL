import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/util/keyframes.dart';

void main() {
  Duration ms(int value) => Duration(milliseconds: value);

  test('유튜브 mp4 앞부분에서 키프레임 시각을 읽는다', () {
    // Big Buck Bunny 1080p60(itag 299)의 실제 앞 2250바이트(ftyp + moov + sidx).
    final head = File('test/fixtures/bbb_299_head.mp4').readAsBytesSync();
    final frames = readKeyframes(head)!;
    expect(frames, hasLength(123));
    expect(frames.take(5).map((f) => f.inMilliseconds), [0, 4033, 8366, 13233, 20133]);
    expect(frames.last, lessThan(const Duration(minutes: 10, seconds: 35)));

    // 조각조각 들어오는 동안에는 아직 모른다고 한다.
    for (final length in [0, 7, 28, 742, 760, head.length - 1]) {
      expect(readKeyframes(Uint8List.sublistView(head, 0, length)), isNull, reason: '$length 바이트');
    }
  });

  test('시각표가 없거나 잘못된 파일은 빈 목록', () {
    expect(readKeyframes(Uint8List.fromList([0x1a, 0x45, 0xdf, 0xa3, 0x9f, 0x42, 0x86, 0x81])), isEmpty);
    Uint8List box(String type, int size) {
      final bytes = Uint8List(size)..setAll(4, type.codeUnits);
      ByteData.sublistView(bytes).setUint32(0, size);
      return bytes;
    }

    final ftyp = box('ftyp', 16);
    expect(readKeyframes(Uint8List.fromList([...ftyp, ...box('mdat', 64)])), isEmpty);
    expect(readKeyframes(Uint8List.fromList([...ftyp, ...box('sidx', 12)])), isEmpty);
    expect(readKeyframes(Uint8List.fromList([...ftyp, ...box('sidx', 40)])), isEmpty);
  });

  test('조금 건너뛸 때 가까운 키프레임으로 맞추고, 멀면 정확한 자리로 간다', () {
    final frames = [0, 4033, 8367, 13233, 20133].map(ms).toList();
    Duration go(int from, int to) => snapToKeyframe(frames, ms(from), ms(to));
    // +5초: 1.5초 안에 키프레임이 있으면 앞이든 뒤든 그 자리(1/1000초로 잘려도 앞으로 넘어가지 않게 2ms 뒤).
    expect(go(4500, 9500), ms(8369));
    expect(go(7000, 12000), ms(13235));
    // 가까운 키프레임이 없으면 그대로.
    expect(go(11000, 16000), ms(16000));
    // 키프레임 바로 뒤는 금방 풀리므로 그대로.
    expect(go(3500, 8500), ms(8500));
    // -5초, 그리고 2초는 0.6초 안에서만 맞춘다.
    expect(go(18000, 13000), ms(13235));
    expect(go(7000, 9000), ms(9000));
    expect(go(6900, 8900), ms(8369));
    // 멀리 건너뛰어도 1.5초보다 멀리 맞추지 않는다.
    expect(go(0, 16000), ms(16000));
    expect(snapToKeyframe(const [], ms(0), ms(5000)), ms(5000));
    // 어디서 건너뛰어도 방향이 뒤집히거나 제자리에 머물지 않는다.
    for (var from = 5000; from < 15000; from += 130) {
      for (final step in [2000, 5000, -2000, -5000]) {
        final moved = (go(from, from + step) - ms(from)).inMilliseconds;
        expect(moved * step.sign, greaterThan(step.abs() * .6));
      }
    }
  });
}
