import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/backend.dart';
import 'package:ytdl/main.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/state/playback_library.dart';
import 'package:ytdl/state/recommendations.dart';
import 'package:ytdl/state/video_catalog.dart';
import 'package:ytdl/util/preview_media.dart';
import 'package:ytdl/util/video_metadata.dart';
import 'package:ytdl/util/youtube_url.dart';
import 'package:ytdl/widgets/playback_tile.dart';
import 'package:ytdl/widgets/video_comments.dart';

const channelId = 'UCLA_DiR1FfKNvjuUpBHmylQ';
const first = PlaylistEntry(
  channelId: channelId,
  channelIcon: 'https://yt3.ggpht.com/icon',
  id: 'AAAAAAAAAAA',
  title: '우주 탐사 영상',
  url: 'https://youtu.be/AAAAAAAAAAA',
  uploader: '첫 채널',
  viewCount: 550000,
);
const second = PlaylistEntry(
  id: 'BBBBBBBBBBB',
  title: '달 탐사 영상',
  url: 'https://youtu.be/BBBBBBBBBBB',
  uploader: '둘째 채널',
);

const hot = PlaylistEntry(
  id: 'HHHHHHHHHHH',
  title: '이번 주 인기 영상',
  url: 'https://youtu.be/HHHHHHHHHHH',
  uploader: '인기 채널',
);

class _Backend extends Backend {
  final related = <String>[];
  int hotRequests = 0;
  @override
  Future<List<PlaylistEntry>> relatedVideos(String id) async {
    related.add(id);
    return const [second];
  }

  @override
  Future<List<PlaylistEntry>> loadHotVideos() async {
    hotRequests++;
    return const [hot];
  }

  final playlists = <(String, int)>[];
  final searches = <String>[];
  @override
  Future<PlaylistInfo> fetchPlaylist(String url, {int limit = 200}) async {
    playlists.add((url, limit));
    return PlaylistInfo(
      url: url,
      channelId: channelId,
      title: '첫 채널 - Videos',
      uploader: first.uploader,
      entries: const [first],
      totalCount: limit == 30 ? 31 : 1,
    );
  }

  final requests = <String>[];
  int directRequests = 0;
  Future<MediaInfo?> Function()? direct;
  @override
  Future<MediaInfo?> fetchDirectInfo(String url) async {
    directRequests++;
    return direct?.call();
  }

  DateTime? published;
  @override
  Future<DateTime?> publishedAt(String id) async => published;

  final standbys = <bool?>[];
  @override
  Future<void> setInfoStandby(bool enabled, {bool playback = false}) async =>
      standbys.add(enabled ? playback : null);

  int playbackRequests = 0;
  Future<MediaInfo?> Function()? quick;
  @override
  Future<MediaInfo?> fetchPlaybackInfo(String url) async {
    playbackRequests++;
    return quick?.call();
  }

  final downloads = <(String, MediaKind)>[];
  Completer<void>? gate;

  @override
  Future<void> prepare(SetupCallback onStatus) async {}
  @override
  Future<double> measureGain(
    String source,
    CancelToken token, {
    bool remote = false,
    double? startSec,
    double? endSec,
  }) async => 0;
  @override
  String get saveLocationLabel => 'Downloads/YTDL';
  @override
  void loadQuickInfo(String url, void Function(MediaInfo) onInfo) {}
  @override
  Future<MediaInfo> fetchInfo(String url) async {
    requests.add(url);
    await gate?.future;
    return (url == first.url ? first : second).preview;
  }

  @override
  Future<SearchResults> search(String query, {int limit = 20}) async {
    searches.add(query);
    return SearchResults(
      query: query,
      limit: limit,
      entries: const [first, second],
    );
  }

  @override
  Future<DownloadResult> download(
    String url,
    DownloadOptions options,
    void Function(DownloadProgress) onProgress,
    CancelToken token,
  ) async {
    downloads.add((url, options.kind));
    return const DownloadResult(location: 'Downloads/YTDL');
  }

  @override
  Future<DownloadResult> trimAudio(
    String srcPath,
    double startSec,
    double endSec,
    String outBaseName, {
    AudioGain gain = const AudioGain.none(),
  }) async => throw UnimplementedError();
  @override
  Future<String> updateEngine() async => '';
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final playable = MediaInfo(
    id: first.id,
    title: first.title,
    uploader: first.uploader,
    url: first.url,
    durationSeconds: 120,
    previewAudioUrl: 'audio',
    videoStreams: const [
      VideoStream(url: 'video', height: 720, vcodec: 'avc1'),
    ],
  );

