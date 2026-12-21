import 'dart:async';

import 'package:flutter/material.dart';

import '../models.dart';
import '../state/playback_library.dart';
import '../state/recommendations.dart';
import '../state/video_catalog.dart';
import '../util/youtube_url.dart';

enum DiscoverySection { recommendations, subscriptions, channel }

/// 채널 주소, 이미 아는 채널, 또는 채널 ID를 조회할 영상 중 하나로 연다.
typedef ChannelTarget = ({
  String? url,
  YoutubeChannel? channel,
  PlaylistEntry? video,
});

class SubscribeButton extends StatelessWidget {
  const SubscribeButton({
    super.key,
    required this.library,
    required this.channel,
  });

  final PlaybackLibrary library;
  final YoutubeChannel channel;

  @override
  Widget build(BuildContext context) {
    final subscribed = library.subscribed(channel.id);
    void toggle() => library.toggleSubscription(channel);
    return subscribed
        ? OutlinedButton(onPressed: toggle, child: const Text('구독 취소'))
        : FilledButton(
            onPressed: library.loaded ? toggle : null,
            child: const Text('구독'),
          );
  }
}

/// 섹션을 떠나면 요청 결과를 버리고 추가 채널 조회도 중지한다.
class DiscoverySliver extends StatefulWidget {
  const DiscoverySliver({
    required super.key,
    required this.section,
    required this.library,
    required this.catalog,
    required this.target,
    required this.onBack,
    required this.onChannel,
    required this.buildVideos,
  });

  final DiscoverySection section;
  final PlaybackLibrary library;
  final VideoCatalog catalog;
  final ChannelTarget? target;
  final VoidCallback onBack;
  final ValueChanged<YoutubeChannel> onChannel;
  final Widget Function(List<PlaylistEntry>) buildVideos;

  @override
  State<DiscoverySliver> createState() => _DiscoverySliverState();
}

