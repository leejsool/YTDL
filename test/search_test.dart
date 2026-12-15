import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/backend.dart';
import 'package:ytdl/main.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/util/youtube_search.dart';
import 'package:ytdl/util/youtube_url.dart';
import 'package:ytdl/widgets/search_results_panel.dart';
import 'package:ytdl/widgets/trim_selector.dart';

class _Backend extends Backend {
  final listed = <String>[];
  final fetched = <String>[];
  final downloaded = <String>[];
  final optionsSeen = <DownloadOptions>[];
  bool empty = false;
  Future<SearchPage?> Function(String, SearchCursor?)? loadPage;

  @override
  Future<SearchPage?> searchPage(String query, SearchCursor? cursor) async =>
      loadPage?.call(query, cursor);

  /// 있으면 영상 조회가 이것이 끝날 때까지 기다린다.
  Completer<void>? hold;

  @override
  String get saveLocationLabel => 'Downloads/YTDL';
  @override
  Future<void> prepare(SetupCallback onStatus) async {}

  @override
  Future<MediaInfo> fetchInfo(String url) async {
    fetched.add(url);
    await hold?.future;
    return MediaInfo(
      id: 'test',
      title: '자세한 제목',
      uploader: '채널',
      url: url,
      durationSeconds: 0,
    );
  }

  @override
  Future<PlaylistInfo> fetchPlaylist(String url, {int limit = 200}) async {
    listed.add(url);
    return PlaylistInfo(
      title: 'q',
      uploader: '',
      url: url,
      entries: [
        if (!empty)
          for (var i = 0; i < limit; i++)
            PlaylistEntry(
              id: 'id$i',
              title: '결과 $i 아주 긴 제목이라서 좁은 화면에서는 두 줄을 넘길 수도 있는 영상',
              url: 'https://x/id$i',
              uploader: '이름이 꽤 긴 채널 $i',
              durationSeconds: 3700 + i,
              viewCount: 118184548,
              isLive: i == 1,
            ),
      ],
    );
  }

  @override
  Future<double> measureGain(
    String source,
    CancelToken token, {
    bool remote = false,
    double? startSec,
    double? endSec,
  }) async => 0;