  test('바로 묻는 조회는 엔진 준비나 진행 중인 전체 조회를 기다리지 않는다', () async {
    final backend = _Backend()..direct = () async => playable;
    final catalog = VideoCatalog(backend)..ready = Completer<void>().future;
    expect(await catalog.play(first.url), same(playable));
    expect(await catalog.play(first.url), same(playable));
    expect(backend.directRequests, 1);
    expect(backend.playbackRequests, 0);
    expect(backend.requests, isEmpty);
    // 다운로드용 전체 정보로 쓰지 않는다.
    expect(catalog.cached(first.url), isNull);

    final busy = _Backend()
      ..direct = (() async => playable)
      ..gate = Completer<void>();
    final other = VideoCatalog(busy);
    await other.prepare((_, _) {});
    final full = other.fetch(first.url);
    expect(await other.play(first.url), same(playable));
    busy.gate!.complete();
    expect(await other.play(first.url), same(playable));
    expect(await other.play(first.url), same(await full));
  });

  test('재생 탭의 대기 엔진은 바로 묻는 조회가 안 될 때만 재생용으로 둔다', () async {
    final backend = _Backend()..direct = () async => playable;
    final catalog = VideoCatalog(backend);
    await catalog.prepare((_, _) {});
    backend.standbys.clear();
    catalog.setStandby(true);
    await catalog.play(first.url);
    expect(backend.standbys, [false]);
    backend.direct = null;
    await catalog.play(second.url);
    expect(backend.standbys, [false, true]);
    await catalog.play('https://youtu.be/CCCCCCCCCCC');
    expect(backend.standbys, [false, true]);
    catalog.setStandby(null);
    expect(backend.standbys, [false, true, null]);
  });

  test('바로 묻는 조회가 안 되면 진행 중인 전체 조회나 엔진의 재생용 조회를 쓴다', () async {
    for (final direct in <Future<MediaInfo?> Function()?>[
      null,
      () async => throw const FormatException(),
      () async => first.preview,
    ]) {
      final backend = _Backend()
        ..direct = direct
        ..quick = () async => playable;
      final catalog = VideoCatalog(backend);
      await catalog.prepare((_, _) {});
      expect(await catalog.play(first.url), same(playable));
      expect(backend.playbackRequests, 1);
      expect(backend.requests, isEmpty);
    }
    final backend = _Backend()..gate = Completer<void>();
    final catalog = VideoCatalog(backend);
    await catalog.prepare((_, _) {});
    final full = catalog.fetch(first.url);
    final played = catalog.play(first.url);
    await Future<void>.delayed(Duration.zero);
    backend.gate!.complete();
    expect(await played, same(await full));
    expect(backend.playbackRequests, 0);
    expect(backend.requests, [first.url]);
  });

  test('재생용 조회를 공유하되 다운로드·주소 갱신에는 전체 정보를 쓴다', () async {
    final backend = _Backend()..quick = () async => playable;
    final catalog = VideoCatalog(backend);
    await catalog.prepare((_, _) {});
    final both = await Future.wait([
      catalog.play(first.url),
      catalog.play('https://www.youtube.com/watch?v=${first.id}'),
    ]);
    expect(both, [playable, playable]);
    expect(await catalog.play(first.url), same(playable));
    expect(backend.playbackRequests, 1);
    expect(backend.requests, isEmpty);
    expect(catalog.cached(first.url), isNull);
    final full = await catalog.fetch(first.url);
    expect(await catalog.play(first.url), same(full));
    await catalog.fetch(first.url, refresh: true);
    expect(backend.requests, [first.url, first.url]);
  });

  test('재생용 조회 실패·스트림 누락 때 전체 조회로 복구한다', () async {
    for (final load in <Future<MediaInfo?> Function()>[
      () async => throw const FormatException(),
      () async => first.preview,
      () async => null,
    ]) {
      final backend = _Backend()..quick = load;
      final catalog = VideoCatalog(backend);
      await catalog.prepare((_, _) {});
      final result = await catalog.play(first.url);
      expect(result, same(catalog.cached(first.url)));
      expect(backend.requests, [first.url]);
      expect(backend.playbackRequests, 1);
    }
  });

