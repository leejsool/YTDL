import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../backend/backend.dart';
import '../models.dart';
import '../util/names.dart';
import '../util/oembed.dart';
import '../util/preview_renderer.dart';
import '../state/app_state.dart';
import '../state/download_queue.dart';
import '../state/settings.dart';
import '../theme.dart';
import '../util/size_estimate.dart';
import '../util/time_format.dart';
import '../util/youtube_url.dart';
import '../widgets/edit_media_icon.dart';
import '../widgets/gain_selector.dart';
import '../widgets/loading_stripes.dart';
import '../widgets/playlist_panel.dart';
import '../widgets/range_preview.dart';
import '../widgets/search_results_panel.dart';
import '../widgets/sliding_choice.dart';
import '../widgets/stream_player.dart';
import '../widgets/trim_selector.dart';
import '../widgets/pill_button.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.backend,
    required this.recent,
    required this.editController,
    required this.videoController,
    required this.videoRecent,
    required this.settings,
    required this.queue,
    this.onOpenQueue,
    this.active = true,
  });

  /// 지금 보이는 탭인가(Android 뒤로 가기로 검색 결과에 돌아가는 데 쓴다).
  final bool active;

  final Backend backend;

  /// 대기열에 담으면 여기서 순서대로 받는다.
  final DownloadQueue queue;

  /// "대기열 보기" 를 누르면 대기열 탭으로 이동한다.
  final VoidCallback? onOpenQueue;

  /// 받은 음원을 최근 목록에 올리고, "편집하기"로 편집 탭에 넘기는 데 쓴다.
  final RecentStore recent;
  final EditController editController;

  /// 받은 영상을 영상 편집 탭에 넘기는 데 쓴다.
  final EditController videoController;
  final RecentStore videoRecent;

  /// 옵션 탭의 기본값(음원 형식, 영상 화질).
  final AppSettings settings;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Backend get _b => widget.backend;
  late final PreviewRenderer _preview = PreviewRenderer(_b);
  final _urlCtl = TextEditingController();

  // 엔진 준비
  bool _ready = false;
  late Future<void> _engineReady;
  String _setupMsg = '준비 중…';
  double? _setupProgress;
  String? _setupError;

  // 영상 정보
  MediaInfo? _info;
  bool _fetching = false;
  bool _fetchingList = false; // 영상 하나가 아니라 검색·재생목록을 조회하는 중
  String _fetchUrl = '';
  int _fetchGen = 0; // 조회 중에 새 주소를 넣으면 이전 조회 결과는 버리기 위한 번호
  // 조회가 끝나기 전에 먼저 보여 주는 간단 정보(제목·채널·썸네일), 그리고 최근 조회 결과 캐시.
  MediaInfo? _quick;
  final Map<String, (MediaInfo, DateTime)> _infoCache = {};
  final Map<String, Future<MediaInfo>> _pendingInfo = {};
  String? _fetchError;

  /// 앱 안에서 보고 있는 영상(영상 ID). 정보 카드의 썸네일 자리에 플레이어를 띄운다.
  String? _playerFor;

  /// 영화관 모드를 켜고 끌 때 플레이어가 카드 안 ↔ 화면 너비 자리로 옮겨 가도 다시 열지 않고 이어 보게 한다.
  GlobalKey? _playerKey;
  String? _playerKeyFor;

  GlobalKey _playerKeyOf(String video) {
    if (_playerKeyFor != video || _playerKey == null) {
      _playerKeyFor = video;
      _playerKey = GlobalKey(debugLabel: 'player|$video');
    }
    return _playerKey!;
  }

  /// 영화관 모드의 검은 띠(스크롤해서 보이게 할 때 쓴다).
  final _theaterKey = GlobalKey();

  // 재생목록
  PlaylistInfo? _playlist;

  /// 지금 보는 영상이 들어 있는 재생목록 ID(있으면 "재생목록 보기" 를 권한다).
  String? _hintListId;

  // 검색
  SearchResults? _search;
  SearchResults? _loadingMoreFor;
  final _scroll = ScrollController();

  /// 영상을 열기 전 검색 결과의 스크롤 위치(돌아올 때 그대로 되돌린다).
  double _resultsOffset = 0;

  /// 영상 하나를 조회하는 중(정보가 아직 없다).
  bool get _loadingVideo => _info == null && _fetching && !_fetchingList;

  /// 화면에 검색 결과 목록이 보이는 상태인가. 결과에서 영상을 열면 목록은 잠시 숨는다.
  bool get _showResults =>
      _search != null && _info == null && !_loadingVideo;

  /// 검색 결과에서 연 영상을 보고 있어서 목록으로 돌아갈 수 있는가.
  bool get _canGoBack => _search != null && !_showResults && !_downloading;

  // 옵션
  MediaKind _kind = MediaKind.audio;
  late String _audioFormat = widget.settings.audioFormat;
  AudioGain _gain = const AudioGain.none();
  late int? _maxHeight = widget.settings.maxHeight;

  /// 마지막으로 반영한 옵션 탭의 기본값. 다른 설정(영화관 모드 등)이 바뀔 때는 지금 고른 형식을 건드리지 않는다.
  late String _defaultAudio = widget.settings.audioFormat;
  late int? _defaultHeight = widget.settings.maxHeight;
  bool _trimOn = false;
  int _trimStart = 0;
  int _trimEnd = 0;

  // 다운로드
  bool _downloading = false;
  DownloadProgress? _progress;
  CancelToken? _token;
  DownloadResult? _result;
  String? _dlError;

  // 방금 받은 음원(편집 탭으로 넘길 수 있다)
  SavedAudio? _saved;
  SavedAudio? _savedVideo;

  static final _urlRe = RegExp(r'https?://[^\s]+');

  @override
  void initState() {
    super.initState();
    _b.onSharedText = _acceptUrl;
    widget.settings.addListener(_onSettings);
    _setup();
    unawaited(_readStartupInput());
  }

  @override
  void dispose() {
    _b.onSharedText = null;
    unawaited(_b.setInfoStandby(false));
    widget.settings.removeListener(_onSettings);
    _urlCtl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// 옵션 탭에서 기본값을 바꾸면 지금 선택에도 바로 반영한다.
  void _onSettings() {
    final s = widget.settings;
    if (!mounted || _downloading) return;
    if (s.audioFormat == _defaultAudio && s.maxHeight == _defaultHeight) return;
    setState(() {
      _audioFormat = _defaultAudio = s.audioFormat;
      _maxHeight = _defaultHeight = s.maxHeight;
    });
  }

  void _setup() {
    setState(() {
      _ready = false;
      _setupError = null;
      _setupMsg = '준비 중…';
      _setupProgress = null;
    });
    _engineReady = _prepareEngine();
  }

  Future<void> _prepareEngine() async {
    try {
      await _b.prepare((msg, p) {
        if (mounted) {
          setState(() {
            _setupMsg = msg;
            _setupProgress = p;
          });
        }
      });
      if (!mounted) return;
      unawaited(_b.setInfoStandby(true));
      setState(() => _ready = true);
      // 엔진 준비 중 공유받은 재생목록·검색어는 여기서 처리한다.
      if (!_fetching && _urlCtl.text.isNotEmpty) unawaited(_fetch());
    } catch (e) {
      if (mounted) setState(() => _setupError = _msg(e));
    }
  }

  /// 앱을 시작할 때 클립보드에 유튜브 주소가 있으면 입력칸에 넣고 바로 조회한다.
  /// (유튜브 주소가 아니거나 클립보드를 못 읽으면 아무 일도 하지 않는다.)
  Future<void> _readStartupInput() async {
    // 공유받은 링크가 우선이다. 엔진 준비와 동시에 읽어 첫 화면을 앞당긴다.
    try {
      final shared = await _b.takeInitialSharedText();
      if (!mounted || _urlCtl.text.isNotEmpty) return;
      if (shared != null) {
        _acceptUrl(shared);
        return;
      }
    } catch (_) {
      // 공유 정보를 읽을 수 없는 기기에서는 클립보드만 확인한다.
    }
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final url = findYoutubeUrl(data?.text);
      if (!mounted || url == null || _urlCtl.text.trim().isNotEmpty) return;
      _acceptUrl(url);
    } catch (_) {
      // 클립보드 접근이 막혀 있어도 앱은 그대로 쓸 수 있다.
    }
  }

  String _msg(Object e) => e.toString().replaceFirst('Exception: ', '');

  /// 공유로 받은 텍스트나 붙여넣은 글에서 URL만 뽑아 바로 조회한다.
  void _acceptUrl(String text) {
    final m = _urlRe.firstMatch(text);
    _urlCtl.text = m?.group(0) ?? text.trim();
    _fetch();
  }

  /// 주소칸을 비운다. 조회 중이었다면 그 조회도 멈추고 임시로 보이던 카드를 치운다.
  void _clearUrl() {
    _urlCtl.clear();
    if (_playlist != null) setState(() => _playlist = null);
    // 검색 결과에서 연 영상을 보는 중이면 돌아갈 수 있게 결과를 남겨 둔다.
    if (_search != null && _info == null) setState(() => _search = null);
    if (_fetching) {
      _fetchGen++;
      setState(() {
        _fetching = false;
        _quick = null;
        _fetchError = null;
      });
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null) _acceptUrl(data!.text!);
  }

  Future<void> _fetch() async {
    if (_downloading || _setupError != null) return;
    final raw = _urlCtl.text.trim();
    final url = linkFromInput(raw);
    if (!_ready && (url == null || youtubeVideoId(url) == null)) return;
    if (_loadingVideo && url != null) {
      final id = youtubeVideoId(url);
      if (_fetchUrl == url || (id != null && id == youtubeVideoId(_fetchUrl))) {
        // 같은 영상의 다른 공유 링크라면 제목 조회도 다시 시작하지 않는다.
        setState(() {
          _fetchUrl = url;
          _hintListId = playlistIdOf(url);
        });
        return;
      }
    }
    final gen = ++_fetchGen;
    if (raw.isEmpty) {
      setState(() {
        _fetching = false;
        _quick = null;
        _fetchError = '검색어나 유튜브 링크를 입력해 주세요.';
      });
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    // 링크가 아니면 검색어로 본다.
    if (url == null) {
      await _startSearch(raw.replaceAll(RegExp(r'\s+'), ' '), gen);
      return;
    }
    _search = null;
    // 재생목록 주소는 영상 목록만 읽어서 고르는 화면을 보여 준다.
    if (isPlaylistOnlyUrl(url)) {
      await _fetchPlaylist(url, gen);
      return;
    }
    await _fetchVideo(url, gen);
  }

  Future<MediaInfo> _loadInfo(String key, String url) async {
    try {
      final info = await _b.fetchInfo(url);
      _infoCache[key] = (info, DateTime.now());
      return info;
    } finally {
      _pendingInfo.remove(key);
    }
  }

  /// 영상 하나를 조회한다. 검색 결과에서 골랐으면 이미 아는 제목·썸네일을 [quick] 으로 넘긴다.
  Future<void> _fetchVideo(String url, int gen, {MediaInfo? quick}) async {
    // 공유 주소·쇼츠·일반 주소가 같은 영상이면 진행 중인 조회와 최근 30분의 결과를 공유한다.
    final key = youtubeVideoId(url) ?? url;
    final cached = _infoCache[key];
    if (cached != null && DateTime.now().difference(cached.$2).inMinutes < 30) {
      setState(() {
        _playerFor = null;
        _playlist = null;
        _hintListId = playlistIdOf(url);
        _fetchError = null;
        _result = null;
        _dlError = null;
        _saved = null;
        _savedVideo = null;
        _fetching = false;
        _quick = null;
        _info = cached.$1;
        _trimStart = 0;
        _trimEnd = cached.$1.durationSeconds;
        _trimOn = false;
        _gain = const AudioGain.none();
      });
      _prefetchAudio(cached.$1);
      return;
    }
    setState(() {
      _playerFor = null;
      _playlist = null;
      _hintListId = playlistIdOf(url);
      _fetching = true;
      _fetchingList = false;
      _fetchUrl = url;
      _trimOn = false;
      _trimStart = 0;
      _trimEnd = quick?.durationSeconds ?? 0;
      _fetchError = null;
      _quick = quick ?? quickInfoFromId(url); // 썸네일은 영상 ID 만으로 바로 띄운다
      _info = null;
      _result = null;
      _dlError = null;
      _saved = null;
      _savedVideo = null;
    });
    // 길이를 이미 받았다면 나중에 도착한 제목만 있는 응답으로 덮지 않는다.
    if (quick == null) {
      _b.loadQuickInfo(url, (q) {
        if (!mounted || gen != _fetchGen || !_loadingVideo) return;
        if ((_quick?.durationSeconds ?? 0) > 0) return;
        setState(() {
          _quick = q;
          _trimEnd = q.durationSeconds;
        });
      });
    }
    try {
      if (!_ready) {
        await _engineReady;
        if (!mounted || !_ready || gen != _fetchGen) return;
      }
      final info = await (_pendingInfo[key] ??= _loadInfo(key, url));
      if (!mounted || gen != _fetchGen) return;
      setState(() {
        // 먼저 지정한 구간을 유지하되 최종 길이가 다르면 범위 안으로 보정한다.
        final total = info.durationSeconds;
        final provisional = _quick?.durationSeconds ?? 0;
        if (_trimOn && provisional > 1 && total > 1) {
          _trimStart = _trimStart.clamp(0, total - 1);
          _trimEnd = _trimEnd == provisional
              ? total
              : _trimEnd.clamp(_trimStart + 1, total);
        } else {
          _trimStart = 0;
          _trimEnd = total;
          if (total <= 1) _trimOn = false;
        }
        _quick = null;
        _info = info;
        _gain = const AudioGain.none();
      });
      _prefetchAudio(info);
    } catch (e) {
      if (mounted && gen == _fetchGen) setState(() => _fetchError = _msg(e));
    } finally {
      if (mounted && gen == _fetchGen) {
        setState(() {
          _fetching = false;
          _quick = null;
        });
      }
    }
  }

  /// 조회가 끝나자마자 소리 전체를 받아 둔다(10분에 10~30MB, 보통 1~2초).
  /// 미리듣기·자동 음량 분석·음원 저장이 모두 이 파일을 써서, 버튼을 누른 뒤 기다리는 시간이 거의 없어진다.
  /// 아주 긴 영상(폰은 30분, PC 는 2시간 넘는 것)은 용량이 커서 필요해질 때 받는다.
  void _prefetchAudio(MediaInfo info) {
    final limit = Platform.isAndroid ? 1800 : 7200;
    if (info.durationSeconds <= 0 || info.durationSeconds > limit) return;
    unawaited(
      _preview.prefetch(info.url, audioUrl: info.audioUrlFor(_audioFormat)),
    );
  }

  /// 재생목록의 영상 목록을 읽어 고르는 화면을 띄운다.
  Future<void> _fetchPlaylist(String url, int gen) async {
    setState(() {
      _playerFor = null;
      _fetching = true;
      _fetchingList = true;
      _fetchUrl = url;
      _fetchError = null;
      _quick = null;
      _info = null;
      _playlist = null;
      _hintListId = null;
      _result = null;
      _dlError = null;
      _saved = null;
      _savedVideo = null;
    });
    try {
      final p = await _b.fetchPlaylist(url);
      if (!mounted || gen != _fetchGen) return;
      setState(() {
        if (p.entries.isEmpty) {
          _fetchError = '받을 수 있는 영상이 없는 재생목록이에요.';
        } else {
          _playlist = p;
        }
      });
    } catch (e) {
      if (mounted && gen == _fetchGen) setState(() => _fetchError = _msg(e));
    } finally {
      if (mounted && gen == _fetchGen) setState(() => _fetching = false);
    }
  }

  /// 유튜브에서 검색해 썸네일·제목 목록을 띄운다.
  Future<void> _startSearch(String query, int gen) async {
    setState(() {
      _playerFor = null;
      _fetching = true;
      _fetchingList = true;
      _fetchError = null;
      _search = null;
      _quick = null;
      _info = null;
      _playlist = null;
      _hintListId = null;
      _result = null;
      _dlError = null;
      _saved = null;
      _savedVideo = null;
    });
    _jumpTo(0);
    try {
      final r = await _b.search(query);
      if (!mounted || gen != _fetchGen) return;
      setState(() {
        if (r.entries.isEmpty) {
          _fetchError = "'$query' 검색 결과가 없어요. 다른 말로 찾아보세요.";
        } else {
          _search = r;
        }
      });
    } catch (e) {
      if (mounted && gen == _fetchGen) setState(() => _fetchError = _msg(e));
    } finally {
      if (mounted && gen == _fetchGen) setState(() => _fetching = false);
    }
  }

  /// 검색 결과를 더 불러와 뒤에 붙인다.
  Future<void> _searchMore() async {
    final s = _search;
    if (s == null || identical(_loadingMoreFor, s)) return;
    setState(() => _loadingMoreFor = s);
    try {
      final more = await _b.search(
        s.query,
        limit: s.limit + SearchResults.pageSize,
      );
      // 그 사이 다른 검색을 했으면 버린다.
      if (mounted && identical(_search, s)) {
        setState(() => _search = s.merge(more));
      }
    } catch (e) {
      if (mounted && identical(_search, s)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('더 불러오지 못했어요: ${_msg(e)}')),
        );
      }
    } finally {
      if (mounted && identical(_loadingMoreFor, s)) {
        setState(() => _loadingMoreFor = null);
      }
    }
  }

  /// 검색 결과에서 고른 영상을 연다(링크를 넣고 조회한 것과 같다).
  void _openResult(PlaylistEntry e) {
    if (!_ready || _downloading) return;
    _resultsOffset = _scroll.hasClients ? _scroll.offset : 0;
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(
      _fetchVideo(
        e.url,
        ++_fetchGen,
        quick: MediaInfo(
          id: e.id,
          title: e.title,
          uploader: e.uploader,
          url: e.url,
          durationSeconds: e.durationSeconds ?? 0,
          thumbnail: e.thumbnail,
        ),
      ),
    );
    _jumpTo(0);
  }

  /// 검색 결과 목록으로 돌아간다.
  void _backToResults() {
    if (!_canGoBack) return;
    _fetchGen++; // 조회 중이었다면 그 결과는 버린다
    setState(() {
      _playerFor = null;
      _fetching = false;
      _fetchError = null;
      _quick = null;
      _info = null;
      _hintListId = null;
      _result = null;
      _dlError = null;
      _saved = null;
      _savedVideo = null;
    });
    _jumpTo(_resultsOffset);
  }

  static String _videoKey(MediaInfo m) => youtubeVideoId(m.url) ?? m.url;

  /// 정보 카드의 썸네일을 누르면 그 자리에서 영상을 재생한다.
  /// 정보를 아직 받는 중이면 플레이어 자리만 먼저 띄우고, 정보가 오면 바로 시작한다.
  /// 스트림 주소는 몇 시간 뒤 만료되므로 오래된 정보면 새로 조회한다.
  void _play(MediaInfo shown) {
    final info = _info;
    if (info != null && !info.isFresh && !_downloading) {
      _infoCache.remove(_videoKey(info));
      unawaited(_fetchVideo(info.url, ++_fetchGen));
    }
    setState(() => _playerFor = _videoKey(shown));
    if (widget.settings.theaterMode) _revealTheater();
  }

  void _closePlayer() => setState(() => _playerFor = null);

  /// 영화관 모드: 플레이어를 화면 너비만큼 크게(정보 카드 위의 검은 띠). 다음에 볼 때도 기억한다.
  void _toggleTheater() {
    final on = !widget.settings.theaterMode;
    unawaited(widget.settings.setTheaterMode(on));
    setState(() {});
    if (on) _revealTheater();
  }

  /// 영화관 모드의 검은 띠(영상 + 아래 조작 줄)를 화면 가운데로 스크롤한다. 띠 높이는 화면에 다 들어가게
  /// 맞춰 두었으므로([_buildTheater]) 가운데에 두면 위아래가 잘리지 않는다. 좁은 화면이라 띠가 없으면 그대로 둔다.
  void _revealTheater() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final band = _theaterKey.currentContext;
      if (!mounted || band == null) return;
      unawaited(
        Scrollable.ensureVisible(
          band,
          alignment: 0.5,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  /// 재생 중에 유튜브가 스트림 주소를 거절하면 정보를 새로 받는다. 받아 두면 다운로드도 새 주소를 쓴다.
  Future<MediaInfo> _reloadForPlayer(MediaInfo old) async {
    final key = _videoKey(old);
    final fresh = await _b.fetchInfo(old.url);
    _infoCache[key] = (fresh, DateTime.now());
    if (mounted && _info != null && _videoKey(_info!) == key && !_downloading) {
      setState(() => _info = fresh);
    }
    return fresh;
  }

  /// 화면이 새로 그려진 다음 스크롤 위치를 옮긴다.
  void _jumpTo(double offset) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(
        offset.clamp(0.0, _scroll.position.maxScrollExtent).toDouble(),
      );
    });
  }

  /// 검색 결과에서 바로 받기: 옵션 탭의 기본 형식으로 대기열에 담는다.
  void _enqueueResult(PlaylistEntry e, MediaKind kind) {
    widget.queue.addPlaylistEntries(
      [e],
      DownloadOptions(
        kind: kind,
        audioFormat: widget.settings.audioFormat,
        maxHeight: widget.settings.maxHeight,
      ),
    );
    _showQueued(1);
  }

  void _openQueueAction() => widget.onOpenQueue?.call();

  void _showQueued(int count) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          // 버튼이 달린 안내는 기본으로 안 사라지므로 직접 정한다.
          persist: false,
          duration: const Duration(seconds: 5),
          content: Text(
            '대기열에 $count개를 담았어요 (남은 ${widget.queue.activeCount}개)',
          ),
          action: widget.onOpenQueue == null
              ? null
              : SnackBarAction(label: '대기열 보기', onPressed: _openQueueAction),
        ),
      );
  }

  /// 지금 조회한 영상을 고른 옵션 그대로 대기열에 담는다.
  void _enqueueCurrent() {
    final info = _info;
    if (info == null) return;
    final trim = _trimOn && info.durationSeconds > 0;
    widget.queue.add(
      url: info.url,
      title: info.title,
      uploader: info.uploader,
      thumbnail: info.thumbnail,
      durationSeconds: info.durationSeconds,
      info: info,
      options: DownloadOptions(
        kind: _kind,
        audioFormat: _audioFormat,
        maxHeight: _maxHeight,
        trimStart: trim ? _trimStart : null,
        trimEnd: trim ? _trimEnd : null,
        gain: _kind == MediaKind.audio ? _gain : const AudioGain.none(),
      ),
    );
    _showQueued(1);
  }

  void _enqueuePlaylist(List<PlaylistEntry> entries, DownloadOptions options) {
    widget.queue.addPlaylistEntries(entries, options);
    _showQueued(entries.length);
  }

  Future<void> _download() async {
    final info = _info;
    if (info == null) return;
    final trim = _trimOn && info.durationSeconds > 0;
    final token = CancelToken();
    setState(() {
      _downloading = true;
      _token = token;
      _progress = const DownloadProgress(stage: '시작하는 중…');
      _result = null;
      _dlError = null;
      _saved = null;
      _savedVideo = null;
    });
    try {
      final options = DownloadOptions(
        kind: _kind,
        audioFormat: _audioFormat,
        maxHeight: _maxHeight,
        trimStart: trim ? _trimStart : null,
        trimEnd: trim ? _trimEnd : null,
        gain: _kind == MediaKind.audio ? _gain : const AudioGain.none(),
      ).withInfo(info);
      final r = await _b.download(info.url, options, (p) {
        if (mounted) setState(() => _progress = p);
      }, token);
      if (!mounted) return;
      setState(() {
        _result = r;
        // 음원이면 편집 탭에서 열 수 있게 준비하고, 최근 파일 목록에도 올린다.
        final path = r.filePath;
        if (_kind == MediaKind.audio && path != null) {
          _saved = SavedAudio(
            title: stripCut(baseNameOf(path)),
            path: path,
            location: r.location,
            srcStart: (options.trimStart ?? 0).toDouble(),
            srcEnd: (options.trimEnd ?? info.durationSeconds).toDouble(),
            sourceLabel: '원본 영상',
          );
        }
        // 영상이면 영상 편집 탭에서 열 수 있게 준비한다.
        if (_kind == MediaKind.video && path != null) {
          _savedVideo = SavedAudio(
            title: stripCut(baseNameOf(path)),
            path: path,
            location: r.location,
            srcStart: (options.trimStart ?? 0).toDouble(),
            srcEnd: (options.trimEnd ?? info.durationSeconds).toDouble(),
            sourceLabel: '원본 영상',
          );
        }
      });
      if (_saved != null) widget.recent.add(_saved!);
      if (_savedVideo != null) widget.videoRecent.add(_savedVideo!);
    } on CancelledException {
      if (mounted) setState(() => _dlError = '취소했습니다.');
    } catch (e) {
      if (mounted) setState(() => _dlError = _msg(e));
    } finally {
      if (mounted) {
        setState(() {
          _downloading = false;
          _token = null;
        });
      }
    }
  }

  Future<void> _updateEngine() async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(content: Text('엔진 업데이트 확인 중…')));
    try {
      final r = await _b.updateEngine();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('엔진 업데이트: $r')));
    } catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('업데이트 실패: ${_msg(e)}')));
    }
  }

  // ------------------------------------------------------------------ UI
  @override
  Widget build(BuildContext context) {
    // Android 의 뒤로 가기: 검색 결과에서 연 영상이면 앱을 닫지 않고 목록으로 돌아간다.
    return PopScope(
      canPop: !(widget.active && _canGoBack),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.active) _backToResults();
      },
      child: _buildPage(),
    );
  }

  Widget _buildPage() {
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 590;
        final gutter = wide ? 30.0 : 16.0;
        final pinFooter = box.maxHeight >= 420;
        final card = _ready ? _shown : _quick;
        final theater = _theaterFor(card, wide);
        // 내용은 가운데 1080 폭 안에 둔다. 영화관 모드의 플레이어만 그 밖(화면 너비)으로 나간다.
        // 영화관 모드를 켜고 꺼도 위·아래 부분은 그대로 두고(입력 중인 글자·고른 옵션 유지) 사이에 띠만 넣고 뺀다.
        Widget page(Key key, List<Widget> children, {required double top, required double bottom}) => Center(
          key: key,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080),
            child: Padding(
              padding: EdgeInsets.fromLTRB(gutter, top, gutter, bottom),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
            ),
          ),
        );
        final before = [
          _buildHeader(wide),
          const SizedBox(height: 20),
          if (_ready) ..._buildMainTop(wide),
        ];
        final after = [
          if (!_ready) ...[
            if (_quick != null) _buildInfoCard(_quick!, wide, loading: true, playerAbove: theater),
            _buildSetup(),
          ] else ...[
            ..._buildMainCard(card, wide, playerAbove: theater),
            if (!pinFooter) ...[
              const SizedBox(height: 18),
              _buildFooter(wide, gutter),
            ],
          ],
        ];
        final top = wide ? 26.0 : 16.0;
        return Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                controller: _scroll,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    page(const ValueKey('top'), before, top: top, bottom: theater ? 16 : 0),
                    if (theater) _buildTheater(box, loading: !_ready || _loadingVideo, footer: _ready && pinFooter),
                    page(const ValueKey('bottom'), after, top: theater ? 16 : 0, bottom: 20),
                  ],
                ),
              ),
            ),
            if (_ready && pinFooter) _buildFooter(wide, gutter),
          ],
        );
      },
    );
  }

  /// 정보 카드에 보여 줄 영상. 조회 중이면 먼저 받은 간단 정보(없으면 자리만 잡는 임시 정보).
  MediaInfo? get _shown {
    final info = _info;
    if (info != null) return info;
    if (!_loadingVideo) return null;
    return _quick ??
        MediaInfo(
          id: '',
          title: '정보를 불러오는 중…',
          uploader: '',
          url: _fetchUrl,
          durationSeconds: 0,
        );
  }

  /// 영화관 모드로 그리는지: 넓은 화면에서, 정보 카드의 영상을 앱에서 보는 중일 때.
  bool _theaterFor(MediaInfo? card, bool wide) =>
      wide &&
      widget.settings.theaterMode &&
      card != null &&
      _playerFor != null &&
      _playerFor == _videoKey(card);

  /// 영화관 모드의 플레이어: 링크 입력 줄 아래에 화면 너비만큼, 바탕은 검게.
  /// 플레이어(아래 화질·닫기 줄까지)가 한 화면에 다 보이도록 높이가 모자라면 폭을 줄인다.
  Widget _buildTheater(BoxConstraints box, {required bool loading, bool footer = false}) {
    // 영상 아래 조작 줄(약 40)과 위아래 여백을 빼고, 아래에 고정된 저장 줄([footer], 약 70)이 있으면 그만큼 더 뺀다.
    // 그래야 가운데로 스크롤했을 때([_revealTheater]) 띠 전체가 한 화면에 들어온다.
    final maxVideoHeight = math.max(240.0, box.maxHeight - (footer ? 220 : 150));
    final width = math.min(box.maxWidth, maxVideoHeight * 16 / 9);
    return Theme(
      data: ytdlTheme(Brightness.dark),
      child: ColoredBox(
        key: _theaterKey,
        color: Colors.black,
        child: Center(
          child: SizedBox(
            width: width,
            child: _buildPlayer(loading, wide: true),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(bool wide) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '다운로드',
                style:
                    (wide
                            ? theme.textTheme.headlineLarge
                            : theme.textTheme.headlineSmall)
                        ?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1,
                        ),
              ),
              const SizedBox(height: 4),
              Text(
                '유튜브를 검색하거나 링크를 넣어 음원이나 영상으로 저장하세요.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (_ready) ...[
          const SizedBox(width: 8),
          if (wide)
            PillButton(
              onPressed: _downloading ? null : _updateEngine,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('엔진 업데이트 확인'),
            )
          else
            IconButton(
              tooltip: '엔진 업데이트 확인',
              onPressed: _downloading ? null : _updateEngine,
              icon: const Icon(Icons.refresh),
            ),
        ],
      ],
    );
  }

  Widget _buildSetup() {
    if (_setupError != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 40),
            const SizedBox(height: 12),
            Text('준비에 실패했습니다', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(_setupError!, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: _setup, child: const Text('다시 시도')),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_setupMsg),
          const SizedBox(height: 16),
          LinearProgressIndicator(value: _setupProgress),
        ],
      ),
    );
  }

  /// 링크 입력 줄부터 정보 카드 위까지(검색 결과·재생목록 등).
  List<Widget> _buildMainTop(bool wide) {
    final info = _info;
    return [
      _buildUrlRow(),
      if (_fetchError != null) _errorText(_fetchError!),
      if (_fetching)
        const Padding(
          padding: EdgeInsets.only(top: 16),
          child: LinearProgressIndicator(),
        ),
      if (_playlist != null) ...[
        const SizedBox(height: 16),
        PlaylistPanel(
          // 다른 재생목록을 조회하면 선택 상태도 새로 만든다.
          key: ValueKey(_playlist!.url),
          playlist: _playlist!,
          settings: widget.settings,
          onAdd: _enqueuePlaylist,
        ),
      ],
      if (_showResults) ...[
        const SizedBox(height: 16),
        SearchResultsPanel(
          results: _search!,
          settings: widget.settings,
          queue: widget.queue,
          wide: wide,
          loadingMore: identical(_loadingMoreFor, _search),
          onOpen: _openResult,
          onAdd: _enqueueResult,
          onMore: _searchMore,
        ),
      ] else if (_search != null)
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: TextButton.icon(
              onPressed: _canGoBack ? _backToResults : null,
              icon: const Icon(Icons.arrow_back, size: 18),
              label: const Text('검색 결과로 돌아가기'),
            ),
          ),
        ),
      // 이 영상이 재생목록 안에서 열렸다면 목록 전체를 받을 수 있다고 알려 준다.
      if (info != null && _hintListId != null && _playlist == null)
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: TextButton.icon(
              onPressed: _downloading
                  ? null
                  : () {
                      _urlCtl.text = playlistUrlFor(_hintListId!);
                      _fetch();
                    },
              icon: const Icon(Icons.queue_music, size: 18),
              label: const Text('이 영상이 들어 있는 재생목록 전체 보기'),
            ),
          ),
        ),
    ];
  }

  /// 정보 카드와 저장 옵션. [playerAbove] 면 플레이어는 카드 위 영화관 모드 자리에 있으므로 카드에는 제목만 둔다.
  List<Widget> _buildMainCard(MediaInfo? shown, bool wide, {bool playerAbove = false}) {
    // 조회 중에도 저장 형식·화질은 먼저 고를 수 있다.
    final loading = _loadingVideo;
    return [
      if (shown != null) ...[
        if (!playerAbove) const SizedBox(height: 16),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 9,
                child: _buildInfoCard(shown, wide, loading: loading, playerAbove: playerAbove),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 11,
                child: _buildOptions(shown, loading: loading),
              ),
            ],
          )
        else ...[
          _buildInfoCard(shown, wide, loading: loading),
          const SizedBox(height: 12),
          _buildOptions(shown, loading: loading),
        ],
      ],
      if (_info == null && !_fetching && _playlist == null && _search == null)
        Padding(
          padding: const EdgeInsets.only(top: 18),
          child: _buildEmpty(),
        ),
    ];
  }

  Widget _buildEmpty() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
        child: Column(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: colors.secondaryContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(Icons.video_library_outlined, color: colors.primary),
            ),
            const SizedBox(height: 12),
            Text(
              '저장할 영상을 검색하거나 링크를 붙여넣으세요',
              style: theme.textTheme.titleSmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  /// 주소칸 안에 나란히 붙일 작은 아이콘 버튼(기본 아이콘 버튼은 최소 48 크기라 서로 멀어 보인다).
  Widget _smallIconButton(IconData icon, String tooltip, VoidCallback? onTap) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 18,
        child: SizedBox(
          width: 30,
          height: 36,
          child: Icon(
            icon,
            size: 20,
            color: onTap == null ? colors.outline : colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _buildUrlRow() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('유튜브 검색 또는 링크', style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _urlCtl,
                enabled: !_downloading,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  // 안내 문구는 글자를 한 자라도 치면 사라진다. 돋보기 아이콘도 안내 문구의 일부로 같이 사라진다.
                  hint: Row(
                    children: [
                      Icon(
                        Icons.search,
                        size: 20,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '검색어나 유튜브 주소를 입력하세요',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant
                                .withValues(alpha: .7),
                          ),
                        ),
                      ),
                    ],
                  ),
                  isDense: true,
                  contentPadding: const EdgeInsets.fromLTRB(14, 14, 4, 14),
                  suffixIconConstraints: const BoxConstraints(
                    minWidth: 0,
                    minHeight: 0,
                  ),
                  suffixIcon: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _urlCtl,
                    builder: (context, value, _) => Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (value.text.isNotEmpty)
                            _smallIconButton(
                              Icons.close,
                              '모두 지우기',
                              _downloading ? null : _clearUrl,
                            ),
                          _smallIconButton(
                            Icons.content_paste,
                            '붙여넣기',
                            _downloading ? null : _paste,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                onSubmitted: (_) => _fetch(),
              ),
            ),
            const SizedBox(width: 8),
            PillButton(
              onPressed: _downloading ? null : _fetch,
              tooltip: '검색',
              icon: const Icon(Icons.search, size: 20),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildInfoCard(
    MediaInfo info,
    bool wide, {
    bool loading = false,
    bool playerAbove = false,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // 그림이 아직 없거나 오는 중일 때는 검은색 · 회색 사선 무늬(로딩 중 표시).
    const stripes = LoadingStripes();
    final failed = ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Icon(Icons.movie_outlined, color: colors.primary),
    );
    final thumbnail = AspectRatio(
      aspectRatio: 16 / 9,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (info.thumbnail == null)
            (loading ? stripes : failed)
          else
            Image.network(
              info.thumbnail!,
              key: ValueKey(info.url),
              gaplessPlayback: true,
              fit: BoxFit.cover,
              loadingBuilder: (context, child, progress) =>
                  progress == null ? child : stripes,
              errorBuilder: (_, _, _) => failed,
            ),
          // 정보를 받는 중이면 재생할 수 있는지 아직 모르므로 일단 버튼을 보여 준다.
          if (loading || info.canPlay)
            Positioned.fill(
              child: Tooltip(
                message: '앱에서 바로 보기',
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: () => _play(info),
                    child: Center(
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          color: Color(0xB3000000),
                          shape: BoxShape.circle,
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(wide ? 10 : 5),
                          child: Icon(
                            Icons.play_arrow_rounded,
                            semanticLabel: '앱에서 바로 보기',
                            size: wide ? 40 : 26,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (info.durationSeconds > 0)
            Positioned(
              right: 5,
              bottom: 5,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xE621192F),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  child: Text(
                    formatSeconds(info.durationSeconds),
                    style: const TextStyle(fontSize: 11, color: Colors.white),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final details = Padding(
      padding: EdgeInsets.all(wide ? 15 : 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'YouTube',
            style: theme.textTheme.labelSmall?.copyWith(color: colors.primary),
          ),
          const SizedBox(height: 3),
          Text(
            info.title,
            maxLines: wide ? 3 : 2,
            overflow: TextOverflow.ellipsis,
            style:
                (wide ? theme.textTheme.titleLarge : theme.textTheme.titleSmall)
                    ?.copyWith(fontWeight: FontWeight.w800),
          ),
          if (info.uploader.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              info.uploader,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
    // 영화관 모드면 플레이어는 위쪽 검은 띠에 있고, 카드에는 제목·채널만 둔다.
    if (playerAbove) {
      return Card(clipBehavior: Clip.antiAlias, child: details);
    }
    final player = _playerFor != null && _playerFor == _videoKey(info)
        ? _buildPlayer(loading, wide: wide)
        : null;
    if (player != null) {
      return Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [player, details],
        ),
      );
    }
    return Card(
      clipBehavior: Clip.antiAlias,
      child: wide
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [thumbnail, details],
            )
          : Padding(
              padding: const EdgeInsets.all(7),
              child: Row(
                children: [
                  SizedBox(
                    width: 105,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: thumbnail,
                    ),
                  ),
                  Expanded(child: details),
                ],
              ),
            ),
    );
  }

  /// 정보 카드 위쪽(영화관 모드면 화면 너비)의 플레이어. 정보를 받는 중이면 자리만 잡아 두고 기다린다.
  /// 영화관 모드는 넓은 화면([wide])에서만 고를 수 있다(좁은 화면은 이미 화면 너비로 보인다).
  Widget _buildPlayer(bool loading, {required bool wide}) {
    final info = _info;
    if (info != null && !loading) {
      return StreamPlayer(
        // 영상마다 하나. 주소만 새로 받거나(아래 reload) 영화관 모드로 자리를 옮겨도 새로 만들지 않는다.
        key: _playerKeyOf(_videoKey(info)),
        info: info,
        active: widget.active,
        onClose: _closePlayer,
        reload: () => _reloadForPlayer(info),
        theater: wide && widget.settings.theaterMode,
        onTheater: wide ? _toggleTheater : null,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AspectRatio(
          aspectRatio: 16 / 9,
          child: ColoredBox(
            color: Colors.black,
            child: Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 4, 0),
            child: TextButton.icon(
              onPressed: _closePlayer,
              icon: const Icon(Icons.close, size: 18),
              label: const Text('닫기'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOptions(MediaInfo info, {bool loading = false}) {
    final busy = _downloading;
    final canTrim = info.durationSeconds > 1;
    final trimmed = _trimOn && canTrim;
    final fraction = _selectedFraction(info);
    String size(int? bytes) => loading
        ? '계산 중'
        : bytes == null
        ? '—'
        : '약 ${formatBytes(bytes)}';
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final sectionDivider = Border(
      top: BorderSide(color: colors.outlineVariant),
    );
    // 조회 중에는 값이 필요한 조작부만 흐리게 하고 누를 수 없게 한다(펼치기 줄은 눌러도 된다).
    Widget dim(Widget w) =>
        loading ? IgnorePointer(child: Opacity(opacity: .45, child: w)) : w;
    final card = Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(13, 13, 13, 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '저장 옵션',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SegmentedButton<MediaKind>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                backgroundColor: colors.surfaceContainerHighest,
                selectedBackgroundColor: colors.secondaryContainer,
                selectedForegroundColor: colors.primary,
                side: BorderSide(color: colors.outlineVariant),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              segments: const [
                ButtonSegment(
                  value: MediaKind.audio,
                  icon: Icon(Icons.headphones, size: 17),
                  label: Text('음원'),
                ),
                ButtonSegment(
                  value: MediaKind.video,
                  icon: EditMediaIcon.video(size: 17),
                  label: Text('영상'),
                ),
              ],
              selected: {_kind},
              onSelectionChanged: busy
                  ? null
                  : (s) => setState(() => _kind = s.first),
            ),
            const SizedBox(height: 12),
            if (_kind == MediaKind.audio)
              SlidingChoice<String>(
                values: AppSettings.audioFormats,
                value: _audioFormat,
                labelBuilder: (format) => format.toUpperCase(),
                detailBuilder: (format) => size(
                  estimateAudioBytes(info, format, fraction: fraction),
                ),
                onChanged: busy
                    ? null
                    : (format) => setState(() => _audioFormat = format),
              )
            else
              SlidingChoice<int?>(
                values: AppSettings.videoHeights,
                value: _maxHeight,
                labelBuilder: (height) =>
                    height == null ? '최고' : '${height}p',
                detailBuilder: (height) => size(
                  estimateVideoBytes(info, height, fraction: fraction),
                ),
                onChanged: busy
                    ? null
                    : (height) => setState(() => _maxHeight = height),
              ),
            const SizedBox(height: 10),
            ExpansionTile(
              // 접혀 있으면 처음부터 끝까지, 펼치면 구간만 저장한다(펼침 = 구간 자르기 켜짐).
              key: ValueKey('trim-${info.url}'),
              initiallyExpanded: _trimOn,
              enabled: (canTrim || loading) && !busy,
              onExpansionChanged: (open) {
                setState(() => _trimOn = open);
                // 구간 자르기를 펼치면 미리듣기에 쓸 소리를 미리 받아 둔다(너무 긴 영상은 제외).
                if (open && !loading && canTrim && info.durationSeconds <= 1800) {
                  unawaited(
                    _preview.prefetch(info.url, audioUrl: info.audioUrlFor(_audioFormat)),
                  );
                }
              },
              dense: true,
              tilePadding: EdgeInsets.zero,
              shape: sectionDivider,
              collapsedShape: sectionDivider,
              leading: Icon(Icons.content_cut, size: 17, color: colors.primary),
              title: const Text('구간 자르기'),
              subtitle: loading && !canTrim
                  ? const Text('영상 길이를 확인하는 중…')
                  : !canTrim
                  ? const Text('길이를 알 수 없는 영상은 자를 수 없습니다.')
                  : trimmed
                  ? Text(
                      '${formatSeconds(_trimStart)}–${formatSeconds(_trimEnd)}',
                    )
                  : const Text('필요한 부분만 저장하려면 펼치세요'),
              childrenPadding: const EdgeInsets.only(bottom: 12),
              children: [
                if (loading && !canTrim)
                  IgnorePointer(
                    child: Opacity(
                      opacity: .45,
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: colors.outlineVariant),
                        ),
                        child: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [TrimSelectorSkeleton(), RangePreviewSkeleton()],
                        ),
                      ),
                    ),
                  ),
                if (trimmed)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: colors.outlineVariant),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TrimSelector(
                          duration: info.durationSeconds,
                          start: _trimStart,
                          end: _trimEnd,
                          enabled: !busy,
                          onChanged: (s, e) => setState(() {
                            _trimStart = s;
                            _trimEnd = e;
                          }),
                        ),
                        if (loading)
                          const Text('상세 조회가 끝나면 미리 들을 수 있어요.')
                        else
                          RangePreview(
                            // 다른 영상을 조회하면 미리듣기 플레이어도 새로 만든다.
                            key: ValueKey(info.url),
                            start: _trimStart,
                            end: _trimEnd,
                            storyboard: info.storyboard,
                            render: (s, e) => _preview.render(
                              info.url,
                              s,
                              e,
                              _gain,
                              audioUrl: info.audioUrlFor(_audioFormat),
                            ),
                            enabled: !busy,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
            if (_kind == MediaKind.audio)
              ExpansionTile(
                initiallyExpanded: false,
                maintainState: true,
                dense: true,
                tilePadding: EdgeInsets.zero,
                shape: sectionDivider,
                collapsedShape: sectionDivider,
                leading: Icon(
                  Icons.volume_up_outlined,
                  size: 17,
                  color: colors.primary,
                ),
                title: const Text('음량 조절'),
                childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                children: [
                  dim(
                    GainSelector(
                      value: _gain,
                      enabled: !busy,
                      onPreview: () {
                        // 음량을 비교해 듣기 좋게, 선택한 곳(또는 곡 앞쪽 30% 지점)에서 15초만 들려 준다.
                        final s0 = trimmed ? _trimStart : 0;
                        final e0 = trimmed ? _trimEnd : info.durationSeconds;
                        final s1 = e0 - s0 > 30
                            ? s0 + ((e0 - s0) * 0.3).floor()
                            : s0;
                        final e1 = e0 - s1 > 15 ? s1 + 15 : e0;
                        return _preview.render(
                          info.url,
                          s1,
                          e1,
                          _gain,
                          audioUrl: info.audioUrlFor(_audioFormat),
                        );
                      },
                      analysisSource: (
                        info.url,
                        trimmed ? _trimStart : null,
                        trimmed ? _trimEnd : null,
                      ),
                      onAuto: (token) async {
                        // 소리를 한 번에 받아 두면(보통 1초 안팎) yt-dlp 로 다시 받는 것보다 분석이 훨씬 빠르다.
                        // 너무 긴 영상은 전체를 받는 게 낭비라 기존 방식(필요한 구간만 yt-dlp 로)을 쓴다.
                        if (info.durationSeconds <= 1800) {
                          await _preview.prefetch(
                            info.url,
                            audioUrl: info.audioUrlFor(_audioFormat),
                          );
                        }
                        return _b.measureGain(
                          info.url,
                          token,
                          remote: true,
                          startSec: trimmed ? _trimStart.toDouble() : null,
                          endSec: trimmed ? _trimEnd.toDouble() : null,
                        );
                      },
                      onChanged: (g) => setState(() => _gain = g),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
    return card;
  }

  double _selectedFraction(MediaInfo info) =>
      _trimOn && info.durationSeconds > 1
      ? (_trimEnd - _trimStart) / info.durationSeconds
      : 1.0;

  Widget _buildActionArea() {
    final p = _progress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_downloading) ...[
          LinearProgressIndicator(value: p?.percent),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  p == null
                      ? ''
                      : p.percent != null
                      ? '${p.stage} ${(p.percent! * 100).toStringAsFixed(0)}%'
                      : p.stage,
                ),
              ),
              TextButton(
                onPressed: () => _token?.cancel(),
                child: const Text('취소'),
              ),
            ],
          ),
        ],
        if (_dlError != null) _errorText(_dlError!),
        if (_result != null) _buildResult(_result!),
        if (_saved != null && !_downloading)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: PillButton(
              onPressed: () => widget.editController.open(_saved!),
              icon: const EditMediaIcon.audio(),
              label: const Text('편집하기 (듣고 구간 자르기)'),
            ),
          ),
        if (_savedVideo != null && !_downloading)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: PillButton(
              onPressed: () => widget.videoController.open(_savedVideo!),
              icon: const EditMediaIcon.video(),
              label: const Text('영상 편집하기 (보면서 구간 자르기)'),
            ),
          ),
      ],
    );
  }

  Widget _buildFooter(bool wide, double gutter) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final info = _info;
    final duration = info?.durationSeconds ?? _quick?.durationSeconds ?? 0;
    final trimmed = _trimOn && duration > 1;
    final bytes = info == null
        ? null
        : _kind == MediaKind.audio
        ? estimateAudioBytes(
            info,
            _audioFormat,
            fraction: _selectedFraction(info),
          )
        : estimateVideoBytes(
            info,
            _maxHeight,
            fraction: _selectedFraction(info),
          );
    final format = _kind == MediaKind.audio
        ? _audioFormat.toUpperCase()
        : 'MP4 ${_maxHeight == null ? '최고' : '${_maxHeight}p'}';
    final button = FilledButton.icon(
      onPressed: info == null || _downloading || _fetching ? null : _download,
      icon: const Icon(Icons.download, size: 19),
      label: Text(
        _downloading
            ? '다운로드 중…'
            : trimmed
            ? '구간 다운로드'
            : '다운로드',
      ),
    );
    final loading = _loadingVideo;
    // 재생목록·검색 결과 화면에서는 받기 버튼이 목록 안에 있다.
    final listMode = _playlist != null || _showResults;
    final queueButton = PillButton(
      onPressed: info == null || _downloading || _fetching
          ? null
          : _enqueueCurrent,
      tooltip: '대기열에 담기',
      icon: const Icon(Icons.playlist_add, size: 20),
      label: wide ? const Text('대기열에 담기') : null,
    );
    final summary = (info == null && !loading)
        ? null
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: wide
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              Text(
                loading
                    ? '$format · 용량 확인 중'
                    : bytes == null
                    ? format
                    : '$format · 약 ${formatBytes(bytes)}',
                maxLines: 2,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (duration > 0)
                Text(
                  trimmed
                      ? '선택 구간 · ${formatSeconds(_trimEnd - _trimStart)}'
                      : '전체 길이 · ${formatSeconds(duration)}',
                  style: theme.textTheme.labelSmall,
                )
              else if (loading)
                Text('길이 확인 중', style: theme.textTheme.labelSmall),
            ],
          );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_downloading || _result != null || _dlError != null) ...[
                    _buildActionArea(),
                    const SizedBox(height: 10),
                  ],
                  if (wide)
                    Row(
                      children: [
                        Expanded(child: _buildSaveLocation()),
                        if (summary != null) ...[
                          const SizedBox(width: 12),
                          Flexible(child: summary),
                        ],
                        if (!listMode) ...[
                          const SizedBox(width: 12),
                          queueButton,
                          const SizedBox(width: 8),
                          button,
                        ],
                      ],
                    )
                  else
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildSaveLocation(),
                        if (!listMode) const SizedBox(height: 8),
                        if (listMode)
                          const SizedBox.shrink()
                        else if (summary == null)
                          button
                        else
                          Row(
                            children: [
                              Expanded(child: summary),
                              const SizedBox(width: 8),
                              queueButton,
                              const SizedBox(width: 8),
                              button,
                            ],
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildResult(DownloadResult r) {
    return Card(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.check_circle),
        title: const Text('저장 완료'),
        subtitle: Tooltip(
          message: r.location,
          child: SelectableText(r.location, maxLines: 2),
        ),
        trailing: (!_b.canReveal || r.filePath == null)
            ? null
            : TextButton(
                onPressed: () => _b.reveal(r),
                child: const Text('폴더 열기'),
              ),
      ),
    );
  }

  Widget _buildSaveLocation() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(Icons.folder_outlined, size: 18, color: colors.primary),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '저장 위치',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              Text(
                _b.saveLocationLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium,
              ),
            ],
          ),
        ),
        if (_b.canChooseFolder)
          TextButton(
            onPressed: _downloading
                ? null
                : () async {
                    await _b.chooseFolder();
                    if (mounted) setState(() {});
                  },
            child: const Text('변경'),
          ),
      ],
    );
  }

  Widget _errorText(String text) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}
