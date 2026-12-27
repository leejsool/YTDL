import 'dart:convert';

import '../models.dart';
import 'oembed.dart';
import 'youtube_http.dart';

/// 재생에 필요한 영상·소리 주소를 유튜브 내부 API(`player`)에서 바로 읽는다.
///
/// yt-dlp 로 조회하면 엔진을 켜고 시청 페이지를 받고 정리하느라 PC 에서도 5초 안팎이 걸리는데, 필요한 응답은
/// 이 요청 하나(0.3초 안팎)에 다 있다. yt-dlp 의 재생용 조회와 같은 클라이언트로 묻는다. 서명을 풀지 않아도 되는
/// 주소를 주기 때문이다. 유튜브가 요구 사항을 바꿔 안 되면 null 을 돌려주고, 부르는 쪽이 yt-dlp 로 넘어간다.
class PlayerLookup {
  PlayerLookup({this._ask = _askPlayer});

  final Future<String> Function(PlayerClient client, String id, String? visitor) _ask;

  /// 유튜브가 준 방문자 값. 이게 없으면 "로그인하세요"라고 거절한다. 기록에 남기지 않고 앱을 끄면 잊는다.
  String? _visitor;

  Future<MediaInfo?> fetch(String url) async {
    final id = youtubeVideoId(url);
    if (id == null) return null;
    try {
      // 방문자 값이 없거나 낡아서 거절되면, 그 응답에 온 값을 붙여 한 번만 더 묻는다.
      for (var attempt = 0; attempt < 2; attempt++) {
        final data = jsonDecode(await _ask(PlayerClient.visionos, id, _visitor));
        final status = data['playabilityStatus']?['status'];
        // 어린이용 영상. yt-dlp 도 이때 같은 클라이언트로 넘어간다.
        if (status == 'UNPLAYABLE') {
          return parsePlayerInfo(jsonDecode(await _ask(PlayerClient.iosProducer, id, _visitor)), url);
        }
        if (status != 'LOGIN_REQUIRED') return parsePlayerInfo(data, url);
        _visitor = data['responseContext']?['visitorData'] as String?;
        if (_visitor == null) return null;
      }
    } on TypeError {
      // 응답 모양이 바뀌었다.
    } on NoSuchMethodError {
      // 위와 같다(객체가 와야 할 자리에 다른 값이 왔다).
    }
    return null;
  }
}

/// `player` 에 물을 때 밝히는 앱의 종류. 값은 yt-dlp 의 같은 이름 정의를 따른다.
enum PlayerClient {
  /// 4K 까지 준다. 어린이용 영상은 "볼 수 없음"(`UNPLAYABLE`)이라고 답한다.
  visionos('101', {
    'clientName': 'VISIONOS',
    'clientVersion': '1.02',
    'deviceMake': 'Apple',
    'deviceModel': 'RealityDevice17,1',
    'userAgent':
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 '
        '(KHTML, like Gecko) Version/26.0 Safari/605.1.15',
    'osName': 'visionOS',
    'osVersion': '26.5.23O471',
  }),

  /// 어린이용 영상도 준다. H.264 와 AAC 만 있고 1080p 까지다.
  iosProducer('92', {
    'clientName': 'IOS_PRODUCER',
    'clientVersion': '0.147.945',
    'deviceMake': 'Apple',
    'deviceModel': 'iPhone16,2',
    'userAgent': 'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
    'osName': 'iPhone',
    'osVersion': '18.3.2.22D82',
  });

  const PlayerClient(this.number, this.context);
  final String number;
  final Map<String, String> context;
}

