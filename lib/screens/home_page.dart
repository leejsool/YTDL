import 'dart:async';
import 'dart:io';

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
import '../state/video_catalog.dart';
import '../util/youtube_url.dart';
import '../widgets/pill_button.dart';
import '../widgets/playlist_panel.dart';
import '../widgets/search_results_panel.dart';
import 'download/download_footer.dart';
import 'download/download_options_card.dart';
import 'download/download_placeholders.dart';
import 'download/download_selection.dart';
import 'download/media_info_card.dart';
import 'download/search_input_row.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.catalog,
    required this.onPlay,
    this.onChannel,
    required this.recent,
    required this.editController,
    required this.videoController,
    required this.videoRecent,
    required this.settings,
    required this.queue,
    this.onOpenQueue,
    this.onSharedInput,
    this.active = true,
  });

  /// 지금 보이는 탭인가(Android 뒤로 가기로 검색 결과에 돌아가는 데 쓴다).
  final bool active;

  final VideoCatalog catalog;
  final void Function(
    PlaylistEntry, {
    SearchResults? results,
    PlaylistInfo? playlist,
  })
  onPlay;
  final ValueChanged<PlaylistEntry>? onChannel;

  /// 대기열에 담으면 여기서 순서대로 받는다.
  final DownloadQueue queue;

  /// "대기열 보기" 를 누르면 대기열 탭으로 이동한다.
  final VoidCallback? onOpenQueue;
  final VoidCallback? onSharedInput;

  /// 받은 음원을 최근 목록에 올리고, "편집하기"로 편집 탭에 넘기는 데 쓴다.
  final RecentStore recent;
  final EditController editController;

  /// 받은 영상을 영상 편집 탭에 넘기는 데 쓴다.
  final EditController videoController;
  final RecentStore videoRecent;

  /// 옵션 탭의 기본값(음원 형식, 영상 화질).
  final AppSettings settings;

  @override
  State<HomePage> createState() => HomePageState();
}

class HomePageState extends State<HomePage> {
  Backend get _b => widget.catalog.backend;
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
  String? _fetchError;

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
  bool get _showResults => _search != null && _info == null && !_loadingVideo;

  /// 검색 결과에서 연 영상을 보고 있어서 목록으로 돌아갈 수 있는가.
  bool get _canGoBack => _search != null && !_showResults && !_downloading;

  // 옵션(형식·화질·구간·음량)
  late DownloadSelection _sel = DownloadSelection(
    audioFormat: widget.settings.audioFormat,
    maxHeight: widget.settings.maxHeight,
  );

  /// 마지막으로 반영한 옵션 탭의 기본값. 다른 설정(영화관 모드 등)이 바뀔 때는 지금 고른 형식을 건드리지 않는다.
  late String _defaultAudio = widget.settings.audioFormat;
  late int? _defaultHeight = widget.settings.maxHeight;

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
    _b.onSharedText = _acceptSharedInput;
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
      _sel = _sel.copyWith(audioFormat: s.audioFormat, maxHeight: s.maxHeight);
      _defaultAudio = s.audioFormat;
      _defaultHeight = s.maxHeight;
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
      await widget.catalog.prepare((msg, p) {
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
        _acceptSharedInput(shared);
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

  void _acceptSharedInput(String text) {
    widget.onSharedInput?.call();
    _acceptUrl(text);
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

  /// 재생 탭에서 고른 영상의 저장 옵션을 연다. 진행 중인 다운로드는 건드리지 않는다.
  bool openDownload(PlaylistEntry video) {
    if (_downloading || _setupError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _downloading
                ? '현재 다운로드가 끝난 뒤 다시 보내 주세요.'
                : '다운로드 탭에서 엔진 준비를 다시 시도해 주세요.',
          ),
        ),
      );
      return false;
    }
    _urlCtl.text = video.url;
    _search = null;
    _sel = _sel.copyWith(kind: MediaKind.video);
    if (_info != null &&
        VideoCatalog.keyOf(_info!.url) == VideoCatalog.keyOf(video.url) &&
        _info!.isFresh) {
      setState(() => _info = widget.catalog.cached(video.url) ?? _info);
    } else {
      unawaited(_fetchVideo(video.url, ++_fetchGen, quick: video.preview));
    }
    _jumpTo(0);
    return true;
  }

