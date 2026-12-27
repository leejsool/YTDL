# YTDL 개발 메모

유튜브 음원·영상 다운로더 + 재생기. Flutter 하나로 Windows 와 Android 를 같이 만든다.
기능 설명과 설계 이유(중계 서버, mpv 설정, 음량 처리 등)는 [README.md](README.md) 에 있다. 여기에는 개발할 때 필요한 것만 적는다.

## 빌드·테스트 전에

이 PC 는 사용자 폴더 이름이 한글이라, Flutter·Gradle 명령 전에 **같은 셸에서** 아래를 먼저 실행한다.

```powershell
. C:\myapp\tools\dev-env.ps1
```

## 자주 쓰는 명령

| 목적 | 명령 | 비고 |
|---|---|---|
| 정적 분석 | `flutter analyze` | 경고 0 을 유지한다. `android/`, `windows/`, `build/` 는 제외 |
| 단위·위젯 테스트 | `flutter test` | 약 1분. 네트워크 불필요(가짜 백엔드·픽스처 사용) |
| 통합 테스트(Windows) | `flutter test integration_test/<파일> -d windows` | 실제 유튜브와 네트워크가 필요하다 |
| Android APK | `.\build_android.ps1` / `.\build_android.ps1 -Release` | 릴리스는 arm64 전용 |
| Windows 설치 파일 | `.\tool\build_installer.ps1` | 버전은 `pubspec.yaml` 의 `version:` 에서 읽는다 |

main 에 push 하거나 PR 을 열면 GitHub Actions(`ci.yml`, ubuntu)가 `flutter analyze` 와 `flutter test` 를 돌린다. 커밋 전에 둘 다 로컬에서 통과시켜 둔다.

측정용 테스트(`test/lookup_latency_test.dart`, `test/search_latency_test.dart`)는 평소에는 건너뛴다.
`--dart-define=LOOKUP_BENCH=true` 또는 `SEARCH_BENCH=true` 를 줘야 실행된다.

## 함정

- `flutter test integration_test ... -d windows` 는 `build\windows\...\Debug\ytdl.exe` 를 테스트용 exe 로 **덮어쓴다**.
  그 exe 는 직접 실행해도 창이 뜨지 않는다. 앱을 직접 띄우려면 `flutter build windows` 또는 `flutter run -d windows` 로 다시 빌드한다.
- `AudioPlayer` 는 `dispose()` 를 바로 부르지 말고 `retireAudioPlayer()` 로 버린다. 소스를 여는 일은 `trackPlayerWork()` 로 감싼다(`lib/util/audio_player_life.dart`).
  Windows 플러그인이 로딩·seek 중에 dispose 되면 앱이 접근 위반으로 죽는다. 재현: `integration_test/audio_editor_swap_test.dart`.
- 통합 테스트는 앱 설정(SharedPreferences)을 실제로 쓴다. 마지막 탭(`lastTab`)처럼 앞 실행이 남긴 값이 다음 실행에 영향을 주므로 테스트 시작 때 지운다.
- libmpv 는 빌드할 때 GitHub 에서 받는다. Gradle 이 시간 초과로 실패하면 README 의 "앱에서 바로 보기" 항목대로 `curl -L` 로 미리 받아 둔다.
- Android 쪽 음량 처리(`loudnorm`/`alimiter`, Kotlin + 내장 ffmpeg)는 실기기에서 아직 확인하지 못했다.

## 코드 위치

| 위치 | 내용 |
|---|---|
| `lib/screens/app_shell.dart` | 아래 탭 6개(재생·다운로드·대기열·음원 편집·영상 편집·옵션)와 화면 간 연결 |
| `lib/screens/` | 탭별 화면. `home_page.dart` 가 다운로드 탭, `playback_page.dart` 가 재생 탭(둘 다 상태와 조회 로직을 가진다) |
| `lib/screens/download/`, `lib/screens/playback/` | 위 두 탭의 화면 조각(정보 카드, 저장 옵션, 아래쪽 영역 / 위쪽 검색줄, 시청 영역, 영상 목록·메뉴, 대화상자). 상태는 갖지 않고 값과 콜백만 받는다 |
| `lib/state/` | `ChangeNotifier` 상태: 설정, 대기열, 재생 보관함(즐겨찾기·재생목록·구독·재생이력), 추천, 영상 정보 캐시 |
| `lib/backend/` | `Backend` 추상 클래스와 플랫폼별 구현. yt-dlp·ffmpeg 인자는 `*_args.dart` 에서 두 플랫폼이 공유. 검색 캐시(`search_cache.dart`)와 받아 둔 소리(`audio_cache.dart`)는 플랫폼과 상관없어 따로 두고 `Backend` 가 감싼다 |
| `lib/util/youtube_http.dart` | 유튜브 요청 공통: User-Agent, GET/내부 API POST, 시간·크기 제한, `ytInitialData`·클라이언트 버전 읽기. 유튜브가 바뀌면 여기부터 본다 |
| `lib/util/youtube_search.dart`, `youtube_comments.dart`, `watch_info.dart`, `oembed.dart` | 검색·댓글·시청 정보·간단 정보의 응답 파싱 |
| `lib/util/youtube_player.dart` | 재생할 때 yt-dlp 를 거치지 않고 유튜브에 직접 묻는 조회. 안 되면 `VideoCatalog` 가 yt-dlp 로 넘어간다. 클라이언트 값(`VISIONOS`, 어린이용은 `IOS_PRODUCER`)은 yt-dlp 의 `visionos`·`ios_producer` 정의를 따른다 |
| `lib/util/youtube_hot.dart` | 둘러보기의 인기 영상(게임 인기 급상승, 한국 인기곡, 이번 주 조회수순 검색) 모으기 |
| `lib/util/stream_proxy.dart` | mpv 가 거치는 127.0.0.1 중계 서버 |
| `android/app/src/main/kotlin/.../MainActivity.kt` | Android 플랫폼 채널(youtubedl-android, MediaStore, PiP) |
| `tool/` | 설치 파일 빌드, 아이콘 생성, 엔진 검증 스크립트 |

## 규칙

- 주석, 커밋 메시지, 화면 문구는 한국어로 쓴다. 릴리스 커밋 제목은 `YTDL 1.0.x: 요약` 형식이다.
- 기능을 추가하거나 동작을 바꾸면 README 의 "주요 기능" 도 같이 고친다.
- 유튜브 응답 파싱을 고치면 `test/` 에 실제 응답 형태의 테스트를 함께 추가한다.

## 릴리스

1. `pubspec.yaml` 의 `version:` 을 올린다. Android versionCode 는 `2000+빌드번호` 규칙이므로 `+` 뒤 빌드 번호도 꼭 올린다.
2. `v1.0.x` 태그를 푸시하면 GitHub Actions(`windows-build.yml`)가 테스트를 돌리고 Windows 설치 파일을 만든다.
3. GitHub 릴리스에 `YTDL-<버전>-android-arm64.apk`, `YTDL-<버전>-windows-setup.exe`, `YTDL-<버전>-windows-x64.zip` 을 올린다.
4. 이어서 `gh workflow run releases.yml -R leejsool/DShub` 로 DShub 에 반영한다.
