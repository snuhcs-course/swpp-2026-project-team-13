# 텔레메트리 설계: 핵심 기능과 콘텐츠 평가

> 상태: **구현됨**(2026-12-02). 4–6장의 앱·서버 기능과 8장의 경보·킬 스위치가 코드에 있습니다. 구현하면서 정한 세부 사항은 각 절의 "구현" 메모에 적었습니다. Firebase 이벤트 목록과 콘솔 설정은 [TELEMETRY.md](TELEMETRY.md)에 있습니다.
> 이 문서는 무엇을 왜 측정할지, 어디에 쌓을지, 어떤 순서로 만들지를 정합니다.

## 1. 목적

지금 텔레메트리는 앱이 죽거나 멈추는지, 응답 시간이 어떤지를 봅니다. 그것만으로는 다음 질문에 답할 수 없습니다.

- 사용자가 받아쓰기, 연습, 미니게임을 **끝까지 하는가**, 어디서 그만두는가?
- 문제 **난이도가 레벨에 맞는가**, 변별력이 없거나 깨진 문제는 무엇인가?
- **AI 채점을 믿을 수 있는가**, 프롬프트 버전이 바뀌면 나빠지는가?

이 문서는 질문을 먼저 정하고(Goal → Signal → Metric), 각 질문에 필요한 최소한의 데이터만 수집합니다.

## 2. 원칙

1. **질문이 먼저입니다.** 3장의 질문에 답하지 않는 이벤트는 추가하지 않습니다.
2. **분모를 밝힙니다.** 모든 비율에 분자와 분모를 적습니다. 예: "제출 ÷ 시작한 attempt".
3. **데이터 출처는 둘로 나눕니다.**

   | 출처 | 맡는 질문 | 넣지 않는 것 |
   |---|---|---|
   | **서버 학습 기록** (Django DB) | 콘텐츠, 난이도, 채점 품질, 학습 성과(문제별·버전별) | 화면 행동 |
   | **Firebase** | 화면 흐름, 이탈 지점, 재생 조작, 기기에만 저장되는 미니게임, 안정성 | 점수, 문제 ID, 자유 텍스트 |

   서버에는 `Attempt`, `GradingJob`(점수, 음정·리듬 정확도, 마디별 `error_observations`, `prompt_version`), `ExamRatingChange`(예상·실제 점수), `SelfAssessmentRevision`, `RhythmPlay`, `AIFeedbackRating`이 이미 있습니다. 같은 정보를 Firebase로 다시 보내지 않습니다.
4. **Firebase 매개변수는 정해진 라벨만 씁니다.** `mode`, `level`, `collection`, `game`처럼 값의 종류가 적은 것만 씁니다. 문제 ID는 종류가 많아 GA4 보고서에서 "(other)"로 묶이고, 문제별 분석은 서버가 더 정확하게 합니다.
5. **표본이 작으면 비율을 주장하지 않습니다.** 베타는 테스터 약 6명 × 7일입니다. 문제별 응시는 1–2건이므로, 베타 동안에는 **레벨 단위로 집계**하고 문제별 결과는 "검토할 목록"으로만 씁니다. 판단은 n ≥ 5인 항목에만 내립니다.
6. **개인정보.** 아이디, 이름, 필기 내용, 답안 이미지, 별점 이유 같은 자유 텍스트는 Firebase로 보내지 않습니다. 서버 리포트는 사용자 이름 없이 집계로만 만듭니다.

## 3. 평가 질문과 지표

### 3.1 안정성 (현재 구현 유지)

| 지표 | 정의 | 목표 |
|---|---|---|
| ANR률 | 그날 `app_hang`(포그라운드에서 메인 스레드 2초 이상 멈춤)을 1번 이상 겪은 사용자 ÷ 그날 활성 사용자 | **1% 미만** |
| 크래시율 | 그날 크래시를 1번 이상 겪은 사용자 ÷ 그날 활성 사용자 | 크래시는 모두 분류 |
| 베타 보고 | 비율 대신 "N건 / M user-day"(사용자 1명이 하루 쓴 것 = 1 user-day). 크래시와 멈춤은 하나씩 원인을 분류 | — |

