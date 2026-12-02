# 서버 피드백 반영 — 2026-12-02

기준: 열려 있던 PR #30의 `f0338ccde2aaf52066b2709d786b9f9128ce8e19`.
브랜치: `feat/exam-server-feedback`. 이번 변경은 서버·서버 테스트·배포 설정·문서에 한정한다. 프론트 구현과 프로덕션 배포는 포함하지 않는다.

## Practice 나가기

`DELETE /api/v1/attempts/{id}/` — 본문 없이 인증해서 요청한다. 미완료 Practice(클래식 포함)의 응시, 제출한 미완료 답안·자가채점 및 답안 이미지를 삭제한다. 삭제·이미지 정리는 커밋 이후 이루어진다. 이미 없거나 현재 계정의 응시가 아니면 204로 처리하며 타 계정 데이터는 변경하지 않는다. Exam은 `EXAM_CANNOT_BE_DISCARDED` 409, 이미 자가채점 완료 이력이 있는 Practice는 `PRACTICE_ALREADY_COMPLETED` 409로 보호한다.

프론트는 명시적인 나가기 확인 후 호출하고 로컬 필기·단일 이어풀기 슬롯·대기 저장도 정리해야 한다. 단순 백그라운드 전환 때 자동 호출하지 않는다. 오프라인에서는 삭제 요청을 다시 전송할 수 있도록 관리하고 삭제 예정 응시를 다시 열지 않는다. 과거 생성 요청의 동일 Idempotency-Key 재시도는 삭제된 ID의 이전 영수증을 반환할 수 있으며 새 응시를 부활시키지 않는다.

## Exam 복귀와 결과 확인

- `GET /api/v1/exam/progress/`: 가벼운 진행 상태 조회. `active_attempt_id`, `status`, `grading_status`, `result_viewed_at`, `requires_attention`을 반환한다. 새 문제 추천을 생성하지 않는다.
- 기존 `GET /api/v1/exam/recommendations/`도 완료됐지만 미확인인 시험을 `active_attempt_id`로 돌려준다. 활성 시험이 있으면 `choices=[]`이며 `active_status`, `active_grading_status`가 추가된다.
- 응시 JSON에는 `exam_result_viewed_at`(미확인이면 null)이 추가된다.
- 완료 결과가 실제로 화면에 표시되면 `POST /api/v1/attempts/{id}/result-viewed/`, JSON `{"job_id":"현재 결과의 UUID"}`를 보낸다. 응답은 `attempt_id`, `job_id`, `viewed_at`이다. 동일 결과의 중복 확인은 같은 확인 시각을 유지한다. 다른/오래된 job, 미완료 결과, 타인 응시는 허용하지 않는다. 단순 결과 폴링·조회는 확인 처리하지 않는다.
- 새로 완료한 Exam은 이 확인 이후 `/me/activity/`에 나타난다. 레이팅은 종전대로 채점 완료 트랜잭션에서 한 번만 반영하고, 확인할 때 다시 반영하지 않는다.
- 기존 완료 기록은 마이그레이션에서 기존 채점 시각으로 확인 처리해 사라지거나 복귀를 가로막지 않는다. 기존의 미완료 시험은 유지한다. 레벨 테스트는 완료된 단계가 다음 단계를 가로막지 않는 기존 흐름을 유지하며, 결과를 기록에 표시하려면 해당 결과에도 확인 요청을 보낸다.

## AI 단일 호출

`new_job`은 인식·점수·오류 위치·짧은 코칭을 한 번에 요청한다. 설정된 모델은 유지하며 프롬프트 버전은 `exam-single-v4-coach-b3-1`, 코칭 버전은 `exam-coach-unified-b3-1`이다. 새 응시의 grading_version은 `ai-melodic-v4`이며 필수 숫자 점수와 정답 XML 기준 음표 인덱스를 유지한다. 기존 응시의 재시도도 새 작업 생성 시 단일 호출 파이프라인을 사용한다. 이미 큐에 있던 이전 작업은 기존 채점 프롬프트를 보존하되 추가 코칭 요청 없이 짧은 대체 문구를 사용한다.

이전에 사용자가 고른 가상 예시 01·03·19·25·26·31·32·35·38·39·40·41·42·44·47·49·51·55와 B안의 실제 로컬 실험 자료를 다시 읽었다. 핵심은 짧고 근거 있는 관계 관찰, 두 마디 비교, 필요할 때만 구체적인 확인 제안이며, 오답 열거나 자동 훈련 처방이 아니다. 새 프롬프트는 이를 같은 이미지 인식 요청에 통합한다. 이전 두 번째 요청에도 이미지가 들어 있었으므로 이미지 누락 자체를 원인이라고 단정하지 않는다. 이전 구조에서는 별도 생성·검증·대체 처리와 원래 긴 summary의 표시 경로가 나뉘어 있었다. 새 구조는 항상 짧은 `feedback.coach`와 그에 맞춘 짧은 summary, 빈 recommendations를 제공한다.

정답이고 지적할 오류가 없으면 “이번에 따로 짚을 오류는 없어요.”로 끝낸다. 코칭 JSON이 누락되거나 길이·근거 검증에 실패해도 유효한 점수와 인식·위치는 보존하고 짧은 대체 문구를 쓴다. 숫자 점수 자체가 잘못된 응답은 계속 실패 처리한다. 원문 응답과 과금 정보는 GradingJob에 한 번만 저장한다. 기존 완료 결과를 몰래 재채점하거나 덮어쓰지 않는다.

