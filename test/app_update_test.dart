import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/backend/backend.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/screens/app_shell.dart';
import 'package:ytdl/state/update_reminder.dart';
import 'package:ytdl/util/app_update.dart';
import 'package:ytdl/widgets/app_update_panel.dart';

Map<String, dynamic> _release(String tag, List<String> names) => {
  'tag_name': tag,
  'body': '고친 점',
  'assets': [
    for (final n in names)
      {
        'name': n,
        'browser_download_url': 'https://example.com/$n',
        'size': 1048576,
      },
  ],
};

const _all = [
  'YTDL-1.0.1-android-arm64.apk',
  'YTDL-1.0.1-android-armv7.apk',
  'YTDL-1.0.1-windows-x64.zip',
  'YTDL-1.0.1-windows-setup.exe',
];

void main() {
  test('버전 비교', () {
    expect(compareVersions('v1.0.1', '1.0.0'), greaterThan(0));
    expect(compareVersions('1.0.0', '1.0.0+5'), 0);
    expect(compareVersions('1.10.0', '1.9.9'), greaterThan(0));
    expect(compareVersions('1.0', '1.0.0'), 0);
    expect(compareVersions('0.9.9', '1.0.0'), lessThan(0));
  });

  test('기기에 맞는 설치 파일 고르기', () {
    final assets = [
      for (final n in _all)
        UpdateAsset(name: n, url: 'https://x/$n', size: 1),
    ];
    expect(
      AppUpdater.pickAsset(assets, android: true, abi: 'arm64-v8a')?.name,
      'YTDL-1.0.1-android-arm64.apk',
    );
    expect(
      AppUpdater.pickAsset(assets, android: true, abi: 'armeabi-v7a')?.name,
      'YTDL-1.0.1-android-armv7.apk',
    );
    expect(AppUpdater.pickAsset(assets, android: true, abi: 'x86_64'), isNull);
    expect(
      AppUpdater.pickAsset(assets, android: false)?.name,
      'YTDL-1.0.1-windows-setup.exe',
    );
  });

  test('새 버전이 없으면 null, 있으면 정보', () async {
    final same = AppUpdater(fetchJson: (_) async => _release('v1.0.0', _all));
    expect(
      await same.checkLatest(currentVersion: '1.0.0', android: false),
      isNull,
    );
    final newer = AppUpdater(fetchJson: (_) async => _release('v1.0.1', _all));
    final info = await newer.checkLatest(
      currentVersion: '1.0.0',
      android: false,
    );
    expect(info?.version, '1.0.1');
    expect(info?.asset.name, 'YTDL-1.0.1-windows-setup.exe');
    expect(info?.notes, '고친 점');
  });

  test('맞는 설치 파일이 없으면 안내 오류', () {
    final u = AppUpdater(
      fetchJson: (_) async => _release('v1.0.1', ['notes.txt']),
    );
    expect(
      u.checkLatest(currentVersion: '1.0.0', android: false),
      throwsA(isA<UpdateException>()),
    );
  });

  group('옵션 탭 업데이트 패널', () {
    setUp(() {
      PackageInfo.setMockInitialValues(
        appName: 'ytdl',
        packageName: 'com.ytdl.ytdl',
        version: '1.0.0',
        buildNumber: '1',
        buildSignature: '',
      );
    });

    Future<void> pump(WidgetTester t, AppUpdater updater) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppUpdatePanel(backend: _Fake(), updater: updater),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    testWidgets('현재 버전을 보여 주고 최신이면 안내한다', (t) async {
      await pump(t, AppUpdater(fetchJson: (_) async => _release('v1.0.0', _all)));
      expect(find.text('v1.0.0'), findsOneWidget);
      await t.tap(find.text('업데이트 확인'));
      await t.pumpAndSettle();
      expect(find.text('최신 버전이에요.'), findsOneWidget);
    });

    testWidgets('새 버전이 있으면 업데이트 버튼이 나온다', (t) async {
      await pump(t, AppUpdater(fetchJson: (_) async => _release('v1.0.1', _all)));
      await t.tap(find.text('업데이트 확인'));
      await t.pumpAndSettle();
      expect(find.textContaining('v1.0.1'), findsOneWidget);
      expect(find.text('업데이트'), findsOneWidget);
    });

    testWidgets('확인 실패는 오류 문구로 보인다', (t) async {
      await pump(
        t,
        AppUpdater(fetchJson: (_) async => throw UpdateException('연결 실패')),
      );
      await t.tap(find.text('업데이트 확인'));
      await t.pumpAndSettle();
      expect(find.text('연결 실패'), findsOneWidget);
    });
  });

  group('일주일에 한 번 새 버전 확인', () {
    var now = DateTime(2026, 1, 1);
    var calls = 0;
    var tag = 'v1.0.1';
    var offline = false;
    final updater = AppUpdater(
      fetchJson: (_) async {
        calls++;
        if (offline) throw UpdateException('연결 실패');
        return _release(tag, _all);
      },
    );
    UpdateReminder reminder([Backend? backend]) =>
        UpdateReminder(backend ?? _Fake(), updater: updater, now: () => now);

    setUp(() {
      now = DateTime(2026, 1, 1);
      calls = 0;
      tag = 'v1.0.1';
      offline = false;
      SharedPreferences.setMockInitialValues({});
      PackageInfo.setMockInitialValues(
        appName: 'ytdl',
        packageName: 'com.ytdl.ytdl',
        version: '1.0.0',
        buildNumber: '1',
        buildSignature: '',
      );
    });

    test('처음 켜면 확인하고, 다시 켜도 7일이 지나야 또 확인한다', () async {
      final first = reminder();
      await first.checkIfDue();
      expect(first.available?.version, '1.0.1');
      first.dismiss();
      expect(first.available, isNull);

      now = now.add(const Duration(days: 6, hours: 23));
      await reminder().checkIfDue();
      expect(calls, 1);

      // 켜 둔 채로 일주일이 지나도 확인하고, 닫았던 안내를 다시 보여 준다.
      now = now.add(const Duration(hours: 1));
      await first.checkIfDue();
      expect(calls, 2);
      expect(first.available?.version, '1.0.1');
    });

    test('최신이면 알리지 않고, 다음 확인은 일주일 뒤다', () async {
      tag = 'v1.0.0';
      final r = reminder();
      await r.checkIfDue();
      expect(r.available, isNull);
      now = now.add(const Duration(days: 1));
      await reminder().checkIfDue();
      expect(calls, 1);
    });

    test('실패하면 일주일을 기다리지 않되, 한 시간 안에는 다시 하지 않는다', () async {
      offline = true;
      final r = reminder();
      await r.checkIfDue();
      await r.checkIfDue();
      expect(calls, 1);
      expect(r.available, isNull);
      offline = false;
      now = now.add(const Duration(hours: 1));
      await r.checkIfDue();
      expect(r.available?.version, '1.0.1');
    });

    test('기기 시계를 되돌렸으면 다시 확인한다', () async {
      await reminder().checkIfDue();
      now = now.subtract(const Duration(days: 30));
      await reminder().checkIfDue();
      expect(calls, 2);
    });

    for (final width in [360.0, 1280.0]) {
      testWidgets('켜면 안내가 뜨고, 누르면 업데이트 창이 열린다 ($width)', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width, 800);
        addTearDown(t.view.reset);
        await t.pumpWidget(
          MaterialApp(home: AppShell(backend: _Fake(), updater: updater)),
        );
        await t.pumpAndSettle();
        expect(find.text('새 버전(v1.0.1)이 나왔어요'), findsOneWidget);
        await t.tap(find.text('업데이트'));
        await t.pumpAndSettle();
        expect(find.text('새 버전(v1.0.1)이 나왔어요'), findsNothing);
        expect(find.text('앱 업데이트'), findsOneWidget);
        expect(find.text('고친 점'), findsOneWidget);
        expect(find.text('업데이트'), findsOneWidget);
        expect(calls, 1);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('나중에 하기를 누르면 안내가 사라진다', (t) async {
      await t.pumpWidget(
        MaterialApp(home: AppShell(backend: _Fake(), updater: updater)),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('나중에 하기'));
      await t.pumpAndSettle();
      expect(find.textContaining('나왔어요'), findsNothing);
    });
  });
}

class _Fake extends Backend {
  @override
  bool get canSelfUpdate => true;

  @override
  String get saveLocationLabel => '';

  @override
  Future<void> prepare(SetupCallback onStatus) async {}

  @override
  Future<MediaInfo> fetchInfo(String url) => throw UnimplementedError();

  @override
  Future<DownloadResult> download(
    String url,
    DownloadOptions options,
    void Function(DownloadProgress) onProgress,
    CancelToken token,
  ) async => throw UnimplementedError();

  @override
  Future<double> measureGain(
    String source,
    CancelToken token, {
    bool remote = false,
    double? startSec,
    double? endSec,
  }) async => throw UnimplementedError();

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
