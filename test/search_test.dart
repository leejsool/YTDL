import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/backend.dart';
import 'package:ytdl/main.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/util/youtube_url.dart';
import 'package:ytdl/widgets/search_results_panel.dart';

class _Backend extends Backend {
  final listed = <String>[];
  final fetched = <String>[];
  final downloaded = <String>[];
  final optionsSeen = <DownloadOptions>[];
  bool empty = false;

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

void main() {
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
