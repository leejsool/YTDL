import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/util/youtube_player.dart';

const id = 'aqz-KE-bpKQ';
const url = 'https://youtu.be/$id';

String stream(int itag, {String extra = ''}) =>
    'https://rr3---sn-x.googlevideo.com/videoplayback?itag=$itag&clen=1000$itag&lmt=17966271$extra';

/// 실제 `player` 응답(VISIONOS)에서 재생에 쓰는 부분만 남긴 것. 주소는 가짜다.
Map<String, dynamic> response({
  String status = 'OK',
  Map<String, dynamic> details = const {},
  List<Map<String, dynamic>>? formats,
}) => {
  'responseContext': {'visitorData': 'visitor-new'},
  'playabilityStatus': {'status': status, 'playableInEmbed': true},
  'streamingData': {
    'expiresInSeconds': '21540',
    'adaptiveFormats':
        formats ??
        [
          {
            'itag': 137,
            'url': stream(137),
            'mimeType': 'video/mp4; codecs="avc1.640028"',
            'bitrate': 4200000,
            'width': 1920,
            'height': 1080,
            'contentLength': '110862249',
            'fps': 30,
            'qualityLabel': '1080p',
            'averageBitrate': 3286300,
            'approxDurationMs': '634566',
          },
          {
            'itag': 247,
            'url': stream(247),
            'mimeType': 'video/webm; codecs="vp9"',
            'bitrate': 1500000,
            'width': 1280,
            'height': 720,
            'contentLength': '35913543',
            'fps': 30,
            'averageBitrate': 1064000,
          },
          {
            'itag': 140,
            'url': stream(140),
            'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
            'bitrate': 130992,
            'contentLength': '10271496',
            'averageBitrate': 129481,
            'audioChannels': 2,
          },
          {
            'itag': 140,
            'url': stream(140, extra: '9&xtags=drc%3D1'),
            'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
            'averageBitrate': 100,
            'audioChannels': 2,
            'isDrc': true,
          },
          {
            'itag': 251,
            'url': stream(251),
            'mimeType': 'audio/webm; codecs="opus"',
            'averageBitrate': 126000,
            'audioChannels': 2,
          },
        ],
  },
  'videoDetails': {
    'videoId': id,
    'title': 'Big Buck Bunny',
    'lengthSeconds': '635',
    'channelId': 'UCSMOQeBJ2RAnuFungnQOxLg',
    'thumbnail': {
      'thumbnails': [
        {'url': 'https://i.ytimg.com/vi/$id/mqdefault.jpg', 'width': 320, 'height': 180},
        {'url': 'https://i.ytimg.com/vi/$id/hq720.jpg', 'width': 1280, 'height': 720},
      ],
    },
    'viewCount': '23721267',
    'author': 'Blender',
    'isLiveContent': false,
    ...details,
  },
};

