import 'package:flutter_test/flutter_test.dart';
import 'package:ytdl/util/oembed.dart';
import 'package:ytdl/util/youtube_url.dart';

void main() {
  test('공유·일반·쇼츠 주소에서 같은 영상 ID를 얻되 다른 사이트와 혼동하지 않는다', () {
    const id = 'jNQXAC9IVRw';
    for (final url in [
      'https://youtu.be/$id?si=123',
      'https://www.youtube.com/watch?list=PL123&v=$id&t=7',
      'https://m.youtube.com/shorts/$id',
      'https://www.youtube-nocookie.com/embed/$id',
    ]) {
      expect(youtubeVideoId(url), id);
    }
    expect(youtubeVideoId('https://notyoutube.com/watch?v=$id'), isNull);
    expect(youtubeVideoId('https://youtu.be/${id}x'), isNull);
    expect(youtubeVideoId('https://youtube.com/playlist?list=$id'), isNull);
  });

  group('findYoutubeUrl', () {
    test('일반 주소 / 짧은 주소 / 모바일 / 뮤직', () {
      expect(
        findYoutubeUrl('https://www.youtube.com/watch?v=abc123'),
        'https://www.youtube.com/watch?v=abc123',
      );
      expect(findYoutubeUrl('https://youtu.be/abc123?si=x'), 'https://youtu.be/abc123?si=x');
      expect(
        findYoutubeUrl('https://m.youtube.com/watch?v=abc123'),
        'https://m.youtube.com/watch?v=abc123',
      );
      expect(
        findYoutubeUrl('https://music.youtube.com/watch?v=abc123'),
        'https://music.youtube.com/watch?v=abc123',
      );
    });

    test('글 속에 섞여 있어도 주소만 뽑는다', () {
      expect(
        findYoutubeUrl('이 영상 좋아요 https://youtu.be/abc123 보세요'),
        'https://youtu.be/abc123',
      );
    });

    test('유튜브가 아니면 null', () {
      expect(findYoutubeUrl('https://example.com/watch?v=abc'), isNull);
      expect(findYoutubeUrl('https://notyoutube.com/watch'), isNull);
      expect(findYoutubeUrl('https://youtube.com.evil.com/x'), isNull);
      expect(findYoutubeUrl('그냥 글'), isNull);
      expect(findYoutubeUrl(''), isNull);
      expect(findYoutubeUrl(null), isNull);
    });
  });
}