### 3.2 핵심 기능

| 기능 | 질문 | 지표(분자 ÷ 분모) | 출처 | HEART |
|---|---|---|---|---|
| 받아쓰기 시험 | 끝까지 푸는가? | 제출한 시험 attempt ÷ 시작한 시험 attempt | 서버 | Task success |
| | 어디서 그만두는가? | 제출 없이 시험 화면을 떠날 때의 재생 구간(`progress_index`, 0–12) 분포 | Firebase `exam_exit` | Task success |
| | 듣기·쓰기 흐름이 맞는가? | attempt당 일시정지 수, 필기 대기 건너뛰기 수, 튜토리얼 열기, 백그라운드 전환 수. (제출 − 시작) ÷ 권장 시간 | 서버 `client_stats`(4.2) | Task success |
| | 피드백을 보는가? | 피드백을 연 결과 화면 ÷ 결과 화면 진입. 마디 표시를 연 비율, 마디 다시 듣기 횟수 | Firebase `result_view` | Engagement |
| 연습과 자가채점 | 자가채점까지 마치는가? | 자가채점을 완료한 연습 ÷ 제출한 연습 | 서버 | Task success |
| | 연습이 시험으로 이어지는가? | 연습 후 7일 안에 시험을 본 사용자 ÷ 연습한 사용자 | 서버 | Adoption |
| 레벨 테스트와 레이팅 | 레벨 테스트를 끝내는가? | 단계 n을 마친 사용자 ÷ 단계 n을 시작한 사용자 | 서버 + Firebase `level_test_stage` | Adoption |
| | 레이팅이 실력을 맞히는가? | 난이도 구간별 평균 (실제 점수 − 예상 점수)와 평균 절대 오차 | 서버 `ExamRatingChange` | — |
| | 추천을 받아들이는가? | 추천 시험 수락 ÷ 추천 노출 | Firebase `exam_offer` | Adoption |
| 미니게임과 드릴 | 레벨이 적당히 어려운가? | 게임·레벨별 클리어 ÷ 플레이, 클리어까지 재시도 수, 플레이 시간 | 서버 `RhythmPlay`, `MinigamePlay`(4.3)와 Firebase `minigame_end` | Task success |
| | 계단 어디서 막히는가? | 스테이지별 도달 사용자 수, 스테이지별 재시도 수 | Firebase `drill_stage_clear` | Engagement |
| Daily Training | 세트를 끝내는가? | 세트를 완료한 날 ÷ 세트를 연 날. 항목 종류별 완료율 | Firebase `daily_item_complete`, `daily_set_complete` | Engagement |
| | 스트릭이 재방문에 도움이 되는가? | 세트를 완료한 다음 날 재방문율 vs 완료하지 않은 다음 날 재방문율 | Firebase 코호트 | Retention |
| 클래식 라이브러리 | 둘러보다 풀기 시작하는가? | 클래식 문제 시작 ÷ 클래식 목록 진입 | Firebase | Adoption |
| 전체 | 다시 오는가? | D1, D7 재방문율 | Firebase 자동 수집 | Retention |
| | AI 피드백에 만족하는가? | 별점 평균(n과 함께), `prompt_version`별 | 서버 `AIFeedbackRating` | Happiness |

### 3.3 콘텐츠 (서버, 문제 버전 단위)

