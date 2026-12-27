# YTDL

유튜브 음원/영상 다운로더 (Windows + Android, Flutter 하나로 통일). 음원은 필요한 구간만 잘라서 저장할 수 있다.

## 주요 기능

- **단추 모양 통일**. 화면의 단추는 모두 가는 테두리와 위아래 그라데이션이 있는 알약 모양이다(`lib/widgets/pill_button.dart`). 다운로드·저장·구독처럼 중요한 단추는 보라색 바탕을 유지한다. 영상 위 조작 단추와 입력칸 안의 작은 아이콘은 그대로 둔다.
- **마지막 탭 복원**. 앱을 다시 열면 마지막으로 사용한 기본 탭에서 시작한다. 첫 실행은 다운로드 탭이며, Android에서 공유로 보낸 링크도 다운로드 탭에서 열린다. 재생이나 다운로드 작업 자체를 자동으로 다시 시작하지는 않는다.
- **새 버전 안내**. 일주일에 한 번, 앱을 켜거나 앱으로 돌아올 때 GitHub 릴리스에 새 버전이 있는지 확인한다(`lib/state/update_reminder.dart`). 있으면 화면 위쪽에 한 줄로 알리고, **업데이트**를 누르면 바뀐 점을 보고 받아서 설치할 수 있다. 닫으면 일주일 뒤에 다시 알린다. 확인에 실패하면 알리지 않고 나중에 다시 확인한다. 옵션 탭의 **업데이트 확인**으로 언제든 직접 확인할 수 있다.
- 음원(MP3/M4A/OPUS) · 영상(MP4) 다운로드, 받기 전에 **구간만** 잘라서 저장
- **유튜브 검색**(다운로드 탭)에서 검색어를 입력하면 썸네일과 길이, 제목, 채널명, 조회수와 업로드 시기가 나온다(`lib/widgets/search_results_panel.dart`). 예를 들어 제목 아래에 **널 위한 문화예술 ▷ 55만 3일 전**처럼 표시한다. 유튜브가 제공하지 않은 항목은 생략하며, 목록의 업로드 시기는 근삿값일 수 있다.
  줄을 누르면 그 영상을 열어 형식·구간·음량을 정해 받고, `음원`/`영상` 버튼은 옵션 탭의 기본 형식으로 바로 대기열에 담는다.
  유튜브 공개 검색 페이지에서 영상 목록을 먼저 읽고, 응답이 늦거나 목록을 읽지 못하면 yt-dlp의 `ytsearch`로 검색한다.
  최근 검색 12개를 최대 5분간 메모리에서 재사용한다. 로그인·API 키가 필요 없으며 생방송은 뺀다.
