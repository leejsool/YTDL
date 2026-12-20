import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/backend.dart';
import 'package:ytdl/main.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/state/playback_library.dart';
import 'package:ytdl/state/video_catalog.dart';
import 'package:ytdl/widgets/playback_tile.dart';

const first = PlaylistEntry(
  id: 'AAAAAAAAAAA',
  title: '첫 번째 영상',
  url: 'https://youtu.be/AAAAAAAAAAA',
  uploader: '첫 채널',
);
const second = PlaylistEntry(
  id: 'BBBBBBBBBBB',
  title: '두 번째 영상',
  url: 'https://youtu.be/BBBBBBBBBBB',
  uploader: '둘째 채널',
);

class _Backend extends Backend {
  final requests = <String>[];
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
  Future<SearchResults> search(String query, {int limit = 20}) async =>
      SearchResults(query: query, limit: limit, entries: const [first, second]);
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

  for (final width in [320.0, 1280.0]) {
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
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.text('재생'));
      await tester.enterText(find.byType(TextField), '테스트');
      await tap(find.byTooltip('검색'));
      expect(find.byType(PlaybackTile), findsNWidgets(2));
      await tap(find.text(first.title));
      expect(find.text('이 영상은 앱에서 재생할 수 없어요.'), findsOneWidget);
      await tap(find.widgetWithText(FilledButton, '즐겨찾기'));
      await tap(find.widgetWithText(FilledButton, '나중에 볼 영상'));
      await tap(find.text('재생목록에 저장'));
      await tap(find.text('새 재생목록'));
      await tester.enterText(find.byType(TextField).last, '연습');
      await tap(find.text('만들기'));
      expect(find.text('연습'), findsOneWidget);
      await tap(find.text('다운로드로 보내기'));
      expect(find.text('저장 옵션'), findsOneWidget);
      expect(find.textContaining('MP4 1080p'), findsWidgets);
      expect(backend.requests, [first.url]);
      await tap(find.widgetWithText(FilledButton, '다운로드'));
      expect(backend.downloads, [(first.url, MediaKind.video)]);
      await tap(find.text('재생'));
      await tap(find.text('닫기'));
      for (final label in ['즐겨찾기', '나중에 볼 영상']) {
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
