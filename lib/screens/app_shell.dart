import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../backend/backend.dart';
import '../models.dart';
import '../state/video_catalog.dart';
import 'playback_page.dart';
import '../state/app_state.dart';
import '../state/download_queue.dart';
import '../state/update_reminder.dart';
import '../util/app_update.dart';
import '../widgets/edit_media_icon.dart';
import '../widgets/pill_button.dart';
import '../widgets/update_banner.dart';
import 'edit_page.dart';
import '../state/settings.dart';
import 'home_page.dart';
import 'options_page.dart';
import 'queue_page.dart';
import 'video_edit_page.dart';

/// 화면 폭에 맞춰 메뉴를 배치하고 각 탭의 상태를 유지한다.
class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.backend, this.updater});

  final Backend backend;

  /// 테스트에서 가짜를 넣는다. 비우면 GitHub 릴리스를 본다.
  final AppUpdater? updater;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  final RecentStore _recent = RecentStore();
  final RecentStore _videoRecent = RecentStore(key: 'recentVideo');
  final AppSettings _settings = AppSettings();
  final EditController _edit = EditController();
  final EditController _videoEdit = EditController();
  late final DownloadQueue _queue = DownloadQueue(
    widget.backend,
    // 폰은 한 번에 하나씩(배터리·발열), PC 는 둘씩 받아 yt-dlp 시작 시간을 겹친다.
    maxParallel: Platform.isAndroid ? 1 : 2,
    onDone: (item) {
      final saved = item.saved;
      if (saved == null) return;
      (item.isVideo ? _videoRecent : _recent).add(saved);
    },
  );

  late final _catalog = VideoCatalog(widget.backend);
  late final _updates = UpdateReminder(widget.backend, updater: widget.updater);
  final _home = GlobalKey<HomePageState>();
  final _playback = GlobalKey<PlaybackPageState>();

  void _play(
    PlaylistEntry entry, {
    SearchResults? results,
    PlaylistInfo? playlist,
  }) {
    FocusManager.instance.primaryFocus?.unfocus();
    _selectTab(_tabPlay);
    _playback.currentState!.openFromDownload(
      entry,
      results: results,
      playlist: playlist,
    );
  }

  void _showChannel(PlaylistEntry entry) {
    _selectTab(_tabPlay);
    _playback.currentState!.openChannel(video: entry);
  }

  void _download(PlaylistEntry entry) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_home.currentState!.openDownload(entry)) {
      _selectTab(_tabHome);
    }
  }

  // 탭 번호
  static const _tabPlay = 0;
  static const _tabHome = 1;
  static const _tabQueue = 2;
  static const _tabAudio = 3;
  static const _tabVideo = 4;
  static const _tabOptions = 5;

  static const _tabKey = 'lastTab';
  int _index = _tabHome;
  bool _restored = false;
  Future<void> _writes = Future.value();

  Future<void> _restoreTab() async {
    int? saved;
    try {
      saved = (await SharedPreferences.getInstance()).getInt(_tabKey);
    } catch (_) {
      // 설정이 없거나 손상되면 기본 탭으로 시작한다.
    }
    if (!mounted) return;
    setState(() {
      if (saved != null && saved >= _tabPlay && saved <= _tabOptions) {
        _index = saved;
      }
      _restored = true;
    });
    _syncStandby();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncStandby();
    // 앱을 끄지 않고 며칠씩 켜 두는 경우에도 일주일마다 확인한다.
    if (state == AppLifecycleState.resumed) unawaited(_updates.checkIfDue());
  }

  void _syncStandby() {
    final state = WidgetsBinding.instance.lifecycleState;
    final visible = state == null || state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _catalog.setStandby(visible && (_index == _tabPlay || _index == _tabHome)
        ? _index == _tabPlay : null);
  }

  void _selectTab(int index) {
    if (_index == index) return;
    setState(() => _index = index);
    _syncStandby();
    _writes = _writes.then((_) async {
      try {
        await (await SharedPreferences.getInstance()).setInt(_tabKey, index);
      } catch (_) {
        // 저장에 실패해도 탭 전환은 계속 사용할 수 있다.
      }
    });
  }

  int _seenRequests = 0;
  int _seenVideoRequests = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_restoreTab());
    unawaited(_updates.checkIfDue());
    _recent.load();
    _videoRecent.load();
    _settings.load();
    _edit.addListener(_onEdit);
    _videoEdit.addListener(_onVideoEdit);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _catalog.setStandby(null);
    _edit.removeListener(_onEdit);
    _videoEdit.removeListener(_onVideoEdit);
    _edit.dispose();
    _videoEdit.dispose();
    _queue.dispose();
    _updates.dispose();
    _recent.dispose();
    _videoRecent.dispose();
    _settings.dispose();
    super.dispose();
  }

  /// 다운로드 탭의 "편집하기" 등이 파일을 넘기면 편집 탭으로 이동한다.
  void _onEdit() {
    if (_edit.openRequests != _seenRequests) {
      _seenRequests = _edit.openRequests;
      if (mounted) _selectTab(_tabAudio);
    }
  }

  /// 다운로드 탭의 "영상 편집" 버튼이 파일을 넘기면 영상 편집 탭으로 이동한다.
  void _onVideoEdit() {
    if (_videoEdit.openRequests != _seenVideoRequests) {
      _seenVideoRequests = _videoEdit.openRequests;
      if (mounted) _selectTab(_tabVideo);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_restored) return const Scaffold();
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final scheme = Theme.of(context).colorScheme;
    final body = IndexedStack(
      index: _index,
      children: [
        PlaybackPage(
          key: _playback,
          catalog: _catalog,
          settings: _settings,
          onDownload: _download,
          active: _index == _tabPlay,
        ),
        HomePage(
          key: _home,
          catalog: _catalog,
          onPlay: _play,
          onChannel: _showChannel,
          recent: _recent,
          editController: _edit,
          videoController: _videoEdit,
          videoRecent: _videoRecent,
          settings: _settings,
          queue: _queue,
          onOpenQueue: () => _selectTab(_tabQueue),
          onSharedInput: () => _selectTab(_tabHome),
          active: _index == _tabHome,
        ),
        QueuePage(
          queue: _queue,
          backend: widget.backend,
          audioController: _edit,
          videoController: _videoEdit,
        ),
        EditPage(
          backend: widget.backend,
          controller: _edit,
          recent: _recent,
          active: _index == _tabAudio,
        ),
        VideoEditPage(
          backend: widget.backend,
          controller: _videoEdit,
          recent: _videoRecent,
          settings: _settings,
          active: _index == _tabVideo,
        ),
        // 탭에 들어올 때마다 새로 그려서 저장 위치 같은 값이 최신으로 보이게 한다.
        OptionsPage(
          key: ValueKey(_index == _tabOptions),
          backend: widget.backend,
          settings: _settings,
        ),
      ],
    );
    final destinations = [
      const NavigationDestination(
        icon: Icon(Icons.smart_display_outlined),
        selectedIcon: Icon(Icons.smart_display),
        label: '재생',
      ),
      const NavigationDestination(
        icon: Icon(Icons.download_outlined),
        label: '다운로드',
      ),
      NavigationDestination(
        icon: _QueueIcon(queue: _queue),
        label: '대기열',
      ),
      const NavigationDestination(icon: EditMediaIcon.audio(), label: '음원 편집'),
      const NavigationDestination(icon: EditMediaIcon.video(), label: '영상 편집'),
      const NavigationDestination(
        icon: Icon(Icons.settings_outlined),
        label: '옵션',
      ),
    ];
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Flex(
          direction: wide ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: const Color(0xFF21192F),
              child: SizedBox(
                width: wide ? 172 : null,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: wide ? 12 : 16,
                    vertical: wide ? 24 : 11,
                  ),
                  child: SingleChildScrollView(
                    physics: wide ? null : const NeverScrollableScrollPhysics(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 4),
                          child: Row(
                            children: [
                              Image(
                                image: AssetImage('assets/icon/icon.png'),
                                width: 34,
                                height: 34,
                              ),
                              SizedBox(width: 8),
                              Text(
                                'YTDL',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 24,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -1,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (wide) ...[
                          const SizedBox(height: 28),
                          for (var i = 0; i < destinations.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: TextButton.icon(
                                onPressed: () => _selectTab(i),
                                style: TextButton.styleFrom(
                                  foregroundColor: i == _index
                                      ? Colors.white
                                      : const Color(0xFFC0B3D4),
                                  backgroundBuilder: i == _index
                                      ? pillBackground(
                                          base: (_, _) => const Color(0xFF47345E),
                                        )
                                      : null,
                                  alignment: Alignment.centerLeft,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  minimumSize: const Size.fromHeight(44),
                                  shape: const RoundedRectangleBorder(
                                    borderRadius: pillRadius,
                                  ),
                                ),
                                icon: destinations[i].icon,
                                label: Text(destinations[i].label),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Column(
                children: [
                  UpdateBanner(reminder: _updates),
                  Expanded(child: body),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              height: 62,
              labelTextStyle: const WidgetStatePropertyAll(
                TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
              backgroundColor: scheme.surface,
              indicatorColor: scheme.secondaryContainer,
              selectedIndex: _index,
              onDestinationSelected: _selectTab,
              destinations: destinations,
            ),
    );
  }
}

/// 대기열 탭 아이콘. 남은 항목 수를 작은 배지로 보여 준다.
class _QueueIcon extends StatelessWidget {
  const _QueueIcon({required this.queue});

  final DownloadQueue queue;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        final n = queue.activeCount;
        return Badge(
          isLabelVisible: n > 0,
          label: Text('$n'),
          child: const Icon(Icons.queue_music),
        );
      },
    );
  }
}