class _DiscoverySliverState extends State<DiscoverySliver> {
  late YoutubeChannel? _channel = widget.target?.channel;
  List<PlaylistEntry> _videos = [];
  bool _loading = false;
  String? _error;
  bool _more = false;
  int _limit = 0;
  int _loadedChannels = 0;
  final _uploads = <List<PlaylistEntry>>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({bool more = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      if (!more) {
        _loadedChannels = _limit = 0;
        _uploads.clear();
        _videos = [];
        _more = false;
      }
    });
    try {
      await widget.catalog.ready;
      if (!mounted) return;
      switch (widget.section) {
        case DiscoverySection.channel:
          await _loadChannel();
        case DiscoverySection.recommendations:
          await _recommend();
        case DiscoverySection.subscriptions:
          await _loadSubscriptions();
      }
    } catch (_) {
      if (mounted) _error = '영상을 불러오지 못했어요. 잠시 후 다시 시도해 주세요.';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadChannel() async {
    final target = widget.target!;
    if (_channel == null && target.video != null) {
      final info = await widget.catalog.fetch(target.video!.url);
      if (!mounted) return;
      _channel = info.entry.channel;
    }
    final url = _channel == null ? target.url : videosForChannel(_channel!.id);
    if (url == null) {
      _error = '채널을 확인할 수 없어요. 채널 주소나 @핸들을 입력해 주세요.';
      return;
    }
    final limit = _limit + 30;
    final page = await widget.catalog.backend.fetchPlaylist(url, limit: limit);
    if (!mounted) return;
    final id = page.channelId;
    if (id != null) {
      _channel = (
        id: id,
        name: page.uploader.isEmpty ? page.title : page.uploader,
      );
    }
    _limit = limit;
    _more =
        page.truncated ||
        (page.totalCount == null &&
            page.entries.length + page.skipped >= limit);
    _videos = page.entries.where((e) => !e.isLive).toList();
  }

  Future<void> _recommend() async {
    final history = widget.library.history;
    final queries = recommendationQueries(history);
    final pages = await Future.wait(
      queries.map((query) async {
        try {
          return (await widget.catalog.backend.search(query)).entries;
        } catch (_) {
          return null;
        }
      }),
    );
    if (!mounted) return;
    if (pages.contains(null)) {
      _error = pages.every((page) => page == null)
          ? '추천 영상을 불러오지 못했어요. 새로고침을 눌러 다시 시도해 주세요.'
          : '일부 추천 영상을 불러오지 못했어요.';
    }
    _videos = rankRecommendations(
      history,
      pages.whereType<List<PlaylistEntry>>().toList(),
    );
  }

  Future<void> _loadSubscriptions() async {
    final channels = widget.library.subscriptions;
    final batch = channels.skip(_loadedChannels).take(6).toList();
    // 동시에 실행하는 yt-dlp 작업은 최대 두 개로 제한한다.
    for (var i = 0; i < batch.length; i += 2) {
      if (!mounted) return;
      final pages = await Future.wait(
        batch.skip(i).take(2).map((channel) async {
          try {
            final page = await widget.catalog.backend.fetchPlaylist(
              videosForChannel(channel.id),
              limit: 3,
            );
            return page.entries.where((e) => !e.isLive).toList();
          } catch (_) {
            return null;
          }
        }),
      );
      if (!mounted) return;
      setState(() {
        if (pages.contains(null)) _error = '일부 구독 채널을 불러오지 못했어요.';
        _uploads.addAll(pages.whereType<List<PlaylistEntry>>());
        _loadedChannels += pages.length;
        final seen = <String>{};
        _videos = [
          for (var row = 0; row < 3; row++)
            for (final page in _uploads)
              if (row < page.length && seen.add(page[row].id)) page[row],
        ];
      });
    }
    _more = _loadedChannels < channels.length;
  }

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    final subscriptions = widget.section == DiscoverySection.subscriptions;
    final recommendations = widget.section == DiscoverySection.recommendations;
    final theme = Theme.of(context);
    final title = switch (widget.section) {
      DiscoverySection.channel =>
        _channel?.name ?? widget.target?.video?.uploader ?? '채널 동영상',
      DiscoverySection.recommendations => '시청 기록 기반 추천',
      DiscoverySection.subscriptions => '구독 채널',
    };
    final watched = {for (final e in library.history) e.id};
    final videos = recommendations
        ? _videos.where((e) => !watched.contains(e.id)).toList()
        : _videos;
    final empty = subscriptions && library.subscriptions.isEmpty
        ? '영상에서 채널 이름을 누르고 구독해 보세요.\n구독 목록은 이 기기에 저장돼요.'
        : recommendations && library.history.isEmpty
        ? '영상을 시청하면 비슷한 영상을 추천해 드려요.'
        : recommendations
        ? '새로운 추천 영상이 없어요.'
        : '표시할 영상이 없어요.';
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (widget.target != null)
                    IconButton(
                      tooltip: '이전 목록으로',
                      onPressed: widget.onBack,
                      icon: const Icon(Icons.arrow_back),
                    ),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (_channel != null)
                    SubscribeButton(library: library, channel: _channel!),
                  IconButton(
                    tooltip: '새로고침',
                    onPressed: _loading ? null : _load,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              if (subscriptions && library.subscriptions.isNotEmpty) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final channel in library.subscriptions)
                      InputChip(
                        label: Text(
                          channel.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: () => widget.onChannel(channel),
                        deleteButtonTooltipMessage: '구독 취소',
                        onDeleted: () => library.toggleSubscription(channel),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text('채널별 최근 영상', style: theme.textTheme.titleSmall),
              ],
              if (recommendations && library.history.isNotEmpty)
                Text(
                  '최근 본 영상의 제목과 채널을 바탕으로 골랐어요.',
                  style: theme.textTheme.bodySmall,
                ),
              if (_error != null)
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              if (_loading) const LinearProgressIndicator(),
              const SizedBox(height: 12),
              if (!_loading && videos.isEmpty && _error == null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 26),
                  child: Text(empty, textAlign: TextAlign.center),
                ),
            ],
          ),
        ),
        if (videos.isNotEmpty) widget.buildVideos(videos),
        if (_more)
          SliverToBoxAdapter(
            child: TextButton(
              onPressed: _loading ? null : () => _load(more: true),
              child: Text(subscriptions ? '다음 채널 더 보기' : '동영상 더 보기'),
            ),
          ),
      ],
    );
  }
}