  @override
  Future<DownloadResult> download(
    String url,
    DownloadOptions options,
    void Function(DownloadProgress) onProgress,
    CancelToken token,
  ) async {
    downloaded.add(url);
    optionsSeen.add(options);
    return const DownloadResult(location: 'C:/out', filePath: 'C:/out/a.mp3');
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

class _StartupBackend extends _Backend {
  final preparing = Completer<void>();
  final details = Completer<MediaInfo>();
  final quick = <String, void Function(MediaInfo)>{};
  int audioRequests = 0;

  @override
  Future<void> prepare(SetupCallback onStatus) => preparing.future;

  @override
  void loadQuickInfo(String url, void Function(MediaInfo) onInfo) {
    quick[url] = onInfo;
  }

  @override
  Future<MediaInfo> fetchInfo(String url) {
    fetched.add(url);
    return details.future;
  }

  @override
  Future<String> previewFull(String url, {String? audioUrl, bool exact = false}) async {
    audioRequests++;
    return '';
  }
}

void main() {
  const cursor = (version: 'v', token: 'next');
  PlaylistEntry entry(String id) => PlaylistEntry(
    id: id,
    title: '제목 $id',
    url: 'https://x/$id',
    durationSeconds: 120,
  );

  test('진행 중인 검색을 공유하고 다음 페이지와 재검색에서 순서와 개수를 유지한다', () async {
    final backend = _Backend();
    final page = Completer<SearchPage?>();
    final calls = <SearchCursor?>[];
    backend.loadPage = (query, next) async {
      calls.add(next);
      if (next == null) return page.future;
      return (entries: [entry('20'), entry('21')], next: null);
    };
    final first = backend.search('노래');
    final duplicate = backend.search('노래');
    expect(calls, [null]);
    page.complete((entries: List.generate(21, (i) => entry('$i')), next: cursor));
    expect((await first).entries.length, 20);
    expect(await duplicate, same(await first));
    final more = await backend.search('노래', limit: 40);
    expect(more.entries.map((e) => e.id), List.generate(22, (i) => '$i'));
    expect(more.hasMore, isFalse);
    expect((await backend.search('노래')).entries, (await first).entries);
    expect((await backend.search('노래', limit: 40)).entries, more.entries);
    expect(calls, [null, cursor]);
    expect(backend.listed, isEmpty);
  });

  test('다음 페이지 실패 시 기존 엔진으로 이어 붙이고 빈 검색은 캐시하지 않는다', () async {
    final backend = _Backend();
    backend.loadPage = (query, next) async => next == null
        ? (entries: [entry('id2'), entry('id0')], next: cursor)
        : null;
    await backend.search('노래');
    final more = await backend.search('노래', limit: 40);
    expect(backend.listed, ['ytsearch40:노래']);
    expect(more.entries.take(3).map((e) => e.id), ['id2', 'id0', 'id3']);
    expect(more.entries.length, 39);
    backend.loadPage = null;
    backend.empty = true;
    expect((await backend.search('빈 검색')).entries, isEmpty);
    backend.empty = false;
    expect((await backend.search('빈 검색')).entries, isNotEmpty);
  });

  test('마지막 페이지에 남은 결과는 재조회 없이 보여 주고 캐시 크기를 제한한다', () async {
    final backend = _Backend();
    var requests = 0;
    backend.loadPage = (query, next) async {
      requests++;
      return (entries: List.generate(21, (i) => entry('$i')), next: null);
    };
    expect((await backend.search('처음')).hasMore, isTrue);
    final more = await backend.search('처음', limit: 40);
    expect(more.entries.length, 21);
    expect(more.hasMore, isFalse);
    expect(backend.listed, isEmpty);
    expect(requests, 1);
    for (var i = 0; i < 12; i++) {
      await backend.search('다른 검색 $i');
    }
    await backend.search('처음');
    expect(requests, 14);
  });

  test('한 번에 여러 페이지가 오면 다 보여 준 뒤에 다음 요청을 보낸다', () async {
    final backend = _Backend();
    final calls = <SearchCursor?>[];
    backend.loadPage = (query, next) async {
      calls.add(next);
      return next == null
          ? (entries: List.generate(78, (i) => entry('$i')), next: cursor)
          : (entries: [entry('78'), entry('79')], next: null);
    };
    for (final limit in [20, 40, 60]) {
      final r = await backend.search('많은 결과', limit: limit);
      expect(r.entries.length, limit);
      expect(r.hasMore, isTrue);
      expect(calls, [null]);
    }
    final last = await backend.search('많은 결과', limit: 80);
    expect(last.entries.last.id, '79');
    expect(last.hasMore, isFalse);
    expect(calls, [null, cursor]);
    expect(backend.listed, isEmpty);
  });

  testWidgets('같은 검색은 한 번만 보내고 늦게 온 이전 검색으로 화면을 덮지 않는다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final backend = _Backend();
    final slow = Completer<SearchPage?>();
    final calls = <String>[];
    backend.loadPage = (query, next) async {
      calls.add(query);
      if (query == '첫 검색') return slow.future;
      return (entries: [entry(query)], next: null);
    };
    await tester.pumpWidget(YtdlApp(backend: backend));
    await tester.pumpAndSettle();
    for (final query in ['첫   검색', ' 첫 검색 ', '둘째']) {
      await tester.enterText(find.byType(TextField), query);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('제목 둘째'), findsOneWidget);
    slow.complete((entries: [entry('첫 검색')], next: null));
    await tester.pumpAndSettle();
    expect(find.text('제목 둘째'), findsOneWidget);
    expect(find.text('제목 첫 검색'), findsNothing);
    expect(calls, ['첫 검색', '둘째']);
    expect(backend.listed, isEmpty);
  });

  testWidgets('클립보드 영상은 엔진 준비 전 표시하고 조회 중 고른 구간을 유지한다', (tester) async {
    const url = 'https://youtu.be/jNQXAC9IVRw';
    MediaInfo video(String title, int seconds) => MediaInfo(
      id: 'jNQXAC9IVRw',
      title: title,
      uploader: '채널',
      url: url,
      durationSeconds: seconds,
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': url};
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    SharedPreferences.setMockInitialValues({});
    final backend = _StartupBackend();
    await tester.pumpWidget(YtdlApp(backend: backend));
    await tester.pump();
    expect(backend.fetched, isEmpty);
    backend.quick[url]!(video('먼저 도착한 제목', 82));
    await tester.pump();
    expect(find.text('먼저 도착한 제목'), findsOneWidget);
    expect(find.text('1:22'), findsOneWidget);
    backend.preparing.complete();
    await tester.pump();
    await tester.pump();
    expect(backend.fetched, [url]);
    backend.quick[url]!(video('늦게 온 제목', 0));
    await tester.pump();
    expect(find.text('전체 길이 · 1:22'), findsOneWidget);
    expect(find.text('늦게 온 제목'), findsNothing);

    final trim = find.text('구간 자르기');
    await tester.ensureVisible(trim);
    await tester.tap(trim);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(backend.audioRequests, 0);
    tester.widget<TrimSelector>(find.byType(TrimSelector)).onChanged(8, 24);
    await tester.pump();
    backend.details.complete(video('최종 제목', 81));
    await tester.pumpAndSettle();
    expect(find.text('최종 제목'), findsOneWidget);
    expect(find.text('잘라낼 길이 0:16  (전체 1:21)'), findsOneWidget);
    expect(find.text('선택 구간 · 0:16'), findsOneWidget);
    expect(backend.audioRequests, 1);
    expect(backend.fetched, [url]);
  });

  test('입력이 링크인지 검색어인지 가른다', () {
    expect(linkFromInput('아이유 밤편지'), isNull);
    expect(linkFromInput('youtube.com 이 뭐야'), isNull);
    expect(linkFromInput('AC/DC'), isNull);
    expect(linkFromInput('이거 봐 https://youtu.be/abc 좋아'), 'https://youtu.be/abc');
    expect(linkFromInput(' youtu.be/abc '), 'https://youtu.be/abc');
    expect(
      linkFromInput('www.youtube.com/watch?v=abc'),
      'https://www.youtube.com/watch?v=abc',
    );
  });

  test('조회수를 짧게 적는다', () {
    expect(formatViews(0), '0');
    expect(formatViews(999), '999');
    expect(formatViews(1234), '1.2천');
    expect(formatViews(10000), '1만');
    expect(formatViews(1875653), '187만');
    expect(formatViews(118184548), '1.1억');
  });

  for (final wide in [true, false]) {
    final name = wide ? 'wide' : 'mobile';

    Future<_Backend> start(WidgetTester tester, {bool empty = false}) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = wide
          ? const Size(1200, 850)
          : const Size(320, 760);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = _Backend()..empty = empty;
      await tester.pumpWidget(YtdlApp(backend: backend));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '  아이유   밤편지 ');
      await tester.tap(find.byTooltip('검색'));
      await tester.pumpAndSettle();
      return backend;
    }

    Finder row(int i) => find.textContaining('결과 $i ');

    testWidgets('$name: 조회 중 형식 선택, 중복 요청과 주소가 달라진 재조회', (tester) async {
      final backend = await start(tester);
      backend.hold = Completer();
      Future<void> submit(String url) async {
        await tester.enterText(find.byType(TextField), url);
        await tester.tap(find.byTooltip('검색'));
        await tester.pump();
      }

      const short = 'https://youtu.be/jNQXAC9IVRw?si=123';
      await submit(short);
      await submit(short);
      await tester.tap(find.byTooltip('모두 지우기'));
      await tester.pump();
      await submit('https://youtube.com/shorts/jNQXAC9IVRw');
      expect(backend.fetched, [short]);
      await tester.ensureVisible(find.text('M4A'));
      await tester.tap(find.text('M4A'));
      await tester.pump();
      expect(find.textContaining('M4A ·'), findsOneWidget);
      expect(find.text('자세한 제목'), findsNothing);
      await tester.tap(find.text('영상'));
      await tester.pump();
      await tester.ensureVisible(find.text('720p'));
      await tester.tap(find.text('720p'));
      await tester.pump();
      expect(find.textContaining('MP4 720p'), findsOneWidget);
      backend.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text('자세한 제목'), findsOneWidget);
      expect(find.textContaining('MP4 720p'), findsOneWidget);

      await submit('https://www.youtube.com/watch?v=jNQXAC9IVRw&list=PL123');
      await tester.pumpAndSettle();
      expect(backend.fetched, [short]);
      expect(find.text('이 영상이 들어 있는 재생목록 전체 보기'), findsOneWidget);
      await submit('https://youtu.be/aaaaaaaaaaa');
      await tester.pumpAndSettle();
      expect(backend.fetched.length, 2);
    });

