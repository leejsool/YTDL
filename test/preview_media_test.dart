import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/util/preview_media.dart';

Map<String, dynamic> _sb(
  String id,
  int w,
  int h,
  int cols,
  int rows,
  List<double> durations, {
  double fps = 0.2,
}) =>
    {
      'format_id': id,
      'protocol': 'mhtml',
      'width': w,
      'height': h,
      'columns': cols,
      'rows': rows,
      'fps': fps,
      'fragments': [
        for (var i = 0; i < durations.length; i++) {'url': 'https://i/$id/$i.jpg', 'duration': durations[i]},
      ],
    };

Map<String, dynamic> _audio(String id, String codec, num abr, {String protocol = 'https'}) => {
      'format_id': id,
      'protocol': protocol,
      'vcodec': 'none',
      'acodec': codec,
      'abr': abr,
      'url': 'https://a/$id',
    };

Map<String, dynamic> _video(String id, String codec, int height, {double fps = 30, String protocol = 'https'}) => {
      'format_id': id,
      'protocol': protocol,
      'vcodec': codec,
      'acodec': 'none',
      'height': height,
      'fps': fps,
      'url': 'https://v/$id',
    };

void main() {
  test('재생 소리 대체 주소는 원래 언어를 유지한다', () {
    Map<String, dynamic> audio(String url, String lang, String codec) => {
      'url': url, 'protocol': 'https', 'language': lang, 'acodec': codec,
      'vcodec': 'none',
    };
    final tracks = [
      audio('one', 'ko', 'opus'),
      audio('dub', 'en', 'mp4a.40.2'),
      audio('two', 'ko', 'mp4a.40.2'),
    ];
    expect(pickAlternateAudioUrl(tracks, 'one'), 'two');
    expect(pickAlternateAudioUrl(tracks, 'dub'), isNull);
  });

  group('Storyboard', () {
    // 실제 영상(10분 35초)의 sb1: 5x5 칸, 124초짜리 5장 + 14.9초짜리 1장(3칸)
    final formats = [
      _sb('sb3', 48, 27, 10, 10, [635]),
      _sb('sb1', 160, 90, 5, 5, [124, 124, 124, 124, 124, 14.9], fps: 0.2015748),
    ];

    test('가로 320 이상 중 가장 작은 것을 고르고, 없으면 가장 큰 것', () {
      final all = [
        ...formats,
        _sb('sb0', 320, 180, 3, 3, [44.6, 44.6], fps: 0.2015748),
        _sb('sbX', 640, 360, 2, 2, [20, 20]),
      ];
      expect(Storyboard.fromFormats(all, 635)!.frameWidth, 320);
      final b = Storyboard.fromFormats(formats, 635)!; // 160 이 가장 큰 것
      expect(b.frameWidth, 160);
      expect(b.columns, 5);
      expect(b.totalFrames, 128);
      expect(b.urls.length, 6);
    });

    test('시각 → 그림 한 장과 칸 위치', () {
      final b = Storyboard.fromFormats(formats, 635)!;
      final f0 = b.frameAt(0);
      expect((f0.url, f0.column, f0.row), ('https://i/sb1/0.jpg', 0, 0));
      // 5초 간격이니 약 12초 → 2번째 장면(칸 2, 줄 0)
      final f12 = b.frameAt(12);
      expect((f12.column, f12.row), (2, 0));
      // 30초 → 6번째 장면(칸 1, 줄 1)
      final f30 = b.frameAt(30);
      expect((f30.column, f30.row), (1, 1));
      // 25장이 넘으면 다음 그림으로
      final f130 = b.frameAt(130);
      expect(f130.url, 'https://i/sb1/1.jpg');
    });

    test('마지막 그림은 잘려 있다(3칸 1줄)', () {
      final b = Storyboard.fromFormats(formats, 635)!;
      final last = b.frameAt(634);
      expect(last.url, 'https://i/sb1/5.jpg');
      expect((last.columns, last.rows), (3, 1));
      expect((last.column, last.row), (2, 0));
    });

    test('영상 길이를 넘는 시각도 안전하게 마지막 장면', () {
      final b = Storyboard.fromFormats(formats, 635)!;
      expect(b.frameAt(99999).url, 'https://i/sb1/5.jpg');
      expect(b.frameAt(-5).column, 0);
    });

    test('없거나 이상하면 null', () {
      expect(Storyboard.fromFormats(null, 10), isNull);
      expect(Storyboard.fromFormats([], 10), isNull);
      expect(Storyboard.fromFormats([_audio('140', 'mp4a.40.2', 128)], 10), isNull);
    });
  });

  group('pickPreviewAudioUrl', () {
    test('AAC(mp4a.40.2)를 먼저, -drc/조각 목록은 제외', () {
      final url = pickPreviewAudioUrl([
        _audio('251', 'opus', 128),
        _audio('140-drc', 'mp4a.40.2', 128),
        _audio('233', 'mp4a.40.2', 100, protocol: 'm3u8_native'),
        _audio('140', 'mp4a.40.2', 129),
        _audio('139', 'mp4a.40.5', 48),
      ]);
      expect(url, 'https://a/140');
    });

    test('AAC 가 없으면 다른 소리 전용 스트림', () {
      expect(pickPreviewAudioUrl([_audio('251', 'opus', 128), _audio('250', 'opus', 65)]), 'https://a/250');
    });

    test('소리 전용 스트림이 없으면 null', () {
      expect(pickPreviewAudioUrl([]), isNull);
      expect(pickPreviewAudioUrl(null), isNull);
      expect(
        pickPreviewAudioUrl([
          {'format_id': '18', 'protocol': 'https', 'vcodec': 'avc1', 'acodec': 'mp4a.40.2', 'url': 'https://a/18'},
        ]),
        isNull,
      );
    });
  });

  test('MediaInfo.fromJson 이 둘 다 채운다', () {
    final info = MediaInfo.fromJson({
      'id': 'x',
      'title': 't',
      'duration': 635,
      'formats': [
        _sb('sb1', 160, 90, 5, 5, [124, 124, 124, 124, 124, 14.9], fps: 0.2015748),
        _audio('140', 'mp4a.40.2', 129),
      ],
    }, 'https://youtu.be/x');
    expect(info.storyboard, isNotNull);
    expect(info.previewAudioUrl, 'https://a/140');
  });

  group('바로 보기 영상 스트림', () {
    // 실제 영상(Big Buck Bunny)에서 받은 포맷 구성을 줄인 것.
    final formats = [
      _audio('140', 'mp4a.40.2', 129),
      _video('160', 'avc1.4D400C', 144),
      _video('394', 'av01.0.00M.08', 144),
      _video('134', 'avc1.4D401E', 360),
      _video('243', 'vp9', 360),
      _video('298', 'avc1.4D4020', 720, fps: 60),
      _video('302', 'vp9', 720, fps: 60),
      _video('299', 'avc1.64002A', 1080, fps: 60),
      _video('303', 'vp9', 1080, fps: 60),
      _video('308', 'vp9', 1440, fps: 60),
      _video('401', 'av01.0.13M.08', 2160, fps: 60),
      _video('h', 'avc1', 1080, protocol: 'm3u8_native'),
      {'format_id': '18', 'protocol': 'https', 'vcodec': 'avc1', 'acodec': 'mp4a', 'height': 360, 'url': 'https://v/18'},
      _sb('sb1', 160, 90, 5, 5, [124]),
    ];
    final streams = VideoStream.fromFormats(formats);

    test('소리 없는 https 영상만 고른다', () {
      expect(streams.map((s) => s.url), isNot(contains('https://v/h')));
      expect(streams.map((s) => s.url), isNot(contains('https://v/18')));
      expect(streams.length, 10);
    });

    test('상한 이하에서 가장 높은 화질, 같은 화질이면 H.264', () {
      expect(pickPlaybackVideo(streams, 720)?.url, 'https://v/298');
      expect(pickPlaybackVideo(streams, 1080)?.url, 'https://v/299');
      expect(pickPlaybackVideo(streams, 480)?.url, 'https://v/134');
    });

    test('AV1 은 다른 코덱이 없을 때만 쓴다', () {
      expect(pickPlaybackVideo(streams, 4320)?.url, 'https://v/308');
      final onlyAv1 = VideoStream.fromFormats([_video('401', 'av01.0.13M.08', 2160)]);
      expect(pickPlaybackVideo(onlyAv1, 720)?.url, 'https://v/401');
    });

    test('상한보다 낮은 게 없으면 가장 낮은 화질', () {
      expect(pickPlaybackVideo(streams, 100)?.url, 'https://v/160');
      expect(pickPlaybackVideo(const [], 720), isNull);
    });

    test('화질 목록은 높은 순, AV1 만 있는 높이는 뺀다', () {
      expect(playbackHeights(streams), [1440, 1080, 720, 360, 144]);
    });

    test('MediaInfo 가 영상과 소리가 다 있어야 재생할 수 있다고 본다', () {
      final info = MediaInfo.fromJson({'id': 'x', 'title': 't', 'duration': 635, 'formats': formats}, 'u');
      expect(info.canPlay, isTrue);
      final audioOnly = MediaInfo.fromJson({'id': 'x', 'title': 't', 'formats': [_audio('140', 'mp4a.40.2', 129)]}, 'u');
      expect(audioOnly.canPlay, isFalse);
    });
  });

  test('새로 받은 정보에서 같은 파일의 주소를 찾고, 주소가 열리는 시각을 읽는다', () {
    String address(int itag, {String host = 'a', int clen = 100, int lmt = 7}) =>
        'https://$host/videoplayback?itag=$itag&clen=$clen&lmt=$lmt&sig=$host';
    Map<String, dynamic> format(String url, {required bool video, num? opens}) => {
      'format_id': Uri.parse(url).queryParameters['itag'],
      'protocol': 'https',
      'url': url,
      'height': video ? 720 : null,
      'vcodec': video ? 'avc1' : 'none',
      'acodec': video ? 'none' : (url.contains('itag=251') ? 'opus' : 'mp4a.40.2'),
      'available_at': ?opens,
    };
    final fresh = MediaInfo.fromJson({
      'id': 'x',
      'formats': [
        format(address(136, host: 'b'), video: true, opens: 1798215266),
        format(address(140, host: 'b'), video: false, opens: 1798215268),
        format(address(251, host: 'b'), video: false),
      ],
      // 전체 조회는 미리듣기로 opus 를 고를 수 있다. 재생 중이던 m4a 도 찾아야 한다.
      'requested_formats': [format(address(251, host: 'b'), video: false)],
    }, 'u');
    expect(fresh.previewAudioUrl, address(251, host: 'b'));
    expect(fresh.addressLike(address(136)), address(136, host: 'b'));
    expect(fresh.addressLike(address(140)), address(140, host: 'b'));
    // 다시 만든 파일이거나 크기를 모르면 같은 자리라도 내용이 다를 수 있다.
    expect(fresh.addressLike(address(136, lmt: 8)), isNull);
    expect(fresh.addressLike(address(136, clen: 101)), isNull);
    expect(fresh.addressLike(address(137)), isNull);
    expect(isSameStream('https://a/1', 'https://a/1'), isFalse);
    expect(fresh.availableAt!.millisecondsSinceEpoch, 1798215268000);
  });
}
