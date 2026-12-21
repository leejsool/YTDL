import 'package:flutter/material.dart';

import '../../models.dart';
import '../../util/time_format.dart';
import '../../widgets/loading_stripes.dart';
import '../../widgets/video_metadata.dart';

/// 조회한 영상의 썸네일·제목·채널 카드. 넓은 화면은 썸네일을 위에, 좁은 화면은 왼쪽에 작게 둔다.
class MediaInfoCard extends StatelessWidget {
  const MediaInfoCard({
    super.key,
    required this.info,
    required this.entry,
    required this.wide,
    this.loading = false,
    required this.onPlay,
    required this.onChannel,
  });

  final MediaInfo info;

  /// 채널 이름·조회수 등 목록과 같은 형태의 정보(검색 결과에서 왔으면 그 값을 쓴다).
  final PlaylistEntry entry;
  final bool wide;

  /// 아직 상세 정보를 받는 중이다(썸네일 자리에 로딩 무늬, 재생 단추는 일단 보인다).
  final bool loading;
  final VoidCallback onPlay;
  final VoidCallback onChannel;

  @override
  Widget build(BuildContext context) {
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
                    onTap: onPlay,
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
          const SizedBox(height: 4),
          VideoMetadata(video: entry, onChannel: onChannel),
        ],
      ),
    );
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
}
