import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/util/youtube_search.dart';

void main() {
  const video = {
    'videoId': 'jNQXAC9IVRw',
    'title': {
      'runs': [
        {'text': '한글 '},
        {'text': '"테스트" & 🎵'},
      ],
    },
    'ownerText': {'simpleText': '채널'},
    'viewCountText': {'simpleText': '조회수 1,234,567회'},
    'lengthText': {'simpleText': '1:02:03'},
  };
  Map section(List items) => {
    'itemSectionRenderer': {'contents': items},
  };
  String html(List sections) {
    final data = jsonEncode({
      'contents': {
        'twoColumnSearchResultsRenderer': {
          'primaryContents': {
            'sectionListRenderer': {'contents': sections},
          },
        },
      },
    });
    return '<script>{"INNERTUBE_CLIENT_VERSION":"1.2"}</script>'
        '<script>var ytInitialData = $data;</script>';
  }

  test('본문 영상의 제목, 길이, 조회수와 다음 페이지를 읽는다', () {
    final page = parseSearchPage(
      html([
        section([
          {'videoRenderer': video},
          {'playlistRenderer': video},
          {
            'adSlotRenderer': {'videoRenderer': video},
          },
        ]),
        {
          'continuationItemRenderer': {
            'continuationEndpoint': {
              'continuationCommand': {'token': 'next'},
            },
          },
        },
      ]),
    )!;
    final entry = page.entries.single;
    expect(entry.title, '한글 "테스트" & 🎵');
    expect(entry.uploader, '채널');
    expect(entry.viewCount, 1234567);
    expect(entry.durationSeconds, 3723);
    expect(entry.url, 'https://www.youtube.com/watch?v=jNQXAC9IVRw');
    expect(entry.thumbnail, contains('jNQXAC9IVRw'));
    expect(page.next, (version: '1.2', token: 'next'));
  });

  test('이어지는 페이지에서 생방송·예정·비공개·잘못된 항목을 걸러 낸다', () {
    final items = [
      for (final fields in [
        {'videoId': '잘못된 ID'},
        {
          'title': {'simpleText': '[Private video]'},
        },
        {'lengthText': null},
        {'upcomingEventData': {}},
        {
          'badges': [
            {
              'metadataBadgeRenderer': {'style': 'BADGE_STYLE_TYPE_LIVE_NOW'},
            },
          ],
        },
        {
          'thumbnailOverlays': [
            {
              'thumbnailOverlayTimeStatusRenderer': {'style': 'LIVE'},
            },
          ],
        },
        {
          'viewCountText': {'simpleText': '12,345 views'},
        },
      ])
        {
          'videoRenderer': {...video, ...fields},
        },
    ];
    final page = parseSearchPage(
      jsonEncode({
        'onResponseReceivedCommands': [
          {
            'appendContinuationItemsAction': {
              'continuationItems': [section(items)],
            },
          },
        ],
      }),
      version: '1.2',
    )!;
    expect(page.entries.single.viewCount, 12345);
    expect(page.next, isNull);
  });

  test('목록이 없거나 잘린 페이지는 기존 엔진에 맡긴다', () {
    for (final body in ['동의 필요', 'var ytInitialData = {', html([])]) {
      expect(parseSearchPage(body), isNull);
    }
  });
}
