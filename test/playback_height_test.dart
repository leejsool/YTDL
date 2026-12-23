import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytdl/state/settings.dart';
import 'package:ytdl/util/preview_media.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('자동 화질은 폰만 720p, 태블릿과 PC 는 1080p', () {
    expect(autoPlaybackHeight(android: true, shortestSide: 411), 720);
    expect(autoPlaybackHeight(android: true, shortestSide: 600), 1080);
    expect(autoPlaybackHeight(android: true, shortestSide: 876), 1080);
    expect(autoPlaybackHeight(android: false, shortestSide: 500), 1080);
  });

  test('재생 화질을 기억하고 자동으로 되돌릴 수 있다', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = AppSettings();
    await settings.load();
    expect(settings.playbackHeight, isNull);

    await settings.setPlaybackHeight(480);
    final again = AppSettings();
    await again.load();
    expect(again.playbackHeight, 480);
    expect(again.maxHeight, 1080, reason: '다운로드 화질과는 따로다');

    await again.setPlaybackHeight(null);
    final reset = AppSettings();
    await reset.load();
    expect(reset.playbackHeight, isNull);
  });

  test('목록에 없는 저장값은 자동으로 본다', () async {
    SharedPreferences.setMockInitialValues({'set_playbackHeight': 999});
    final settings = AppSettings();
    await settings.load();
    expect(settings.playbackHeight, isNull);
  });
}