void main() {
  test('재생에 필요한 영상·소리 주소와 화면에 보일 정보를 읽는다', () {
    final info = parsePlayerInfo(response(), url)!;
    expect(info.id, id);
    expect(info.url, url);
    expect(info.title, 'Big Buck Bunny');
    expect(info.uploader, 'Blender');
    expect(info.channelId, 'UCSMOQeBJ2RAnuFungnQOxLg');
    expect(info.durationSeconds, 635);
    expect(info.viewCount, 23721267);
    expect(info.thumbnail, endsWith('/hq720.jpg'));
    expect(info.videoStreams.map((v) => (v.height, v.width, v.vcodec, v.fps)), [
      (1080, 1920, 'avc1.640028', 30),
      (720, 1280, 'vp9', 30),
    ]);
    // 음량을 눌러 바꾼 소리(DRC)는 더 가벼워도 고르지 않는다.
    expect(info.previewAudioUrl, stream(140));
    expect(info.alternateAudioUrl, stream(251));
    expect(info.canPlay, isTrue);
    // 다운로드에 필요한 전체 형식 목록이 아니므로 다시 쓰지 않는다.
    expect(info.reusableJson, isNull);
    expect(info.availableAt, isNull);
  });

  test('더빙이 여러 개면 원래 언어 소리를 고른다', () {
    Map<String, dynamic> track(String lang, String kind, {bool isDefault = false}) => {
      'itag': 140,
      'url': stream(140, extra: '&xtags=acont%3D$kind%3Alang%3D$lang'),
      'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
      'averageBitrate': 129481,
      'audioTrack': {'displayName': lang, 'id': '$lang.3', 'audioIsDefault': isDefault},
    };
    final video = (response()['streamingData']['adaptiveFormats'] as List).first as Map<String, dynamic>;
    final info = parsePlayerInfo(
      response(formats: [
        video,
        track('ar', 'dubbed'),
        track('ko', 'dubbed-auto', isDefault: true),
        track('en', 'original'),
        track('en', 'descriptive'),
      ]),
      url,
    )!;
    expect(Uri.parse(info.previewAudioUrl!).queryParameters['xtags'], 'acont=original:lang=en');
  });

  test('재생할 수 없거나 방송 중이거나 바로 읽을 주소가 없으면 다른 조회에 맡긴다', () {
    final formats = response()['streamingData']['adaptiveFormats'] as List;
    List<Map<String, dynamic>> without(String key) =>
        [for (final f in formats) {...f as Map<String, dynamic>}..remove(key)];
    for (final data in <Object?>[
      response(status: 'UNPLAYABLE'),
      response(details: {'isLive': true}),
      response(details: {'videoId': 'XXXXXXXXXXX'}),
      response(formats: without('url')),
      response(formats: [for (final f in without('')) {...f, 'type': 'FORMAT_STREAM_TYPE_OTF'}]),
      response(formats: [for (final f in without('')) {...f, 'targetDurationSec': 5}]),
      response(formats: []),
      {'playabilityStatus': {'status': 'ERROR'}},
    ]) {
      expect(parsePlayerInfo(data, url), isNull);
    }
  });

  test('방문자 값이 없어 거절되면 응답에 온 값을 붙여 다시 묻고, 다음부터는 바로 쓴다', () async {
    final asked = <String?>[];
    final lookup = PlayerLookup(ask: (client, video, visitor) async {
      expect(client, PlayerClient.visionos);
      expect(video, id);
      asked.add(visitor);
      return jsonEncode(response(status: visitor == null ? 'LOGIN_REQUIRED' : 'OK'));
    });
    expect((await lookup.fetch(url))?.canPlay, isTrue);
    expect(asked, [null, 'visitor-new']);
    expect((await lookup.fetch(url))?.canPlay, isTrue);
    expect(asked, [null, 'visitor-new', 'visitor-new']);
  });

  test('어린이용이라 볼 수 없다고 하면 다른 클라이언트에 한 번 더 묻는다', () async {
    final asked = <PlayerClient>[];
    Future<String> Function(PlayerClient, String, String?) answer(Map<String, dynamic> producer) =>
        (client, video, visitor) async {
          expect(video, id);
          asked.add(client);
          // 실제로 온 응답: 주소도 영상 정보도 없이 이유만 있다.
          return jsonEncode(client == PlayerClient.iosProducer
              ? producer
              : {
                  'responseContext': {'visitorData': 'visitor-new'},
                  'playabilityStatus': {'status': 'UNPLAYABLE', 'reason': '동영상을 볼 수 없습니다.'},
                });
        };
    // 이 클라이언트는 H.264 와 AAC 만 준다.
    final formats = [
      for (final f in response()['streamingData']['adaptiveFormats'] as List)
        if (f['itag'] == 137 || f['itag'] == 140 && f['isDrc'] == null) f as Map<String, dynamic>,
    ];
    final info = await PlayerLookup(ask: answer(response(formats: formats))).fetch(url);
    expect(info!.videoStreams.map((v) => v.height), [1080]);
    expect(info.previewAudioUrl, stream(140));
    expect(asked, [PlayerClient.visionos, PlayerClient.iosProducer]);

    // 정말 볼 수 없는 영상은 거기서도 안 된다. 더 묻지 않는다.
    asked.clear();
    expect(await PlayerLookup(ask: answer(response(status: 'UNPLAYABLE'))).fetch(url), isNull);
    expect(asked, [PlayerClient.visionos, PlayerClient.iosProducer]);
  });

  test('계속 거절되거나 응답 모양이 다르면 되풀이하지 않고 null', () async {
    var asked = 0;
    // 나이 제한 영상은 방문자 값이 있어도 같은 답이 온다.
    final refused = PlayerLookup(ask: (_, _, _) async {
      asked++;
      return jsonEncode(response(status: 'LOGIN_REQUIRED'));
    });
    expect(await refused.fetch(url), isNull);
    expect(asked, 2);
    for (final body in ['[]', '"x"', '{"playabilityStatus":"OK"}', '{"playabilityStatus":{"status":"OK"},"videoDetails":[]}']) {
      expect(await PlayerLookup(ask: (_, _, _) async => body).fetch(url), isNull, reason: body);
    }
    expect(await PlayerLookup(ask: (_, _, _) => throw StateError('묻지 않아야 한다')).fetch('https://example.com/a'), isNull);
  });
}