| 질문 | 지표 | 검토 대상 조건(초안) |
|---|---|---|
| 난이도가 레벨에 맞는가? | 레벨별 평균 점수가 레벨이 오를수록 내려가는지. `difficulty_score`와 문제 평균 점수의 순위 상관(음수가 정상). `difficulty_version`별 비교 | 평균 점수가 같은 레벨 문제들의 중앙값에서 크게 벗어남(예: ±20점) |
| 변별력이 있는가? | 문제 점수와 응시 당시 레이팅(`ExamRatingChange.before`)의 순위 상관 | 상관이 0 이하 |
| 특정 마디에 문제가 있는가? | (문제 버전, 마디, 오류 종류)별 오류가 나온 응시 ÷ 그 문제의 응시. AI `error_observations`와 자가채점 오류를 따로 집계 | 응시의 60% 이상이 같은 마디에서 틀림. 표기, 조판, 재생을 확인 |
| 문제 자체가 불편한가? | 문제별 중도 포기율(시작 후 24시간 안에 제출하지 않음), `recognition_uncertain` 비율 | 포기율 30% 이상 |
| AI 채점을 믿을 수 있는가? | `prompt_version`·모델별 completed, failed, needs_review 비율, 대기열 시간(`started_at − created_at`), 처리 시간, 작업당 토큰, 재채점 시 점수 차이 | 새 버전의 실패율이 이전 버전보다 높음 |
| AI 채점이 사람과 일치하는가? | 매주 completed 답안 10개를 팀이 직접 채점. 점수 차이 ±10 이내 비율, 오류 표시 일치율 | 일치율 하락 시 루브릭과 골든셋 갱신 |
| 미니게임 문항이 적절한가? | 라운드·발췌별 정답률, 힌트 사용, 듣기 횟수. 레벨이 오를수록 정답률이 내려가는지. 같은 패턴을 다시 만났을 때 정답률(`priorExposures`) | 레벨 순서가 뒤집힌 문항 |

조건 값은 첫 리포트를 본 뒤 팀이 다시 정합니다.

## 4. 데이터 명세

### 4.1 Firebase 이벤트

모든 이벤트에는 현재처럼 `screen`이 자동으로 붙습니다.

**유지**: `screen_view`, `practice_start`, `exam_start`, `answer_submit`(`mode`), `minigame_start`(`game`, `source`), `login`, `sign_up`, `app_hang`, 트레이스 `question_prepare`, `grading_wait`.

**추가**

| 이벤트 | 시점(코드 위치) | 매개변수 |
|---|---|---|
| `exam_exit` | 시험·연습 화면을 제출 없이 떠날 때 (`AppModel.screen`이 `.exam`에서 바뀔 때, 제출 경로 제외) | `mode`, `progress_index`(0–12), `level` |
| `result_view` | 결과 화면을 떠날 때 | `mode`, `feedback_opened`(0/1), `annotation_opened`(0/1), `replay_count`, `duration_s` |
| `exam_offer` | 추천 시험을 보여 줄 때와 수락·거절할 때 (`AppModel`의 `examOffer` 갱신 지점) | `action`(shown, accepted, declined), 수락 때 `category` |
| `level_test_stage` | 레벨 테스트 단계를 시작하고 끝낼 때 (`startLevelTestStage`, 단계 답안 제출, `finishLevelTest`, `skipLevelTest`) | `stage`(1–3), `action`(start, finish, complete, skip) |
| `minigame_end` | 미니게임 한 판이 끝날 때 (`MelodyRunModel.endObservation`, `EchoIntervalStageModel`, Rhythm 기록 확정) | `game`, `source`, `level`, `outcome`(clear, fail, quit, technical_error), `duration_s` |
| `drill_stage_clear` | 계단 스테이지를 처음 깰 때 (`DrillStairsModel.clear`) | `stage`, `game` |
| `daily_item_complete` | Daily 항목을 완료할 때 (`completeDailyItem`) | `kind`(memoryRun, rhythmPuzzle, practice), `position`(1–4) |
| `daily_set_complete` | 그날 세트를 다 끝냈을 때 (`recordDailyStreak`) | `streak` |
| `submit_failed` | 제출이 실패할 때 (`submit()`의 catch) | `mode`, `step`(reconcile, save, upload, submit, result), `code` |
| `error_shown` | 사용자에게 오류를 보여 줄 때 (`report(_:)`) | `code`(`SolfegeError.code` 또는 분류명) |

`level`은 연습 레벨 번호(1–9) 또는 미니게임 레벨, `duration_s`는 초 단위 정수입니다. `code`는 정해진 오류 코드만 쓰고 오류 메시지 원문은 보내지 않습니다.

**사용자 속성**

| 속성 | 값 | 용도 |
|---|---|---|
| `practice_level` | 1–9 | 레벨별 세그먼트 |
| `rating_bucket` | 레이팅을 정수 구간으로 묶은 값 | 실력별 세그먼트 |
| `build_channel` | debug, alpha, beta, release | 팀의 개발용 사용 데이터 제외 |

