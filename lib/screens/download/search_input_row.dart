import 'package:flutter/material.dart';

import '../../widgets/pill_button.dart';

/// "유튜브 검색 또는 링크" 입력 줄: 입력칸(지우기·붙여넣기 단추 포함)과 검색 단추.
class SearchInputRow extends StatelessWidget {
  const SearchInputRow({
    super.key,
    required this.controller,
    required this.enabled,
    required this.onSubmit,
    required this.onClear,
    required this.onPaste,
  });

  final TextEditingController controller;

  /// 다운로드 중에는 입력과 단추를 모두 막는다.
  final bool enabled;
  final VoidCallback onSubmit;
  final VoidCallback onClear;
  final VoidCallback onPaste;

  @override
  Widget build(BuildContext context) {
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
                controller: controller,
                enabled: enabled,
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
                    valueListenable: controller,
                    builder: (context, value, _) => Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (value.text.isNotEmpty)
                            _SmallIconButton(
                              icon: Icons.close,
                              tooltip: '모두 지우기',
                              onTap: enabled ? onClear : null,
                            ),
                          _SmallIconButton(
                            icon: Icons.content_paste,
                            tooltip: '붙여넣기',
                            onTap: enabled ? onPaste : null,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                onSubmitted: (_) => onSubmit(),
              ),
            ),
            const SizedBox(width: 8),
            PillButton(
              onPressed: enabled ? onSubmit : null,
              tooltip: '검색',
              icon: const Icon(Icons.search, size: 20),
            ),
          ],
        ),
      ],
    );
  }
}

/// 주소칸 안에 나란히 붙일 작은 아이콘 버튼(기본 아이콘 버튼은 최소 48 크기라 서로 멀어 보인다).
class _SmallIconButton extends StatelessWidget {
  const _SmallIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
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
}