- **재생 탭**에서 검색어, 영상 링크 또는 유튜브 재생목록 주소를 입력해 시청한다. 기본 보기에서는 영상 아래에 댓글이, 오른쪽에는 따로 스크롤할 수 있는 영상 목록이 표시된다. 좁은 화면에서는 댓글 미리보기 아래에 영상 목록이 이어진다. 영상 링크로 열면 공개 시청 페이지의 관련 영상을 보여 준다. 영상 아래 단추(다운로드로 보내기·즐겨찾기·재생목록에 저장·나중에 볼 영상)는 아이콘만 보이고, 꾹 누르거나 마우스를 올리면 이름이 나온다.
  - 다운로드 탭의 영상 카드, 검색 결과, 재생목록에서 ▶를 누르면 재생 탭으로 이동하고 영상과 함께 원래 검색 결과나 재생목록도 볼 수 있다. 재생 화면이나 영상의 ⋮ 메뉴에서 **다운로드로 보내기**를 누르면 다운로드 탭에서 영상 저장 옵션을 고를 수 있다.
  - 즐겨찾기, 나중에 볼 영상, 직접 만든 재생목록은 기기에 저장한다. 목록에서 순서를 바꾸거나 영상을 빼고, **모두 재생**으로 순서대로 볼 수 있다.
  - **추천**이 재생 탭의 첫 화면이다(`lib/state/recommendations.dart`). 재생이력 전체(최대 200개)와 즐겨찾기, 재생목록, 나중에 볼 영상, 구독으로 취향을 계산한다. 최근에 본 영상일수록 무겁지만 천천히 줄어 오래된 취향도 남고, 여러 번 본 영상은 무겁게, 열자마자 닫은 영상은 가볍게 친다.
    기록 전체에서 채널과 주제가 겹치지 않게 고른 기준 영상 5개의 유튜브 관련 영상과, 되풀이해 본 주제·채널 검색(최대 두 번)을 후보로 모은다. 취향과 맞는 순으로 정렬하되 한 채널이나 한 주제가 몰리지 않게 섞고, 이미 봤거나 저장한 영상은 뺀다. 업로드 시기는 따지지 않는다. **새로고침**을 누르면 기준 영상과 검색어가 바뀐다. 기록이 하나도 없으면 인기 영상을 대신 보여 준다.
    유튜브에는 기준 영상의 ID와 검색어만 보낸다. 기록 자체는 기기에만 있다.
  - **둘러보기**는 내 기록과 상관없이 지금 한국에서 많이 보는 영상을 보여 준다(`lib/util/youtube_hot.dart`). 유튜브의 인기 급상승 페이지가 없어져서, 이번 주에 올라온 영상의 분야별 조회수 상위와 게임 인기 급상승, 유튜브의 "한국 인기곡 Top100" 을 섞는다. 1분 미만 영상은 빼고 한 채널은 두 개까지만 넣는다. 결과는 30분 동안 재사용한다.
  - **재생이력**은 최근에 본 순서로 최대 200개를 기기에 저장한다. **재생이력 → 기록 삭제**로 지울 수 있다. 검색 결과에서는 뒤로 화살표를 눌러 검색하기 전에 보던 목록으로 돌아간다.
  - **채널 보기**. 검색 결과나 영상 아래의 채널 이름을 누르거나 재생 탭 검색창에 채널 주소 또는 `@핸들`을 입력한다. 채널의 공개 동영상을 30개씩 더 볼 수 있다.
  - 검색 결과와 재생 화면은 채널 사진을 표시한다. 사진 주소가 없는 영상은 공개 영상 페이지에서 사진을 찾고, 불러오지 못하면 사람 모양 아이콘을 표시한다.
  - 영상 아래에 공개 **댓글**을 자동으로 불러온다. 제목 줄을 눌러 댓글을 접거나 펼치고, **댓글 더 보기**로 이어서 읽는다. 한 열로 표시될 때는 두 개까지 먼저 보여 주고 **댓글 전체 보기**로 펼친다. 답글과 댓글 작성은 지원하지 않는다. 댓글이 아직 없는 영상, 댓글을 끈 영상, 댓글을 제공하지 않는 영상(실시간 방송 등), 불러오기에 실패한 경우를 서로 다른 문구로 알리며, 실패했을 때만 **다시 시도**가 나온다.
  - Android에서 영상을 재생하면서 홈으로 이동하거나 영상 조작 막대의 **작은 창으로 재생**을 누르면 화면 속 화면(PiP)으로 전환된다. 기기에서 이 기능을 지원하고 YTDL의 화면 속 화면 권한을 허용해야 한다.
  - **구독**. 채널이나 영상에서 구독하면 구독 화면에 채널별 최근 영상이 최대 3개씩 표시된다. 구독 채널은 6개씩 불러오며 채널 이름을 누르면 전체 동영상 목록을 열 수 있다. 구독과 취소는 이 기기에만 적용되며 유튜브 계정과 동기화되지 않는다.
  - **앱에서 바로 보기**(`lib/widgets/stream_player.dart`)
  - **빠른 재생 시작**. 영상을 고르면 앱이 유튜브에 재생 정보를 직접 물어(`lib/util/youtube_player.dart`) yt-dlp 를 기다리지 않고 바로 재생한다. 앱을 막 켜서 엔진이 준비되지 않았어도 된다. 직접 묻는 조회가 안 되는 영상은 yt-dlp 로 조회한다.
    - yt-dlp 의 재생용 조회와 같은 클라이언트(VISIONOS)로 묻는다. 필요한 응답은 요청 하나(0.3초 안팎)에 다 있는데, yt-dlp 는 엔진을 켜고 시청 페이지까지 받느라 몇 초가 걸린다. 처음 한 번은 방문자 값을 받느라 두 번 묻는다.
    - 어린이용 영상은 VISIONOS 에 "볼 수 없음"이라고 답한다. 그러면 `IOS_PRODUCER` 클라이언트에 한 번 더 묻는다(yt-dlp 도 이렇게 넘어간다). H.264 1080p 까지만 있어서 다른 영상에는 쓰지 않는다.
    - 고른 뒤 재생 명령까지: yt-dlp 로 2.2~2.9초, 직접 물으면 0.8~1.0초(앱을 켜고 첫 영상 1.7초). Windows Debug 빌드, 영상 4개. 재 보기: `integration_test/start_sync_test.dart` 의 `LOOKUP=engine`.
      PC 는 여기에 소리 장치를 여는 시간이 더해진다. Realtek 드라이버의 PC 에서 2~5초가 걸리는 것을 봤다(mpv 기록의 `IAudioClient::Initialize`). 앱이 하는 일과는 상관없다.
    - 올린 시각은 이 응답에 없다. 목록에서 고른 영상은 목록의 값을 쓰고, 링크로 연 영상은 댓글을 읽는 시청 페이지에서 뒤늦게 채운다.
  - Android와 Windows 모두 재생·다운로드 탭에서 조회 엔진 하나를 미리 켜 둔다. 재생 탭에서는 재생 중에 새 주소를 받을 때 쓰고, 직접 묻는 조회가 안 되고 있으면 재생용 조회에 쓴다. 앱이 백그라운드에 들어가거나 다른 탭으로 가면 대기 중인 엔진을 닫는다. 영상을 고르기 전에는 이 엔진으로 영상 정보를 요청하지 않는다. 단, 재생목록처럼 저절로 넘어갈 다음 영상은 지금 영상이 끝나기 30초 전에 미리 조회한다.
    - 엔진(yt-dlp)이 답(JSON 한 줄)을 내놓으면 완전히 꺼질 때까지(약 0.8초) 기다리지 않고 바로 쓴다(`lib/backend/info_standby.dart`).
    - 플레이어(mpv, 그림을 그릴 텍스처)는 조회하는 동안 미리 만든다(`PreparedPlayer`). Windows 에서는 그림 크기를 미리 알려 줘서, 첫 장면을 그릴 때 media_kit 과 mpv 가 서로 기다리며 0.2초를 버리지 않게 한다.
  - 재생 탭에서는 이미 조회한 전체 정보가 있으면 그것을 쓴다. 없으면 직접 묻고, 안 되면 yt-dlp의 `visionos` 클라이언트로, 그래도 재생에 필요한 영상·소리가 없으면 일반 조회로 넘어간다. 재생용 결과는 별도로 보관해 다운로드 시 전체 형식 목록을 받을 수 있게 한다.
  유튜브는 이제 영상+소리가 합쳐진 스트림(360p `18`)을 거의 주지 않아서, 조회 때 받은 **소리 없는 영상 스트림**과 **소리 스트림**을
  media_kit(mpv)에 영상 + 바깥 소리 트랙(`audio-add`)으로 같이 열어 맞춰 재생한다. 중계 서버에서 두 연결을 동시에 시작해 먼저 받은 응답을 플레이어에 그대로 넘긴다.
  - mpv 는 유튜브를 직접 읽지 않고 앱 안의 중계 서버(`lib/util/stream_proxy.dart`, 127.0.0.1)를 거친다. 연결 하나로 길게 읽으면
    유튜브가 중간에 끊고, 이어 받는 자리에서 장면이 깨진다(블록 노이즈, 직접 확인). 중계 서버는 4MB 씩(맨 앞은 512KB) 범위로 나눠 요청하고 끊기면 받은 데부터 이어 받는다.
  - 유튜브는 가끔 **앞 1분 안팎까지만 열리는 주소**를 준다(소리는 1MB 남짓). 요청한 범위의 끝이 그 너머면 통째로 403 이라, 처음부터 4MB 를 달라고 하면 하나도 못 받는다. 몰아서 나타나며, 그때는 재는 영상 대부분이 그랬다.
    그래서 처음에는 작게 요청해 바로 재생을 시작하고, 거절되면 열린 데까지 작은 조각으로 마저 받으면서 뒤에서 전체 조회로 새 주소를 받는다.
    형식 번호·크기·만든 시각이 같으면 같은 파일이므로(두 조회의 주소로 받은 내용을 비교해 확인) mpv 와의 연결을 끊지 않고 그 자리부터 새 주소로 이어 보낸다. 화면이 멈추거나 다시 열리지 않는다.
    몇 시간 뒤 주소가 만료됐을 때와, 아직 열리지 않은 뒤쪽으로 건너뛰었을 때도 같다. 새 주소를 받기 전에 받아 둔 만큼을 다 보면 스피너와 함께 알린다.
    확인: `start_sync_test.dart` 의 `LOOKUP=partial`(진짜 영상의 뒷부분만 막는다).
  - 전체 조회가 준 주소는 광고 길이(5초 안팎)만큼 지나야 열릴 때가 있다(yt-dlp 의 `available_at`). 중계 서버는 그때까지의 403 을 거절로 보지 않고 열릴 때까지 다시 확인한다.
  - 중계 서버는 일시적 연결 오류나 403 응답을 받으면 같은 범위를 한 번 더 요청한다. 플레이어는 영상과 소리 트랙이 모두 열려야 재생하며, 소리만 실패하면 영상은 그대로 두고 소리를 다시 연결한다.
    그래도 열리지 않거나 새로 받은 정보에 같은 파일이 없으면 보던 곳부터 다시 연다. 새로 조회하는 것은 1분에 한 번까지다.
    mpv 는 영상 스트림이 끊기면 10초 남짓 다시 연결해 보다가 오류 없이 "영상 끝"으로 보고 소리만 계속 낸다. 그래서 받아 둔 영상을 다 봤으면 소리도 멈추고,
    새 주소를 받아 그 자리부터 맞춰 이어 본다(403 이 아닌 연결 실패로 끊겨도 같다).
    확인: `flutter test integration_test/reopen_sync_test.dart -d windows`(가짜 서버, 네트워크 불필요), 실제 영상의 싱크는 `integration_test/start_sync_test.dart`.
  - Android 는 영상 크기를 알게 되거나 백그라운드에서 돌아올 때 그림을 그릴 화면(Surface)이 바뀐다. 그때 media_kit 이 mpv 의 화면 출력을 껐다 켜면,
    mpv 는 받아 둔 장면 뒤에 영상만 처음부터 다시 이어 붙인다. 그래서 받아 둔 만큼(몇 초~수십 초) 보고 나면 소리는 그대로인데 화면만 처음으로 돌아갔다(다시 보기에서도 되풀이).
    그래서 조회 결과에 있는 영상 크기로 **열기 전에 화면을 미리 만들어** 여는 중에는 바뀌지 않게 한다(다시 읽지 않으니 시작도 늦어지지 않는다).
    그래도 바뀌면(백그라운드에서 돌아올 때 등) 받아 둔 것을 버리고 보던 자리부터 다시 읽는다(`lib/util/video_output_repair.dart`).
    확인: `flutter test integration_test/output_change_test.dart -d windows`(Android 의 동작을 흉내 냄, 네트워크 불필요).
  - 화질: 처음은 폰 720p, 태블릿(화면 짧은 쪽 600dp 이상)·PC 1080p 이고 옵션 탭의 **재생 화질**에서 바꿀 수 있다. 같은 화질이면 H.264 → VP9 순, AV1 은 다른 게 없을 때만(오래된 폰에서 버벅임). 아래 메뉴로 바꾸면 보던 곳부터 이어 본다.
    전체 화면에서는 아래 메뉴가 안 보이므로 조작 막대의 ⚙ 화질 단추로 바꾼다.
  - 폰에서는 영상 **어디를 눌러도** 조작 단추가 나온다(media_kit 의 폰용 조작 막대는 아래쪽과 가장자리를 누르면 반응하지 않아 `touch_video_controls.dart` 에서 직접 그린다). 영상을 손가락으로 **위로 쓸면 전체 화면**이 되고, 아래로 쓸면 화면이 스크롤된다.
    보통 화면과 전체 화면 모두 가운데보다 **오른쪽을 두 번 누르면 +5초, 왼쪽은 -5초** 건너뛴다. 이어서 누르면 5초씩 더 간다. 옆으로 쓸어 건너뛰기는 전체 화면에서만 된다.
  - 영상이 끝나면 화면이 어두워지고 **재생이 끝났어요**와 **다시 보기** 단추가 나온다(전체 화면도 같다). 목록에서 다음 영상으로 자동으로 넘어갈 때는 나오지 않는다.
  - 로딩 표시는 하나만: 여는 중·새 주소 받는 중·받는 중(건너뛴 직후)을 플레이어의 스피너 하나로 보여 주고, 조작 막대(media_kit)의 받는 중 스피너는 보통 화면에서 끈다(전체 화면은 그대로).
  - 넓은 화면의 **영화관 모드**는 전체 화면 단추 옆에서 켠다. 목록을 아래로 내리고 플레이어를 화면 높이에 맞춰 키운다. 같은 플레이어로 이어 보고 다음에도 설정을 기억한다.
  - 진행바로 건너뛰기: 유튜브 영상은 키프레임이 5~6초에 하나라 mpv 는 앞 키프레임부터 누른 자리까지 풀어야 한다(정확한 위치로 이동, `hr-seek`).
    중계 서버가 유튜브에서 온 5KB 남짓한 조각마다 mpv 가 받아 갈 때까지 기다리던 것을 1MB 마다로 바꿔(전송 초당 3MB → 10MB 안팎)
    그 사이 장면은 버려도 되게(`hr-seek-framedrop`) 해서, 받아 두지 않은 곳으로 건너뛰기가 0.9~1.1초에서 0.3~0.5초로 줄었다.
    재 보기: `flutter test integration_test/seek_speed_test.dart -d windows` (`--dart-define=VARIANTS=,hwdec=no` 처럼 mpv 설정을 바꿔 비교).
  - 조금씩 건너뛰기(두 번 누르기 ±5초, PC 화살표 키 ±5초, J·I ±10초): 바로 옆(건너뛰는 거리의 30%, 많아도 1.5초 안)에 키프레임이 있으면 그 자리로 맞춘다(`lib/util/keyframes.dart`).
    받아 둔 구간이라도 걸리는 시간은 앞 키프레임부터 푸는 시간이라, 키프레임에서 시작하면 0.1초면 된다. 그래서 5초가 3.5~6.5초가 될 수 있다. 가까운 키프레임이 없으면 정확한 자리로 간다.
    키프레임 시각은 중계 서버가 mp4 앞부분의 시각표(`sidx`)를 지나보내며 읽는다(webm 은 없어서 늘 정확한 자리로 간다). 진행바로 고른 위치는 맞추지 않는다.
    기다리는 시간이 0.4초를 넘을 때만 스피너를 보여 준다.
    재 보기: `flutter test integration_test/short_seek_test.dart -d windows`(고른 뒤 재생까지, 두 번 누르기, 화살표).
  - 스트림 주소는 몇 시간 뒤 만료되므로, 조회한 지 30분이 지난 영상은 ▶ 를 누를 때 다시 조회한다. 다른 탭으로 가면 멈춘다.
  - 빌드할 때 libmpv 를 GitHub 에서 받는다: Windows 는 CMake 가 `mpv-dev-x86_64-20230924-git-652a1dd.7z`(8.8MB) + `ANGLE.7z`(5MB),
    Android 는 Gradle 이 `libmpv-android-video-build` v1.1.7 jar 4개(약 24MB)를 `build\media_kit_libs_android_video\v1.1.7` 에 받는다.
    Gradle(Java) 이 GitHub 연결 시간 초과로 실패하면 같은 주소를 `curl -L` 로 그 폴더에 받아 두면 된다(MD5 가 맞으면 다시 받지 않는다. `flutter clean` 하면 지워진다).
    앱 크기: Windows 약 +48MB(`libmpv-2.dll` 30MB + ANGLE·Vulkan 보조 DLL), Android arm64 약 +13MB(`libmpv.so` 12MB).
  - 검증: `flutter test integration_test/stream_player_test.dart -d windows` (진짜 조회 → 재생 시작·소리 풀림·끊김 없음·5분으로 건너뛰기·화질 바꾸기,
    그리고 앱 화면에서 정보가 오기 전에 ▶ 누르기·다른 탭에서 멈춤·닫기, 영화관 모드·전체 화면에서 화질 바꾸기). `--dart-define=PLAY_SECONDS=45` 로 길게 볼 수 있다.
    중계 서버는 `flutter test test/stream_proxy_test.dart`(응답마다 1.5MB 에서 끊는 가짜 서버로 바이트 단위 비교).
