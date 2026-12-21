/// 목록에는 상대 시각만 제공되기도 한다. 보관함에 '3일 전'이 고정되지 않도록
/// 조회 시각을 기준으로 대략적인 게시 시각을 계산한다.
final _age = RegExp(
  r'(\d{1,4})\s*(초|분|시간|일|주|개월|년|seconds?|minutes?|hours?|days?|weeks?|months?|years?)\s*(?:전|ago)',
  caseSensitive: false,
);

DateTime? parsePublishedTime(String label, {DateTime? now}) {
  final reference = now ?? DateTime.now();
  final match = _age.firstMatch(label);
  if (match == null) {
    return switch (label.trim()) {
      '방금 전' || '방금' || 'just now' => reference,
      '어제' || 'yesterday' => reference.subtract(const Duration(days: 1)),
      _ => null,
    };
  }
  final n = int.parse(match[1]!);
  final age = switch (match[2]!.toLowerCase().replaceFirst(RegExp(r's$'), '')) {
    '초' || 'second' => Duration(seconds: n),
    '분' || 'minute' => Duration(minutes: n),
    '시간' || 'hour' => Duration(hours: n),
    '일' || 'day' => Duration(days: n),
    '주' || 'week' => Duration(days: 7 * n),
    '개월' || 'month' => Duration(days: 30 * n),
    _ => Duration(days: 365 * n),
  };
  return reference.subtract(age);
}

DateTime? videoPublishedAt(Map<String, dynamic> data) {
  for (final key in ['timestamp', 'release_timestamp']) {
    final seconds = data[key];
    if (seconds is num && seconds > 0 && seconds < 253402300800) {
      return DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round());
    }
  }
  for (final key in ['upload_date', 'release_date']) {
    final date = data[key];
    if (date is! String || !RegExp(r'^\d{8}$').hasMatch(date)) continue;
    final parsed = DateTime.tryParse(date);
    if (parsed != null &&
        parsed.month == int.parse(date.substring(4, 6)) &&
        parsed.day == int.parse(date.substring(6))) {
      return parsed;
    }
  }
  return null;
}

String formatPublishedTime(DateTime publishedAt, {DateTime? now}) {
  final age = (now ?? DateTime.now()).difference(publishedAt);
  if (age.isNegative) return '오늘';
  if (age.inDays >= 365) return '${age.inDays ~/ 365}년 전';
  if (age.inDays >= 30) return '${(age.inDays ~/ 30).clamp(1, 11)}개월 전';
  if (age.inDays >= 7) return '${age.inDays ~/ 7}주 전';
  if (age.inDays > 0) return '${age.inDays}일 전';
  if (age.inHours > 0) return '${age.inHours}시간 전';
  if (age.inMinutes > 0) return '${age.inMinutes}분 전';
  return '방금 전';
}

final _views = RegExp(
  r'^(?:조회수\s*)?([\d,]+(?:\.\d+)?)\s*([천만억KMB]?)(?:회| views?)?$',
  caseSensitive: false,
);

int? parseViewCount(String text) {
  if (text == '조회수 없음' || text == 'No views') return 0;
  final match = _views.firstMatch(text.trim());
  if (match == null) return null;
  final count = double.tryParse(match[1]!.replaceAll(',', ''));
  if (count == null || !count.isFinite) return null;
  final unit = switch (match[2]!.toUpperCase()) {
    '천' || 'K' => 1000,
    '만' => 10000,
    'M' => 1000000,
    '억' => 100000000,
    'B' => 1000000000,
    _ => 1,
  };
  return (count * unit).round();
}

/// 10 미만만 소수 한 자리까지 표시하고 나머지는 버린다.
String formatViews(int n) {
  String short(int divisor, String unit) {
    final whole = n ~/ divisor;
    final tenth = n ~/ (divisor ~/ 10) % 10;
    return whole < 10 && tenth != 0 ? '$whole.$tenth$unit' : '$whole$unit';
  }

  if (n >= 100000000) return short(100000000, '억');
  if (n >= 10000) return short(10000, '만');
  if (n >= 1000) return short(1000, '천');
  return '$n';
}
