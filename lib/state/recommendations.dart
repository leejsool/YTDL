import 'dart:math' as math;

import '../models.dart';
import '../util/oembed.dart';
import 'playback_library.dart';

final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

/// "EP12", "제3회", "2026", "1080p" 처럼 주제를 알려 주지 않는 번호.
final _number = RegExp(
  r'^(?:제|ep|e|s|no|vol|part|시즌)?\d+(?:st|nd|rd|th|p|k|fps|회|화|편|부|강|탄|차|년|월|일|분|초|시간|만|원|위|개)?$',
);

/// "없어요", "합니다", "했는데" 처럼 문장을 잇거나 끝맺는 말.
final _ending = RegExp(r'^.+(?:[가-힣]요|니다|는데|한다|했다|하는|되는|만한|에서|으로|까지|에게)$');
const _noise = {
  'the', 'and', 'for', 'with', 'you', 'official', 'video', 'audio', 'lyrics', //
  'mv', 'hd', 'uhd', '4k', 'full', 'shorts', 'youtube', 'live', 'ep', 'eng',
  'sub', 'feat', 'ft', 'vs', 'of', 'in', 'on', 'to', 'is', 'my', 'me',
  '영상', '공식', '다시보기', '모음', '최신', '풀버전', '하이라이트', '선공개', '예고',
  '예고편', '자막', '라이브', '그리고', '하는', '있는', '없는', '이유', '진짜',
  '오늘', '지금', '방법', '최초', '공개', '이런', '이렇게', '합니다', '입니다',
};

Set<String> _keywords(String title) => {
  for (final match in _word.allMatches(title.toLowerCase()))
    if (match[0]!.length > 1 &&
        !_noise.contains(match[0]) &&
        !_number.hasMatch(match[0]!) &&
        !_ending.hasMatch(match[0]!))
      match[0]!,
};

Set<String> _channelKeys(PlaylistEntry video) => {
  ?video.channelId,
  if (video.uploader.trim().isNotEmpty) video.uploader.trim(),
};

/// 이 기기에 남은 기록으로 만든 취향. 최근에 본 몇 개가 아니라 기록 전체를 본다.
///
/// - 재생이력: 최근일수록 무겁지만 천천히 줄어서(30개마다 절반) 오래된 취향도 남는다.
///   여러 번 제대로 본 영상은 무겁게, 열자마자 닫은 영상은 가볍게 친다.
/// - 즐겨찾기 > 직접 만든 재생목록 > 나중에 볼 영상 순으로 더한다.
/// - 구독한 채널은 채널 점수에 더한다.
class TasteProfile {
  TasteProfile({
    List<PlaylistEntry> history = const [],
    int Function(PlaylistEntry video)? plays,
    List<PlaylistEntry> favorites = const [],
    List<PlaylistEntry> playlists = const [],
    List<PlaylistEntry> later = const [],
    List<YoutubeChannel> subscriptions = const [],
  }) {
    void add(PlaylistEntry video, double weight) {
      final id = youtubeVideoId(video.url);
      if (id == null) return;
      final known = _videos[id];
      _videos[id] = (
        video: known?.video ?? video,
        weight: (known?.weight ?? 0) + weight,
      );
    }

    for (final (i, video) in history.indexed) {
      final count = plays?.call(video) ?? 1;
      final attention = count == 0
          ? .25
          : math.min(2.5, 1 + .5 * math.log(count) / math.ln2);
      add(video, (.35 + .65 * math.pow(.5, i / 30)) * attention);
    }
    for (final video in favorites) {
      add(video, 1.5);
    }
    for (final video in playlists) {
      add(video, 1);
    }
    for (final video in later) {
      add(video, .6);
    }

    final counts = <String, int>{};
    for (final (:video, :weight) in _videos.values) {
      for (final word in _keywords(video.title)) {
        topics[word] = (topics[word] ?? 0) + weight;
        counts[word] = (counts[word] ?? 0) + 1;
      }
      for (final key in _channelKeys(video)) {
        channels[key] = (channels[key] ?? 0) + weight;
      }
    }
    repeated = {
      for (final MapEntry(:key, :value) in counts.entries)
        if (value > 1) key,
    };
    // 한 영상에만 나온 낱말은 취향인지 우연인지 알 수 없어 약하게 본다.
    topics.updateAll(
      (word, weight) => repeated.contains(word) ? weight : weight * .3,
    );
    for (final channel in subscriptions) {
      _subscribed.add(channel.name);
      for (final key in {channel.id, channel.name}) {
        channels[key] = (channels[key] ?? 0) + 2;
      }
    }
  }