- 화질·형식 버튼마다 **예상 용량** 표시(`lib/util/size_estimate.dart`; yt-dlp 가 실제로 고르는 포맷과 같은 규칙으로 계산, 구간을 켜면 비율만큼 줄여서 표시)
- **음량 조절**(소리가 작은 음원용): 다운로드 탭(음원)과 편집 탭 둘 다에서 `그대로 / 직접 조절(-30~+20 dB) / 자동으로 키우기(기본 -14 LUFS, 옵션 탭에서 -24~-8 로 조절)` 선택
  (`lib/widgets/gain_selector.dart`, 인자는 `lib/backend/gain_args.dart` 한 곳에서 만들어 Windows·Android 가 공유).
  - 키울 때는 `alimiter` 로 최대치를 막아 찌그러지지(클리핑) 않게 한다.
  - 음량을 바꾸면 **다시 인코딩**한다(`-c copy` 불가). 안 바꾸면 예전처럼 복사라 음질 손실이 없다.
  - 다운로드 때는 yt-dlp 에 필터를 넘기지 않고 **받은 뒤 ffmpeg 로 따로 처리**한다. yt-dlp 는 이미 목표 형식(예: m4a→m4a)이면
    변환 단계를 건너뛰어 `--postprocessor-args` 의 `-af` 가 조용히 무시되기 때문(직접 확인함).
  - 파일 이름에 `(vol +6dB)` / `(vol auto)` 가 붙는다(`... (vol +6dB) (cut 0m05s-0m12s).mp3`). 편집 탭에서 구간을 안 자르고 음량만 바꿔 저장도 가능.
  - 편집 탭 미리듣기는 파일 그대로의 소리다(플레이어 볼륨은 100%가 한계라 키운 소리를 미리 들을 수 없음). 저장한 새 파일을 열어 확인한다.
