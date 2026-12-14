import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/util/watch_info.dart';

void main() {
  const id = 'jNQXAC9IVRw';
  const url = 'https://youtu.be/$id?si=xyz';
  const details = {
    'videoId': id,
    'title': '테스트 "영상" { } \\ 음악',
    'author': '채널',
    'lengthSeconds': '635',
    'thumbnail': {
      'thumbnails': [
        {'url': 'x'},
      ],
    },
  };

  test('키와 문자열이 나뉘어도 길이를 읽고 나머지 페이지는 읽지 않는다', () async {
    Stream<String> page() async* {
      yield '앞부분' * 100;
      yield* Stream.fromIterable(
        jsonEncode({'videoDetails': details}).split(''),
      );
      fail('영상 정보를 받은 뒤에도 계속 읽음');
    }

    final info = await readWatchInfo(page(), url);
    expect(info?.title, details['title']);
    expect(info?.uploader, '채널');
    expect(info?.durationSeconds, 635);
    expect(info?.url, url);
    expect(info?.thumbnail, contains(id));
    expect(info?.reusableJson, isNull);
  });

  test('다른 영상, 방송 중, 길이 누락, 깨진 응답은 상세 조회에 맡긴다', () async {
    for (final values in [
      {'videoId': 'aaaaaaaaaaa'},
      {'isLive': true},
      {'isUpcoming': true},
      {'lengthSeconds': '0'},
      {'lengthSeconds': null},
    ]) {
      final body = jsonEncode({
        'videoDetails': {...details, ...values},
      });
      expect(await readWatchInfo(Stream.value(body), url), isNull);
    }
    for (final body in ['없음', '"videoDetails":{', '"videoDetails":{?}']) {
      expect(await readWatchInfo(Stream.value(body), url), isNull);
    }
  });
}
