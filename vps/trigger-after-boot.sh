#!/usr/bin/env bash
# Lightning Studio -> GitHub repository_dispatch trigger.
#
# Waits until 3 hours 50 minutes after the current boot, then runs a bounded
# pre-restart quick backup and asks GitHub Actions to restart this Studio.
# Runs once per boot (flock-protected); it dies when the Studio stops for the
# restart and is started again by on_start.sh on next boot.
set -u

REPO="${GITHUB_TRIGGER_REPO:-sanjogai100-maker/Lightingtrigger}"
EVENT_TYPE="${GITHUB_TRIGGER_EVENT:-restart-studio}"
DELAY_SECONDS="${TRIGGER_DELAY_SECONDS:-13800}"          # 3h50m
RESTART_GRACE_SECONDS="${RESTART_GRACE_SECONDS:-1200}"  # re-dispatch after 20 min if still alive
DRY_RUN="${DRY_RUN:-0}"                                  # DRY_RUN=1 logs and exits without backup/dispatch
ERROR_RETRY_SECONDS="${ERROR_RETRY_SECONDS:-300}"
TOKEN_FILE="${GITHUB_TRIGGER_TOKEN_FILE:-$HOME/vps/github_trigger.token}"
LOG_FILE="${TRIGGER_LOG_FILE:-$HOME/vps/trigger.log}"
LOCK_FILE="${TRIGGER_LOCK_FILE:-$HOME/vps/trigger.lock}"
API_URL="https://api.github.com/repos/${REPO}/dispatches"

mkdir -p "$(dirname "$LOG_FILE")" "$(dirname "$LOCK_FILE")"
if [[ -f "$TOKEN_FILE" ]]; then
  chmod 600 "$TOKEN_FILE" 2>/dev/null || true
fi
exec >>"$LOG_FILE" 2>&1

log() {
  printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"
}

exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  log "trigger loop already running; exiting"
  exit 0
fi

now="$(date +%s)"
uptime_seconds="$(cut -d. -f1 /proc/uptime 2>/dev/null || echo 0)"
boot_epoch=$((now - uptime_seconds))
target_epoch=$((boot_epoch + DELAY_SECONDS))
boot_id="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo "$boot_epoch")"

log "trigger armed: repo=$REPO event=$EVENT_TYPE boot_id=$boot_id delay=${DELAY_SECONDS}s target=$(date -u -d "@$target_epoch" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "$target_epoch") dry_run=$DRY_RUN"

# Wait until 3h50m after boot. Sleep in chunks so clock changes are handled.
while :; do
  now="$(date +%s)"
  remaining=$((target_epoch - now))
  if (( remaining <= 0 )); then
    break
  fi
  if (( remaining > 300 )); then
    sleep 300 9>&-
  else
    sleep "$remaining" 9>&-
  fi
done

log "trigger delay reached (${DELAY_SECONDS}s)"

if [[ "$DRY_RUN" == "1" ]]; then
  log "DRY_RUN=1: skipping pre-restart backup and GitHub dispatch; exiting"
  exit 0
fi

# Pre-restart incremental backup: save anything changed since the periodic run.
# Bounded to 300s; on failure we log loudly but still proceed with the restart
# so the Studio does not run past the free-session limit into paid overage.
BACKUP_SCRIPT="$HOME/vps/backup-critical.sh"
if [[ -x "$BACKUP_SCRIPT" ]]; then
  log "pre-restart quick backup: starting (timeout 300s)"
  if timeout 300 bash "$BACKUP_SCRIPT" --quick --lock-wait 60 9>&-; then
    log "pre-restart quick backup: completed OK"
  else
    backup_rc=$?
    log "ERROR: pre-restart quick backup FAILED or timed out (rc=$backup_rc); continuing with restart"
  fi
else
  log "ERROR: pre-restart backup script missing or not executable: $BACKUP_SCRIPT; continuing with restart"
fi

log "dispatching to GitHub"

while :; do
  if [[ ! -s "$TOKEN_FILE" ]]; then
    log "ERROR: token file missing or empty: $TOKEN_FILE (retrying in ${ERROR_RETRY_SECONDS}s)"
    sleep "$ERROR_RETRY_SECONDS" 9>&-
    continue
  fi

  token="$(tr -d '\r\n' < "$TOKEN_FILE")"
  now="$(date +%s)"
  uptime_now=$((now - boot_epoch))
  requested_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  payload="$(printf '{"event_type":"%s","client_payload":{"source":"lightning-studio","studio":"ai","boot_id":"%s","uptime_seconds":%s,"requested_at":"%s"}}' \
    "$EVENT_TYPE" "$boot_id" "$uptime_now" "$requested_at")"
  body_file="$(mktemp)"
  http_code="$(curl -sS --max-time 30 -o "$body_file" -w '%{http_code}' \
    -X POST \
    -H "Accept: application/vnd.github+json" \
    -H "Authorization: Bearer $token" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    -H "Content-Type: application/json" \
    -d "$payload" \
    "$API_URL" 2>/dev/null)" || http_code="000"
  unset token

  if [[ "$http_code" == "204" ]]; then
    rm -f "$body_file"
    log "dispatch accepted (HTTP 204); waiting ${RESTART_GRACE_SECONDS}s for restart"
    sleep "$RESTART_GRACE_SECONDS" 9>&-
    log "still running after grace period; re-dispatching"
    continue
  fi

  body="$(head -c 300 "$body_file" 2>/dev/null | tr '\r\n' ' ')"
  rm -f "$body_file"
  log "ERROR: dispatch failed (HTTP $http_code): $body (retrying in ${ERROR_RETRY_SECONDS}s)"
  sleep "$ERROR_RETRY_SECONDS"
done
