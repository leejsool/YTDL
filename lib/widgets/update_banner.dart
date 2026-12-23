import 'package:flutter/material.dart';

import '../backend/backend.dart';
import '../state/update_reminder.dart';
import '../util/app_update.dart';
import 'app_update_panel.dart';
import 'pill_button.dart';

/// 새 버전이 있을 때 화면 위쪽에 뜨는 한 줄 안내. 보던 영상이나 작업을 가로막지 않는다.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.reminder});

  final UpdateReminder reminder;

  static Future<void> _open(
    BuildContext context,
    Backend backend,
    UpdateInfo info,
  ) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('앱 업데이트'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: AppUpdatePanel(backend: backend, found: info),
        ),
      ),
      actions: [
        PillButton(
          onPressed: () => Navigator.pop(context),
          label: const Text('닫기'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: reminder,
    builder: (context, _) {
      final info = reminder.available;
      if (info == null) return const SizedBox.shrink();
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      return Material(
        color: colors.secondaryContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
          child: Row(
            children: [
              Icon(
                Icons.system_update_alt,
                size: 20,
                color: colors.onSecondaryContainer,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '새 버전(v${info.version})이 나왔어요',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.onSecondaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              PillButton(
                onPressed: () {
                  reminder.dismiss();
                  _open(context, reminder.backend, info);
                },
                accent: true,
                label: const Text('업데이트'),
              ),
              IconButton(
                tooltip: '나중에 하기',
                onPressed: reminder.dismiss,
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
        ),
      );
    },
  );
}
