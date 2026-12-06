# solfège — iPad 청음 연습

선율을 듣고 Apple Pencil로 오선에 받아 적는 **청음(멜로디 받아쓰기)** 연습 앱입니다. 음악 입시·임용 시험의 청음 형식(음계 → 예비박 → 8마디 선율을 구간별로 재생, 구간 사이 필기 시간)을 그대로 재현합니다.

현재 배포 빌드는 **TestFlight 0.1.0 (1)** 이며, 2026-12-07 ~ 12-13 무료 베타에 사용합니다. 앱은 기본으로 팀 서버 `https://team13.swpp-2026-a.snu.ac.kr/api/v1/`에 연결합니다.

## 주요 기능

- **Practice** — 클래식을 제외한 1,937문제 중 Practice 전용 1,550문제를 Level 1~9로 제공합니다. 조성·박자 필터, 난이도/문제번호 정렬, 완료 문제 표시를 지원하고 문제는 "Level 2-1"처럼 레벨 안 번호로 표시합니다. 풀이 후 정답 악보와 비교하며 마디를 다시 듣고 틀린 마디를 직접 표시합니다. 채점 전에 직접 나가면 그 연습은 폐기되고, 앱이 백그라운드로 가거나 종료된 경우에는 다음 실행에 이어서 엽니다. [Practice 난이도 v2](docs/PRACTICE-DIFFICULTY-V2.txt), [레벨 안내](docs/PRACTICE-LEVELS.md)
- **클래식 선율** — 작곡가를 고른 뒤 Practice와 같은 문제은행 화면에서 34문제를 풉니다. 난이도는 실제 재생 템포를 반영합니다. [클래식 안내](docs/CLASSICAL-EXAMS.md)
- **Exam** — 계정의 첫 Exam은 **레벨 테스트**로 시작 레이팅을 정합니다. 이후에는 레이팅에 맞춘 도전·적정·쉬운 문제 3개 중 하나를 골라 387문제 Exam 전용 풀에서 응시하고, 서버의 AI가 점수·음정/리듬 추정·한국어 코칭을 돌려줍니다. 틀린 음은 정답 악보에 빨갛게 표시되고 레이팅 변화가 보입니다. 결과를 확인하기 전에는 다음 시험 대신 그 결과를 먼저 보여 줍니다. AI 채점은 별도의 정보 제공 동의 후에 이용할 수 있습니다. [레벨 테스트](docs/LEVEL-TEST-V1.txt), [Exam 레이팅](docs/EXAM-RATING-V1.txt), [시험 진행 제어](docs/EXAM-CONTROLS.md)
- **Minigames** — 30칸 건반 계단에서 세 미니게임을 고정 스테이지로 풉니다. 메모리 런(선율을 건반으로 복원, 4문제), 리듬 퍼즐(들은 리듬을 악보 조각으로 조합, 5문제), Echo Dragon(음정 듣고 답하기, 10문제·하트 3개). 각 게임은 계정마다 처음 한 번 오버레이 튜토리얼을 보여 줍니다. [스테이지 구성](docs/DRILL-STAGE-SETS.md), [멜로디 런](docs/MELODY-RUN.md), [리듬 퍼즐](docs/RHYTHM-PUZZLE.md), [Echo Dragon](docs/ECHO-DRAGON.md), [튜토리얼](docs/TUTORIAL-OVERLAYS.md)
- **Daily Training** — 매일 미니게임 2세트와 Practice 2문제를 제공하고, 모두 끝낸 날의 연속 일수(streak)를 보여 줍니다. 미니게임은 계단에 쓰이지 않은 문제로만 구성합니다.
- **필기** — 기본은 Apple Pencil 전용(손바닥이 닿아도 그려지지 않음)이며, 필기 도구 줄의 **손가락으로 쓰기**를 켜면 손가락으로도 쓸 수 있습니다. 이 선택은 기기에 저장됩니다.
- **계정·설정** — 아이디·비밀번호 가입 시 필수(만 14세 이상, 이용약관, 개인정보 수집·이용)·선택(앱 이용·오류 분석) 동의를 받습니다. 선택 동의를 한 계정만 Firebase 분석·오류 보고를 켭니다. 설정에서 악기 음색, 메뉴 건반 소리, 선택 정보 수집, 문의하기, 미니게임 계단 초기화, 로그아웃·계정 삭제를 다룹니다. [온보딩](docs/ONBOARDING.md), [텔레메트리](docs/TELEMETRY.md)

## 구성

    iPad SwiftUI/PencilKit ──HTTPS──▶ 학교 프록시 ─▶ nginx ─▶ Django REST API (gunicorn)
                                                              │      └─ PostgreSQL + 답안 파일
                                                              └─ 채점 워커 ─▶ OpenRouter AI

- 서버는 학교 팀 서버 A에서 Docker Compose(`compose.yaml` + `compose.prod.yaml`)로 실행합니다. [배포 절차](deploy/README.md)
- 문제은행·MusicXML·난이도·미니게임 카탈로그 등 전체 콘텐츠는 서버(`backend/content`)가 원본이며, 앱은 버전과 해시를 검증해 받아 제한된 캐시에 둡니다. 설치용 앱에는 UI 자원과 작은 오프라인 샘플팩만 들어갑니다. [콘텐츠 배포](docs/CONTENT-DELIVERY.md)
- API 계약은 v0.17.0입니다. [API 계약](docs/solfege-api/API-CONTRACT.md), [OpenAPI](docs/solfege-api/openapi.json)

## 문서

