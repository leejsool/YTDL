import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../state/playback_library.dart';
import '../state/settings.dart';
import '../state/video_catalog.dart';
import '../theme.dart';
import '../util/youtube_url.dart';
import '../widgets/playback_tile.dart';
import '../widgets/stream_player.dart';

enum _Section { browse, favorites, later, playlists }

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
  final _recent = <PlaylistEntry>[];
  _Section _section = _Section.browse;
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

  // 다른 목록을 둘러보더라도 재생 중인 순서는 바뀌지 않는다.
  String? _playingList;
  List<PlaylistEntry>? _playingRemote;
  List<PlaylistEntry> get _sequence => _playingList == null
      ? _playingRemote ?? const []
      : _library.entries(_playingList!);

  String? get _collection => switch (_section) {
    _Section.browse => null,
    _Section.favorites => PlaybackLibrary.favorites,
    _Section.later => PlaybackLibrary.later,
    _Section.playlists => _list,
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

  void _select(_Section section, [String? list]) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _section = section;
      _list = list;
    });
    _revealList();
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
    final url = linkFromInput(input);
    _select(_Section.browse);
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
        if (_section == _Section.browse) _revealList();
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

  Future<void> _play(PlaylistEntry entry, {bool refresh = false}) async {
    final gen = ++_playGen;
    setState(() {
      _playerKey = GlobalKey();
      _current = entry;
      _playError = null;
      _info = null;
    });
    try {
      final info = await widget.catalog.fetch(entry.url, refresh: refresh);
      if (!mounted || gen != _playGen) return;
      setState(() {
        _info = info;
        _current = info.entry;
        if (!info.canPlay) {
          _playError = '이 영상은 앱에서 재생할 수 없어요.';
          return;
        }
        _recent.removeWhere((e) => _same(e, _current));
        _recent.insert(0, _current!);
        if (_recent.length > 24) _recent.removeLast();
      });
    } catch (e) {
      if (mounted && gen == _playGen) setState(() => _playError = _message(e));
    }
  }

  void _close() {
    setState(() {
      _playGen++;
      _current = null;
      _info = null;
      _playingList = null;
      _playingRemote = null;
    });
    _top();
  }

  Future<void> _newList([PlaylistEntry? video]) async {
    String name = '';
    String? error;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          void submit() {
            if (name.isEmpty || _library.hasList(name)) {
              update(
                () => error = name.isEmpty ? '이름을 입력해 주세요.' : '이미 사용 중인 이름이에요.',
              );
              return;
            }
            Navigator.pop(context, name);
          }

          return AlertDialog(
            title: const Text('새 재생목록'),
            content: TextField(
              autofocus: true,
              maxLength: 60,
              decoration: InputDecoration(
                labelText: '재생목록 이름',
                errorText: error,
              ),
              onChanged: (value) => name = value.trim(),
              onSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('취소'),
              ),
              FilledButton(onPressed: submit, child: const Text('만들기')),
            ],
          );
        },
      ),
    );
    if (mounted && result != null && _library.create(result, first: video)) {
      _select(_Section.playlists, result);
    }
  }

  Future<void> _deleteList(String name) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('재생목록 삭제'),
        content: Text('‘$name’ 목록을 삭제할까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (_playingList == name) _playingList = null;
    _library.delete(name);
    _select(_Section.playlists);
  }

  Future<void> _saveToList(PlaylistEntry video) async {
    final create = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('재생목록에 저장'),
        scrollable: true,
        content: ListenableBuilder(
          listenable: _library,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final name in _library.playlists)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _library.contains(name, video),
                  title: Text(name),
                  onChanged: (_) => _library.toggle(name, video),
                ),
              TextButton.icon(
                onPressed: () => Navigator.pop(context, true),
                icon: const Icon(Icons.add),
                label: const Text('새 재생목록'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('완료'),
          ),
        ],
      ),
    );
    if (mounted && create == true) await _newList(video);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !widget.active || (_current == null && _list == null),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !widget.active) return;
        if (_current != null) {
          _close();
        } else if (_list != null) {
          _select(_Section.playlists);
        }
      },
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 800;
            final theater = wide && widget.settings.theaterMode;
            final split = wide && !theater && _current != null;
            final gutter = wide ? 24.0 : 12.0;
            return Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: Column(
                children: [
                  _header(box.maxWidth, box.maxHeight),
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
                        final watch = _current == null
                            ? null
                            : _watch(wide, theater, area.maxHeight);
                        if (split) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: SingleChildScrollView(
                                  controller: _watchScroll,
                                  child: watch,
                                ),
                              ),
                              const SizedBox(width: 22),
                              SizedBox(
                                width: (area.maxWidth * .32).clamp(304, 420),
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

  Widget _header(double width, double height) {
    final colors = Theme.of(context).colorScheme;
    final narrow = width < 1050;
    final search = SizedBox(
      height: 46,
      child: TextField(
        controller: _query,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _search(),
        decoration: InputDecoration(
          isDense: true,
          hintText: 'YouTube 검색 또는 링크 입력',
          hintStyle: TextStyle(fontSize: 14, color: colors.onSurfaceVariant),
          contentPadding: const EdgeInsets.only(left: 18, top: 14, bottom: 14),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(25),
            borderSide: BorderSide(color: colors.outlineVariant),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(25),
            borderSide: BorderSide(color: colors.primary),
          ),
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder(
                valueListenable: _query,
                builder: (context, value, _) => value.text.isEmpty
                    ? IconButton(
                        tooltip: '붙여넣기',
                        icon: const Icon(Icons.content_paste, size: 18),
                        onPressed: () async {
                          final data = await Clipboard.getData(
                            Clipboard.kTextPlain,
                          );
                          if (!mounted || data?.text == null) return;
                          _query.text = data!.text!;
                          _search();
                        },
                      )
                    : IconButton(
                        tooltip: '지우기',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: _query.clear,
                      ),
              ),
              IconButton.filledTonal(
                tooltip: '검색',
                onPressed: _search,
                icon: const Icon(Icons.search),
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
    Widget section(_Section section, IconData icon, String title) {
      final selected = section == _section;
      final fg = selected ? colors.surface : colors.onSurface;
      if (width < 540) {
        return Expanded(
          flex: section == _Section.later ? 4 : 3,
          child: TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              foregroundColor: fg,
              backgroundColor: selected ? colors.onSurface : null,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => _select(section),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18),
                const SizedBox(height: 3),
                FittedBox(
                  child: Text(title, style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
        );
      }
      return TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: fg,
          backgroundColor: selected
              ? colors.onSurface
              : colors.surfaceContainerHighest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          minimumSize: const Size(36, 38),
          padding: EdgeInsets.symmetric(horizontal: width < 540 ? 8 : 12),
        ),
        onPressed: () => _select(section),
        icon: Icon(icon, size: 18),
        label: Text(title),
      );
    }

    final buttons = [
      section(
        _Section.browse,
        Icons.explore_outlined,
        _results == null && _remote == null ? '둘러보기' : '검색 결과',
      ),
      section(
        _Section.favorites,
        Icons.star_outline,
        PlaybackLibrary.favorites,
      ),
      section(_Section.playlists, Icons.playlist_play, '재생목록'),
      section(
        _Section.later,
        Icons.watch_later_outlined,
        PlaybackLibrary.later,
      ),
    ];
    final sections = width < 540
        ? Row(children: buttons)
        : Wrap(spacing: 6, children: buttons);
    if (height < 185) {
      return SizedBox(height: math.min(height, 46), child: search);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: narrow
          ? Column(children: [search, const SizedBox(height: 6), sections])
          : Row(
              children: [
                Expanded(child: search),
                const SizedBox(width: 24),
                sections,
              ],
            ),
    );
  }

  Widget _watch(bool wide, bool theater, double height) {
    final video = _current!;
    final info = _info;
    final theme = Theme.of(context);
    final sequence = _sequence;
    final index = sequence.indexWhere((e) => _same(e, video));
    void step(int offset) => open(
      sequence[index + offset],
      list: _playingList,
      remote: _playingRemote,
    );
    final player = info != null && _playError == null
        ? StreamPlayer(
            key: _playerKey,
            info: info,
            active: widget.active,
            resumeRequest: _resume,
            reload: () => widget.catalog.fetch(video.url, refresh: true),
            theater: theater,
            onTheater: wide
                ? () {
                    widget.settings.setTheaterMode(!theater);
                    _top();
                  }
                : null,
            onClose: _close,
            onNext: index >= 0 && index + 1 < sequence.length
                ? () => step(1)
                : null,
            onPrevious: index > 0 ? () => step(-1) : null,
          )
        : Column(
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Center(
                  child: _playError == null
                      ? const CircularProgressIndicator(color: Colors.white)
                      : SingleChildScrollView(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            children: [
                              Text(
                                _playError!,
                                textAlign: TextAlign.center,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white),
                              ),
                              TextButton.icon(
                                onPressed: () => _play(video, refresh: true),
                                icon: const Icon(Icons.refresh),
                                label: const Text('다시 시도'),
                              ),
                            ],
                          ),
                        ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _close,
                  icon: const Icon(Icons.close),
                  label: const Text('닫기'),
                ),
              ),
            ],
          );
    Widget toggle(String name, IconData icon, IconData selected) {
      final saved = _library.contains(name, video);
      return FilledButton.tonalIcon(
        style: _actionStyle,
        onPressed: !_library.loaded ? null : () => _library.toggle(name, video),
        icon: Icon(saved ? selected : icon, size: 19),
        label: Text(saved ? '$name 해제' : name),
      );
    }

    final maxWidth = math.max(200.0, height - 54) * 16 / 9;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(theater ? 0 : 14),
            child: ColoredBox(
              color: Colors.black,
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: Theme(data: ytdlTheme(Brightness.dark), child: player),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            video.title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleLarge?.copyWith(
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (video.uploader.isNotEmpty) ...[
            const SizedBox(height: 9),
            Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  child: Text(video.uploader.characters.first),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    video.uploader,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
          ],
          if (info != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.icon(
                  style: _actionStyle,
                  icon: const Icon(Icons.download_rounded, size: 19),
                  label: const Text('다운로드로 보내기'),
                  onPressed: () => widget.onDownload(video),
                ),
                toggle(
                  PlaybackLibrary.favorites,
                  Icons.star_border,
                  Icons.star,
                ),
                FilledButton.tonalIcon(
                  style: _actionStyle,
                  icon: const Icon(Icons.playlist_add, size: 19),
                  onPressed: !_library.loaded ? null : () => _saveToList(video),
                  label: const Text('재생목록에 저장'),
                ),
                toggle(
                  PlaybackLibrary.later,
                  Icons.watch_later_outlined,
                  Icons.watch_later,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static final _actionStyle = FilledButton.styleFrom(
    shape: const StadiumBorder(),
    minimumSize: const Size(40, 40),
    padding: const EdgeInsets.symmetric(horizontal: 14),
  );

  Widget _browse({required bool compact, Widget? watch}) {
    final collection = _collection;
    final browse = _section == _Section.browse;
    final managing = _section == _Section.playlists && _list == null;
    final browsingRecent = browse && _results == null && _remote == null;
    final entries = collection != null
        ? _library.entries(collection)
        : managing
        ? <PlaylistEntry>[]
        : _results?.entries ??
              _remote?.entries ??
              _recent.where((e) => !_same(e, _current)).toList();
    final title =
        collection ??
        (managing
            ? '내 재생목록'
            : _remote?.title ??
                  (_results == null ? '최근 재생' : '‘${_results!.query}’ 검색 결과'));
    final showHeader = !browsingRecent || entries.isNotEmpty;
    final loading = browse ? _loading : !_library.loaded;
    final theme = Theme.of(context);
    void play(PlaylistEntry video) =>
        open(video, list: collection, remote: browse ? _remote?.entries : null);
    return CustomScrollView(
      controller: _scroll,
      slivers: [
        if (watch != null) SliverToBoxAdapter(child: watch),
        SliverToBoxAdapter(child: SizedBox(key: _browseStart, height: 1)),
        if (loading && (browse || _library.error == null))
          const SliverToBoxAdapter(child: LinearProgressIndicator())
        else if (browse && _searchError != null)
          SliverToBoxAdapter(
            child: Column(
              children: [
                Text(_searchError!),
                TextButton(onPressed: _search, child: const Text('다시 검색')),
              ],
            ),
          )
        else ...[
          if (showHeader)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    if (_list != null)
                      IconButton(
                        tooltip: '재생목록으로 돌아가기',
                        onPressed: () => _select(_Section.playlists),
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
                    if (managing)
                      TextButton.icon(
                        onPressed: _library.loaded ? () => _newList() : null,
                        icon: const Icon(Icons.add),
                        label: const Text('새 재생목록'),
                      ),
                    if (entries.isNotEmpty &&
                        (collection != null || _remote != null))
                      TextButton.icon(
                        onPressed: () => play(entries.first),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('모두 재생'),
                      ),
                    if (_list != null)
                      IconButton(
                        tooltip: '재생목록 삭제',
                        onPressed: () => _deleteList(_list!),
                        icon: const Icon(Icons.delete_outline),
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
                    onTap: () => _select(_Section.playlists, name),
                  ),
              ],
            ),
          if (entries.isEmpty && (!managing || _library.playlists.isEmpty))
            SliverToBoxAdapter(
              child: _empty(browsingRecent, managing, collection),
            ),
          if (entries.isNotEmpty)
            SliverLayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.crossAxisExtent;
                final columns = compact ? 1 : (width / 275).floor().clamp(1, 5);
                const gap = 18.0;
                final cardWidth = (width - gap * (columns - 1)) / columns;
                return SliverList.builder(
                  itemCount: (entries.length / columns).ceil(),
                  itemBuilder: (context, row) => Padding(
                    padding: EdgeInsets.only(bottom: compact ? 14 : 24),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (
                          int i = row * columns;
                          i < math.min((row + 1) * columns, entries.length);
                          i++
                        ) ...[
                          if (i % columns != 0) const SizedBox(width: gap),
                          SizedBox(
                            width: cardWidth,
                            child: PlaybackTile(
                              video: entries[i],
                              compact: compact,
                              selected: _same(entries[i], _current),
                              onPlay: () => play(entries[i]),
                              menu: _menu(
                                entries[i],
                                collection,
                                i,
                                entries.length,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          if (browse && _results?.hasMore == true)
            SliverToBoxAdapter(
              child: TextButton(
                onPressed: _more ? null : _loadMore,
                child: Text(_more ? '더 찾는 중…' : '결과 더 보기'),
              ),
            ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }

  Widget _empty(bool explore, bool managing, String? collection) {
    final theme = Theme.of(context);
    final message = explore
        ? '보고 싶은 영상을 찾아보세요'
        : managing
        ? '새 재생목록을 만들어 보세요'
        : collection != null
        ? '영상의 ⋮ 메뉴에서 이 목록에 저장할 수 있어요.'
        : '표시할 영상이 없어요.';
    return Padding(
      padding: EdgeInsets.symmetric(vertical: _current == null ? 52 : 12),
      child: Column(
        children: [
          Icon(
            explore
                ? Icons.smart_display_rounded
                : Icons.video_library_outlined,
            color: explore
                ? const Color(0xFFFF0033)
                : theme.colorScheme.primary,
            size: 54,
          ),
          const SizedBox(height: 12),
          Text(
            message,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
            textAlign: TextAlign.center,
          ),
          if (explore) ...[
            const SizedBox(height: 8),
            Text(
              '검색어나 유튜브 링크, 재생목록 주소를 입력하세요.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 18),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final topic in ['음악', '여행', '과학', '요리', '스포츠'])
                  ActionChip(
                    label: Text(topic),
                    onPressed: () {
                      _query.text = topic;
                      _search();
                    },
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _menu(PlaylistEntry video, String? collection, int index, int count) {
    PopupMenuItem<VoidCallback> item(
      IconData icon,
      String label,
      VoidCallback action,
    ) => PopupMenuItem(
      value: action,
      child: Row(
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 10),
          Flexible(child: Text(label)),
        ],
      ),
    );
    PopupMenuItem<VoidCallback> toggle(String name, IconData icon) => item(
      icon,
      _library.contains(name, video) ? '$name 해제' : '$name에 추가',
      () => _library.toggle(name, video),
    );
    return PopupMenuButton<VoidCallback>(
      tooltip: '영상 메뉴',
      padding: EdgeInsets.zero,
      iconSize: 20,
      constraints: const BoxConstraints(minWidth: 200, maxWidth: 260),
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        item(
          Icons.download_outlined,
          '다운로드로 보내기',
          () => widget.onDownload(video),
        ),
        if (_library.loaded) ...[
          toggle(PlaybackLibrary.favorites, Icons.star_border),
          item(Icons.playlist_add, '재생목록에 저장', () => _saveToList(video)),
          toggle(PlaybackLibrary.later, Icons.watch_later_outlined),
          if (collection != null) ...[
            if (_list != null)
              item(
                Icons.remove_circle_outline,
                '이 목록에서 삭제',
                () => _library.toggle(collection, video),
              ),
            if (index > 0)
              item(
                Icons.arrow_upward,
                '위로 이동',
                () => _library.move(collection, index, index - 1),
              ),
            if (index + 1 < count)
              item(
                Icons.arrow_downward,
                '아래로 이동',
                () => _library.move(collection, index, index + 1),
              ),
          ],
        ],
      ],
    );
  }
}
