# 팀 서버 배포 (SWPP 2026 서버 A)

백엔드를 학교 팀 서버 A에 Docker Compose로 올리는 절차입니다. 서버 접속(SSH 키, config)은 조교 안내 문서를 따릅니다. 아래 명령은 별도 표시가 없으면 `ssh swpp-a`로 접속한 서버에서 실행합니다.

## 구성

```
iPad 앱 ──HTTPS──▶ 학교 프록시 (team13.swpp-2026-a.snu.ac.kr, 인증서는 학교가 관리)
                        ▼ HTTP, 80번
              nginx 컨테이너 (0.0.0.0:80, 172.30.13.10)
                        ▼ /api/, /assets/ 만 전달
              api: gunicorn + Django (127.0.0.1:8000)
              worker: AI 채점 (백그라운드)      db: PostgreSQL (외부 포트 없음)
```

| 파일 | 역할 |
|---|---|
| `compose.yaml` | db, api, worker. 로컬 개발과 같습니다. |
| `compose.prod.yaml` | 서버 전용 덧붙임. nginx를 80번에 두고 내부 네트워크 주소를 고정합니다. |
| `deploy/nginx/sori.conf` | nginx 설정. 업로드 12MB, 110초 제한, 관리자 화면 차단, 헤더 전달. |
| `deploy/env.production.example` | 서버용 `backend/.env` 견본. |
| `deploy/backup.sh` | DB와 답안 파일 백업. |

- 외부에는 80번만 열려 있고, 학교 프록시가 120초가 넘는 요청을 504로 끊습니다. AI 채점은 요청 안에서 기다리지 않고 worker가 처리하므로 영향이 없습니다.
- 관리자 화면(`/admin/`)은 외부에서 404입니다. SSH 터널로만 엽니다(아래 "관리자 작업").

## 처음 한 번

### 1. Docker 설치와 기존 nginx 정리

```bash
sudo apt update && sudo apt install -y docker.io docker-compose-v2
```

```bash
sudo usermod -aG docker $USER
```

로그아웃 후 다시 접속한 뒤 확인합니다.

```bash
docker --version && docker compose version
```

실습 때 설치한 서버 nginx가 80번을 쓰고 있으면 nginx 컨테이너가 시작되지 않습니다. 끄고 재부팅 후에도 켜지지 않게 합니다.

```bash
sudo systemctl disable --now nginx
```

```bash
sudo ss -ltnp 'sport = :80'
```

아무것도 출력되지 않으면 80번이 비어 있습니다.

### 2. 코드 받기

서버 전용 읽기 키를 만들고, 출력된 공개키를 GitHub 저장소 Settings → Deploy keys에 등록합니다("Allow write access"는 체크하지 않음).

```bash
ssh-keygen -t ed25519 -f ~/.ssh/github_deploy -N "" && cat ~/.ssh/github_deploy.pub
```

서버의 `~/.ssh/config`에 추가합니다.

```
Host github.com
  IdentityFile ~/.ssh/github_deploy
  IdentitiesOnly yes
```

```bash
cd /srv/team && git clone git@github.com:snuhcs-course/swpp-2026-project-team-13.git sori && chmod -R g+w sori
```

긴 compose 명령 대신 쓸 별칭을 등록합니다. 이후 문서의 `dc`는 이 별칭입니다.

```bash
echo "alias dc='docker compose --env-file backend/.env -f compose.yaml -f compose.prod.yaml'" >> ~/.bashrc && source ~/.bashrc
```

### 3. `backend/.env` 작성

```bash
cd /srv/team/sori && cp deploy/env.production.example backend/.env && chmod 640 backend/.env
```

비밀값을 만들어 `DJANGO_SECRET_KEY`, `POSTGRES_PASSWORD`에 넣고, `OPENROUTER_API_KEY`도 채웁니다. 비워 두면 서버가 시작되지 않습니다.

```bash
python3 -c "import secrets; print(secrets.token_urlsafe(50))"
```

```bash
openssl rand -hex 24
```