  test('목록과 상세 조회의 게시 시각과 조회수를 보관하고 예전 즐겨찾기도 갱신한다', () async {
    final now = DateTime.utc(2026, 12, 20, 12);
    final uploaded = now.subtract(const Duration(days: 3));
    final data = {
      'id': first.id,
      'title': first.title,
      'url': first.url,
      'timestamp': uploaded.millisecondsSinceEpoch ~/ 1000,
      'view_count': 551234,
    };
    final video = PlaylistInfo.fromJson({
      'entries': [data],
    }, 'list').entries.single;
    expect(video.viewCount, 551234);
    expect(video.publishedAt!.toUtc(), uploaded);
    final missing = MediaInfo.fromJson({'id': first.id}, first.url);
    final merged = missing.asEntry(fallback: video);
    expect(merged.viewCount, video.viewCount);
    expect(merged.publishedAt, video.publishedAt);
    final full = MediaInfo.fromJson(data, first.url).entry;
    final library = PlaybackLibrary();
    await library.load();
    library.toggle(PlaybackLibrary.favorites, first);
    library.watched(full);
    await library.saved;
    final restored = PlaybackLibrary();
    await restored.load();
    for (final saved in [
      restored.entries(PlaybackLibrary.favorites).single,
      restored.history.single,
    ]) {
      expect(saved.viewCount, 551234);
      expect(formatPublishedTime(saved.publishedAt!, now: now), '3일 전');
      expect(
        formatPublishedTime(
          saved.publishedAt!,
          now: now.add(const Duration(days: 1)),
        ),
        '4일 전',
      );
    }
    expect(
      restored.entries(PlaybackLibrary.favorites).single.channelIcon,
      first.channelIcon,
    );
  });

