/// 글 안에서 유튜브 주소(youtube.com / youtu.be / music.youtube.com 등)를 찾는다.
/// 클립보드를 자동으로 읽을 때, 유튜브가 아닌 주소나 일반 글은 건드리지 않으려고 쓴다.
final _youtubeRe = RegExp(
  r'https?://(?:[a-z0-9-]+\.)*(?:youtube\.com|youtu\.be|youtube-nocookie\.com)(?![\w.-])(?:[/?#][^\s]*)?',
  caseSensitive: false,
);

/// [text] 안의 첫 유튜브 주소. 없으면 null.
String? findYoutubeUrl(String? text) {
  if (text == null) return null;
  return _youtubeRe.firstMatch(text)?.group(0);
}

final _bareYoutubeRe = RegExp(
  r'^(?:(?:www|m|music)\.)?(?:youtube\.com|youtu\.be)/\S+$',
  caseSensitive: false,
);

/// 입력칸에 적은 글이 링크면 그 주소, 아니면(검색어면) null.
/// `youtu.be/…` 처럼 앞의 https:// 를 빼고 적은 유튜브 주소도 링크로 본다.
String? linkFromInput(String text) {
  final t = text.trim();
  final m = RegExp(r'https?://[^\s]+').firstMatch(t);
  if (m != null) return m.group(0);
  return _bareYoutubeRe.hasMatch(t) ? 'https://$t' : null;
}

/// 주소의 `list=` 재생목록 ID. 없거나, 받을 수 없는 종류면 null.
/// (RD… 는 유튜브가 즉석에서 만드는 "믹스"라 끝이 없고, WL·LL 은 로그인이 필요한 개인 목록이다.)
String? playlistIdOf(String url) {
  final id = Uri.tryParse(url)?.queryParameters['list'];
  if (id == null || id.isEmpty) return null;
  if (id.startsWith('RD') || id == 'WL' || id == 'LL') return null;
  return id;
}

/// 영상 하나가 아니라 재생목록 자체를 가리키는 주소인가(`/playlist?list=…`).
/// `watch?v=…&list=…` 처럼 영상이 지정돼 있으면 그 영상 하나로 본다.
bool isPlaylistOnlyUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || playlistIdOf(url) == null) return false;
  final host = uri.host.toLowerCase();
  if (host == 'youtu.be') return false;
  return !uri.queryParameters.containsKey('v') &&
      (uri.path == '/playlist' || uri.path.startsWith('/playlist'));
}

/// 재생목록 ID 로 만든 표준 주소.
String playlistUrlFor(String listId) =>
    'https://www.youtube.com/playlist?list=$listId';

final _channelId = RegExp(r'^UC[\w-]{22}$');

String? youtubeChannelId(Object? value) =>
    value is String && _channelId.hasMatch(value) ? value : null;

String? youtubeAvatarUrl(Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value.startsWith('//') ? 'https:$value' : value);
  if (uri == null || uri.scheme != 'https' ||
      !(uri.host.endsWith('.ggpht.com') ||
        uri.host.endsWith('.googleusercontent.com') ||
        uri.host.endsWith('.ytimg.com'))) {
    return null;
  }
  return uri.toString();
}

String? youtubeThumbnailUrl(dynamic image) {
  final thumbnails = image is Map ? image['thumbnails'] : null;
  if (thumbnails is! List) return null;
  for (final item in thumbnails.whereType<Map>().toList().reversed) {
    final url = youtubeAvatarUrl(item['url']);
    if (url != null) return url;
  }
  return null;
}

const youtubeWebAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36';

String videosForChannel(String id) =>
    'https://www.youtube.com/channel/$id/videos';

/// 채널 링크와 @핸들을 동영상 탭으로 통일한다. 영상·재생목록 링크는 그대로 둔다.
String? channelVideosUrl(String input) {
  final link = input.startsWith('@')
      ? 'https://www.youtube.com/$input'
      : linkFromInput(input);
  if (link == null) return null;
  final uri = Uri.tryParse(link);
  if (uri == null ||
      !(uri.host == 'youtube.com' || uri.host.endsWith('.youtube.com'))) {
    return null;
  }
  final parts = uri.pathSegments;
  if (parts.isEmpty) return null;
  final handle = parts.first.startsWith('@');
  final length = handle ? 1 : 2;
  if (parts.length < length || parts.length > length + 1) return null;
  if (parts.length > length &&
      !const {
        '',
        'videos',
        'featured',
        'shorts',
        'streams',
        'playlists',
        'about',
      }.contains(parts.last)) {
    return null;
  }
  if (!handle && !const {'c', 'user', 'channel'}.contains(parts.first)) {
    return null;
  }
  final name = handle ? parts.first.substring(1) : parts[1];
  if (name.isEmpty ||
      name == '.' ||
      name == '..' ||
      RegExp(r'[/\\\s]').hasMatch(name)) {
    return null;
  }
  if (parts.first == 'channel' && youtubeChannelId(name) == null) return null;
  return Uri(
    scheme: 'https',
    host: 'www.youtube.com',
    pathSegments: [...parts.take(length), 'videos'],
  ).toString();
}