Future<String> _askPlayer(PlayerClient client, String id, String? visitor) => youtubeText(
  innertubeUri('player'),
  timeout: const Duration(seconds: 4),
  userAgent: client.context['userAgent'],
  headers: {
    'X-YouTube-Client-Name': client.number,
    'X-YouTube-Client-Version': client.context['clientVersion']!,
    'Origin': 'https://www.youtube.com',
    'X-Goog-Visitor-Id': ?visitor,
  },
  body: jsonEncode({
    'context': {
      'client': {
        ...client.context,
        'hl': 'ko',
        'timeZone': 'UTC',
        'utcOffsetMinutes': 0,
        'visitorData': ?visitor,
      },
    },
    'videoId': id,
    'contentCheckOk': true,
    'racyCheckOk': true,
    'playbackContext': {
      'contentPlaybackContext': {'html5Preference': 'HTML5_PREF_WANTS'},
    },
  }),
);

/// `player` 응답을 읽는다. 재생할 수 없거나 방송 중이거나 다른 영상이면 null.
///
/// 영상·소리를 고르는 기준이 yt-dlp 로 조회했을 때와 달라지지 않게, 같은 모양으로 바꿔 [MediaInfo.fromJson] 에 넘긴다.
MediaInfo? parsePlayerInfo(dynamic data, String url) {
  final details = data['videoDetails'];
  if (data['playabilityStatus']?['status'] != 'OK' ||
      details is! Map ||
      details['videoId'] != youtubeVideoId(url) ||
      details['isLive'] == true) {
    return null;
  }
  final formats = [
    for (final f in (data['streamingData']?['adaptiveFormats'] as List? ?? const []).whereType<Map>())
      ?_format(f),
  ];
  final images = details['thumbnail']?['thumbnails'];
  final info = MediaInfo.fromJson({
    'id': details['videoId'],
    'title': details['title'],
    'uploader': details['author'],
    'channel_id': details['channelId'],
    'duration': num.tryParse('${details['lengthSeconds']}'),
    'view_count': num.tryParse('${details['viewCount']}'),
    'thumbnail': images is List && images.isNotEmpty ? images.last['url'] : null,
    'formats': formats,
  }, url);
  return info.canPlay ? info : null;
}

final _mime = RegExp(r'^(video|audio)/\w+;\s*codecs="([^"]+)"');

/// 스트림 하나를 yt-dlp 의 `formats` 항목 모양으로 바꾼다. 바로 읽을 수 없는 것은 null.
Map<String, dynamic>? _format(Map f) {
  final mime = _mime.firstMatch('${f['mimeType']}');
  final url = f['url'];
  // 조각으로만 받는 것(OTF·방송), 음량을 눌러 바꾼 소리는 쓰지 않는다.
  if (mime == null ||
      url is! String ||
      f['type'] == 'FORMAT_STREAM_TYPE_OTF' ||
      f['targetDurationSec'] != null ||
      f['isDrc'] == true) {
    return null;
  }
  final video = mime[1] == 'video';
  final track = f['audioTrack'];
  final kbps = ((f['averageBitrate'] ?? f['bitrate']) as num?)?.toDouble();
  return {
    'format_id': '${f['itag']}',
    'protocol': 'https',
    'url': url,
    'vcodec': video ? mime[2] : 'none',
    'acodec': video ? 'none' : mime[2],
    'width': f['width'],
    'height': f['height'],
    'fps': f['fps'],
    'tbr': kbps == null ? null : kbps / 1000,
    'abr': video || kbps == null ? null : kbps / 1000,
    'filesize': int.tryParse('${f['contentLength']}'),
    'audio_channels': f['audioChannels'],
    if (track is Map) ...{
      'language': '${track['id']}'.split('.').first,
      'language_preference': _preference(track, url),
    },
  };
}

/// 더빙이 여러 개면 원래 언어를 먼저 고르게 한다(yt-dlp 와 같은 순서).
int _preference(Map track, String url) {
  final kind = Uri.tryParse(url)?.queryParameters['xtags'] ?? '';
  if (kind.contains('acont=original')) return 10;
  if (track['audioIsDefault'] == true) return 5;
  return kind.contains('acont=descriptive') ? -10 : -1;
}
