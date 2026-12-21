import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/util/video_metadata.dart';
import 'package:ytdl/util/youtube_search.dart';

void main() {
  test('짧은 조회수 및 한국어·영어 상대 시각과 날짜만 있는 응답을 처리한다', () {
    final now = DateTime(2026, 12, 20, 12);
    expect(parseViewCount('조회수 55만회'), 550000);
    expect(parseViewCount('8.4천'), 8400);
    expect(parseViewCount('1.1억'), 110000000);
    expect(parseViewCount('조회수 없음'), 0);
    expect(parseViewCount('실시간'), isNull);
    for (final pair in {
      '3일 전': '3일 전',
      'Streamed 3 hours ago': '3시간 전',
      '스트리밍 시간: 2년 전': '2년 전',
      '2 months ago': '2개월 전',
      '15분 전': '15분 전',
    }.entries) {
      final at = parsePublishedTime(pair.key, now: now)!;
      expect(formatPublishedTime(at, now: now), pair.value);
    }
    expect(parsePublishedTime(''), isNull);
    expect(videoPublishedAt({'upload_date': '20260230'}), isNull);
    expect(
      videoPublishedAt({'upload_date': '20261217'}),
      DateTime(2026, 12, 17),
    );
  });

  const video = {
    'videoId': 'jNQXAC9IVRw',
    'channelThumbnailSupportedRenderers': {
      'channelThumbnailWithLinkRenderer': {
        'thumbnail': {
          'thumbnails': [
            {'url': '//yt3.ggpht.com/avatar'},
          ],
        },
      },
    },
    'title': {
      'runs': [
        {'text': '한글 '},
        {'text': '"테스트" & 🎵'},
      ],
    },
    'ownerText': {
      'runs': [
        {
          'text': '채널',
          'navigationEndpoint': {
            'browseEndpoint': {'browseId': 'UCLA_DiR1FfKNvjuUpBHmylQ'},
          },
        },
      ],
    },
    'viewCountText': {'simpleText': '조회수 1,234,567회'},
    'publishedTimeText': {'simpleText': '3일 전'},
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
    expect(entry.channelId, 'UCLA_DiR1FfKNvjuUpBHmylQ');
    expect(entry.channelIcon, 'https://yt3.ggpht.com/avatar');
    expect(entry.viewCount, 1234567);
    expect(formatPublishedTime(entry.publishedAt!), '3일 전');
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

  test('관련 영상은 채널과 통계를 읽고 같은 영상이나 재생목록은 건너뛴다', () {
    Map part(String text) => {
      'text': {'content': text},
    };
    final card = {
      'lockupViewModel': {
        'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
        'contentId': video['videoId'],
        'contentImage': {
          'thumbnailViewModel': {
            'overlays': [
              {
                'thumbnailBottomOverlayViewModel': {
                  'badges': [
                    {
                      'thumbnailBadgeViewModel': {'text': '4:42'},
                    },
                  ],
                },
              },
            ],
          },
        },
        'metadata': {
          'lockupMetadataViewModel': {
            'title': {'content': '바다 그림'},
            'metadata': {
              'contentMetadataViewModel': {
                'metadataRows': [
                  {
                    'metadataParts': [part('문화예술')],
                  },
                  {
                    'metadataParts': [part('55만'), part('3일 전')],
                  },
                ],
              },
            },
          },
        },
      },
    };
    final entry = parseRelatedVideos([
      {
        'itemSectionRenderer': {
          'contents': [
            card,
            card,
            {'compactVideoRenderer': video},
            {
              'lockupViewModel': {
                'contentType': 'LOCKUP_CONTENT_TYPE_PLAYLIST',
              },
            },
          ],
        },
      },
    ]).single;
    expect(entry.title, '바다 그림');
    expect(entry.uploader, '문화예술');
    expect(entry.durationSeconds, 282);
    expect(entry.viewCount, 550000);
    expect(formatPublishedTime(entry.publishedAt!), '3일 전');
  });

  test('목록이 없거나 잘린 페이지는 기존 엔진에 맡긴다', () {
    for (final body in ['동의 필요', 'var ytInitialData = {', html([])]) {
      expect(parseSearchPage(body), isNull);
    }
  });
}