  testWidgets('영상 카드에는 제목 아래에 채널명, 삼각형, 짧은 조회수와 시기가 순서대로 보인다', (tester) async {
    final video = first.withStatsFrom(
      PlaylistEntry(
        id: first.id,
        title: first.title,
        url: first.url,
        publishedAt: DateTime.now().subtract(const Duration(days: 3)),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 370,
            child: PlaybackTile(
              video: video,
              compact: false,
              selected: false,
              onPlay: () {},
              menu: const Icon(Icons.more_vert),
            ),
          ),
        ),
      ),
    );
    final channel = tester.getRect(find.text(first.uploader));
    final triangle = tester.getRect(find.byIcon(Icons.play_arrow_outlined));
    final count = tester.getRect(find.text('55만'));
    final age = tester.getRect(find.text('3일 전'));
    expect(
      tester.getRect(find.text(first.title)).bottom,
      lessThan(channel.top),
    );
    expect(channel.right, lessThan(triangle.left));
    expect(triangle.right, lessThanOrEqualTo(count.left));
    expect(count.right, lessThan(age.left));
    expect(age.center.dy, closeTo(channel.center.dy, 1));
  });

  test('채널 영상만 목록 소유자 정보를 물려받고 핸들·주소로도 열 수 있다', () {
    final url = videosForChannel(channelId);
    expect(channelVideosUrl('@NASA'), 'https://www.youtube.com/@NASA/videos');
    expect(channelVideosUrl('youtube.com/channel/$channelId?si=xyz'), url);
    expect(channelVideosUrl('https://example.org/@NASA'), isNull);
    expect(channelVideosUrl(first.url), isNull);
    final raw = {
      'channel_id': channelId,
      'channel': 'NASA',
      'entries': [
        {'id': first.id, 'title': first.title},
      ],
    };
    expect(PlaylistInfo.fromJson(raw, url).entries.single.channel, (
      id: channelId,
      name: 'NASA',
    ));
    expect(
      PlaylistInfo.fromJson(
        raw,
        playlistUrlFor('PL123'),
      ).entries.single.channel,
      isNull,
    );
    expect(MediaInfo.fromJson(raw, first.url).entry.channelId, channelId);
  });

  test('재생이력은 최신순 200개만 저장하며 구독과 별개로 삭제한다', () async {
    final library = PlaybackLibrary();
    await library.load();
    for (var i = 0; i < 203; i++) {
      library.watched(
        PlaylistEntry(id: '$i', title: '$i', url: 'https://youtu.be/$i'),
      );
    }
    library.watched(first);
    library.watched(second);
    library.watched(first);
    library.toggleSubscription(first.channel!);
    await library.saved;
    final restored = PlaybackLibrary();
    await restored.load();
    expect(restored.history, hasLength(PlaybackLibrary.maxHistory));
    expect(restored.history.take(3).map((e) => e.id), [
      first.id,
      second.id,
      '202',
    ]);
    expect(restored.history.first.channel, first.channel);
    expect(restored.history.first.viewCount, 550000);
    // 열기만 한 영상은 0, 충분히 볼 때마다 1씩 는다.
    expect(restored.plays(first), 0);
    restored
      ..engaged(first)
      ..watched(first)
      ..engaged(first);
    await restored.saved;
    final counted = PlaybackLibrary();
    await counted.load();
    expect(counted.plays(first), 2);
    expect(counted.plays(second), 0);
    restored.clearHistory();
    await restored.saved;
    final again = PlaybackLibrary();
    await again.load();
    expect(again.history, isEmpty);
    expect(again.subscriptions, [first.channel]);
  });

  test('추천은 주제와 채널이 가까운 영상을 앞에 두고 중복·생방송·이미 본 영상을 뺀다', () {
    const similar = PlaylistEntry(
      id: 'CCCCCCCCCCC',
      title: '우주 강의',
      url: 'https://youtu.be/CCCCCCCCCCC',
      channelId: channelId,
    );
    const live = PlaylistEntry(
      id: 'DDDDDDDDDDD',
      title: '생방송',
      url: 'https://youtu.be/DDDDDDDDDDD',
      isLive: true,
    );
    expect(TasteProfile(history: [first]).queries(), [first.uploader]);
    expect(TasteProfile(history: [first, similar]).queries().first, '우주');
    final videos = rankRecommendations(TasteProfile(history: [first]), [
      [first, second, live],
      [similar, second],
    ]);
    expect(videos, [similar, second]);
  });

  PlaylistEntry video(
    int n,
    String title, {
    String? channel,
    DateTime? publishedAt,
  }) {
    final id = '$n'.padLeft(11, 'v');
    return PlaylistEntry(
      id: id,
      title: title,
      url: 'https://youtu.be/$id',
      uploader: channel ?? '채널 $n',
      publishedAt: publishedAt,
    );
  }

  test('취향은 최근 몇 개가 아니라 기록 전체와 저장한 영상에서 읽는다', () {
    // 최근 세 개는 뉴스, 그 앞의 스무 개는 재즈를 봤다.
    final history = [
      for (var i = 0; i < 3; i++) video(i, '뉴스 속보 $i화'),
      for (var i = 10; i < 30; i++) video(i, '재즈 피아노 연주 $i'),
    ];
    final profile = TasteProfile(history: history);
    expect(profile.queries().first, contains('재즈'));
    expect(profile.topics.keys, isNot(contains('0화')));
    final ranked = rankRecommendations(profile, [
      [video(50, '뉴스 정리'), video(51, '재즈 피아노 라이브')],
    ]);
    expect(ranked.first.title, '재즈 피아노 라이브');

    // 문장을 끝맺는 말과 회차는 주제로 치지 않는다.
    expect(
      TasteProfile(history: [video(1, '이만한 매물 없어요 EP12 2026')]).topics.keys,
      ['매물'],
    );

    // 여러 번 본 영상은 무겁고, 열자마자 닫은 영상은 가볍다.
    final jazz = video(1, '재즈'), news = video(2, '뉴스');
    final counted = TasteProfile(
      history: [news, jazz],
      plays: (e) => e.id == jazz.id ? 4 : 0,
    );
    expect(counted.topics['재즈']!, greaterThan(counted.topics['뉴스']! * 4));
    expect(
      TasteProfile(favorites: [jazz], history: [news]).affinity(video(3, '재즈')),
      greaterThan(
        TasteProfile(
          favorites: [jazz],
          history: [news],
        ).affinity(video(4, '뉴스')),
      ),
    );
    expect(TasteProfile().isEmpty, isTrue);
    expect(TasteProfile(subscriptions: [first.channel!]).queries(), ['첫 채널']);
  });

  test('기준 영상은 채널과 주제가 겹치지 않게 고르고 새로고침하면 바뀐다', () {
    final profile = TasteProfile(
      history: [
        for (var i = 0; i < 20; i++) video(i, '뉴스 속보', channel: '뉴스 채널'),
        for (var i = 20; i < 40; i++) video(i, '주제$i 이야기$i'),
      ],
    );
    final seeds = profile.seeds();
    expect(seeds, hasLength(5));
    expect(seeds.map((e) => e.uploader).toSet(), hasLength(5));
    expect(profile.seeds(), seeds);
    expect(profile.seeds(round: 1), isNot(seeds));
    // 본 채널이 하나뿐이면 그 채널로 채운다.
    expect(
      TasteProfile(
        history: [for (var i = 0; i < 9; i++) video(i, '뉴스', channel: '뉴스')],
      ).seeds(),
      hasLength(5),
    );
  });

  test('추천은 업로드 시기를 따지지 않고 한 채널이 몰리지 않게 섞는다', () {
    final profile = TasteProfile(history: [video(0, '재즈 피아노')]);
    final old = video(1, '재즈 피아노 명곡', publishedAt: DateTime(2012));
    final recent = video(2, '재즈 피아노 신곡', publishedAt: DateTime(2026, 12));
    expect(profile.affinity(old), profile.affinity(recent));
    final ranked = rankRecommendations(profile, [
      [for (var i = 10; i < 20; i++) video(i, '재즈', channel: '한 채널')],
      [for (var i = 20; i < 24; i++) video(i, '재즈')],
    ]);
    expect(ranked.where((e) => e.uploader == '한 채널'), hasLength(4));
    expect(
      ranked.take(4).map((e) => e.uploader).toSet().length,
      greaterThan(2),
    );
  });

  testWidgets('저장값이 잘못되면 다운로드로 시작하고, 재생과 다운로드로 자동 전환한 결과를 복원한다', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'lastTab': 99});
    final backend = _Backend();
    Future<void> restart() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(YtdlApp(backend: backend));
      await tester.pumpAndSettle();
    }

    await restart();
    expect(find.text('저장할 영상을 검색하거나 링크를 붙여넣으세요'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '우주');
    await tester.tap(find.byTooltip('검색'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('재생 탭에서 보기').first);
    await tester.pumpAndSettle();
    await restart();
    expect(find.text('추천'), findsOneWidget);
    expect(find.text(first.title), findsNothing);
    await tester.enterText(find.byType(TextField), first.url);
    await tester.tap(find.byTooltip('검색'));
    await tester.pumpAndSettle();
    final send = find.byTooltip('다운로드로 보내기');
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    // 단추에는 아이콘만 있고 이름은 꾹 눌러야 나온다.
    expect(find.text('다운로드로 보내기'), findsNothing);
    await tester.longPress(send);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('다운로드로 보내기'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(find.text('저장 옵션'), findsOneWidget);
    await restart();
    expect(find.text('저장할 영상을 검색하거나 링크를 붙여넣으세요'), findsOneWidget);
  });

  testWidgets('다운로드 탭 검색 결과에서 채널명을 누르면 영상 재생 없이 채널을 연다', (tester) async {
    final backend = _Backend();
    await tester.pumpWidget(YtdlApp(backend: backend));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '우주');
    await tester.tap(find.byTooltip('검색'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(first.uploader));
    await tester.pumpAndSettle();
    expect(backend.playlists.single, (videosForChannel(channelId), 30));
    expect(backend.requests, isEmpty);
    expect(find.widgetWithText(FilledButton, '구독'), findsOneWidget);
  });

  testWidgets('재생 탭은 추천으로 시작하고, 둘러보기는 기록과 상관없이 인기 영상을 보여 준다', (tester) async {
    final library = PlaybackLibrary();
    await library.load();
    library.watched(first);
    await library.saved;
    final backend = _Backend();
    await tester.pumpWidget(YtdlApp(backend: backend));
    await tester.pumpAndSettle();
    // 다운로드 탭에 있는 동안에는 추천을 불러오지 않는다.
    expect(backend.searches, isEmpty);
    expect(backend.related, isEmpty);
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await tap('재생');
    expect(backend.searches, [first.uploader]);
    expect(backend.related, [first.id]);
    expect(find.text(second.title), findsOneWidget);
    expect(find.text(first.title), findsNothing);
    expect(backend.hotRequests, 0);

    await tap('탐색');
    expect(find.text(hot.title), findsOneWidget);
    expect(find.text(second.title), findsNothing);
    await tap('이력');
    expect(find.text(first.title), findsOneWidget);
    await tap('탐색');
    expect(backend.hotRequests, 1);
    await tester.tap(find.byTooltip('새로고침'));
    await tester.pumpAndSettle();
    expect(backend.hotRequests, 2);

    await tap('이력');
    await tap('기록 삭제');
    await tap('삭제');
    expect(find.text('재생한 영상이 여기에 쌓여요.'), findsOneWidget);
    // 취향을 알 수 없으면 검색하지 않고 인기 영상을 보여 준다.
    await tap('추천');
    expect(backend.searches, hasLength(1));
    expect(find.text(hot.title), findsOneWidget);
  });

  testWidgets('링크로 열면 관련 영상을 보여 주고, 닫거나 검색에서 뒤로 가면 보던 섹션으로 돌아간다', (
    tester,
  ) async {
    final backend = _Backend();
    await tester.pumpWidget(YtdlApp(backend: backend));
    await tester.pumpAndSettle();
    await tester.tap(find.text('재생'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('탐색'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), first.url);
    await tester.tap(find.byTooltip('검색'));
    await tester.pumpAndSettle();
    expect(backend.related, [first.id]);
    await tester.scrollUntilVisible(
      find.text(second.title),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('관련 영상'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('닫기'),
      -300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('닫기'));
    await tester.pumpAndSettle();
    expect(find.text(hot.title), findsOneWidget);
    await tester.enterText(find.byType(TextField), '우주');
    await tester.tap(find.byTooltip('검색'));
    await tester.pumpAndSettle();
    expect(find.text('‘우주’ 검색 결과'), findsOneWidget);
    await tester.tap(find.byTooltip('이전 목록으로'));
    await tester.pumpAndSettle();
    expect(find.text(hot.title), findsOneWidget);
  });

  test('재생목록 이름, 순서, 동일 영상 구분과 독립적인 저장 및 해제', () async {
    final library = PlaybackLibrary();
    await library.load();
    expect(library.create(' '), isFalse);
    expect(library.create(' 연습 ', first: first), isTrue);
    expect(library.create('연습'), isFalse);
    expect(library.create(PlaybackLibrary.later), isFalse);
    library.toggle('연습', second);
    library.move('연습', 1, 0);
    library.toggle(PlaybackLibrary.favorites, first);
    library.toggle(PlaybackLibrary.later, first);
    await library.saved;
    library.dispose();
    final restored = PlaybackLibrary();
    await restored.load();
    expect(restored.entries('연습').map((e) => e.id), [second.id, first.id]);
    expect(restored.entries('연습').last.channelIcon, first.channelIcon);
    const alternate = PlaylistEntry(
      id: 'AAAAAAAAAAA',
      title: '다른 제목',
      url: 'https://www.youtube.com/shorts/AAAAAAAAAAA',
    );
    expect(restored.contains(PlaybackLibrary.favorites, alternate), isTrue);
    restored.toggle(PlaybackLibrary.favorites, alternate);
    restored.delete('연습');
    await restored.saved;
    final again = PlaybackLibrary();
    await again.load();
    expect(again.playlists, isEmpty);
    expect(again.entries(PlaybackLibrary.favorites), isEmpty);
    expect(again.contains(PlaybackLibrary.later, first), isTrue);
  });

  for (final width in [800.0, 1280.0]) {
    testWidgets('다운로드 검색에서 열면 오른쪽에 같은 결과, 영상 아래에 댓글 ($width)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = _Backend();
      await tester.pumpWidget(YtdlApp(backend: backend));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '우주');
      await tester.tap(find.byTooltip('검색'));
      await tester.pumpAndSettle();
      expect(find.text('55만'), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_outlined), findsOneWidget);
      await tester.tap(find.byTooltip('재생 탭에서 보기').first);
      await tester.pumpAndSettle();
      final player = tester.getRect(find.text('이 영상은 앱에서 재생할 수 없어요.'));
      final list = tester.getRect(find.byType(PlaybackTile).first);
      final comments = tester.getRect(find.text('댓글'));
      expect(list.left, greaterThan(player.right));
      expect(comments.top, greaterThan(player.bottom));
      expect(comments.right, lessThan(list.left));
      expect(find.byType(VideoComments), findsOneWidget);
      expect(find.text(second.title), findsOneWidget);
      expect(find.text('55만'), findsNWidgets(2));
      await tester.tap(find.text(second.title));
      await tester.pumpAndSettle();
      expect(
        tester.widget<VideoComments>(find.byType(VideoComments)).videoId,
        second.id,
      );
      expect(backend.searches, ['우주']);
    });
  }

  for (final width in [320.0, 1280.0]) {
    testWidgets('검색에서 채널 보기, 구독, 다시 시작과 구독 취소 ($width)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = _Backend();
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(YtdlApp(backend: backend));
      await tester.pumpAndSettle();
      await tap(find.text('재생'));
      await tester.enterText(find.byType(TextField), '키워드');
      await tap(find.byTooltip('검색'));
      await tap(find.text(first.uploader));
      expect(backend.requests, isEmpty);
      expect(backend.playlists.single, (videosForChannel(channelId), 30));
      await tap(find.text('동영상 더 보기'));
      expect(backend.playlists.last.$2, 60);
      await tap(find.widgetWithText(FilledButton, '구독'));
      await tap(find.byTooltip('이전 목록으로'));
      expect(find.text(second.title), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(YtdlApp(backend: backend));
      await tester.pumpAndSettle();
      await tap(find.text('구독'));
      expect(backend.playlists.last, (videosForChannel(channelId), 3));
      expect(find.text(first.title), findsOneWidget);
      await tap(find.byType(InputChip));
      await tap(find.widgetWithText(OutlinedButton, '구독 취소'));
      await tap(find.byTooltip('이전 목록으로'));
      expect(find.byType(InputChip), findsNothing);
      expect(find.text(first.title), findsNothing);
      await tester.enterText(find.byType(TextField), '@NASA');
      await tap(find.byTooltip('검색'));
      expect(backend.playlists.last, (
        'https://www.youtube.com/@NASA/videos',
        30,
      ));
      expect(tester.takeException(), isNull);
    });

    testWidgets('재생 탭 검색, 저장, 다운로드 전송과 영상 받기 ($width)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = _Backend();
      await tester.pumpWidget(YtdlApp(backend: backend));
      await tester.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pump();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.text('재생'));
      await tester.enterText(find.byType(TextField), '테스트');
      await tap(find.byTooltip('검색'));
      expect(find.byType(PlaybackTile), findsNWidgets(2));
      await tap(find.text(first.title));
      expect(find.text('댓글'), findsOneWidget);
      expect(find.text(first.uploader.characters.first), findsNothing);
      expect(find.text('이 영상은 앱에서 재생할 수 없어요.'), findsOneWidget);
      await tap(find.byTooltip('즐겨찾기'));
      await tap(find.byTooltip('나중에 볼 영상'));
      expect(find.byTooltip('즐겨찾기 해제'), findsOneWidget);
      await tap(find.byTooltip('재생목록에 저장'));
      await tap(find.text('새 재생목록'));
      await tester.enterText(find.byType(TextField).last, '연습');
      await tap(find.text('만들기'));
      expect(find.text('연습'), findsOneWidget);
      await tap(find.byTooltip('다운로드로 보내기'));
      expect(find.text('저장 옵션'), findsOneWidget);
      expect(find.textContaining('MP4 1080p'), findsWidgets);
      expect(backend.requests, [first.url]);
      await tap(find.widgetWithText(FilledButton, '다운로드'));
      expect(backend.downloads, [(first.url, MediaKind.video)]);
      await tap(find.text('재생'));
      await tap(find.text('닫기'));
      for (final label in width < 720 ? ['즐찾', '나중'] : ['즐겨찾기', '나중에']) {
        await tap(find.text(label).first);
        expect(find.text(first.title), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('다운로드 조회 도중 재생하면 한 번만 조회하고, 닫은 뒤 늦은 응답은 무시한다', (tester) async {
    final backend = _Backend()..gate = Completer<void>();
    await tester.pumpWidget(YtdlApp(backend: backend));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), first.url);
    await tester.tap(find.byTooltip('검색'));
    await tester.pump();
    await tester.tap(find.byTooltip('앱에서 바로 보기'));
    await tester.pump();
    expect(find.text('닫기'), findsOneWidget);
    expect(backend.requests, [first.url]);
    expect(backend.playbackRequests, 0);
    await tester.tap(find.text('닫기'));
    await tester.pump();
    backend.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('닫기'), findsNothing);
    expect(find.text(first.title), findsNothing);
    await tester.tap(find.text('다운로드').first);
    await tester.pumpAndSettle();
    expect(find.text(first.title), findsOneWidget);
  });
}