**제거**: `feedback_rating`, `grading_retry`. 서버의 `AIFeedbackRating`과 `GradingJob`에 같은 정보가 문제·버전과 함께 저장됩니다.

**구현**
- 결과 화면은 정답 악보를 처음부터 함께 보여 주므로 "정답 악보를 열었는가"는 측정할 수 없습니다. 대신 마디 표시(AI 주석)를 열었는지(`annotation_opened`)와 마디 다시 듣기 횟수(`replay_count`)를 셉니다.
- 앱에서 쓰는 Echo Dragon은 계단의 `EchoIntervalStageView`입니다(72레벨 지도 `EchoDragonView`는 앱 화면에 연결되어 있지 않음). 한 스테이지(10문제)가 한 판입니다. Memory run과 Rhythm puzzle은 문제 하나가 한 판입니다.
- `drill_stage_clear`는 처음 깰 때만 보냅니다. 다시 깬 스테이지는 `minigame_end`의 `clear`로 셉니다.
- `practice_level`은 마지막으로 고른 연습 레벨, `rating_bucket`은 레벨 테스트·추천 시험에서 받은 레이팅의 정수 부분입니다.

GA4 제한: 이벤트 범위 맞춤 측정기준은 50개, 사용자 속성은 25개, 이벤트당 매개변수는 25개입니다. 새 매개변수는 [TELEMETRY.md](TELEMETRY.md)의 "맞춤 정의" 목록에도 추가합니다.

### 4.2 서버: 응시 요약 `client_stats`

행동 데이터를 점수·문제와 연결하려면 서버에 있어야 합니다. 제출 요청(`submit_attempt`)에 아래 JSON을 함께 보내고 `Attempt.client_stats`(JSONField)에 저장합니다. 서버는 키 목록과 값 범위를 검증하고, 알 수 없는 키는 거부합니다.

```json
{
  "version": 1,
  "pause_count": 2,
  "skip_wait_count": 5,
  "tutorial_open_count": 0,
  "background_count": 1,
  "writing_active_ms": 412000,
  "stroke_count": 186,
  "stroke_removed_count": 23
}
```

- 모든 값은 0 이상의 정수이고 상한을 둡니다(예: 횟수 ≤ 1000, 시간 ≤ 6시간).
- 필기 내용과 좌표는 보내지 않습니다. 획 수만 보냅니다.
- 같은 멱등 키로 다시 보낸 제출은 처음 값을 유지합니다.

**구현**
- 앱은 `SessionRecord.clientStats`에 값을 모으고 제출할 때 함께 보냅니다. 서버는 `normalize_client_stats`(`backend/solfege/client_stats.py`)로 검증하고, 처음 받아들인 제출의 값만 `Attempt.client_stats`에 저장합니다. 멱등성 지문은 여전히 `answer_id`만 봅니다.
- `writing_active_ms`: 시험 화면이 앞에 있고, 앱이 포그라운드이고, 응시가 시작되어 잠기지 않았고, 튜토리얼이 닫혀 있는 시간의 합입니다. 앱을 종료했다 다시 연 경우 종료 직전 구간은 빠질 수 있습니다.
- 획 수는 저장할 때마다 이전 저장과의 차이로 셉니다. 되돌리기와 지우개는 `stroke_removed_count`, 픽셀 지우개가 획을 둘로 나누면 `stroke_count`가 늘어납니다.
- 요약 때문에 제출이 막히면 안 되므로, 서버가 `VALIDATION_ERROR`로 거절하면 앱이 같은 멱등 키로 요약 없이 한 번 더 보냅니다. 이전 서버와도 그대로 동작합니다.

### 4.3 서버: 미니게임 기록

Rhythm puzzle은 이미 `RhythmPlay`로 서버에 올라갑니다. Memory run(`MemoryPlayRecord`)과 Echo Dragon 기록은 기기에만 있으므로, 같은 방식(클라이언트 ID로 중복 방지, 카탈로그 해시 검증)으로 업로드하는 모델을 추가합니다. 업로드 전까지는 Firebase `minigame_end`로 클리어율만 봅니다.