  factory TasteProfile.of(PlaybackLibrary library) => TasteProfile(
    history: library.history,
    plays: library.plays,
    favorites: library.entries(PlaybackLibrary.favorites),
    playlists: [for (final name in library.playlists) ...library.entries(name)],
    later: library.entries(PlaybackLibrary.later),
    subscriptions: library.subscriptions,
  );

  final _videos = <String, ({PlaylistEntry video, double weight})>{};
  final _subscribed = <String>[];

  /// 제목 낱말·채널별 관심도(클수록 자주, 무겁게 본 것).
  final topics = <String, double>{};
  final channels = <String, double>{};

  /// 서로 다른 영상 두 개 이상에 나온 낱말.
  late final Set<String> repeated;

  bool get isEmpty => _videos.isEmpty && channels.isEmpty;
  bool knows(PlaylistEntry video) =>
      _videos.containsKey(youtubeVideoId(video.url) ?? video.id);

  /// 관련 영상을 물어볼 기준 영상. 관심도에 비례해 기록 전체에서 뽑되 채널과 주제가 겹치지 않게 한다.
  /// [round] 가 같으면 같은 영상이 나오고, 새로고침으로 바꾸면 다른 영상이 섞인다.
  List<PlaylistEntry> seeds({int count = 5, int round = 0}) {
    double draw(({PlaylistEntry video, double weight}) item) {
      final random = math.Random(item.video.id.hashCode ^ (round * 7919));
      return math.pow(random.nextDouble(), 1 / item.weight).toDouble();
    }

    final order = [
      for (final item in _videos.values) (video: item.video, key: draw(item)),
    ]..sort((a, b) => b.key.compareTo(a.key));
    final picked = <PlaylistEntry>[];
    final used = <String>{};
    // 채널도 주제도 겹치지 않게 고르고, 모자라면 주제, 그다음 채널이 겹치는 것도 넣는다.
    for (final keysOf in <Set<String> Function(PlaylistEntry)>[
      (video) => {
        ..._channelKeys(video),
        ..._keywords(video.title).where(repeated.contains),
      },
      _channelKeys,
      (_) => const {},
    ]) {
      for (final (:video, key: _) in order) {
        if (picked.length == count) return picked;
        if (picked.contains(video) || keysOf(video).any(used.contains)) {
          continue;
        }
        used
          ..addAll(_channelKeys(video))
          ..addAll(_keywords(video.title));
        picked.add(video);
      }
    }
    return picked;
  }

  /// 유튜브에 검색할 말 최대 두 개. 여러 영상에 되풀이된 주제를 쓰고, 없으면 자주 본 채널,
  /// 그것도 없으면 가장 관심이 큰 영상의 채널을 쓴다(제목 한 줄만으로는 주제를 알기 어렵다). 주소나 시청 목록은 보내지 않는다.
  List<String> queries({int round = 0}) {
    final ranked = repeated.toList()
      ..sort((a, b) => topics[b]!.compareTo(topics[a]!));
    final found = <String>[];
    final used = <String>{};
    for (final word in ranked) {
      // "클래식 기타" 를 골랐으면 "클래식기타" 는 같은 주제로 본다.
      if (used.any((e) => word.contains(e) || e.contains(word))) continue;
      // 같은 영상들에 함께 나온 낱말을 붙여 뜻을 좁힌다("우주" → "우주 탐사").
      final together = <String, double>{};
      for (final (:video, :weight) in _videos.values) {
        final words = _keywords(video.title);
        if (!words.contains(word)) continue;
        for (final other in words) {
          if (other != word && repeated.contains(other)) {
            together[other] = (together[other] ?? 0) + weight;
          }
        }
      }
      final partner = together.entries
          .where((e) => e.value >= topics[word]! * .5)
          .fold<MapEntry<String, double>?>(
            null,
            (best, e) => best == null || e.value > best.value ? e : best,
          );
      used.addAll([word, ?partner?.key]);
      found.add(partner == null ? word : '$word ${partner.key}');
      if (found.length == 6) break;
    }
    final names =
        {
            for (final (:video, weight: _) in _videos.values)
              if (video.uploader.trim().isNotEmpty) video.uploader.trim(),
            ..._subscribed,
          }.where((name) => channels[name]! >= 2).toList()
          ..sort((a, b) => channels[b]!.compareTo(channels[a]!));
    found.addAll(names.take(4).where((name) => !found.contains(name)));
    if (found.isEmpty && _videos.isNotEmpty) {
      final video = _videos.values
          .reduce((a, b) => b.weight > a.weight ? b : a)
          .video;
      final channel = video.uploader.trim();
      final query = channel.isEmpty
          ? _keywords(video.title).take(4).join(' ')
          : channel;
      if (query.isNotEmpty) found.add(query);
    }
    if (found.length <= 2) return found;
    final start = round * 2 % found.length;
    return [found[start], found[(start + 1) % found.length]];
  }

