import 'package:flutter/material.dart';

import '../../models.dart';
import '../../state/playback_library.dart';

/// 재생 탭에서 보관함(시청 기록·재생목록)을 바꾸기 전에 묻는 대화상자들.

/// 시청 기록을 지울지 묻는다. 지우기로 하면 true.
Future<bool> confirmClearHistory(BuildContext context) async {
  final clear = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('시청 기록 삭제'),
      content: const Text('이 기기의 최근 재생 기록을 모두 지울까요? 추천도 초기화돼요.'),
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
  return clear == true;
}

/// 새 재생목록 이름을 묻는다. 비었거나 이미 있는 이름이면 대화상자 안에서 알려 준다. 취소하면 null.
Future<String?> askNewListName(BuildContext context, PlaybackLibrary library) {
  String name = '';
  String? error;
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        void submit() {
          if (name.isEmpty || library.hasList(name)) {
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
            decoration: InputDecoration(labelText: '재생목록 이름', errorText: error),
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
}

/// 재생목록 [name] 을 지울지 묻는다. 지우기로 하면 true.
Future<bool> confirmDeleteList(BuildContext context, String name) async {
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
  return confirmed == true;
}

/// [video] 를 넣을 재생목록을 체크박스로 고르게 한다(누르는 즉시 반영).
/// "새 재생목록" 을 누르면 true 를 돌려준다(이어서 이름을 묻는다).
Future<bool> pickListsFor(
  BuildContext context,
  PlaybackLibrary library,
  PlaylistEntry video,
) async {
  final create = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('재생목록에 저장'),
      scrollable: true,
      content: ListenableBuilder(
        listenable: library,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final name in library.playlists)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: library.contains(name, video),
                title: Text(name),
                onChanged: (_) => library.toggle(name, video),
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
  return create == true;
}