    testWidgets('$name: 검색 → 영상 열기 → 결과로 돌아가기', (tester) async {
      final backend = await start(tester);
      expect(backend.listed, ['ytsearch20:아이유 밤편지']);
      expect(find.text("'아이유 밤편지' 검색 결과"), findsOneWidget);
      expect(row(0), findsOneWidget);
      expect(row(1), findsNothing, reason: '생방송은 뺀다');
      expect(find.text('다운로드'), findsNWidgets(2), reason: '메뉴와 제목만, 아래 버튼은 숨긴다');

      // 조회 중에도 고른 영상의 제목이 바로 보인다.
      backend.hold = Completer();
      await tester.ensureVisible(row(8));
      await tester.pumpAndSettle();
      final before = tester.getTopLeft(row(8)).dy;
      await tester.tap(row(8));
      await tester.pump();
      await tester.pump();
      expect(backend.fetched, ['https://x/id8']);
      expect(find.byType(SearchResultsPanel), findsNothing);
      expect(row(8), findsOneWidget);
      backend.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text('자세한 제목'), findsOneWidget);
      expect(find.text('저장 옵션'), findsOneWidget);

      // 돌아가면 다시 검색하지 않고 보던 자리가 그대로 나온다.
      await tester.tap(find.text('검색 결과로 돌아가기'));
      await tester.pumpAndSettle();
      expect(find.text('자세한 제목'), findsNothing);
      expect(tester.getTopLeft(row(8)).dy, before);
      expect(backend.listed.length, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$name: 뒤로 가기는 영상 화면에서만 결과로 돌아간다', (tester) async {
      final backend = await start(tester);
      backend.hold = Completer();
      await tester.tap(row(0));
      await tester.pump();
      // 조회가 끝나기 전에 돌아가면, 늦게 온 조회 결과가 목록을 덮지 않는다.
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(SearchResultsPanel), findsOneWidget);
      backend.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(SearchResultsPanel), findsOneWidget);
      expect(find.text('자세한 제목'), findsNothing);
    });

    testWidgets('$name: 결과에서 바로 받고, 더 불러온다', (tester) async {
      final backend = await start(tester);
      await tester.tap(find.byTooltip('음원(MP3)으로 바로 받기').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('영상(1080p)으로 바로 받기').first);
      await tester.pumpAndSettle();
      expect(backend.downloaded, ['https://x/id0', 'https://x/id0']);
      expect(backend.optionsSeen.map((o) => o.kind), [
        MediaKind.audio,
        MediaKind.video,
      ]);
      expect(find.byTooltip('음원: 대기열에 담았어요'), findsOneWidget);
      expect(backend.fetched, isEmpty);

      await tester.ensureVisible(find.text('결과 더 보기'));
      await tester.pumpAndSettle(const Duration(seconds: 6));
      await tester.tap(find.text('결과 더 보기'));
      await tester.pumpAndSettle();
      expect(backend.listed.last, 'ytsearch40:아이유 밤편지');
      expect(row(19), findsOneWidget);
      expect(row(39), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$name: 결과가 없으면 알려 주고, 링크는 예전처럼 조회한다', (tester) async {
      final backend = await start(tester, empty: true);
      expect(find.textContaining('검색 결과가 없어요'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'https://youtu.be/demo');
      await tester.tap(find.byTooltip('검색'));
      await tester.pumpAndSettle();
      expect(backend.fetched, ['https://youtu.be/demo']);
      expect(find.text('자세한 제목'), findsOneWidget);
      expect(find.text('검색 결과로 돌아가기'), findsNothing);
    });
  }
}
