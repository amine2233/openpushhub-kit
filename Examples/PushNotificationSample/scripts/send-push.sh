#!/usr/bin/env bash
# Sends a push the way an app backend does (POST /v1/pushes with the SERVER key), then waits for its
# final status (GET /v1/pushes/{id}).
#
# Usage:
#   send-push.sh [ENV_FILE] (--user ID... | --device ID... | --all) [--title T] [--body B]
#                [--data '{"k":"v"}'] [--image-url URL] [--timeout SECONDS]
#
# ENV_FILE (or $PUSHHUB_ENV_FILE) defines PUSHHUB_BASE_URL, PUSHHUB_APP_ID and PUSHHUB_SERVER_KEY.
# Keep it outside the repository, chmod 600. The server key never belongs in an app.
#
# Example:
#   ./scripts/send-push.sh ~/Work/pushhub/secrets/sample-app.env --user u-123 --title Hello --body World
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }
usage() { sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

env_file="${PUSHHUB_ENV_FILE:-}"
if [[ $# -gt 0 && "$1" != --* ]]; then
  env_file="$1"
  shift
fi

target_type=""
ids=()
title=""
body=""
data=""
image_url=""
timeout=30

while [[ $# -gt 0 ]]; do
  case "$1" in
    --user) [[ -z "$target_type" || "$target_type" == users ]] || die "mix of targets"; target_type=users; ids+=("${2:?--user needs an id}"); shift 2 ;;
    --device) [[ -z "$target_type" || "$target_type" == devices ]] || die "mix of targets"; target_type=devices; ids+=("${2:?--device needs an id}"); shift 2 ;;
    --all) [[ -z "$target_type" ]] || die "mix of targets"; target_type=all; shift ;;
    --title) title="${2:?}"; shift 2 ;;
    --body) body="${2:?}"; shift 2 ;;
    --data) data="${2:?}"; shift 2 ;;
    --image-url) image_url="${2:?}"; shift 2 ;;
    --timeout) timeout="${2:?}"; shift 2 ;;
    -h|--help) usage 0 ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done

[[ -n "$env_file" ]] || die "pass the env file as first argument or set PUSHHUB_ENV_FILE"
[[ -r "$env_file" ]] || die "cannot read $env_file"
[[ -n "$target_type" ]] || die "choose a target: --user ID, --device ID or --all"
[[ -n "$title" || -n "$body" ]] || die "an alert needs --title or --body"
command -v curl >/dev/null || die "curl is required"
command -v python3 >/dev/null || die "python3 is required"

# shellcheck disable=SC1090
set -a; source "$env_file"; set +a
: "${PUSHHUB_BASE_URL:?missing in $env_file}"
: "${PUSHHUB_SERVER_KEY:?missing in $env_file}"
[[ "$PUSHHUB_SERVER_KEY" == sk_* ]] || die "PUSHHUB_SERVER_KEY must be a server key (sk_...)"
base="${PUSHHUB_BASE_URL%/}"

request_body=$(TARGET="$target_type" TITLE="$title" BODY="$body" DATA="$data" IMAGE="$image_url" \
  python3 -I -c '
import json, os, sys
target = {"type": os.environ["TARGET"]}
ids = sys.argv[1:]
if target["type"] == "users": target["userIds"] = ids
if target["type"] == "devices": target["deviceIds"] = ids
notification = {}
for key, env in (("title", "TITLE"), ("body", "BODY"), ("imageUrl", "IMAGE")):
    if os.environ[env]: notification[key] = os.environ[env]
if os.environ["DATA"]:
    data = json.loads(os.environ["DATA"])
    if not isinstance(data, dict): sys.exit("--data must be a JSON object")
    notification["data"] = data
print(json.dumps({"target": target, "notification": notification}))
' "${ids[@]+"${ids[@]}"}")

# The key goes to curl on stdin (-K -), never on the command line.
call() {
  local method="$1" url="$2" payload="${3:-}"
  local args=(-sS -m 20 -X "$method" -w '\n%{http_code}' -K -)
  [[ -n "$payload" ]] && args+=(-H 'Content-Type: application/json' --data-binary "$payload")
  printf 'header = "Authorization: Bearer %s"\n' "$PUSHHUB_SERVER_KEY" | curl "${args[@]}" "$url"
}

response=$(call POST "$base/v1/pushes" "$request_body")
status="${response##*$'\n'}"
json="${response%$'\n'*}"
[[ "$status" == 202 || "$status" == 200 || "$status" == 201 ]] || die "POST /v1/pushes answered $status: $json"
push_id=$(printf '%s' "$json" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["id"])')
echo "push $push_id queued for $target_type ${ids[*]-}"

deadline=$((SECONDS + timeout))
while :; do
  response=$(call GET "$base/v1/pushes/$push_id")
  status="${response##*$'\n'}"
  json="${response%$'\n'*}"
  [[ "$status" == 200 ]] || die "GET /v1/pushes/$push_id answered $status: $json"
  state=$(printf '%s' "$json" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["status"])')
  case "$state" in
    completed|partiallyFailed|failed)
      printf '%s' "$json" | python3 -I -c '
import json, sys
p = json.load(sys.stdin)
print("status %(status)s: targeted %(targeted)s, sent %(sent)s, failed %(failed)s, invalid tokens %(invalidTokens)s" % p)
if p.get("error"): print("error: %s" % p["error"])
'
      [[ "$state" == completed ]] && exit 0 || exit 2
      ;;
  esac
  (( SECONDS < deadline )) || die "push $push_id still $state after ${timeout}s"
  sleep 1
done