- `POSTGRES_PASSWORD`는 DB를 처음 만들 때만 적용됩니다. 처음부터 최종 값으로 정합니다.
- 일일 AI 작업 한도(`AI_MAX_JOBS_PER_*`)는 아직 채점 코드에서 적용되지 않습니다. OpenRouter 대시보드에서 키의 지출 한도를 반드시 설정합니다.
- 사이트는 외부에 공개됩니다. `SIGNUP_ENABLED=false`를 유지하고, 계정은 `create_practice_user`로 만들어 나눠 줍니다. 실명, 학번, 실제 비밀번호를 받지 않습니다.

## 실행과 확인

```bash
cd /srv/team/sori && dc up -d --build --wait && dc ps
```

nginx, api, worker, db가 모두 running이고 api가 healthy여야 합니다. 첫 빌드는 문제 콘텐츠 때문에 몇 분 걸립니다.

내 컴퓨터에서 확인합니다. health는 200, `/admin/`은 404가 정상입니다.

```bash
curl -i https://team13.swpp-2026-a.snu.ac.kr/api/health/
```

```bash
curl -i https://team13.swpp-2026-a.snu.ac.kr/admin/
```

서버에서 열린 포트를 확인합니다. `0.0.0.0`에는 80과 22만 있어야 하고, 8000은 `127.0.0.1`에만 있어야 합니다.

```bash
sudo ss -ltnp
```

테스트 계정을 만듭니다. 비밀번호는 숨김 입력합니다.

```bash
dc exec api python manage.py create_practice_user student01
```

iPad에는 Release 구성으로 빌드합니다(`frontend/IPadApp/Config/Release.xcconfig`가 이 주소를 가리킵니다). 로그인 → 문제 다운로드 → 답안 제출 → AI 채점 결과까지 확인하고, 채점 중 worker 로그를 봅니다.

```bash
dc logs -f worker
```

## 실제 사용자 IP 설정

nginx 앞에 학교 프록시가 있어서, nginx가 보는 접속 주소는 모두 학교 프록시입니다. 그래서 `sori.conf`는 학교 프록시(서버 A에서 `10.226.0.1`)가 `X-Forwarded-For` 맨 뒤에 덧붙인 주소만 사용자 IP로 믿습니다. 2026-11-29에 확인한 값입니다. 이 설정이 맞지 않으면 로그인 횟수 제한(IP당 5분 30회)을 모든 사용자가 함께 쓰게 됩니다.

서버를 옮겼거나 학교 구성이 바뀌었을 때 다시 확인하는 방법입니다.

1. 내 컴퓨터에서 `curl https://api.ipify.org`로 내 IP를 확인하고, health를 한 번 호출합니다.
2. 서버에서 health 요청 기록을 봅니다. 이 기록에만 주소가 남습니다.

   ```bash
   dc logs --tail=20 nginx | grep health-check
   ```

3. 다음을 확인합니다.
   - `proto="https"`인지. 아니면 콘텐츠 다운로드 주소가 http로 만들어져 iPad가 거부합니다.
   - `host`가 `team13.swpp-2026-a.snu.ac.kr`인지.
   - `client=`가 내 IP인지. 아니면 `remote=`(학교 프록시 주소)를 `set_real_ip_from`에 넣습니다.
4. `sori.conf`를 바꿨다면 nginx 컨테이너를 다시 만들어야 적용됩니다. 설정 파일은 파일 하나만 연결되어 있어서, git pull로 파일이 교체되면 기존 컨테이너는 옛 파일을 계속 봅니다.

   ```bash
   dc up -d --force-recreate --wait nginx
   ```

## 업데이트

main에 반영된 변경을 받아 다시 빌드합니다. DB와 답안 파일은 named volume에 남습니다. `dc down -v`는 데이터를 지우므로 쓰지 않습니다.

```bash
cd /srv/team/sori && git pull && dc up -d --build --wait
```

## 백업과 복원

서버는 따로 백업되지 않고 학기 종료 2주 후 삭제됩니다.

```bash
/srv/team/sori/deploy/backup.sh
```

받은 파일을 내 컴퓨터로 옮깁니다(내 컴퓨터에서 실행).

```bash
mkdir -p ~/sori-backups && scp 'swpp-a:/srv/team/backups/*' ~/sori-backups/
```