- 아래쪽 탭이 여섯 개: **재생** / **다운로드** / **대기열** / **음원 편집** / **영상 편집** / **옵션**(`lib/screens/app_shell.dart`)
- **영상 편집 탭**(`lib/screens/video_edit_page.dart`, `lib/widgets/video_editor.dart`): 영상을 보면서 구간을 골라 새 파일로 저장. 저장 방식은 `빠르게`(복사, 무손실, 시작이 키프레임 단위)와 `정확하게`(다시 인코딩, 항상 mp4). 영상을 받으면 다운로드 탭에 "영상 편집하기" 버튼이 생긴다. 재생은 `video_player`(Windows 는 `video_player_win`).
- **옵션 탭**(`lib/screens/options_page.dart`, `lib/state/settings.dart`): 저장 폴더(Windows 는 폴더 선택, Android 는 Music/Movies 안의 폴더 이름), 기본 음원 형식, 기본 영상 화질, 재생 화질(처음 화질: 자동/1080p/720p/480p/360p), 영상 자르기 기본 저장 방식(빠르게/정확하게), 자동 음량 수준.
- **구간 미리보기**(다운로드 탭): 소리 전체를 한 번 받아 두고(조회 때 알아 둔 주소를 10MB 씩 나눠 받음. 한 줄로 읽으면 유튜브가 속도를 실시간으로 묶는다) 구간 자르기·음량 입히기는 기기 안에서 wav 로 한다(`lib/util/preview_renderer.dart`).
- **구간 슬라이더**(`lib/widgets/trim_selector.dart` 의 `ZoomRangeSlider`): 손잡이를 놓으면 그 주변으로 확대되고 아래에 스크롤 막대가 생긴다. 돋보기 +/- 버튼 포함. 음원·영상 편집이 같이 쓴다.
- **편집 탭**(`lib/screens/edit_page.dart`, `lib/widgets/audio_editor.dart`): 컴퓨터·폰에 있는 아무 음원(MP3, M4A, AAC, FLAC, WAV, OGG, OPUS, WMA)이나
  방금 받은 음원을 열어 듣고, 구간을 잘라 새 파일로 저장한다.
  - 파일 여는 법: "음원 파일 선택", 최근 파일 목록(앱을 껐다 켜도 유지), 다운로드 탭의 "편집하기" 버튼
  - 재생/일시정지, 위치 이동, 구간을 슬라이더·시간 입력(0.1초 단위)·"여기부터/여기까지"로 고르기
  - 선택 구간 / 시작 부분 / 끝 부분 듣기(구간 끝에서 자동 정지)
  - "새 파일로 저장": 재인코딩 없이 복사(`-c copy`)라 음질 손실이 없고 원본 파일은 그대로 둔다. 새 파일이 다시 편집 대상이 되어 계속 더 자를 수 있다
  - 저장 위치: Windows 는 **원본 파일과 같은 폴더**, Android 는 `Music/YTDL`
  - 유튜브에서 받은 파일은 "원본 영상 기준 0:05.0 ~ 0:12.0"처럼 원본 시각을 보여 주고, 이름도 `Title (cut 0m07.5s-0m09.5s).mp3` 로 원본 기준 시각을 쓴다.
    이 이름의 파일을 다시 열면 원본 기준 구간을 이어받는다. 이름에 정보가 없는 일반 파일은 파일 안의 시각만 보여 준다(처음 자른 뒤부터 "원본 파일" 기준을 함께 표시)
