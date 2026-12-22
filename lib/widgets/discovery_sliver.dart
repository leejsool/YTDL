import 'dart:async';

import 'package:flutter/material.dart';

import '../models.dart';
import '../state/playback_library.dart';
import '../state/recommendations.dart';
import '../state/video_catalog.dart';
import '../util/oembed.dart';
import '../util/youtube_url.dart';
import 'pill_button.dart';

enum DiscoverySection { recommendations, explore, subscriptions, channel }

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

/// 재생 탭이 보일 때([active]) 처음 불러온다. 섹션을 떠나면 요청 결과를 버리고 추가 채널 조회도 중지한다.
class DiscoverySliver extends StatefulWidget {
  const DiscoverySliver({
    required super.key,
    required this.section,
    required this.active,
    required this.library,
    required this.catalog,
    required this.target,
    required this.onBack,
    required this.onChannel,
    required this.buildVideos,
  });

  final DiscoverySection section;
  final bool active;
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
  bool _started = false;

  /// 취향을 알 만한 기록이 없어 추천 대신 인기 영상을 보여 주는 중이다.
  bool _cold = false;

  /// 추천에서 새로고침을 누른 횟수. 기준 영상과 검색어를 바꿔 다른 영상을 보여 준다.
  static int _round = 0;

  @override
  void initState() {
    super.initState();
    if (widget.active) unawaited(_load());
  }

  @override
  void didUpdateWidget(DiscoverySliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_started) unawaited(_load());
  }

  void _refresh() {
    _round++;
    unawaited(_load(refresh: true));
  }

  Future<void> _load({bool more = false, bool refresh = false}) async {
    if (_loading) return;
    _started = true;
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
      switch (widget.section) {
        case DiscoverySection.channel:
          await widget.catalog.ready;
          if (mounted) await _loadChannel();
        case DiscoverySection.recommendations:
          await _recommend(refresh);
        case DiscoverySection.explore:
          final videos = await widget.catalog.backend.hotVideos(
            refresh: refresh,
          );
          if (mounted) _videos = videos;
        case DiscoverySection.subscriptions:
          await widget.catalog.ready;
          if (mounted) await _loadSubscriptions();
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

  Future<void> _recommend(bool refresh) async {
    final backend = widget.catalog.backend;
    final profile = TasteProfile.of(widget.library);
    _cold = profile.isEmpty;
    if (_cold) {
      final videos = await backend.hotVideos(refresh: refresh);
      if (mounted) _videos = videos;
      return;
    }
    Future<List<PlaylistEntry>?> attempt(
      Future<List<PlaylistEntry>> Function() load,
    ) async {
      try {
        return await load();
      } catch (_) {
        return null;
      }
    }

    final pages = await Future.wait([
      for (final seed in profile.seeds(round: _round))
        attempt(() => backend.relatedVideos(youtubeVideoId(seed.url)!)),
      for (final query in profile.queries(round: _round))
        attempt(() async {
          // 공개 검색 페이지를 못 읽으면 yt-dlp 로 검색하므로 엔진이 준비돼야 한다.
          await widget.catalog.ready;
          return (await backend.search(query)).entries;
        }),
    ]);
    if (!mounted) return;
    // 일부만 실패하면 나머지로 충분히 채워지므로 알리지 않는다.
    if (pages.every((page) => page == null)) {
      _error = '추천 영상을 불러오지 못했어요. 새로고침을 눌러 다시 시도해 주세요.';
    }
    _videos = rankRecommendations(
      profile,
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
      DiscoverySection.recommendations => '취향 맞춤 추천',
      DiscoverySection.explore => '지금 인기 있는 영상',
      DiscoverySection.subscriptions => '구독 채널',
    };
    final watched = {for (final e in library.history) e.id};
    final videos = recommendations
        ? _videos.where((e) => !watched.contains(e.id)).toList()
        : _videos;
    final empty = subscriptions && library.subscriptions.isEmpty
        ? '영상에서 채널 이름을 누르고 구독해 보세요.\n구독 목록은 이 기기에 저장돼요.'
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
                spacing: 8,
                children: [
                  if (widget.target != null)
                    PillButton(
                      tooltip: '이전 목록으로',
                      onPressed: widget.onBack,
                      icon: const Icon(Icons.arrow_back, size: 20),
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
                  PillButton(
                    tooltip: '새로고침',
                    onPressed: _loading ? null : _refresh,
                    icon: const Icon(Icons.refresh, size: 20),
                  ),
                ],
              ),
              if (subscriptions && library.subscriptions.isNotEmpty) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final channel in library.subscriptions)
                      DecoratedBox(
                        decoration: pillDecoration(theme.colorScheme),
                        child: InputChip(
                          shape: const StadiumBorder(),
                          side: BorderSide.none,
                          color: const WidgetStatePropertyAll(
                            Colors.transparent,
                          ),
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          label: Text(
                            channel.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: () => widget.onChannel(channel),
                          deleteButtonTooltipMessage: '구독 취소',
                          onDeleted: () => library.toggleSubscription(channel),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text('채널별 최근 영상', style: theme.textTheme.titleSmall),
              ],
              if (recommendations || widget.section == DiscoverySection.explore)
                Text(
                  !recommendations
                      ? '이번 주 유튜브에서 많이 본 영상이에요. 내 기록과는 상관없어요.'
                      : _cold
                      ? '아직 취향을 알 만한 기록이 없어 인기 영상을 보여 드려요.'
                      : '재생이력 전체와 즐겨찾기, 재생목록, 구독을 바탕으로 골랐어요.',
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
            child: Center(
              child: PillButton(
                onPressed: _loading ? null : () => _load(more: true),
                label: Text(subscriptions ? '다음 채널 더 보기' : '동영상 더 보기'),
                accent: true,
              ),
            ),
          ),
      ],
    );
  }
}
