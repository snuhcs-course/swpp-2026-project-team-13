#!/bin/sh
# Check the core path (API, grading worker, AI grading) and post problems to the team webhook.
# Run from cron every 5 minutes (deploy/README.md, "경보"):
#   */5 * * * * /srv/team/sori/deploy/monitor.sh >> /srv/team/monitor/monitor.log 2>&1
# ALERT_WEBHOOK_URL in backend/.env is the destination; without it, alerts are only printed.
# A problem is posted when it starts, again every hour while it lasts, and once when it clears.
set -u
cd "$(dirname "$0")/.."
compose() {
    docker compose --env-file backend/.env -f compose.yaml -f compose.prod.yaml "$@"
}
state_dir="${MONITOR_STATE_DIR:-/srv/team/monitor}"
health_url="${HEALTH_URL:-https://team13.swpp-2026-a.snu.ac.kr/api/health/}"
repeat_seconds=3600
webhook="$(sed -n 's/^ALERT_WEBHOOK_URL=//p' backend/.env 2>/dev/null | tail -n 1)"
mkdir -p "$state_dir"
problems="$state_dir/problems.now"
: > "$problems"

if ! curl -fsS --max-time 10 -o /dev/null "$health_url" 2>/dev/null; then
    printf 'api_down\tAPI health check failed: %s\n' "$health_url" >> "$problems"
fi
if ! compose ps --status running --services 2>/dev/null | grep -qx worker; then
    printf 'worker_down\tworker 컨테이너가 실행 중이 아닙니다. dc up -d worker\n' >> "$problems"
fi
if ! compose exec -T api python manage.py check_alerts >> "$problems" 2>/dev/null; then
    printf 'check_failed\tcheck_alerts를 실행하지 못했습니다. api 컨테이너와 DB를 확인하세요.\n' >> "$problems"
fi

send() {
    text="[sori $(date '+%m-%d %H:%M')] $1"
    printf '%s\n' "$text"
    [ -n "$webhook" ] || return 0
    # Discord takes "content"; Slack, Mattermost and Google Chat take "text".
    case "$webhook" in *discord.com/api/webhooks*) field=content ;; *) field=text ;; esac
    payload="$(printf '%s' "$text" | python3 -c 'import json,sys; print(json.dumps({sys.argv[1]: sys.stdin.read()[:1900]}))' "$field")" || return 0
    curl -fsS --max-time 10 -H 'Content-Type: application/json' -d "$payload" "$webhook" > /dev/null \
        || printf 'webhook post failed\n'
}

now="$(date +%s)"
keys="$(cut -f1 "$problems" | sort -u)"
previous="$(cat "$state_dir/keys" 2>/dev/null || true)"
last_sent="$(cat "$state_dir/sent_at" 2>/dev/null || echo 0)"
if [ -n "$keys" ]; then
    if [ "$keys" != "$previous" ] || [ $((now - last_sent)) -ge "$repeat_seconds" ]; then
        send "경보
$(cut -f2- "$problems")"
        printf '%s\n' "$keys" > "$state_dir/keys"
        echo "$now" > "$state_dir/sent_at"
    fi
elif [ -n "$previous" ]; then
    send "복구: $(printf '%s' "$previous" | tr '\n' ' ')"
    rm -f "$state_dir/keys" "$state_dir/sent_at"
fi