- Android: 유튜브 앱 "공유" → YTDL 로 링크 전달

## 구조

| 위치 | 역할 |
|---|---|
| `lib/screens`, `lib/widgets` | 공통 UI. 다운로드 탭(`home_page.dart`: 검색·링크 조회 → 음원/영상 선택 → 구간 선택 → 다운로드), 재생 탭(`playback_page.dart`), 대기열·편집·옵션 탭 |
| `lib/state` | 화면이 함께 쓰는 상태(`ChangeNotifier`): 설정, 다운로드 대기열, 재생 보관함(즐겨찾기·재생목록·구독·재생이력), 추천, 영상 정보 캐시 |
| `lib/util` | 유튜브 공개 페이지 요청·파싱(`youtube_search.dart`, `youtube_comments.dart`, `watch_info.dart`), 재생 중계 서버(`stream_proxy.dart`), 미리듣기·용량 계산 등 |
| `lib/backend/ytdlp_args.dart` | 두 플랫폼이 똑같이 쓰는 yt-dlp 인자 생성 + 진행률 해석 |
| `lib/backend/desktop_backend.dart` | Windows: `%LOCALAPPDATA%\YTDL\bin` 의 yt-dlp / ffmpeg / deno 를 직접 실행. 첫 실행 때 자동으로 내려받고 하루 한 번 yt-dlp 업데이트 |
| `lib/backend/android_backend.dart` + `android/.../MainActivity.kt` | Android: youtubedl-android(yt-dlp+python+ffmpeg 내장)를 플랫폼 채널로 호출. 결과는 MediaStore 로 `Music/YTDL`, `Movies/YTDL` 에 저장(권한 불필요). 이미 받은 파일을 다시 자를 때는 내장 `libffmpeg.so` 를 직접 실행(`LD_LIBRARY_PATH` 에 `ffmpeg/usr/lib`, `python/usr/lib`, 앱 네이티브 폴더 지정) |
| `test/` | 단위·위젯 테스트(네트워크 불필요. 예상 용량은 실제 yt-dlp 응답 `test/fixtures` 와 대조, 화면 흐름은 가짜 백엔드로 확인) |
| `integration_test/` | 실제 유튜브·실제 앱 창으로 확인하는 테스트(네트워크 필요, `-d windows`) |
| `tool/engine_check.dart` | 앱이 쓰는 인자로 실제 다운로드·자르기를 검증하는 스크립트 |

