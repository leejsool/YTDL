import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../backend/backend.dart';
import '../util/app_update.dart';

/// 앱을 켜거나 앱으로 돌아올 때 일주일에 한 번 새 버전을 확인해, 있으면 [available] 로 알린다.
/// 확인에 실패하면 화면에는 알리지 않고 나중에 다시 해 본다.
class UpdateReminder extends ChangeNotifier {
  UpdateReminder(this.backend, {AppUpdater? updater, DateTime Function()? now})
    : _updater = updater ?? AppUpdater(),
      _now = now ?? DateTime.now;

  static const prefsKey = 'lastAppUpdateCheck';
  static const interval = Duration(days: 7);

  /// Windows 는 창을 누를 때마다 "돌아옴" 이 오므로, 실패했을 때도 이보다 자주 다시 하지 않는다.
  static const retryAfter = Duration(hours: 1);

  final Backend backend;
  final AppUpdater _updater;
  final DateTime Function() _now;

  DateTime? _lastTry;
  bool _disposed = false;

  /// 추천할 새 버전. 없거나 사용자가 닫았으면 null.
  UpdateInfo? get available => _available;
  UpdateInfo? _available;

  Future<void> checkIfDue() async {
    if (!backend.canSelfUpdate) return;
    final now = _now();
    final tried = _lastTry;
    if (tried != null && now.difference(tried).abs() < retryAfter) return;
    _lastTry = now;
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(prefsKey);
      // 기기 시계를 되돌려 기록이 미래가 됐으면 다시 확인한다.
      if (last != null) {
        final passed = now.difference(
          DateTime.fromMillisecondsSinceEpoch(last),
        );
        if (!passed.isNegative && passed < interval) return;
      }
      final android = Platform.isAndroid;
      final info = await _updater.checkLatest(
        currentVersion: (await PackageInfo.fromPlatform()).version,
        android: android,
        abi: android ? await backend.deviceAbi() : null,
      );
      await prefs.setInt(prefsKey, now.millisecondsSinceEpoch);
      if (_disposed || info == null) return;
      _available = info;
      notifyListeners();
    } catch (_) {
      // 인터넷이 없을 때 등. 확인한 날짜를 남기지 않아 다음에 다시 한다.
    }
  }

  void dismiss() {
    if (_available == null) return;
    _available = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