**구현**
- `POST /api/v1/drills/plays/`(멱등 키 = `client_play_id`), `GET`은 자기 기록을 30개씩 보여 줍니다. 모델은 `MinigamePlay`(사용자 외래키, 계정 삭제 때 함께 삭제)입니다. 요청 예시는 `docs/solfege-api/examples/minigame-play-*.json`입니다.
- Memory run: 서버가 매니페스트에 있는 `memory-run-vN.json`의 해시로 카탈로그를 찾고, 발췌 ID와 시작 마디·마디 수를 대조한 뒤 주어진 음을 뺀 음들로 정답률을 다시 계산합니다. 앱이 계산한 점수는 받지 않습니다.
- Echo Dragon: 문제는 기기에서 고정 시드로 만들어지므로 서버는 형식(10문제, 음정 차 ±24 이내), 진행의 일관성(푼 문제 뒤에만 다음 문제, 실수 합 3 이하), 결과(complete, failed, quit)를 다시 계산해 맞는지만 확인합니다.
- 앱은 끝난 판을 계정별 보관함(`minigame-outbox-v1.json`, 최대 300개)에 넣고 바로 보냅니다. 실패하면 홈 화면으로 돌아오거나 앱이 다시 포그라운드가 될 때 다시 보냅니다. 서버가 400·403·409·413·422로 거절한 기록은 버립니다. 데모와 분석에 동의하지 않은 계정은 보관함에 넣지도 보내지도 않고, 동의를 철회하면 보관함을 비웁니다(5장).


### 4.4 서버: 학습 리포트

`python manage.py learning_report --since 2026-12-01 [--until 2026-12-08] [--out DIR]`가 CSV를 만듭니다. 기본 출력 폴더는 `backend/.local/reports/<시각>/`이고 `.local/`은 Git에 넣지 않습니다.

| 파일 | 행 단위 | 주요 열 |
|---|---|---|
| `funnel.csv` | 모드·날짜 | 시작, 제출, 자가채점 완료, 중도 포기 |
| `levels.csv` | 연습 레벨 | 응시 수, 사용자 수, 평균 점수, 평균 음정·리듬 정확도 |
| `questions.csv` | 문제 버전 | 레벨, `difficulty_score`, 응시 수, 평균 점수, 포기율, 변별력, 레이팅 잔차, 검토 표시 |
| `measures.csv` | 문제 버전·마디·오류 종류 | 오류 비율(AI, 자가채점 따로), n |
| `grading.csv` | `prompt_version`·모델 | 작업 수, 상태별 비율, 대기열·처리 시간 p50/p90, 평균 토큰, 별점 평균과 n |
| `rating.csv` | 난이도 구간 | n, 평균 잔차, 평균 절대 오차 |
| `minigames.csv` | 게임·레벨·라운드 | 플레이 수, 정답률, 힌트, 듣기 횟수 |
| `behavior.csv` | 모드·레벨 | `client_stats` 항목별 중앙값 |

- 기본적으로 팀 계정을 뺍니다: `is_staff`, `is_superuser`, 그리고 `--exclude-users a,b` 또는 환경 변수 `LEARNING_REPORT_TEAM_USERS`에 적은 아이디. `--include-team`으로 포함할 수 있습니다.
  - 처음 설계의 `UserProfile.created_via == "admin"`은 쓰지 않습니다. 베타 테스터 계정도 `create_practice_user`로 만들면 `created_via`가 `admin`이라 테스터까지 모두 빠지기 때문입니다.
- 사용자 이름과 ID는 출력하지 않습니다. 사용자 수가 3명 미만인 칸은 값을 숨깁니다.
- 각 행에 n을 함께 씁니다. n < 5인 문제는 `검토 표시`에 `n_small`로 표시하고 다른 판단은 내리지 않습니다.
- `questions.csv`의 `flags`: `n_small`, `level_outlier`(같은 레벨 중앙값과 20점 넘게 차이), `non_discriminating`(점수와 응시 전 레이팅의 순위 상관 ≤ 0), `measure_hotspot`(한 마디에서 60% 이상 틀림), `high_abandon`(포기율 30% 이상). 포기는 시작 후 24시간 안에 제출하지 않은 응시입니다.
- 3.2의 화면 흐름 지표(이탈 지점, 추천 수락, Daily, 재방문)는 Firebase 보고서에서 보고, 이 명령은 서버 기록만 집계합니다.

