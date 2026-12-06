# 텔레메트리 (Firebase)

iPad 앱은 Firebase로 네 가지 필수 텔레메트리를 보냅니다. 코드는 `frontend/IPadApp/IPadApp/Services/Telemetry.swift`와 `Core/Instrumentation.swift`에 있습니다.

핵심 기능과 콘텐츠를 평가하기 위한 확장 설계(서버 학습 리포트 포함)는 [TELEMETRY-DESIGN.md](TELEMETRY-DESIGN.md)에 있습니다.

| 항목 | Firebase 제품 | 앱이 보내는 것 | 콘솔에서 보는 곳 |
|---|---|---|---|
| ANR | Analytics, Crashlytics | 포그라운드에서 메인 스레드가 2초 이상 응답하지 않으면 `app_hang` 이벤트(`duration_ms`, `severity`, `screen`)와 Crashlytics non-fatal(`AppHang`, 2초 이상은 코드 2000, 5초 이상은 코드 5000) | Analytics 이벤트 `app_hang`, Crashlytics의 비심각(non-fatal) 문제 |
| Crash Report | Crashlytics | 비정상 종료 스택, 기기와 OS 정보, 마지막 화면(`screen` 키) | Crashlytics 대시보드 |
| Feature Usage | Analytics | 화면 전환 `screen_view`와 기능 이벤트(아래 표) | Analytics의 이벤트, 페이지 및 화면 보고서 |
| Response Time | Performance Monitoring | 모든 API 요청의 응답 시간, 상태 코드, 크기. 맞춤 트레이스 `question_prepare`, `grading_wait` | Performance의 네트워크 요청, 맞춤 트레이스 |