  /// 영상 하나를 조회한다. 검색 결과에서 골랐으면 이미 아는 제목·썸네일을 [quick] 으로 넘긴다.
  Future<void> _fetchVideo(String url, int gen, {MediaInfo? quick}) async {
    // 공유 주소·쇼츠·일반 주소가 같은 영상이면 진행 중인 조회와 최근 30분의 결과를 공유한다.
    final cached = widget.catalog.cached(url);
    if (cached != null) {
      setState(() {
        _playlist = null;
        _hintListId = playlistIdOf(url);
        _fetchError = null;
        _result = null;
        _dlError = null;
        _saved = null;
        _savedVideo = null;
        _fetching = false;
        _quick = null;
        _info = cached;
        _sel = _sel.copyWith(
          trimOn: false,
          trimStart: 0,
          trimEnd: cached.durationSeconds,
          gain: const AudioGain.none(),
        );
      });
      _prefetchAudio(cached);
      return;
    }
    setState(() {
      _playlist = null;
      _hintListId = playlistIdOf(url);
      _fetching = true;
      _fetchingList = false;
      _fetchUrl = url;
      _sel = _sel.copyWith(
        trimOn: false,
        trimStart: 0,
        trimEnd: quick?.durationSeconds ?? 0,
      );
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
          _sel = _sel.copyWith(trimEnd: q.durationSeconds);
        });
      });
    }
    try {
      if (!_ready) {
        await _engineReady;
        if (!mounted || !_ready || gen != _fetchGen) return;
      }
      final info = await widget.catalog.fetch(url);
      if (!mounted || gen != _fetchGen) return;
      setState(() {
        // 먼저 지정한 구간을 유지하되 최종 길이가 다르면 범위 안으로 보정한다.
        final total = info.durationSeconds;
        final provisional = _quick?.durationSeconds ?? 0;
        final sel = _sel;
        if (sel.trimOn && provisional > 1 && total > 1) {
          final start = sel.trimStart.clamp(0, total - 1);
          _sel = sel.copyWith(
            trimStart: start,
            trimEnd: sel.trimEnd == provisional
                ? total
                : sel.trimEnd.clamp(start + 1, total),
            gain: const AudioGain.none(),
          );
        } else {
          _sel = sel.copyWith(
            trimStart: 0,
            trimEnd: total,
            trimOn: total <= 1 ? false : null,
            gain: const AudioGain.none(),
          );
        }
        _quick = null;
        _info = info;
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
      _preview.prefetch(info.url, audioUrl: info.audioUrlFor(_sel.audioFormat)),
    );
  }

  /// 재생목록의 영상 목록을 읽어 고르는 화면을 띄운다.
  Future<void> _fetchPlaylist(String url, int gen) async {
    setState(() {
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
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('더 불러오지 못했어요: ${_msg(e)}')));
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
    unawaited(_fetchVideo(e.url, ++_fetchGen, quick: e.preview));
    _jumpTo(0);
  }

  /// 검색 결과 목록으로 돌아간다.
  void _backToResults() {
    if (!_canGoBack) return;
    _fetchGen++; // 조회 중이었다면 그 결과는 버린다
    setState(() {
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
          content: Text('대기열에 $count개를 담았어요 (남은 ${widget.queue.activeCount}개)'),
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
    widget.queue.add(
      url: info.url,
      title: info.title,
      uploader: info.uploader,
      thumbnail: info.thumbnail,
      durationSeconds: info.durationSeconds,
      info: info,
      options: _sel.toOptions(info.durationSeconds),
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
      final options = _sel.toOptions(info.durationSeconds).withInfo(info);
      final r = await _b.download(info.url, options, (p) {
        if (mounted) setState(() => _progress = p);
      }, token);
      if (!mounted) return;
      setState(() {
        _result = r;
        // 음원이면 편집 탭에서 열 수 있게 준비하고, 최근 파일 목록에도 올린다.
        final path = r.filePath;
        if (options.kind == MediaKind.audio && path != null) {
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
        if (options.kind == MediaKind.video && path != null) {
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
      // 목록은 바로 바뀌고 저장(SharedPreferences)은 뒤에서 한다. 저장 실패는 add 안에서 삼킨다.
      if (_saved != null) unawaited(widget.recent.add(_saved!));
      if (_savedVideo != null) unawaited(widget.videoRecent.add(_savedVideo!));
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
        Widget page(
          Key key,
          List<Widget> children, {
          required double top,
          required double bottom,
        }) => Center(
          key: key,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080),
            child: Padding(
              padding: EdgeInsets.fromLTRB(gutter, top, gutter, bottom),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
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
            if (_quick != null) _infoCard(_quick!, wide, loading: true),
            EngineSetupPanel(
              message: _setupMsg,
              progress: _setupProgress,
              error: _setupError,
              onRetry: _setup,
            ),
          ] else ...[
            ..._buildMainCard(card, wide),
            if (!pinFooter) ...[
              const SizedBox(height: 18),
              _footer(wide, gutter),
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
                    page(const ValueKey('top'), before, top: top, bottom: 0),
                    page(const ValueKey('bottom'), after, top: 0, bottom: 20),
                  ],
                ),
              ),
            ),
            if (_ready && pinFooter) _footer(wide, gutter),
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

  /// 링크 입력 줄부터 정보 카드 위까지(검색 결과·재생목록 등).
  List<Widget> _buildMainTop(bool wide) {
    final info = _info;
    return [
      SearchInputRow(
        controller: _urlCtl,
        enabled: !_downloading,
        onSubmit: _fetch,
        onClear: _clearUrl,
        onPaste: _paste,
      ),
      if (_fetchError != null) ErrorText(_fetchError!),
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
          onPlay: (entry) => widget.onPlay(entry, playlist: _playlist),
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
          onPlay: (entry) => widget.onPlay(entry, results: _search),
          onChannel: widget.onChannel,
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

  /// 정보 카드와 저장 옵션.
  List<Widget> _buildMainCard(MediaInfo? shown, bool wide) {
    // 조회 중에도 저장 형식·화질은 먼저 고를 수 있다.
    final loading = _loadingVideo;
    return [
      if (shown != null) ...[
        const SizedBox(height: 16),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 9,
                child: _infoCard(shown, wide, loading: loading),
              ),
              const SizedBox(width: 16),
              Expanded(flex: 11, child: _optionsCard(shown, loading: loading)),
            ],
          )
        else ...[
          _infoCard(shown, wide, loading: loading),
          const SizedBox(height: 12),
          _optionsCard(shown, loading: loading),
        ],
      ],
      if (_info == null && !_fetching && _playlist == null && _search == null)
        Padding(
          padding: const EdgeInsets.only(top: 18),
          child: const EmptyDownloadCard(),
        ),
    ];
  }

  Widget _infoCard(MediaInfo info, bool wide, {bool loading = false}) {
    final entry = info.asEntry(
      fallback: _search?.entries.where((e) => e.id == info.id).firstOrNull,
    );
    return MediaInfoCard(
      info: info,
      entry: entry,
      wide: wide,
      loading: loading,
      onPlay: () => widget.onPlay(entry, results: _search),
      onChannel: () => widget.onChannel?.call(entry),
    );
  }

  Widget _optionsCard(MediaInfo info, {bool loading = false}) =>
      DownloadOptionsCard(
        info: info,
        selection: _sel,
        onUpdate: (change) => setState(() => _sel = change(_sel)),
        backend: _b,
        preview: _preview,
        loading: loading,
        busy: _downloading,
      );

  Widget _footer(bool wide, double gutter) => DownloadFooter(
    backend: _b,
    wide: wide,
    gutter: gutter,
    info: _info,
    duration: _info?.durationSeconds ?? _quick?.durationSeconds ?? 0,
    loading: _loadingVideo,
    selection: _sel,
    downloading: _downloading,
    fetching: _fetching,
    // 재생목록·검색 결과 화면에서는 받기 버튼이 목록 안에 있다.
    listMode: _playlist != null || _showResults,
    progress: _progress,
    result: _result,
    error: _dlError,
    saved: _saved,
    savedVideo: _savedVideo,
    editController: widget.editController,
    videoController: widget.videoController,
    onDownload: _download,
    onEnqueue: _enqueueCurrent,
    onCancel: () => _token?.cancel(),
  );
}
