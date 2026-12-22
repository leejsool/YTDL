import 'package:flutter/material.dart';

import '../util/youtube_comments.dart';
import 'channel_avatar.dart';
import 'pill_button.dart';

class VideoComments extends StatefulWidget {
  const VideoComments({
    super.key,
    required this.videoId,
    this.preview = false,
    this.load = fetchComments,
  });

  final String videoId;
  final bool preview;
  final Future<CommentPage> Function(String, CommentCursor?) load;

  @override
  State<VideoComments> createState() => _VideoCommentsState();
}

class _VideoCommentsState extends State<VideoComments> {
  final _comments = <VideoComment>[];
  final _ids = <String>{};
  CommentCursor? _next;
  CommentState _state = CommentState.open;
  bool _loading = false;
  bool _failed = false;
  bool _expanded = true;
  bool _showAll = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.load(widget.videoId, _next);
      if (!mounted) return;
      _comments.addAll(page.items.where((item) => _ids.add(item.id)));
      _next = page.next;
      _state = page.state;
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = widget.preview && !_showAll;
    final count = preview && _comments.length > 2 ? 2 : _comments.length;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: const Icon(Icons.forum_outlined, size: 21),
            title: Text('댓글', style: theme.textTheme.titleMedium),
            trailing: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
            onTap: () => setState(() => _expanded = !_expanded),
          ),
        ),
        if (_expanded) ...[
          SliverList.builder(
            itemCount: count,
            itemBuilder: (context, index) {
              final comment = _comments[index];
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 10,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AvatarImage(url: comment.avatar, radius: 15),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${comment.author}  ${comment.time}',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 4),
                          if (preview)
                            Text(
                              comment.text,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            )
                          else
                            SelectableText(
                              comment.text,
                              style: theme.textTheme.bodyMedium,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          SliverToBoxAdapter(
            child: preview && _comments.isNotEmpty
                ? Center(
                    child: PillButton(
                      onPressed: () => setState(() => _showAll = true),
                      label: const Text('댓글 전체 보기'),
                      accent: true,
                    ),
                  )
                : _footer(),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
      ],
    );
  }

  Widget _footer() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Center(
      child: _loading
          ? const LinearProgressIndicator()
          : _failed
          ? PillButton(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: const Text('댓글을 불러오지 못했어요. 다시 시도'),
              accent: true,
            )
          : _next != null
          ? PillButton(
              onPressed: _load,
              label: const Text('댓글 더 보기'),
              accent: true,
            )
          : _comments.isEmpty
          ? Text(switch (_state) {
              CommentState.open => '아직 댓글이 없어요.',
              CommentState.disabled => '댓글이 사용 중지된 영상이에요.',
              CommentState.unsupported => '댓글을 제공하지 않는 영상이에요.',
            })
          : const SizedBox.shrink(),
    ),
  );
}