실제 이전 Exam 최대 8회의 오류 종류별 관찰 개수만 코칭 문맥에 제공한다. 과거 점수·난이도·레이팅·조언은 모델 입력에서 제외하고, 이번 인식·점수에 과거 문맥을 쓰지 않도록 지시한다. 반복 패턴은 현재 근거와 이전 서로 다른 두 시험 이상의 관찰을 요구한다. 이는 프롬프트와 검증 장치이며 실제 모델의 편향·도움 정도를 실험으로 입증했다는 뜻은 아니다. 이번 작업에서는 유료 AI 호출을 실행하지 않았다.

오류 표시의 서버 style은 정확한 위치가 있으면 리듬·표기 오류도 `glyph`로 통일한다. 좌표가 불확실하면 `measure` 대안을 유지한다. 프론트는 v4를 지원하고 밝은 빨강으로 표시해야 한다.

## 서비스 동의와 선택 분석

`GET /api/v1/auth/consent-requirements/`는 로그인 없이 현재 항목의 kind·version·title·required·document_url·description을 반환한다. 필수 terms/privacy와 선택 telemetry를 분리한다. AI 답안 전송 동의는 기존 `/me/ai-consent/`로 별도 유지하고 가입 동의로 대신하지 않는다.

가입 요청에는 기존 필드와 아래 `consents`를 함께 보낸다. telemetry를 생략하면 거절로 기록하며 필수 항목은 명시적 true가 필요하다. 오래된 버전은 `POLICY_VERSION_CHANGED` 409, 필수 미동의는 `SERVICE_CONSENT_REQUIRED` 400이다.

```json
{"consents":{
  "terms":{"version":"terms-ko-2026-12-07-v1","accepted":true},
  "privacy":{"version":"privacy-ko-2026-12-07-v2","accepted":true},
  "telemetry":{"version":"analytics-diagnostics-v1","accepted":false}
}}
```

인증 후 `GET /api/v1/me/consents/`로 현재 선택을 확인한다. `items`, `needs_required_consent`, `telemetry_enabled`를 반환한다. 기존 계정은 동의가 있었다고 가정하지 않는다. `PUT`은 kind별 `{version,accepted}`를 받으며 일부 항목만 보낼 수도 있다. 예: `{"telemetry":{"version":"analytics-diagnostics-v1","accepted":false}}`. 선택 변경은 시각·버전과 함께 보관하고 동일 선택의 재전송은 중복 영수증을 만들지 않는다. 필수 처리 거부는 계정 삭제 안내로 연결한다.

선택 분석 거절 시 리듬 원시 풀이를 저장하지 않는다. `/drills/rhythm/plays/`는 `TELEMETRY_CONSENT_REQUIRED` 403을 반환한다. 동의 이전에 시작한 풀이도 `TELEMETRY_BEFORE_CONSENT` 403으로 거절한다. 동의 철회 시 해당 계정의 서버 RhythmPlay와 그 API의 캐시 영수증을 지워 재전송으로 되살아나지 않게 한다. 프론트는 이 403을 게임 실패로 처리하거나 무한 재전송하지 않고 해당 선택 분석 대기분을 정리해야 한다.

### 프론트 연결이 반드시 필요한 부분

이 서버 변경만으로 Firebase 수집이 중지되지는 않는다. 프론트 담당자가 Firebase Analytics·Crashlytics·Performance의 시작 시 자동 수집을 끄고, 로그인 계정의 현재 telemetry_enabled가 true일 때만 켜야 한다. 미선택·오프라인·로그아웃·계정 전환은 기본 꺼짐이며, 거절 전 이벤트를 큐에 쌓았다 나중에 소급 전송하지 않는다. 별점과 문의처럼 사용자가 직접 제출하는 별도 피드백은 자동 분석과 구분한다.

새 정책은 `/legal/privacy-v2/`와 `backend/policies/privacy-v2.txt`에 제공한다. 기존 `/legal/privacy/`·기존 번들 사본은 구버전 호환을 위해 유지한다. 프론트의 회원가입과 설정은 새 문서·URL을 사용하도록 업데이트해야 한다. nginx와 Django 모두 알려진 정책 URL만 공개하며 admin 차단은 유지한다.

공식 구현 근거: [Apple 개인정보 수집 안내](https://developer.apple.com/app-store/review/guidelines/#data-collection-and-storage), [Firebase Analytics 수집 제어](https://firebase.google.com/docs/analytics/ios/configure-data-collection), [Crashlytics 선택 수집](https://firebase.google.com/docs/crashlytics/ios/customize-crash-reports#enable_opt-in_reporting), [Performance 수집 제어](https://firebase.google.com/docs/perf-mon/disable-sdk?platform=ios).

## 배포·검증

마이그레이션 `0014_exam_result_view_and_account_consent`와 API/worker 재시작, nginx 설정 반영이 필요하다. 가입 동의 enforcement는 기본 true다. 프론트가 새 동의를 보내기 전에는 운영에 먼저 배포하지 않는다. 임시 전환이 꼭 필요하면 `ACCOUNT_ENFORCE_SIGNUP_CONSENT=false`로 구버전 가입만 허용할 수 있지만, 이 설정도 선택 분석을 허용하거나 동의 기록을 만들어 주지 않는다.

Windows 환경에서는 Docker 엔진 접근이 거부되어 실제 Django/PostgreSQL 검증은 GitHub CI에서 수행한다. 로컬의 순수 Python 계약 검증과 CI 결과를 PR에 구분해서 기록한다. 새 API·동의·단일 호출 테스트는 기존 `solfege.tests_account_services` 명시 실행의 빠른 묶음에 포함했다. 기본 전체 발견 실행에서는 원래 각 모듈을 한 번씩 실행한다. 전체 인증·기록 회귀 검사는 유지한다. 필기 인식·코칭의 실제 품질과 도움 정도는 이후 베타에서 평가한다.