## 빌드

```powershell
.\build_android.ps1            # 디버그 APK -> build\app\outputs\flutter-apk\app-debug.apk
.\build_android.ps1 -Release   # 릴리스 APK (arm64 전용)
flutter build windows          # Visual Studio(C++ 데스크톱 워크로드) 설치 필요
.\tool\build_installer.ps1     # Windows 설치 파일 -> build\installer\YTDL-<버전>-windows-setup.exe (Inno Setup 6 필요, installer\ytdl.iss)
```

`build_android.ps1` 은 한글 사용자 폴더 때문에 생기는 Gradle/ninja 오류를 피하려고
`TEMP`/`TMP`(→ `C:\myapp\tmp`)와 `PUB_CACHE`(→ `C:\myapp\tools\pub-cache`)를 이 프로세스에서만 ASCII 경로로 지정한다.

## Android 폰에 설치

폰에서 개발자 옵션 → USB 디버깅을 켜고 PC에 연결한 뒤:

```powershell
.\build_android.ps1
C:\android\sdk\platform-tools\adb.exe install -r build\app\outputs\flutter-apk\app-debug.apk
```

받은 파일은 폰의 `Music/YTDL`(음원), `Movies/YTDL`(영상)에 저장된다. 유튜브 앱에서 "공유 → YTDL" 로 링크를 바로 보낼 수 있다.
디버그 APK 는 크다(약 235MB). 배포용은 `.\build_android.ps1 -Release` 로 만든다(arm64 전용).