### 4.5 AI 채점 사람 검증

매주 completed 채점 결과 10개를 무작위로 뽑아 팀원 1명이 직접 채점합니다. 점수 차이, 오류 표시 일치 여부, 불일치 사유를 기록합니다. 불일치 사례는 오프라인 평가용 골든셋에 추가합니다. 결과는 `grading.csv`의 `prompt_version`과 함께 봅니다.

**구현** (`backend/solfege/management/commands/grading_review.py`)

```bash
python manage.py grading_review sample --count 10 --copy-images   # 지난 7일, 팀 계정 제외
python manage.py grading_review score .local/grading-review/*/review.csv
```

- `sample`은 `.local/grading-review/<시각>/review.csv`에 AI 점수, 음정·리듬 정확도, AI가 표시한 오류 마디와 빈 칸(`reviewer`, `human_score`, `human_error_measures`, `mismatch_reason`)을 씁니다. `--copy-images`는 답안 이미지를 같은 폴더에 복사합니다. 이 폴더는 학습자 답안이므로 팀 밖으로 보내지 않고, 검토가 끝나면 지웁니다.
- `score`는 `prompt_version`별로 ±10점 일치율, 평균 절대 차이, AI − 사람 평균, 오류 마디 자카드 일치도, AI가 놓친 마디와 AI만 표시한 마디 수를 출력합니다.

## 5. 개인정보와 동의

- 분석 수집은 계정의 선택 동의 `telemetry`(`analytics-diagnostics-v1`, `GET/PUT /me/consents/`)를 따릅니다. 기기별 토글은 두지 않고, 설정의 "선택 정보 수집"이 이 동의를 바꿉니다. 동의 여부를 모르면(로그아웃, 오프라인, 계정 전환) 수집하지 않습니다.
- 동의 범위는 세 가지입니다. (1) Firebase(Analytics, Crashlytics, Performance)와 3.1–3.3의 앱 이벤트, (2) 응시 요약 `client_stats`(4.2), (3) Memory run·Echo Dragon 기록(4.3)과 리듬 기록. 동의하지 않으면 앱은 (2)와 Memory run·Echo Dragon 기록을 보내지 않고(리듬 기록은 기기에만 보관), 서버도 (2)를 저장하지 않으며 (3)은 403 `TELEMETRY_CONSENT_REQUIRED`(동의 전에 시작한 판은 `TELEMETRY_BEFORE_CONSENT`)로 거부합니다. 앱은 이 403을 재시도하지 않고 버립니다.
- 동의를 철회하면 Firebase 수집이 바로 꺼지고 기기에 남은 Crashlytics 보고서와 보내지 않은 미니게임 기록을 지웁니다. 서버는 그 계정의 리듬·미니게임 기록과 멱등 기록을 지우고 `client_stats`를 비웁니다. 응시·답안·채점·자기채점 같은 학습 기록은 서비스 기능에 필요하므로 동의와 무관하게 남습니다.
- 그래서 `learning_report`의 퍼널·점수·문항·채점 표는 모든 학습자를, `behavior`와 `minigames` 표는 **분석에 동의한 학습자만** 반영합니다. 동의율이 낮으면 두 표는 대표성이 떨어집니다.
- 현재 동의 안내 문구(`account_consents.POLICIES['telemetry']`)는 기능 사용·오류·응답 시간·미니게임 풀이를 적고 있습니다. `client_stats`(일시정지·필기 시간 같은 횟수 요약)를 명시하려면 문구와 정책 버전을 함께 올려야 하며, 그때는 기존 동의가 다시 필요합니다.
- 남는 기록(`client_stats`, 미니게임 기록)은 `Attempt`와 사용자 외래키에 연결해서 계정을 삭제하면 함께 지워집니다.
- 콘텐츠 매니페스트에는 계정 정보를 넣지 않습니다([AGENTS.md](../AGENTS.md)).

