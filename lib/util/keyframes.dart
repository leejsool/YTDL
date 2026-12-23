import 'dart:typed_data';

/// 유튜브 mp4 스트림의 앞부분([head])에서 키프레임 시각표(`sidx` 상자)를 읽는다.
///
/// 유튜브의 영상 전용 mp4 는 `ftyp` → `moov` → `sidx` 순서로 시작하고, `sidx` 에는 몇 초짜리 조각마다의 길이가
/// 있다. 조각은 키프레임으로 시작하므로 조각의 시작 시각이 곧 키프레임 시각이다(조각 안에 더 있을 수는 있다).
///
/// 아직 [head] 가 모자라면 null, 시각표가 없는 파일(webm 등)이면 빈 목록을 돌려준다.
List<Duration>? readKeyframes(Uint8List head) {
  final data = ByteData.sublistView(head);
  var at = 0;
  while (true) {
    if (at + 8 > head.length) return null;
    final size = data.getUint32(at);
    final type = String.fromCharCodes(head, at + 4, at + 8);
    // 첫 상자가 ftyp 가 아니면 mp4 가 아니다. 크기 0·1(끝까지·64비트)은 앞부분 상자에는 쓰이지 않는다.
    if ((at == 0 && type != 'ftyp') || size < 8 || type == 'mdat' || type == 'moof') return const [];
    if (type != 'sidx') {
      at += size;
      continue;
    }
    if (at + size > head.length) return null;
    return _readSidx(ByteData.sublistView(head, at + 8, at + size));
  }
}

List<Duration> _readSidx(ByteData box) {
  // version(1) flags(3) reference_ID(4) timescale(4) 첫 시각·첫 위치(각 4 또는 8) reserved(2) 개수(2)
  if (box.lengthInBytes < 12) return const [];
  final wide = box.getUint8(0) != 0;
  final entries = wide ? 32 : 24;
  if (box.lengthInBytes < entries) return const [];
  final scale = box.getUint32(8);
  final count = box.getUint16(entries - 2);
  if (scale == 0 || box.lengthInBytes < entries + count * 12) return const [];
  var time = wide ? box.getUint64(12) : box.getUint32(12);
  final frames = <Duration>[];
  for (var i = 0; i < count; i++) {
    final at = entries + i * 12;
    // 맨 위 비트: 조각이 키프레임(SAP)으로 시작한다.
    if (box.getUint8(at + 8) & 0x80 != 0) {
      frames.add(Duration(microseconds: time * Duration.microsecondsPerSecond ~/ scale));
    }
    time += box.getUint32(at + 4);
  }
  return frames;
}

/// 조금 건너뛸 때([from] → [to]) 실제로 갈 위치. 바로 옆에 키프레임이 있으면 그 자리로 맞춘다.
///
/// 플레이어는 앞쪽 키프레임부터 [to] 까지의 장면을 모두 풀어야 해서 키프레임에서 멀수록 오래 걸린다.
/// 키프레임에서 시작하면 바로 나온다. 건너뛰는 거리의 30%(많아도 1.5초) 안에서만 맞추므로 방향이 뒤집히거나 제자리에 머물지 않는다.
Duration snapToKeyframe(List<Duration> frames, Duration from, Duration to) {
  // 이만큼은 풀어도 금방이라 정확한 자리로 간다.
  const cheap = Duration(milliseconds: 300);
  const most = Duration(milliseconds: 1500);
  var reach = (to - from).abs() * .3;
  if (reach > most) reach = most;
  Duration? best;
  for (final frame in frames) {
    final off = (frame - to).abs();
    if (frame <= to && to - frame <= cheap) return to;
    if (off <= reach && (best == null || off < (best - to).abs())) best = frame;
    if (frame > to) break;
  }
  // 시각을 1/1000초로 자를 때 키프레임보다 앞이 되면 그 앞 키프레임부터 풀게 되므로 조금 뒤로 준다.
  return best == null ? to : best + const Duration(milliseconds: 2);
}
