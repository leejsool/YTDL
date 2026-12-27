import 'dart:async';

import 'package:flutter/material.dart';

import '../models.dart';
import '../state/playback_library.dart';
import '../state/settings.dart';
import '../state/video_catalog.dart';
import '../util/youtube_url.dart';
import '../widgets/discovery_sliver.dart';
import '../widgets/pill_button.dart';
import '../widgets/playback_tile.dart';
import '../widgets/stream_player.dart';
import '../widgets/video_comments.dart';
import 'playback/library_dialogs.dart';
import 'playback/playback_header.dart';
import 'playback/video_list.dart';
import 'playback/watch_panel.dart';

class PlaybackPage extends StatefulWidget {
  const PlaybackPage({
    super.key,
    required this.catalog,
    required this.settings,
    required this.active,
    required this.onDownload,
  });

  final VideoCatalog catalog;
  final AppSettings settings;
  final bool active;
  final ValueChanged<PlaylistEntry> onDownload;

  @override
  State<PlaybackPage> createState() => PlaybackPageState();
}

class PlaybackPageState extends State<PlaybackPage> {
  final _library = PlaybackLibrary();
  final _query = TextEditingController();
  final _scroll = ScrollController();
  final _watchScroll = ScrollController();
  final _browseStart = GlobalKey();
  final _browseKey = GlobalKey();
  ChannelTarget? _channel;
  PlaybackSection _section = PlaybackSection.recommendations;

  /// 검색을 시작하기 전에 보던 섹션. 검색 결과에서 뒤로 가면 여기로 돌아온다.
  PlaybackSection _beforeSearch = PlaybackSection.recommendations;
  String? _list;
  SearchResults? _results;
  PlaylistInfo? _remote;
  bool _loading = false;
  bool _more = false;
  String? _searchError;
  int _searchGen = 0;

  PlaylistEntry? _current;
  MediaInfo? _info;
  String? _playError;
  int _playGen = 0;
  int _resume = 0;
  GlobalKey _playerKey = GlobalKey();

  /// 조회하는 동안 미리 준비하는 플레이어. [StreamPlayer] 가 가져가면 그쪽에서 정리한다.
  PreparedPlayer? _prepared;

  // 다른 목록을 둘러보더라도 재생 중인 순서는 바뀌지 않는다.
  String? _playingList;
  List<PlaylistEntry>? _playingRemote;
  List<PlaylistEntry> get _sequence => _playingList == null
      ? _playingRemote ?? const []
      : _library.entries(_playingList!);

  String? get _collection => switch (_section) {
    PlaybackSection.recommendations ||
    PlaybackSection.explore ||
    PlaybackSection.subscriptions ||
    PlaybackSection.history ||
    PlaybackSection.search => null,
    PlaybackSection.favorites => PlaybackLibrary.favorites,
    PlaybackSection.later => PlaybackLibrary.later,
    PlaybackSection.playlists => _list,
  };

  @override
  void initState() {
    super.initState();
    _library.addListener(_update);
    widget.settings.addListener(_update);
    unawaited(_library.load());
  }

  void _update() => setState(() {});

  @override
  void dispose() {
    widget.settings.removeListener(_update);
    _dropPrepared();
    _library.dispose();
    _query.dispose();
    _scroll.dispose();
    _watchScroll.dispose();
    super.dispose();
  }

