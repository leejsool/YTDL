import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/util/youtube_comments.dart';
import 'package:ytdl/widgets/video_comments.dart';

void main() {
  const cursor = (version: 'v1', token: 'first');
  Map continuation(String token) => {
    'continuationItemRenderer': {
      'continuationEndpoint': {
        'continuationCommand': {'token': token},
      },
    },
  };

  test('공개 영상의 채널 사진과 댓글 시작점만 추출한다', () {
    final json = jsonEncode({
      'contents': {
        'twoColumnWatchNextResults': {
          'results': {
            'results': {
              'contents': [
                {
                  'videoSecondaryInfoRenderer': {
                    'owner': {
                      'videoOwnerRenderer': {
                        'thumbnail': {
                          'thumbnails': [
                            {'url': 'https://yt3.ggpht.com/picture'},
                          ],
                        },
                      },
                    },
                  },
                },
                for (final target in ['related', 'comments-section'])
                  {
                    'itemSectionRenderer': {
                      'targetId': target,
                      'contents': [
                        continuation(target == 'related' ? 'skip' : 'first'),
                      ],
                    },
                  },
              ],
            },
          },
        },
      },
    });
    final html =
        '"microformat":{"publishDate":"2014-11-10T06:05:55-08:00"} '
        '"INNERTUBE_CLIENT_VERSION":"v1" var ytInitialData = $json;</script>';
    final page = parseWatchDetails(html);
    expect(page.icon, 'https://yt3.ggpht.com/picture');
    expect(page.comments, cursor);
    expect(page.commentState, CommentState.open);
    expect(page.published!.toUtc(), DateTime.utc(2014, 11, 10, 14, 5, 55));
    final none = parseWatchDetails(
      html
          .replaceAll('comments-section', 'disabled')
          .replaceAll('publishDate', 'x'),
    );
    expect(none.published, isNull);
    expect(none.comments, isNull);
    expect(none.commentState, CommentState.unsupported);
  });

  test('댓글을 끈 영상은 사용 중지로 구분한다', () {
    final json = jsonEncode({
      'contents': {
        'twoColumnWatchNextResults': {
          'results': {
            'results': {
              'contents': [
                {
                  'itemSectionRenderer': {
                    'sectionIdentifier': 'comment-item-section',
                    'contents': [
                      {
                        'messageRenderer': {
                          'text': {
                            'runs': [
                              {'text': '댓글이 사용 중지되었습니다. '},
                            ],
                          },
                        },
                      },
                    ],
                  },
                },
              ],
            },
          },
        },
      },
    });
    final page = parseWatchDetails('var ytInitialData = $json;</script>');
    expect(page.comments, isNull);
    expect(page.commentState, CommentState.disabled);
  });

  test('댓글 0개는 빈 목록이고, 개수가 있는데 본문이 없으면 실패다', () {
    // 댓글이 0개인 영상의 실제 응답: 머리글만 있고 본문 쪽에는 continuationItems 가 없다.
    String body(String count) => jsonEncode({
      'onResponseReceivedEndpoints': [
        {
          'reloadContinuationItemsCommand': {
            'targetId': 'comments-section',
            'slot': 'RELOAD_CONTINUATION_SLOT_HEADER',
            'continuationItems': [
              {
                'commentsHeaderRenderer': {
                  'countText': {
                    'runs': [
                      {'text': '댓글 '},
                      {'text': count},
                      {'text': '개'},
                    ],
                  },
                },
              },
            ],
          },
        },
        {
          'reloadContinuationItemsCommand': {
            'targetId': 'comments-section',
            'slot': 'RELOAD_CONTINUATION_SLOT_BODY',
          },
        },
      ],
    });
    final page = parseComments(body('0'), cursor);
    expect(page.items, isEmpty);
    expect(page.next, isNull);
    for (final count in ['10', '5,284']) {
      expect(() => parseComments(body(count), cursor), throwsFormatException);
    }
  });

  for (final (state, message) in [
    (CommentState.open, '아직 댓글이 없어요.'),
    (CommentState.disabled, '댓글이 사용 중지된 영상이에요.'),
    (CommentState.unsupported, '댓글을 제공하지 않는 영상이에요.'),
  ]) {
    testWidgets('댓글이 없는 까닭을 알려 준다: $message', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                VideoComments(
                  videoId: 'test',
                  load: (_, _) async =>
                      (items: <VideoComment>[], next: null, state: state),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      expect(find.textContaining('다시 시도'), findsNothing);
    });
  }

  test('댓글을 화면 순서대로 연결하고 답글용 토큰은 건너뛴다', () {
    for (final action in [
      'reloadContinuationItemsCommand',
      'appendContinuationItemsAction',
    ]) {
      final page = parseComments(
        jsonEncode({
          'onResponseReceivedEndpoints': [
            {
              action: {
                'targetId': 'comments-section',
                'continuationItems': [
                  for (final key in ['b', 'a'])
                    {
                      'commentThreadRenderer': {
                        'commentViewModel': {
                          'commentViewModel': {'commentKey': key},
                        },
                        'replies': continuation('replies'),
                      },
                    },
                  continuation('next'),
                ],
              },
            },
          ],
          'frameworkUpdates': {
            'entityBatchUpdate': {
              'mutations': [
                for (final key in ['a', 'b', 'ignored'])
                  {
                    'payload': {
                      'commentEntityPayload': {
                        'key': key,
                        'author': {'displayName': '@$key'},
                        'properties': {
                          'commentId': key,
                          'content': {'content': '$key 댓글'},
                          'publishedTime': '1일 전',
                        },
                      },
                    },
                  },
              ],
            },
          },
        }),
        cursor,
      );
      expect(page.items.map((e) => e.text), ['b 댓글', 'a 댓글']);
      expect(page.items.first.author, '@b');
      expect(page.next, (version: 'v1', token: 'next'));
    }
    expect(() => parseComments('{}', cursor), throwsFormatException);
  });

  testWidgets('한 열에서는 댓글 두 개를 먼저 보여주고 펼치면 나머지를 보여준다', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              VideoComments(
                videoId: 'test',
                preview: true,
                load: (_, _) async => (
                  items: [
                    for (var i = 1; i <= 3; i++)
                      (
                        id: '$i',
                        text: '댓글 $i',
                        author: '이름',
                        time: '오늘',
                        avatar: null,
                      ),
                  ],
                  next: null,
                  state: CommentState.open,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('댓글 2'), findsOneWidget);
    expect(find.text('댓글 3'), findsNothing);
    await tester.tap(find.text('댓글 전체 보기'));
    await tester.pumpAndSettle();
    expect(find.text('댓글 3'), findsOneWidget);
  });

  testWidgets('영상 아래에 댓글을 바로 불러오고 재시도, 더 보기, 영상 전환을 처리한다', (tester) async {
    var calls = 0;
    final pending = Completer<CommentPage>();
    VideoComment comment(String id) =>
        (id: id, author: '이름', text: id, time: '오늘', avatar: null);
    Widget screen(String id) => MaterialApp(
      home: Scaffold(
        body: CustomScrollView(
          slivers: [
            VideoComments(
              key: ValueKey(id),
              videoId: id,
              load: (video, token) async {
                if (++calls == 1) throw const FormatException();
                if (video == 'other') {
                  return (
                    items: <VideoComment>[],
                    next: null,
                    state: CommentState.open,
                  );
                }
                if (token == null) {
                  return (
                    items: [comment('첫 댓글')],
                    next: cursor,
                    state: CommentState.open,
                  );
                }
                return pending.future;
              },
            ),
          ],
        ),
      ),
    );
    Future<void> tap(String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(screen('video'));
    expect(calls, 1);
    await tester.pumpAndSettle();
    await tap('댓글을 불러오지 못했어요. 다시 시도');
    expect(find.text('첫 댓글'), findsOneWidget);
    await tap('댓글');
    expect(find.text('첫 댓글'), findsNothing);
    await tap('댓글');
    await tester.tap(find.text('댓글 더 보기'));
    await tester.pump();
    expect(calls, 3);
    await tester.pumpWidget(screen('other'));
    pending.complete((
      items: [comment('이전 영상')],
      next: null,
      state: CommentState.open,
    ));
    await tester.pumpAndSettle();
    expect(find.text('이전 영상'), findsNothing);
    expect(find.text('아직 댓글이 없어요.'), findsOneWidget);
  });
}