  /// 취향과 얼마나 맞는지(0 ~ 2.7 정도). 업로드 시기는 보지 않는다.
  double affinity(PlaylistEntry video) {
    double top(Iterable<double> values) => values.fold(0, math.max);
    // 기록이 적으면 한 번 나온 낱말이 최고 관심사로 부풀지 않게 1 이상으로 나눈다.
    final maxTopic = math.max(1, top(topics.values));
    final maxChannel = math.max(1, top(channels.values));
    final matches = [
      for (final word in _keywords(video.title))
        if (topics[word] case final weight?) weight / maxTopic,
    ]..sort((a, b) => b.compareTo(a));
    final topic = math.min(1.5, matches.take(3).fold(0.0, (a, b) => a + b));
    final channel =
        top(_channelKeys(video).map((key) => channels[key] ?? 0)) / maxChannel;
    return topic + 1.2 * channel;
  }
}

/// 후보 목록들([pages]: 기준 영상마다의 관련 영상과 검색 결과)을 취향 순으로 정렬한다.
///
/// 유튜브가 앞에 준 영상, 여러 목록에 함께 나온 영상, 취향과 맞는 영상이 앞에 온다.
/// 한 채널이나 한 목록이 몰리면 점수를 깎아 섞는다. 이미 봤거나 저장한 영상과 생방송은 뺀다.
List<PlaylistEntry> rankRecommendations(
  TasteProfile profile,
  List<List<PlaylistEntry>> pages, {
  int limit = 40,
}) {
  final candidates =
      <String, ({PlaylistEntry video, double score, int page})>{};
  for (final (p, page) in pages.indexed) {
    final inPage = <String>{};
    for (final (i, video) in page.indexed) {
      if (video.isLive || profile.knows(video) || !inPage.add(video.id)) {
        continue;
      }
      final place = 1 / (1 + .15 * i);
      final known = candidates[video.id];
      candidates[video.id] = known == null
          ? (
              video: video,
              score:
                  place +
                  profile.affinity(video) +
                  .3 * math.log((video.viewCount ?? 0) + 1) / math.ln10 / 8,
              page: p,
            )
          : (video: known.video, score: known.score + place, page: known.page);
    }
  }

  final left = candidates.values.toList();
  final picked = <PlaylistEntry>[];
  final fromChannel = <String, int>{};
  final fromPage = <int, int>{};
  String channelOf(PlaylistEntry video) => video.channelId ?? video.uploader;
  while (left.isNotEmpty && picked.length < limit) {
    var best = 0;
    var bestScore = double.negativeInfinity;
    for (final (i, item) in left.indexed) {
      final score =
          item.score -
          .7 * (fromChannel[channelOf(item.video)] ?? 0) -
          .1 * (fromPage[item.page] ?? 0);
      if (score > bestScore) {
        best = i;
        bestScore = score;
      }
    }
    final item = left.removeAt(best);
    final channel = channelOf(item.video);
    fromPage[item.page] = (fromPage[item.page] ?? 0) + 1;
    if (channel.isNotEmpty) {
      final count = fromChannel[channel] ?? 0;
      if (count >= 4) continue;
      fromChannel[channel] = count + 1;
    }
    picked.add(item.video);
  }
  return picked;
}