## 6. 구현 순서

| 단계 | 내용 | 앱 수정 | 비고 | 상태 |
|---|---|---|---|---|
| 1 | `learning_report` 명령(4.4) | 없음 | 이미 있는 데이터로 3.3과 3.2의 서버 지표를 바로 볼 수 있음 | 구현 |
| 2 | 빌드 번호를 배포마다 올리기, `build_channel`, 수집 거부 토글 | 있음 | 베타 데이터를 빌드별로 구분하는 데 필요 | 구현. CI IPA는 빌드 번호 = Actions 실행 번호, `build_channel=alpha` |
| 3 | Firebase 이벤트 추가와 제거(4.1) | 있음 | 알파에서 DebugView로 모든 이벤트 도착 확인 | 구현. DebugView 확인은 남음 |
| 4 | `client_stats`(4.2) | 앱 + 서버 | 마이그레이션 필요 | 구현(`0015`) |
| 5 | Memory run·Echo Dragon 기록 업로드(4.3) | 앱 + 서버 | 마이그레이션 필요 | 구현(`0015`) |
| 6 | 주간 사람 검증(4.5) | 없음 | 운영 절차 | `grading_review` 명령 구현. 매주 실행은 팀 몫 |

서버를 먼저 배포하고(마이그레이션 `0015` 포함) 앱을 배포합니다. 순서가 바뀌어도 제출은 동작하지만(4.2 구현 메모), 그 사이 미니게임 업로드는 보관함에 남아 있다가 서버가 갱신된 뒤 전송됩니다.

## 7. 알파에서 확인할 핵심 이벤트

알파 종료 조건으로, 아래 이벤트가 DebugView에 한 번씩 도착하는지 확인합니다.

`screen_view`, `exam_start`, `answer_submit`, `exam_exit`, `result_view`, `exam_offer`, `level_test_stage`, `minigame_start`, `minigame_end`, `drill_stage_clear`, `daily_item_complete`, `daily_set_complete`, `submit_failed`, `error_shown`, `app_hang`, Crashlytics 크래시 1건, Performance `question_prepare`와 `grading_wait`.

서버 쪽은 테스트 응시 1건이 `learning_report`의 `funnel.csv`와 `questions.csv`에 나타나는지 확인합니다.

## 8. 경보와 킬 스위치