DB 복원은 아래처럼 합니다. 기존 데이터를 덮어쓰므로 필요할 때만 실행합니다.

```bash
dc exec -T db sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists' < /srv/team/backups/db-<시각>.dump
```

## 경보와 킬 스위치

핵심 경로(API, 채점 worker, AI 채점)만 감시하고, AI 채점만 끌 수 있습니다. 설계 근거는 [TELEMETRY-DESIGN.md](../docs/TELEMETRY-DESIGN.md#8-경보와-킬-스위치)에 있습니다.

### 경보 설정 (처음 한 번)

1. 팀 메신저에서 수신 웹훅을 만들고, 주소를 `backend/.env`의 `ALERT_WEBHOOK_URL=`에 넣습니다. Discord, Slack, Mattermost 주소를 쓸 수 있습니다. 웹훅 주소는 비밀이므로 커밋하지 않습니다.
2. 서버에서 한 번 직접 실행합니다. 문제가 없으면 아무것도 출력하지 않습니다. 서버에서 공개 주소로 접속이 안 되면 매번 `api_down`이 뜹니다. 이때는 crontab 줄 앞에 `HEALTH_URL=http://localhost/api/health/`를 붙입니다.

   ```bash
   /srv/team/sori/deploy/monitor.sh
   ```

3. `crontab -e`에 아래 줄을 추가해 5분마다 실행합니다.

   ```bash
   */5 * * * * /srv/team/sori/deploy/monitor.sh >> /srv/team/monitor/monitor.log 2>&1
   ```

경보는 문제가 처음 생길 때, 문제가 계속되면 1시간마다, 해결되면 "복구"로 한 번 갑니다. 문제 목록만 바뀌면 바로 다시 보냅니다. 같은 문제의 숫자(대기 건수 등)만 바뀐 경우에는 다시 보내지 않습니다.

| 경보 키 | 뜻 | 조치 |
|---|---|---|
| `api_down` | `/api/health/`가 응답하지 않음 | `dc ps`, `dc logs --tail=100 api`. 배포 직후면 이전 커밋으로 되돌립니다(아래). |
| `worker_down` | worker 컨테이너가 꺼짐 | `dc up -d worker`, `dc logs --tail=100 worker` |
| `check_failed` | api 컨테이너에서 점검 명령이 실패함 | api와 db 상태 확인 |
| `grading_backlog` | 가장 오래된 채점 대기 작업이 5분 넘게 기다림 | worker 로그 확인, `dc restart worker` |
| `grading_stuck` | 처리 시간이 지난 작업이 남아 있음(worker가 멈춤) | `dc restart worker`. 남은 작업은 재시도할 수 있는 실패로 바뀝니다. |
| `grading_failures` | 최근 30분 채점의 30% 이상 실패(3건 이상일 때) | 실패 코드 확인. `ENGINE_UNAVAILABLE`, `RECOGNITION_TIMEOUT`이 계속되면 AI 채점을 끕니다. |
| `ai_grading_paused` | 킬 스위치가 꺼져 있음(잊지 않도록 1시간마다 알림) | 원인이 해결되면 다시 켭니다. |

점검 기준은 `dc exec api python manage.py check_alerts --help`의 옵션으로 바꿀 수 있습니다.

### AI 채점 끄기와 켜기

`backend/.env`에서 `AI_GRADING_ENABLED=false`로 바꾸고 api와 worker를 다시 만듭니다. 켤 때는 `true`로 바꾸고 같은 명령을 실행합니다.

```bash
cd /srv/team/sori && dc up -d --wait api worker
```

꺼져 있는 동안:

- 새 Exam, 레벨 테스트, 아직 시작하지 않은 Exam의 시작, 채점 재시도는 "지금은 AI 채점을 잠시 멈췄어요" 안내(409 `EXAM_PAUSED`)로 거절됩니다. 사용자가 시험을 풀기 전에 안내를 받습니다.
- 이미 풀고 있던 Exam은 제출할 수 있습니다. 답안은 저장되고 채점 작업은 실패하지 않고 대기합니다. 앱은 "AI 채점을 잠시 멈췄어요"를 보여 주고, 다시 켜면 worker가 이어서 채점합니다.
- Practice(자기채점), 미니게임, Daily Training은 그대로 동작합니다.
- 언제, 왜 껐는지 팀 메신저에 남깁니다.

앱이 시작하자마자 죽는 문제는 킬 스위치로 막을 수 없습니다. 이전 빌드의 IPA를 다시 설치해야 합니다.

### 서버를 이전 버전으로 되돌리기

배포 직후 문제가 생기면 직전 커밋으로 되돌립니다. 배포하기 전에 `git rev-parse HEAD`를 기록해 둡니다. 마이그레이션이 포함된 배포라면 미리 `deploy/backup.sh`를 실행합니다.

```bash
cd /srv/team/sori && git checkout <이전 커밋> && dc up -d --build --wait
```

고친 뒤에는 `git checkout main && git pull && dc up -d --build --wait`로 돌아옵니다.

## 학습 리포트와 채점 검증

[docs/TELEMETRY-DESIGN.md](../docs/TELEMETRY-DESIGN.md) 4.4–4.5의 명령입니다. 결과는 컨테이너의 `/app/.local`, 즉 서버의 `backend/.local/` 아래에 생기고 Git에 들어가지 않습니다.

```bash
# 팀 계정 아이디를 한 번 적어 둡니다(쉼표로 구분). 관리자·스태프 계정은 자동으로 빠집니다.
echo 'LEARNING_REPORT_TEAM_USERS=hong,kim' >> backend/.env && dc up -d api
# 주간 리포트: backend/.local/reports/<시각>/*.csv
dc exec api python manage.py learning_report --since 2026-12-01
# 사람 검증용 표본 10건과 답안 이미지: backend/.local/grading-review/<시각>/
dc exec api python manage.py grading_review sample --count 10 --copy-images
# review.csv를 채운 뒤 집계
dc exec api python manage.py grading_review score .local/grading-review/<시각>/review.csv
```

- CSV에는 사용자 이름과 ID가 없고, 학습자가 3명 미만인 칸은 비어 있습니다.
- `grading-review` 폴더에는 학습자의 답안 이미지가 있으므로 팀 밖으로 보내지 말고, 검토가 끝나면 지웁니다.
- 새 마이그레이션 `0015`(`Attempt.client_stats`, `MinigamePlay`)는 "업데이트" 절차에서 api가 시작할 때(`boot.py`) 자동으로 적용됩니다.

## 관리자 작업

내 컴퓨터에서 터널을 연 뒤 `http://localhost:8000/admin/`에 접속합니다. 관리자 계정은 `dc exec api python manage.py createsuperuser`로 만듭니다. gunicorn은 정적 파일을 제공하지 않아 관리 화면 스타일이 빠질 수 있습니다.

```bash
ssh -L 8000:localhost:8000 swpp-a
```

## 문제 해결

| 증상 | 원인과 조치 |
|---|---|
| "Welcome to nginx!" 화면 | 서버에 설치된 nginx가 80번을 쓰고 있습니다. 1단계의 `systemctl disable --now nginx`. |
| 학교 안내 페이지 | 80번에 아무것도 없습니다. `dc ps`로 nginx 상태를 확인합니다. |
| `port is already allocated` | 80번이나 8000번을 다른 프로그램이 씁니다. `sudo ss -ltnp`로 확인합니다. |
| 400 Bad Request | `DJANGO_ALLOWED_HOSTS`에 접속한 호스트명이 없습니다. |
| api가 unhealthy, worker가 안 뜸 | `DJANGO_ALLOWED_HOSTS`에 `localhost`가 빠졌거나 `.env` 값이 잘못됐습니다. `dc logs api`. |
| 502 Bad Gateway | api가 꺼져 있거나 재시작 중입니다. `dc ps`, `dc logs api`. |
| 413 | 요청 본문이 12MB를 넘었습니다. |
| 504 | 요청이 120초를 넘었습니다. 오래 걸리는 작업은 worker로 보냅니다. |
| 로그인 직후 다른 사람도 429 | 실제 사용자 IP 설정이 아직 안 됐습니다. |
