#!/usr/bin/env bash
# Install/update the GitHub restart trigger inside the Lightning Studio.
# Usage (inside the Studio): bash vps/install-trigger.sh
set -euo pipefail

REPO="${GITHUB_TRIGGER_REPO:-sanjogai100-maker/Lightingtrigger}"
VPS_DIR="$HOME/vps"
SCRIPT_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/trigger-after-boot.sh"
SCRIPT_DST="$VPS_DIR/trigger-after-boot.sh"
TOKEN_FILE="$VPS_DIR/github_trigger.token"
ON_START="$HOME/.lightning_studio/on_start.sh"
LOG_FILE="$VPS_DIR/trigger.log"

for cmd in curl flock; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Missing required command: $cmd" >&2
    exit 1
  fi
done

mkdir -p "$VPS_DIR" "$HOME/.lightning_studio"
if [[ ! -f "$SCRIPT_SRC" ]]; then
  echo "Missing $SCRIPT_SRC" >&2
  exit 1
fi
install -m 755 "$SCRIPT_SRC" "$SCRIPT_DST"

if [[ ! -s "$TOKEN_FILE" ]]; then
  echo "Create a fine-grained GitHub PAT for ${REPO} with 'Contents: Read and write'"
  echo "(classic PAT alternative: 'repo' scope). It is stored only at:"
  echo "  $TOKEN_FILE (mode 600)"
  if [[ -n "${GITHUB_TRIGGER_TOKEN:-}" ]]; then
    printf '%s' "$GITHUB_TRIGGER_TOKEN" > "$TOKEN_FILE"
  elif [[ -t 0 ]]; then
    read -r -s -p "Paste GitHub token (hidden): " token
    echo
    if [[ -z "$token" ]]; then
      echo "No token provided." >&2
      exit 1
    fi
    printf '%s' "$token" > "$TOKEN_FILE"
    unset token
  else
    echo "No token provided and stdin is not interactive. Set GITHUB_TRIGGER_TOKEN or create $TOKEN_FILE first." >&2
    exit 1
  fi
  chmod 600 "$TOKEN_FILE"
else
  chmod 600 "$TOKEN_FILE"
  echo "Keeping existing token file: $TOKEN_FILE"
fi

touch "$ON_START"
chmod 755 "$ON_START"
if ! grep -q '# >>> lightning-trigger >>>' "$ON_START"; then
  tmp="$(mktemp)"
  {
    printf '%s\n' '#!/usr/bin/env bash'
    cat <<'EOF'
# >>> lightning-trigger >>>
if [ -x "$HOME/vps/trigger-after-boot.sh" ]; then
  nohup bash "$HOME/vps/trigger-after-boot.sh" >/dev/null 2>&1 &
fi
# <<< lightning-trigger <<<
EOF
    if head -n 1 "$ON_START" | grep -q '^#!'; then
      tail -n +2 "$ON_START"
    else
      cat "$ON_START"
    fi
  } > "$tmp"
  chmod 755 "$tmp"
  mv "$tmp" "$ON_START"
  echo "Added boot hook to $ON_START"
else
  echo "Boot hook already present in $ON_START"
fi

# Start now; the script waits until 3.5h after the current boot. flock prevents duplicates.
nohup bash "$SCRIPT_DST" >/dev/null 2>&1 &
sleep 1

echo
echo "Installed. Logs:"
echo "  trigger:   $LOG_FILE"
echo "  boot hook: $ON_START"
echo
tail -n 5 "$LOG_FILE" 2>/dev/null || true