경보와 킬 스위치는 **핵심 경로에만** 둡니다. 핵심 경로는 시험 → AI 채점 → 결과입니다. 이 경로는 외부 AI와 별도 worker에 의존하고, 실패하면 사용자가 10분 넘게 풀어 쓴 답안이 결과 없이 남습니다. 앱 전체의 크래시와 ANR(목표 1% 미만)도 경보 대상입니다. 운영 절차는 [deploy/README.md](../deploy/README.md#경보와-킬-스위치)에 있습니다.

### 8.1 경보

| 대상 | 조건 | 도구 | 받는 곳 |
|---|---|---|---|
| 앱 크래시 | 새 크래시 이슈, 해결했던 이슈의 재발, 이슈 급증 | Crashlytics 알림([TELEMETRY.md](TELEMETRY.md#처음-설정-firebase-콘솔에서-직접) 6단계) | 이메일 |
| 앱 ANR | 그날 `app_hang` 사용자 비율 1% 이상 | 매일 직접 확인([TELEMETRY.md](TELEMETRY.md#지표-보는-법)). `AppHang`은 2초·5초 두 이슈로만 묶이므로, Crashlytics의 새 이슈 알림은 처음 한 번만 옵니다 | 당번 |
| API | `/api/health/` 응답 없음 | `deploy/monitor.sh`(5분마다) | 팀 메신저 웹훅 |
| 채점 worker | 컨테이너가 꺼짐, 대기 작업이 5분 넘게 기다림, 처리 시간이 지난 작업이 남음 | `monitor.sh` + `manage.py check_alerts` | 팀 메신저 웹훅 |
| AI 채점 | 최근 30분 채점의 30% 이상 실패(끝난 작업 3건 이상일 때) | `check_alerts` | 팀 메신저 웹훅 |
| 킬 스위치 상태 | AI 채점이 꺼져 있음 | `check_alerts` | 팀 메신저 웹훅(1시간마다 상기) |

- 같은 문제는 처음 생길 때, 계속되면 1시간마다, 해결되면 "복구"로 한 번만 보냅니다.
- 최소 표본(3건)을 두어, 사용자가 적을 때 실패 한 건으로 경보가 울리지 않게 합니다.
- 임계값(5분, 30분, 30%, 3건)은 초안이며 `check_alerts` 옵션으로 바꿉니다.

### 8.2 킬 스위치: `AI_GRADING_ENABLED`

| 상황 | `false`일 때 동작 |
|---|---|
| 새 Exam, 레벨 테스트 생성 | 409 `EXAM_PAUSED`, "지금은 AI 채점을 잠시 멈췄어요. Practice는 계속할 수 있어요." |
| 만들었지만 시작하지 않은 Exam의 시작 | 409 `EXAM_PAUSED` |
| 이미 풀고 있던 Exam의 제출 | 받습니다. 답안을 저장하고 채점 작업은 `queued`로 대기합니다 |
| 대기 중인 채점 작업 | worker가 가져가지 않습니다. 실패로 바꾸지 않으므로 재시도 횟수(`AI_MAX_JOBS_PER_ATTEMPT`)를 쓰지 않습니다 |
| 결과 조회 | `stage`=`paused`, `poll_after_ms`=30000. 앱은 "AI 채점을 잠시 멈췄어요"를 보여 줍니다 |
| 채점 재시도 | 409 `EXAM_PAUSED` |
| Practice, 미니게임, Daily Training | 영향 없음 |

설계 결정:

- **풀기 전에 막습니다.** 키만 비우면 사용자가 시험을 다 푼 뒤에야 실패를 봅니다. 스위치는 시험을 만들거나 시작하는 단계에서 거절합니다.
- **5xx가 아니라 409를 씁니다.** 앱은 5xx를 자동으로 재시도하므로, 409로 보내야 안내가 바로 나옵니다.
- **서버가 판단합니다.** 앱에 별도 설정 화면이나 Remote Config를 두지 않고, 서버 응답의 오류 코드와 결과의 `stage`만으로 안내합니다. 이미 설치된 빌드도 서버 메시지를 그대로 보여 줍니다.
- 값을 바꾸려면 `dc up -d --wait api worker`로 다시 만들어야 합니다. 몇십 초면 되고, 처리 중이던 작업은 lease가 끝나면 재시도할 수 있는 실패가 됩니다.

### 8.3 넣지 않은 것

| 항목 | 넣지 않은 이유 | 다시 검토할 때 |
|---|---|---|
| 미니게임·Daily Training별 스위치 | 기기에서만 동작하고 서버 장애와 무관합니다. 크래시가 나면 수정 빌드로 대응합니다 | 특정 기능에서 반복 크래시가 날 때 |
| 최소 빌드 차단(`min_build`) | 빌드 번호가 아직 `0.1.0 (1)`로 고정되어 있습니다 | 배포마다 빌드 번호를 올린 뒤 |
| 일일 AI 작업 한도 적용 | 비용 방어 장치이지 장애 대응이 아닙니다. 지금은 OpenRouter 지출 한도가 상한입니다 | 가입을 열 때(`SIGNUP_ENABLED=true`) |
| Firebase Remote Config | 서버가 강제하는 값과 따로 놀 수 있고, plist가 없는 빌드에서는 동작하지 않습니다 | — |

### 8.4 중단 규칙

배포 전에 팀이 합의한 규칙입니다. 조건이 맞으면 논의 없이 먼저 멈추고, 그다음 원인을 찾습니다.

| 조건 | 조치 |
|---|---|
| 답안이나 필기가 사라진 사례 1건 | 배포 중단, 테스터에게 이전 IPA 재설치 안내 |
| `grading_failures`가 15분 이상 계속됨 | `AI_GRADING_ENABLED=false` |
| `api_down`이 배포 직후 발생 | 서버를 이전 커밋으로 되돌림 |
| 앱이 시작 직후 크래시 | 이전 IPA 재설치 안내(킬 스위치로 막을 수 없음) |
