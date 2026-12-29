#!/usr/bin/env bash
# Sends a push the way an app backend does, then waits for its final status: a thin wrapper over
# `pushctl send --wait` (PushNotificationServerKit), kept for the old command line.
#
# Usage:
#   send-push.sh [ENV_FILE] (--user ID... | --device ID... | --all) [--title T] [--body B]
#                [--data '{"k":"v"}'] [--image-url URL] [--background] [--timeout SECONDS] [any pushctl send option]
#
# ENV_FILE (or $OPENPUSHHUB_ENV_FILE) defines OPENPUSHHUB_BASE_URL, OPENPUSHHUB_APP_ID and OPENPUSHHUB_SERVER_KEY.
# Keep it outside the repository, chmod 600. The server key never belongs in an app.
#
# Uses `pushctl` from the PATH when installed (mint / swift build -c release), else `swift run` in this package.
#
# Example:
#   ./scripts/send-push.sh ~/Work/pushhub/secrets/sample-app.env --user u-123 --title Hello --body World
set -euo pipefail

usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }
[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && usage 0

env_args=()
if [[ $# -gt 0 && "$1" != --* ]]; then
  env_args=(--env-file "$1")
  shift
fi

if command -v pushctl >/dev/null; then
  exec pushctl send "${env_args[@]+"${env_args[@]}"}" --wait "$@"
fi
package_root="$(cd "$(dirname "$0")/../../.." && pwd)"
exec swift run --quiet --package-path "$package_root" pushctl send "${env_args[@]+"${env_args[@]}"}" --wait "$@"