## Windows 앱 자동 테스트

실제 앱을 띄워 첫 실행(도구 내려받기) → 링크 조회 → MP3 구간 자르기 → 영상 다운로드까지 확인한다. 인터넷이 필요하다.

```powershell
. C:\myapp\tools\dev-env.ps1     # 한글 사용자 폴더 우회(필요한 PC에서만 동작)
flutter test integration_test/windows_flow_test.dart -d windows
```

> **주의:** 통합 테스트는 `build\windows\...\Debug\ytdl.exe` 를 **테스트용 exe 로 덮어쓴다**.
> 이 exe 를 직접 실행하면 테스트 지휘자를 기다리느라 창이 뜨지 않는다(프로세스만 떠 있음).
> 테스트 뒤에 앱을 직접 실행하려면 `flutter build windows` 또는 `flutter run -d windows` 로 다시 빌드할 것.

## 아이콘 바꾸기

```powershell
.\tool\make_icon.ps1                 # assets\icon 에 원본 PNG 생성 (디자인은 이 스크립트 안)
dart run flutter_launcher_icons      # Android / Windows 아이콘 적용
```

## 음량 조절 자동 검증

```powershell
flutter test test/gain_test.dart                          # 인자·이름 + 실제 ffmpeg 로 +12dB/자동/클리핑 확인(네트워크 불필요)
flutter test integration_test/gain_backend_test.dart      # 진짜 DesktopBackend 로 다운로드·자르기 + 음량(네트워크 필요, 창 안 띄움)
```