- **ANR 판정**: Android의 ANR과 같은 기준으로, 앱이 화면에 있을 때 메인 스레드가 2초 이상 멈춘 경우를 셉니다. 백그라운드에 있던 시간과 Xcode 디버거가 붙어 있는 동안은 세지 않습니다.
- **ANR률**: 그날 앱을 쓴 사용자 중 `app_hang`을 1번 이상 겪은 사용자의 비율입니다. 목표는 1% 미만입니다.
- **보내지 않는 것**: 아이디, 표시 이름, 비밀번호, 답안, 필기, 요청 URL의 쿼리 문자열. URL 안의 UUID와 해시는 `:id`로 바꿔서 보냅니다. 광고 식별자(IDFA)를 수집하지 않는 `FirebaseAnalyticsCore`를 씁니다.
- `GoogleService-Info.plist`가 없는 빌드(CI 등)와 테스트 실행 중에는 아무것도 보내지 않습니다.
- **동의**: 계정의 선택 동의 `telemetry`(`me/consents/`)에 동의한 경우에만 Analytics, Crashlytics, Performance를 켭니다. Info.plist에서 셋 다 꺼진 채로 시작하고, 동의 여부를 모르면(로그아웃, 오프라인, 계정 전환) 켜지 않습니다. 설정의 "선택 정보 수집"으로 철회하면 바로 끄고 보내지 않은 Crashlytics 보고서를 지웁니다. 같은 동의가 서버의 `client_stats`와 미니게임 기록에도 적용됩니다([TELEMETRY-DESIGN.md 5](TELEMETRY-DESIGN.md#5-개인정보와-동의)).
- **사용자 속성**: `build_channel`(debug, alpha, beta, release), `practice_level`(마지막으로 고른 연습 레벨 1–9), `rating_bucket`(시험 레이팅의 정수 부분). 리포트에서 `build_channel = debug`를 빼면 팀의 개발용 사용이 빠집니다. `build_channel`은 빌드 설정 `SORI_BUILD_CHANNEL`에서 오고, CI가 만드는 설치용 IPA는 `alpha`입니다. 베타 배포 때는 `.github/workflows/ci.yml`의 값을 `beta`로 바꿉니다.
- **빌드 번호**: CI 설치용 IPA는 `CFBundleVersion`에 GitHub Actions 실행 번호를 씁니다. Crashlytics와 Analytics에서 빌드별로 나눠 볼 수 있습니다. 로컬 빌드는 1입니다.

## 기능 이벤트

| 이벤트 | 시점 | 매개변수 |
|---|---|---|
| `screen_view` | 화면이 바뀔 때 | `screen_name`(main, home, practiceLevels, classical, dailyTraining, minigames, exam, result, settings 등) |
| `practice_start`, `exam_start` | 연습과 시험을 시작할 때 | `screen` |
| `answer_submit` | 답안을 제출할 때 | `mode`(practice, exam) |
| `exam_exit` | 제출하지 않고 시험·연습 화면을 떠날 때 | `mode`, `progress_index`(0–12, 들은 구간), `level`(연습 레벨, 클래식은 0) |
| `submit_failed` | 제출이 실패할 때 | `mode`, `step`(reconcile, save, upload, submit, result), `code` |
| `result_view` | 결과 화면을 떠날 때 | `mode`, `feedback_opened`, `annotation_opened`(0/1), `replay_count`, `duration_s` |
| `exam_offer` | 추천 시험 3개를 보여 줄 때, 고를 때, 고르지 않고 떠날 때 | `action`(shown, accepted, declined), 고를 때 `category`(easy, matched, challenge) |
| `level_test_stage` | 레벨 테스트 단계를 시작·제출할 때, 테스트를 끝내거나 건너뛸 때 | `stage`, `action`(start, finish, complete, skip) |
| `minigame_start` | 미니게임에 들어갈 때 | `game`(echoDragon, memoryRun, rhythmPuzzle), `source`(stairs, daily) |
| `minigame_end` | 미니게임 한 문제(Echo Dragon은 한 스테이지)가 끝날 때 | `game`, `source`, `level`, `outcome`(clear, fail, quit, technical_error), `duration_s` |
| `drill_stage_clear` | 계단 스테이지를 처음 깰 때 | `stage`, `game` |
| `daily_item_complete` | Daily 항목을 끝낼 때 | `kind`(memoryRun, rhythmPuzzle, practice), `position`(1–4) |
| `daily_set_complete` | 그날 세트를 다 끝냈을 때 | `streak` |
| `error_shown` | 오류 안내를 띄울 때 | `code`(서버 오류 코드 또는 storage, transport, offline 같은 분류) |
| `login`, `sign_up` | 로그인과 회원가입에 성공할 때 | `method`=password |
| `app_hang` | ANR이 끝났을 때 | `duration_ms`, `severity`(hang, severe), `screen` |

`code` 매개변수에는 오류 메시지 원문을 넣지 않습니다. AI 피드백 별점과 채점 재요청은 서버(`AIFeedbackRating`, `GradingJob`)에 문제·버전과 함께 남으므로 Firebase 이벤트로 보내지 않습니다.

## 처음 설정 (Firebase 콘솔에서 직접)

1. [Firebase 콘솔](https://console.firebase.google.com)에서 프로젝트를 만듭니다. "Google 애널리틱스 사용"을 켭니다.
2. 프로젝트에 **iOS 앱**을 추가합니다.
   - Apple 번들 ID: `org.snuhcs.team13.ipadapp`
   - 내려받은 `GoogleService-Info.plist`를 `frontend/IPadApp/IPadApp/GoogleService-Info.plist`에 둡니다. Xcode가 폴더를 자동으로 읽어서 앱에 포함합니다. 이 파일은 `.gitignore`에 들어 있어 커밋되지 않습니다. 팀원에게는 비공개 채널로 전달합니다.
   - 콘솔의 "SDK 추가"와 "초기화 코드 추가" 단계는 이미 코드에 반영되어 있으니 건너뜁니다.
3. 왼쪽 메뉴에서 **Crashlytics**와 **Performance**를 한 번씩 열고, "시작하기" 버튼이 있으면 누릅니다.
4. 매개변수별로 나눠 보려면 Analytics → 관리 → 맞춤 정의에서 등록합니다.
   - 이벤트 범위 맞춤 측정기준: `game`, `source`, `mode`, `screen`, `severity`, `outcome`, `level`, `step`, `code`, `action`, `category`, `kind`
   - 맞춤 측정항목: `duration_ms`(밀리초), `duration_s`(초), `progress_index`, `replay_count`, `feedback_opened`, `annotation_opened`, `stage`, `position`, `streak`
   - 사용자 범위 맞춤 측정기준: `build_channel`, `practice_level`, `rating_bucket`
   - GA4 한도는 이벤트 범위 맞춤 측정기준 50개, 사용자 속성 25개입니다.
5. 프로젝트 설정 → 사용자 및 권한에서 팀원을 추가합니다.
6. **경보**: 프로젝트 설정의 알림(Alerts)에서 Crashlytics 알림을 켭니다. 새 치명적 문제, 새 비치명적 문제, 회귀 문제, 급증(velocity) 문제를 모두 켭니다. 알림은 각 팀원이 자기 계정에서 켜야 이메일을 받습니다. 콘솔 메뉴 이름은 바뀔 수 있습니다. 서버 경보는 [deploy/README.md](../deploy/README.md#경보와-킬-스위치)를 봅니다.

## 동작 확인

1. plist를 넣고 Xcode에서 iPad에 설치합니다([IPAD-SETUP.md](IPAD-SETUP.md)).
2. **실시간 이벤트 확인**: Xcode의 Product → Scheme → Edit Scheme → Run → Arguments Passed On Launch에 `-FIRDebugEnabled`를 추가하고 실행합니다. 콘솔의 Analytics → DebugView에 `screen_view`, `minigame_start` 같은 이벤트가 바로 보입니다. 일반 보고서에는 최대 하루 늦게 반영됩니다.
3. **크래시와 ANR**: Xcode 디버거가 붙어 있으면 크래시와 멈춤이 전송되지 않습니다.
   1. Xcode에서 실행한 뒤 Xcode의 Stop 버튼으로 디버거를 끊습니다.
   2. iPad 홈 화면에서 앱을 직접 엽니다.
   3. 설정의 "선택 정보 수집"이 켜져 있는지 확인하고, "개발 도구"에서 **3초 멈춤 테스트**를 누릅니다. Debug 빌드에서 개발 도구가 켜져 있고 plist가 있을 때만 보입니다.
   4. 이어서 **강제 종료 테스트**를 누릅니다.
   5. 앱을 다시 엽니다. Crashlytics는 다음 실행 때 보고서를 보냅니다. 몇 분 뒤 Crashlytics에 크래시 1건과 `AppHang` non-fatal 1건이 보입니다.
4. **응답 시간**: 문제를 하나 풀고 제출합니다. 몇 시간 안에 Performance의 네트워크 요청 탭에 `/api/v1/...` URL 패턴이 보이고, 맞춤 트레이스 탭에 `question_prepare`와 `grading_wait`가 보입니다.

## 지표 보는 법

- **ANR률**: Analytics → 보고서 → 이벤트에서 `app_hang`의 "총 사용자"를 같은 기간의 "활성 사용자"로 나눕니다. 탐색(자유 형식)에서 이벤트 이름 필터 `app_hang`과 측정항목 "활성 사용자"로 일별 표를 만들어 두면 편합니다. 1%를 넘으면 Crashlytics의 `AppHang` 문제에서 `screen` 키로 어느 화면인지 확인합니다.
- **크래시**: Crashlytics의 "비정상 종료 없는 사용자" 비율과 문제 목록을 봅니다.
- **기능 사용 횟수**: Analytics의 이벤트 보고서(이벤트 수, 사용자 수)와 페이지 및 화면 보고서를 봅니다.
- **응답 시간**: Performance → 대시보드 → 네트워크 요청에서 URL 패턴별 응답 시간(중앙값, 90번째 백분위), 성공률, 크기를 봅니다. 맞춤 트레이스의 `grading_wait`는 `outcome` 속성(completed, failed, needs_review)으로 나눠 볼 수 있습니다.

## 주의

- Debug 빌드도 dSYM을 만들고, plist가 있는 기기 빌드는 Crashlytics에 dSYM을 자동으로 올립니다(빌드 단계 "Upload Crashlytics symbols"). 시뮬레이터 빌드와 plist가 없는 빌드는 업로드를 건너뜁니다.
- Firebase iOS SDK 13은 Xcode 26.2 이상이 필요합니다.
- 서버 쪽 지표(AI 채점 비용, 서버 처리 시간)는 Firebase 범위 밖입니다.
