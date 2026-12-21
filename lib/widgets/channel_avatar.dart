import 'dart:async';

import 'package:flutter/material.dart';

import '../models.dart';
import '../util/oembed.dart';
import '../util/youtube_comments.dart';
import '../util/youtube_url.dart';

/// 검색에 사진이 없는 경우에만 같은 채널의 첫 조회를 공유한다.
class ChannelAvatar extends StatelessWidget {
  const ChannelAvatar({super.key, required this.video, this.radius = 17});
  final PlaylistEntry video;
  final double radius;

  static final _icons = <String, Future<String?>>{};
  static final _pending = <Future<String?>>{};

  static Future<String?> _lookup(String key, String id) async {
    while (_pending.length >= 3) {
      await Future.any(_pending);
    }
    final request = watchDetails(id)
        .then((page) => page.icon, onError: (_) => null);
    _pending.add(request);
    try {
      final url = await request;
      // 맵에서 빼기만 한다(아이콘이 없으면 다음에 다시 찾는다).
      if (url == null) unawaited(_icons.remove(key));
      return url;
    } finally {
      _pending.remove(request);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget image(String? url) => AvatarImage(url: url, radius: radius);
    final icon = youtubeAvatarUrl(video.channelIcon);
    final id = youtubeVideoId(video.url);
    final key = video.channelId ?? id;
    if (key == null || id == null) return image(icon);
    if (_icons.length >= 120 && !_icons.containsKey(key)) {
      _icons.remove(_icons.keys.first);
    }
    if (icon != null) {
      _icons[key] = Future.value(icon);
      return image(icon);
    }
    return FutureBuilder<String?>(
      key: ValueKey(key),
      future: _icons[key] ??= _lookup(key, id),
      builder: (_, result) => image(result.data),
    );
  }
}

class AvatarImage extends StatelessWidget {
  const AvatarImage({super.key, required this.url, required this.radius});
  final String? url;
  final double radius;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: radius,
    foregroundImage: url == null
        ? null
        : ResizeImage(NetworkImage(url!), width: 96),
    onForegroundImageError: url == null ? null : (_, _) {},
    child: Icon(Icons.person_rounded, size: radius * 1.35),
  );
}
