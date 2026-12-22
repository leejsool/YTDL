import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/models.dart';
import 'package:ytdl/util/youtube_hot.dart';
import 'package:ytdl/util/youtube_search.dart';

void main() {
  final now = DateTime(2026, 12, 22, 12);
  PlaylistEntry video(
    String id,
    String title, {
    int views = 1000,
    int days = 1,
    int seconds = 300,
    String channel = '',
  }) => PlaylistEntry(
    id: id,
    title: title,
    url: 'https://youtu.be/$id',
    uploader: channel,
    viewCount: views,
    durationSeconds: seconds,
    publishedAt: now.subtract(Duration(days: days)),
  );

  test('게임 인기 급상승과 재생목록 페이지의 카드를 자리와 상관없이 읽는다', () {
    final videos = parseVideoCards({
      'contents': [
        {
          'adSlotRenderer': {
            'videoRenderer': {
              'videoId': 'adadadadada',
              'title': {'simpleText': '광고'},
              'lengthText': {'simpleText': '1:00'},
            },
          },
        },
        {
          'shelfRenderer': {
            'items': [
              {
                // 길이가 썸네일 위 글자로만 온다.
                'gridVideoRenderer': {
                  'videoId': 'YI_3xaXYaFw',
                  'title': {
                    'runs': [
                      {'text': '게임 영상'},
                    ],
                  },
                  'publishedTimeText': {'simpleText': '1일 전'},
                  'viewCountText': {'simpleText': '조회수 826,095회'},
                  'shortBylineText': {
                    'runs': [
                      {
                        'text': '게임 채널',
                        'navigationEndpoint': {
                          'browseEndpoint': {
                            'browseId': 'UCBA9XaL5wCdHnC5EmEzwrqw',
                          },
                        },
                      },
                    ],
                  },
                  'thumbnailOverlays': [
                    {
                      'thumbnailOverlayTimeStatusRenderer': {
                        'text': {'simpleText': '33:27'},
                        'style': 'DEFAULT',
                      },
                    },
                    {
                      'thumbnailOverlayToggleButtonRenderer':
                          <String, Object>{},
                    },
                  ],
                },
              },
              {
                // 생방송은 길이 대신 LIVE 가 온다.
                'gridVideoRenderer': {
                  'videoId': 'livelivelive'.substring(0, 11),
                  'title': {'simpleText': '생방송'},
                  'thumbnailOverlays': [
                    {
                      'thumbnailOverlayTimeStatusRenderer': {
                        'text': {'simpleText': '실시간'},
                        'style': 'LIVE',
                      },
                    },
                  ],
                },
              },
            ],
          },
        },
        {
          'lockupViewModel': {
            'contentId': 'GxChUrrY4bc',
            'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
            'contentImage': {
              'thumbnailViewModel': {
                'overlays': [
                  {
                    'thumbnailBottomOverlayViewModel': {
                      'badges': [
                        {
                          'thumbnailBadgeViewModel': {'text': '3:25'},
                        },
                      ],
                    },
                  },
                ],
              },
            },
            'metadata': {
              'lockupMetadataViewModel': {
                'title': {'content': '인기곡'},
                'metadata': {
                  'contentMetadataViewModel': {
                    'metadataRows': [
                      {
                        'metadataParts': [
                          {
                            'text': {'content': '가수'},
                          },
                        ],
                      },
                    ],
                  },
                },
              },
            },
          },
        },
      ],
    });
    expect(videos.map((e) => e.title), ['게임 영상', '인기곡']);
    expect(videos.first.durationSeconds, 33 * 60 + 27);
    expect(videos.first.viewCount, 826095);
    expect(videos.first.uploader, '게임 채널');
    expect(videos.last.durationSeconds, 205);
    expect(parseVideoCards(null), isEmpty);
  });

  test('조회수가 빨리 느는 순으로 놓고 짧은 광고와 외국 영상을 뺀다', () {
    final sorted = sortByHotness([
      video('old', '지난주 영상', views: 3000, days: 6),
      video('new', '어제 영상', views: 2000),
      video('ad', '광고', views: 9000000, seconds: 30),
      video('foreign', 'Full Episode', views: 9000000),
    ], now);
    expect(sorted.map((e) => e.id), ['new', 'old']);
  });

  test('분야를 번갈아 놓고 같은 영상과 한 채널의 세 번째 영상은 뺀다', () {
    final mixed = mixHotVideos([
      [for (var i = 0; i < 4; i++) video('n$i', '뉴스', channel: '방송국')],
      [video('m0', '노래', channel: '가수'), video('n0', '뉴스', channel: '방송국')],
      [],
    ]);
    expect(mixed.map((e) => e.id), ['n0', 'm0', 'n1']);
    expect(mixHotVideos([mixed], limit: 2), hasLength(2));
  });
}
