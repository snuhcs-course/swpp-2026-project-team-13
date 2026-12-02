# 변경 범위에 따른 GitHub 검사

PR은 마지막 커밋 하나가 아니라 **해당 PR 전체 변경분**을 기준으로 검사한다.
이전 커밋에 포함된 앱 변경을 서버 수정 커밋이 가려 버리는 일이 없어야 하기 때문이다.

| 변경한 파일 | 서버 검사 | 앱 빌드·IPA·시뮬레이터 검사 |
|---|---|---|
| `backend/` 코드·정책·의존성, `deploy/`, Compose 설정 | 실행 | 생략 |
| `frontend/` 앱·테스트·설정 | 생략 | 실행 |
| `backend/content/` 문제 데이터, `scripts/`, `.github/`, 클래식 원본·기타 공통 파일 | 실행 | 실행 |
| `docs/` 및 지정한 README·AGENTS 문서만 변경 | 생략 | 생략 |
| 앱과 서버를 함께 변경 | 실행 | 실행 |
| main push 또는 수동 실행 | 실행 | 실행 |

서버만 변경한 PR에서는 새 IPA를 만들지 않는다. 앱 코드가 같으므로 이전 설치파일을 사용할 수 있다.
새 IPA가 필요하면 Actions의 **Run workflow**로 전체 검사를 수동 실행할 수 있다.

## 검사 누락 방지

- GitHub의 PR 이벤트에 있는 base/head SHA로 merge-base부터 전체 diff를 읽는다.
- 이름을 바꾼 파일은 이전·새 경로를 모두 반영한다. API 변경 파일 수 제한을 사용하지 않는다.
- diff를 읽지 못하거나 모르는 경로가 있으면 양쪽을 검사한다.
- 기존 `backend`, `frontend` 검사 이름을 유지한다. 선택된 검사가 실패·취소되거나 예상과 달리 생략되면 최종 검사도 실패한다.
- 범위 판별 자체가 실패하면 최종 검사를 성공으로 처리하지 않는다.
- 기존 테스트, 타임아웃, IPA 업로드 순서, 오디오 진단 분기는 유지한다.
- PR 워크플로 전체를 경로 필터로 없애지 않고 내부 작업만 선택한다.

설정 변경 PR 자체는 공통 변경이므로 한 번 전체 검사를 실행한다.
이 설정이 main에 병합된 후, 이를 포함하는 다음 작업 브랜치부터 적용된다.
기존 작업 브랜치도 새 main을 합치면 사용할 수 있다. 이미 진행 중인 다른 PR의 실행은 변경하지 않는다.

로컬 검증: `python scripts/test_ci_scope.py`.
공식 참고: [GitHub 작업 조건과 생략 상태](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-jobs-with-conditions).