  void _top() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final controller in [_scroll, _watchScroll]) {
        if (controller.hasClients) controller.jumpTo(0);
      }
    });
  }

  void _select(PlaybackSection section, [String? list]) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _channel = null;
      _enter(section);
      _list = list;
    });
    _revealList();
  }

  void _enter(PlaybackSection section) {
    if (section == PlaybackSection.search && _section != section) {
      _beforeSearch = _section;
    }
    _section = section;
  }

  void openChannel({
    String? url,
    YoutubeChannel? channel,
    PlaylistEntry? video,
  }) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(
      () => _channel = (
        url: url,
        channel: channel ?? video?.channel,
        video: video,
      ),
    );
    _revealList();
  }

  void _backFromChannel() => _select(_section, _list);

  void _leaveSearch() {
    _searchGen++;
    _results = null;
    _remote = null;
    _searchError = null;
    _loading = _more = false;
    _query.clear();
    _select(_beforeSearch);
  }

  Future<void> _clearHistory() async {
    final clear = await confirmClearHistory(context);
    if (mounted && clear) _library.clearHistory();
  }

  // 세로 배치에서는 플레이어가 화면을 채워도 고른 목록이 바로 보이게 한다.
  void _revealList() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final start = _browseStart.currentContext;
      if (mounted && start != null) Scrollable.ensureVisible(start);
    });
  }

  Future<void> _search() async {
    final input = _query.text.trim();
    if (input.isEmpty) return;
    final channelUrl = channelVideosUrl(input);
    if (channelUrl != null) {
      openChannel(url: channelUrl);
      return;
    }
    final url = linkFromInput(input);
    _select(PlaybackSection.search);
    final gen = ++_searchGen;
    setState(() {
      _results = null;
      _remote = null;
      _searchError = null;
      _loading = true;
      _more = false;
    });
    if (url != null && !isPlaylistOnlyUrl(url)) {
      _loading = false;
      open(
        PlaylistEntry(
          id: VideoCatalog.keyOf(url),
          title: '영상 정보 불러오는 중…',
          url: url,
        ),
      );
      return;
    }
    try {
      await widget.catalog.ready;
      if (!mounted || gen != _searchGen) return;
      if (url != null) {
        final playlist = await widget.catalog.backend.fetchPlaylist(url);
        if (mounted && gen == _searchGen) setState(() => _remote = playlist);
      } else {
        final results = await widget.catalog.backend.search(
          input.replaceAll(RegExp(r'\s+'), ' '),
        );
        if (mounted && gen == _searchGen) setState(() => _results = results);
      }
    } catch (e) {
      if (mounted && gen == _searchGen) {
        setState(() => _searchError = _message(e));
      }
    } finally {
      if (mounted && gen == _searchGen) {
        setState(() => _loading = false);
        if (_section == PlaybackSection.search && _channel == null) {
          _revealList();
        }
      }
    }
  }

  String _message(Object e) => e.toString().replaceFirst('Exception: ', '');

  Future<void> _loadMore() async {
    final results = _results;
    if (results == null || _more) return;
    final gen = _searchGen;
    setState(() => _more = true);
    try {
      final more = await widget.catalog.backend.search(
        results.query,
        limit: results.limit + SearchResults.pageSize,
      );
      if (mounted && gen == _searchGen) {
        setState(() => _results = results.merge(more));
      }
    } catch (e) {
      if (mounted && gen == _searchGen) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_message(e))));
      }
    } finally {
      if (mounted && gen == _searchGen) setState(() => _more = false);
    }
  }

  bool _same(PlaylistEntry a, PlaylistEntry? b) =>
      b != null && VideoCatalog.keyOf(a.url) == VideoCatalog.keyOf(b.url);

  void openFromDownload(
    PlaylistEntry entry, {
    SearchResults? results,
    PlaylistInfo? playlist,
  }) {
    _searchGen++;
    _loading = _more = false;
    _searchError = null;
    _channel = null;
    _enter(PlaybackSection.search);
    _list = null;
    _results = results;
    _remote = playlist;
    _query.text = results?.query ?? playlist?.url ?? entry.url;
    open(entry, remote: playlist?.entries);
  }

  void open(PlaylistEntry entry, {String? list, List<PlaylistEntry>? remote}) {
    _playingList = list;
    _playingRemote = remote;
    FocusManager.instance.primaryFocus?.unfocus();
    _top();
    if (_same(entry, _current) &&
        _info?.isFresh == true &&
        _playError == null) {
      setState(() => _resume++);
      return;
    }
    unawaited(_play(entry));
  }

  void _dropPrepared() {
    _prepared?.release();
    _prepared = null;
  }

  Future<void> _play(PlaylistEntry entry, {bool refresh = false}) async {
    final gen = ++_playGen;
    setState(() {
      // 플레이어 준비(그림판·소리 장치)는 조회와 상관없으므로 기다리지 않고 같이 시작한다.
      if (_prepared?.taken ?? true) _prepared = PreparedPlayer.create();
      _playerKey = GlobalKey();
      _current = entry;
      _playError = null;
      _info = null;
    });
    try {
      final info = refresh
          ? await widget.catalog.fetch(entry.url, refresh: true)
          : await widget.catalog.play(entry.url);
      if (!mounted || gen != _playGen) return;
      setState(() {
        _info = info;
        _current = info.asEntry(fallback: entry);
        if (!info.canPlay) {
          _playError = '이 영상은 앱에서 재생할 수 없어요.';
          _dropPrepared();
          return;
        }
      });
      if (_current!.publishedAt == null) unawaited(_addPublished(gen, info.id));
    } catch (e) {
      if (mounted && gen == _playGen) {
        _dropPrepared();
        setState(() => _playError = _message(e));
      }
    }
  }

  /// 링크로 연 영상은 올린 시각을 모른 채 시작한다. 어차피 읽는 시청 페이지에서 알게 되면 채운다.
  Future<void> _addPublished(int gen, String id) async {
    final DateTime? published;
    try {
      published = await widget.catalog.backend.publishedAt(id);
    } catch (_) {
      return; // 없어도 재생에는 상관없다.
    }
    if (published == null || !mounted || gen != _playGen) return;
    final video = _current!;
    setState(() => _current = video.withPublished(published!));
    // 그사이 재생이력에 남았으면 거기에도 채운다.
    if (_same(video, _library.history.firstOrNull)) _library.watched(_current!);
  }

  void _close() {
    _dropPrepared();
    setState(() {
      _playGen++;
      _current = null;
      _info = null;
      _playingList = null;
      _playingRemote = null;
      // 관련 영상만 보던 화면은 영상을 닫으면 보여 줄 것이 없다.
      if (_section == PlaybackSection.search &&
          _results == null &&
          _remote == null &&
          !_loading &&
          _searchError == null) {
        _query.clear();
        _section = _beforeSearch;
      }
    });
    _top();
  }

  Future<void> _newList([PlaylistEntry? video]) async {
    final result = await askNewListName(context, _library);
    if (mounted && result != null && _library.create(result, first: video)) {
      _select(PlaybackSection.playlists, result);
    }
  }

  Future<void> _deleteList(String name) async {
    final confirmed = await confirmDeleteList(context, name);
    if (!mounted || !confirmed) return;
    if (_playingList == name) _playingList = null;
    _library.delete(name);
    _select(PlaybackSection.playlists);
  }

  Future<void> _saveToList(PlaylistEntry video) async {
    final create = await pickListsFor(context, _library, video);
    if (mounted && create) await _newList(video);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop:
          !widget.active ||
          (_current == null && _list == null && _channel == null),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !widget.active) return;
        if (_channel != null) {
          _backFromChannel();
        } else if (_current != null) {
          _close();
        } else if (_list != null) {
          _select(PlaybackSection.playlists);
        }
      },
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 800;
            final theater = wide && widget.settings.theaterMode;
            final split = box.maxWidth >= 600 && !theater && _current != null;
            final gutter = wide ? 24.0 : 12.0;
            return Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: Column(
                children: [
                  PlaybackHeader(
                    width: box.maxWidth,
                    height: box.maxHeight,
                    query: _query,
                    onSearch: _search,
                    section: _section,
                    channelOpen: _channel != null,
                    onSelect: _select,
                  ),
                  if (_library.error != null)
                    Text(
                      _library.error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, area) {
                        final watch = [
                          if (_current != null)
                            SliverToBoxAdapter(
                              child: _watch(wide, theater, area.maxHeight),
                            ),
                          if (_info != null)
                            VideoComments(
                              key: ValueKey(_current!.id),
                              videoId: _current!.id,
                              preview: !split,
                            ),
                        ];
                        if (split) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: CustomScrollView(
                                  controller: _watchScroll,
                                  slivers: watch,
                                ),
                              ),
                              SizedBox(width: wide ? 20 : 12),
                              SizedBox(
                                width: (area.maxWidth * .34).clamp(
                                  wide ? 316.0 : 256.0,
                                  432.0,
                                ),
                                child: _browse(compact: true),
                              ),
                            ],
                          );
                        }
                        return _browse(
                          compact: _current != null && !theater,
                          watch: watch,
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _watch(bool wide, bool theater, double height) {
    final video = _current!;
    final sequence = _sequence;
    final index = sequence.indexWhere((e) => _same(e, video));
    void step(int offset) => open(
      sequence[index + offset],
      list: _playingList,
      remote: _playingRemote,
    );
    return WatchPanel(
      video: video,
      info: _info,
      playError: _playError,
      playerKey: _playerKey,
      library: _library,
      active: widget.active,
      resumeRequest: _resume,
      wide: wide,
      theater: theater,
      height: height,
      reload: () => widget.catalog.fetch(video.url, refresh: true),
      onTheater: wide
          ? () {
              widget.settings.setTheaterMode(!theater);
              _top();
            }
          : null,
      onClose: _close,
      onRetry: () => _play(video, refresh: true),
      onWatched: () {
        if (mounted && identical(video, _current)) {
          _library.watched(video);
        }
      },
      onEngaged: () {
        if (mounted && identical(video, _current)) {
          _library.engaged(video);
        }
      },
      onNext: index >= 0 && index + 1 < sequence.length ? () => step(1) : null,
      // 곧 저절로 넘어갈 영상의 주소를 미리 받아 둔다. 실패하면 넘어갈 때 다시 조회한다.
      onNearEnd: index >= 0 && index + 1 < sequence.length
          ? () => widget.catalog.play(sequence[index + 1].url).ignore()
          : null,
      prepared: _prepared,
      initialHeight: widget.settings.playbackHeight,
      onPrevious: index > 0 ? () => step(-1) : null,
      onChannel: () => openChannel(video: video),
      onDownload: () => widget.onDownload(video),
      onSaveToList: () => _saveToList(video),
    );
  }

  Widget _browse({required bool compact, List<Widget> watch = const []}) {
    final discovery = _channel != null
        ? DiscoverySection.channel
        : switch (_section) {
            PlaybackSection.recommendations => DiscoverySection.recommendations,
            PlaybackSection.explore => DiscoverySection.explore,
            PlaybackSection.subscriptions => DiscoverySection.subscriptions,
            _ => null,
          };
    final collection = _collection;
    final search = _section == PlaybackSection.search;
    final history = _section == PlaybackSection.history;
    final managing = _section == PlaybackSection.playlists && _list == null;
    // 링크로 연 영상에는 원래 목록이 없으므로 유튜브의 관련 영상을 보여 준다.
    final related = search && _results == null && _remote == null;
    final entries = collection != null
        ? _library.entries(collection)
        : history
        ? _library.history
        : search
        ? _results?.entries ?? _remote?.entries ?? const <PlaylistEntry>[]
        : const <PlaylistEntry>[];
    final title =
        collection ??
        (managing
            ? '내 재생목록'
            : history
            ? '재생이력'
            : _remote?.title ??
                  (_results == null ? '관련 영상' : '‘${_results!.query}’ 검색 결과'));
    final loading = search ? _loading : !_library.loaded;
    final theme = Theme.of(context);
    void play(PlaylistEntry video) =>
        open(video, list: collection, remote: search ? _remote?.entries : null);
    return CustomScrollView(
      key: _browseKey,
      controller: _scroll,
      slivers: [
        ...watch,
        SliverToBoxAdapter(child: SizedBox(key: _browseStart, height: 1)),
        if (discovery != null && _library.loaded)
          DiscoverySliver(
            key: ValueKey((
              discovery,
              _channel,
              discovery == DiscoverySection.subscriptions
                  ? Object.hashAll(_library.subscriptions)
                  : null,
            )),
            section: discovery,
            active: widget.active,
            target: _channel,
            catalog: widget.catalog,
            library: _library,
            onBack: _backFromChannel,
            onChannel: (channel) => openChannel(channel: channel),
            buildVideos: (videos) =>
                _grid(videos, compact, (video) => open(video), null),
          )
        else if (loading && (search || _library.error == null))
          const SliverToBoxAdapter(child: LinearProgressIndicator())
        else if (search && _searchError != null)
          SliverToBoxAdapter(
            child: Column(
              children: [
                Text(_searchError!),
                const SizedBox(height: 8),
                PillButton(
                  onPressed: _search,
                  label: const Text('다시 검색'),
                  accent: true,
                ),
                const SizedBox(height: 6),
                PillButton(
                  onPressed: _leaveSearch,
                  label: const Text('이전 목록으로'),
                  accent: true,
                ),
              ],
            ),
          )
        else ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                spacing: 8,
                children: [
                  if (search)
                    PillButton(
                      tooltip: '이전 목록으로',
                      onPressed: _leaveSearch,
                      icon: const Icon(Icons.arrow_back, size: 20),
                    ),
                  if (_list != null)
                    PillButton(
                      tooltip: '재생목록으로 돌아가기',
                      onPressed: () => _select(PlaybackSection.playlists),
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
                  if (history && entries.isNotEmpty)
                    PillButton(
                      onPressed: _clearHistory,
                      icon: const Icon(Icons.history_toggle_off),
                      label: const Text('기록 삭제'),
                      accent: true,
                    ),
                  if (managing)
                    PillButton(
                      onPressed: _library.loaded ? () => _newList() : null,
                      icon: const Icon(Icons.add),
                      label: const Text('새 재생목록'),
                      accent: true,
                    ),
                  if (entries.isNotEmpty &&
                      (collection != null || (search && _remote != null)))
                    PillButton(
                      onPressed: () => play(entries.first),
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('모두 재생'),
                      accent: true,
                    ),
                  if (_list != null)
                    PillButton(
                      tooltip: '재생목록 삭제',
                      onPressed: () => _deleteList(_list!),
                      icon: const Icon(Icons.delete_outline, size: 20),
                    ),
                ],
              ),
            ),
          ),
          if (managing)
            SliverList.list(
              children: [
                for (final name in _library.playlists)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(
                      child: Icon(Icons.playlist_play),
                    ),
                    title: Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text('영상 ${_library.entries(name).length}개'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _select(PlaybackSection.playlists, name),
                  ),
              ],
            ),
          if (related &&
              _current != null &&
              _info == null &&
              _playError == null)
            const SliverToBoxAdapter(child: LinearProgressIndicator())
          else if (related && _info != null)
            FutureBuilder<List<PlaylistEntry>>(
              key: ValueKey('related-${_info!.id}'),
              future: _relatedTo(_info!.id),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const SliverToBoxAdapter(
                    child: LinearProgressIndicator(),
                  );
                }
                final videos = snapshot.data
                    ?.where((video) => !_same(video, _current))
                    .toList();
                if (videos == null || videos.isEmpty) {
                  return SliverToBoxAdapter(child: _empty(true, false, null));
                }
                return _grid(videos, compact, play, null);
              },
            )
          else if (entries.isEmpty && (!managing || _library.playlists.isEmpty))
            SliverToBoxAdapter(child: _empty(related, managing, collection)),
          if (entries.isNotEmpty) _grid(entries, compact, play, collection),
          if (search && _results?.hasMore == true)
            SliverToBoxAdapter(
              child: Center(
                child: PillButton(
                  onPressed: _more ? null : _loadMore,
                  label: Text(_more ? '더 찾는 중…' : '결과 더 보기'),
                  accent: true,
                ),
              ),
            ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }

  String? _relatedId;
  Future<List<PlaylistEntry>>? _relatedVideos;

  // 화면을 다시 그릴 때마다 새로 요청하지 않게 영상이 바뀔 때만 부른다.
  Future<List<PlaylistEntry>> _relatedTo(String id) {
    if (_relatedId != id) {
      _relatedId = id;
      _relatedVideos = widget.catalog.backend.relatedVideos(id);
    }
    return _relatedVideos!;
  }

  Widget _grid(
    List<PlaylistEntry> entries,
    bool compact,
    ValueChanged<PlaylistEntry> play,
    String? collection,
  ) => VideoGridSliver(
    entries: entries,
    compact: compact,
    itemBuilder: (entry, index) {
      final selected = _same(entry, _current);
      final video = selected ? entry.withStatsFrom(_current!) : entry;
      return PlaybackTile(
        video: video,
        compact: compact,
        selected: selected,
        onPlay: () => play(video),
        onChannel: () => openChannel(video: video),
        menu: VideoMenu(
          video: video,
          library: _library,
          collection: collection,
          removable: _list != null,
          index: index,
          count: entries.length,
          onChannel: () => openChannel(video: video),
          onDownload: () => widget.onDownload(video),
          onSaveToList: () => _saveToList(video),
        ),
      );
    },
  );

  Widget _empty(bool explore, bool managing, String? collection) =>
      PlaybackEmptyState(
        explore: explore,
        managing: managing,
        collection: collection,
        history: _section == PlaybackSection.history,
        roomy: _current == null,
        onTopic: (topic) {
          _query.text = topic;
          _search();
        },
      );
}
