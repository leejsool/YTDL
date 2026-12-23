import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'backend/backend.dart';
import 'screens/app_shell.dart';
import 'theme.dart';
import 'widgets/pip_host.dart';
import 'widgets/stream_player.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 앱 안에서 유튜브 영상을 바로 볼 때 쓰는 플레이어(mpv).
  MediaKit.ensureInitialized();
  PreparedPlayer.enabled = true;
  runApp(YtdlApp(backend: createBackend()));
}

class YtdlApp extends StatelessWidget {
  const YtdlApp({super.key, required this.backend});

  final Backend backend;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'YTDL',
      debugShowCheckedModeBanner: false,
      theme: ytdlTheme(Brightness.light),
      darkTheme: ytdlTheme(Brightness.dark),
      builder: Platform.isAndroid ? (_, child) => PipHost(child: child!) : null,
      home: AppShell(backend: backend),
    );
  }
}