설계·요구사항·테스트 문서는 [GitHub Wiki](https://github.com/snuhcs-course/swpp-2026-project-team-13/wiki)에 있습니다.

- 베타 준비·TestFlight 빌드: [docs/BETA-READINESS.md](docs/BETA-READINESS.md)
- 서버 배포·운영: [deploy/README.md](deploy/README.md)
- 2026-12-02 베타 피드백 반영: [앱](docs/BETA-FEEDBACK-2026-12-02.md), [서버](docs/SERVER-FEEDBACK-2026-12-02.md)
- 텔레메트리 설계: [docs/TELEMETRY-DESIGN.md](docs/TELEMETRY-DESIGN.md)
- 오디오 수명 관리: [docs/AUDIO-LIFECYCLE.md](docs/AUDIO-LIFECYCLE.md)
- 악보 Feature v1: [docs/FEATURE-V1.md](docs/FEATURE-V1.md)
- 외부 음원·악보 자원: [docs/ASSETS.md](docs/ASSETS.md)
- 로컬 개발: [Windows 서버 실행](docs/IPAD-SETUP.md), [Windows에서 iPad 설치](docs/WINDOWS-IPAD.md), [Mac에서 빌드](docs/MAC-HANDOFF.md)

## TestFlight 빌드

팀 Apple ID가 Xcode > Settings > Accounts에 추가된 Mac에서, 음원을 받고(`python3 scripts/fetch_soundfont.py`, `python3 scripts/fetch_classical_piano.py`) Firebase 설정(`GoogleService-Info.plist`)을 넣은 뒤 실행합니다. 빌드 번호는 이전 업로드보다 커야 합니다.

    python3 scripts/check_beta_release.py
    python3 scripts/archive_testflight.py --team-id YOURTEAMID --build-number NEW_INTEGER --bundle-id org.snuhcs.team13.ipadapp

스크립트는 아카이브와 IPA까지만 만들고 업로드하지 않습니다. 업로드는 Xcode Organizer 또는 Transporter에서 확인한 뒤 합니다. 자세한 내용은 [docs/BETA-READINESS.md](docs/BETA-READINESS.md)를 확인하세요.

## 로컬 개발 서버 (Windows)

프로젝트 디렉터리의 PowerShell에서 실행합니다. Docker Desktop의 Linux 엔진이 Running이어야 합니다.

    python scripts/prepare-local.py

생성된 `backend/.env`의 `OPENROUTER_API_KEY`에 팀 키를 넣고, `DJANGO_ALLOWED_HOSTS`에 이 PC의 LAN IPv4 주소가 있는지 확인합니다.

    docker compose --env-file backend/.env up --build -d --wait
    docker compose --env-file backend/.env exec -T api python manage.py test api solfege --noinput

앱 로그인 화면 오른쪽 위 설정 아이콘에서 `http://<이 PC의 IPv4>:8000/api/v1/`로 연결을 바꿀 수 있습니다(개발 도구가 켜진 Debug 빌드). iPad와 PC는 같은 LAN에 있어야 합니다.

## 예전 이름(SORI)이 남아 있는 값

앱 이름은 solfège로 바꿨지만, 아래 값은 저장된 데이터와 이어져 있어 일부러 유지합니다. 바꾸면 기존 필기와 응시 기록, 로그인, 서버 데이터를 잃거나 저장된 문제를 검증하지 못합니다.

| 값 | 쓰이는 곳 |
| --- | --- |
| `SORI` 폴더, `sori.*` 설정 키, `org.snuhcs.team13.sori.*` Keychain 서비스, `sori-local-demo-v3` | 기기에 저장된 필기·기록·설정·로그인 |
| `sori-monophonic-*`, `sori-tempo-1`, `sori-score-tempo-1`, `sori-piano-*`, `sori-click-v1`, `sori-parser-5` | 문제 데이터와 저장된 응시의 재생·채점 계약 |
| `sori.local`, `api.sori.example`, `assets.sori.example` | 문제 UUID 생성 기준과 문제 데이터 안의 예시 주소 |
| Django 앱 라벨 `sori`, `sori_*` 테이블·트리거, `sori:ai-quota` 잠금 키 | 운영 DB와 마이그레이션 |
| Compose 프로젝트 `sori`, DB 이름·사용자 `sori`, `SORI_FULL_DEMO`·`SORI_BUILD_CHANNEL` 빌드 설정 | 기존 Docker 볼륨, 빌드 구성 |
| `grading-prompt-v*.txt`, `notation-rules-v*.txt`, `sori-feedback-*` | 버전을 고정한 AI 채점 프롬프트 |

## 소스와 데이터

- `frontend/`: SwiftUI·PencilKit iPad 앱(`IPadApp`)과 공용 모델 패키지(`SolfegeCore`)
- `backend/`: Django API, PostgreSQL 모델·migration, AI 채점 워커, 정책 문서(`backend/policies`)
- `backend/content/`: 배포된 문제·악보·난이도·미니게임 콘텐츠의 원본. 이미 배포한 버전은 덮어쓰지 않습니다.
- `deploy/`: 팀 서버용 nginx·환경 변수 견본·백업·모니터링 스크립트
- `docs/`: API 계약과 기능별 설계·검증 문서
- `scripts/`: 콘텐츠 빌드·검사, 음원 준비, 베타 릴리스 검사와 TestFlight 아카이브

학생 필기 이미지·DB·토큰·API 키·`.env`는 Git에 넣지 않습니다. AI 평가는 학습 참고용이며 음악적 정확도를 보장하지 않으므로 정답 악보와 함께 확인합니다.