> `windows_flow_test.dart` 가 3번 중 1번꼴로 실패하던 원인은 앱이 실제로 죽는 문제였다. 편집기에서 파일을 연 직후(로딩·seek 중) 다른 파일을 열면
> `audioplayers_windows_plugin.dll` 이 이미 지운 플레이어를 건드려 접근 위반으로 죽었다. 지금은 플레이어를 바로 dispose 하지 않고
> 하던 일이 끝나길 기다렸다가 버린다(`lib/util/audio_player_life.dart`). 재현 테스트: `integration_test/audio_editor_swap_test.dart`(네트워크 불필요).
> Android 쪽(Kotlin + 내장 ffmpeg 의 `loudnorm`/`alimiter`/인코더)은 실기기에서 아직 확인하지 못했다.

## 재생 지연(첫 재생이 버벅이는지) 측정

```powershell
flutter test integration_test/audio_latency_test.dart  -d windows   # 플레이어 자체: 갓 로드 vs 두 번째 재생
flutter test integration_test/editor_latency_test.dart -d windows   # 편집기 화면에서 ▶ 눌렀을 때
# 소리 없이 먼저 한 번 돌려 두는 "준비운동"은 기본 꺼짐(Windows 에서 효과 없음). 켜 보려면 --dart-define=PRIME=true
```

Android 는 샘플 mp3 를 `adb push latency_sample.mp3 /sdcard/Android/data/com.ytdl.ytdl/files/latency_sample.mp3` 로 넣고 `-d <기기>` 로 돌린다.

## 엔진 검증

```powershell
dart run tool/engine_check.dart C:\myapp\tools\ytdlp C:\myapp\tmp\engine_out "https://www.youtube.com/watch?v=jNQXAC9IVRw"
```

## 참고

- 유튜브가 바뀌어 다운로드가 실패하면 앱 상단의 업데이트 버튼(엔진 업데이트)을 누른다.
- 본인이 권리를 가진 콘텐츠 또는 다운로드가 허용된 콘텐츠에만 사용할 것. 유튜브 약관은 허가 없는 다운로드를 금지한다.

## 라이선스

GPL-3.0 ([LICENSE](LICENSE)). Android 판이 내장하는 youtubedl-android 가 GPL-3.0 이라 같은 라이선스를 쓴다.

## Code signing policy

Free code signing provided by [SignPath.io](https://signpath.io), certificate by [SignPath Foundation](https://signpath.org). 자세한 내용은 [CODE_SIGNING_POLICY.md](CODE_SIGNING_POLICY.md).
