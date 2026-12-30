#!/usr/bin/env bash
# Sends a push the way an app backend does, then waits for its final status: a thin wrapper over
# `pushctl send --wait` (openpushhub-cli, built on PushNotificationServerKit), kept for the old command line.
#
# Usage:
#   send-push.sh [ENV_FILE] (--user ID... | --device ID... | --all) [--title T] [--body B]
#                [--data '{"k":"v"}'] [--image-url URL] [--background] [--timeout SECONDS] [any pushctl send option]
#
# ENV_FILE (or $OPENPUSHHUB_ENV_FILE) defines OPENPUSHHUB_BASE_URL, OPENPUSHHUB_APP_ID and OPENPUSHHUB_SERVER_KEY.
# Keep it outside the repository, chmod 600. The server key never belongs in an app.
#
# pushctl lives in https://github.com/amine2233/openpushhub-cli. Uses `pushctl` from the PATH when installed,
# else `swift run` in $OPENPUSHHUB_CLI_DIR (default: a checkout next to this one, ../openpushhub-cli).
#
# Example:
#   ./scripts/send-push.sh ~/Work/pushhub/secrets/sample-app.env --user u-123 --title Hello --body World
set -euo pipefail

usage() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }
[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && usage 0

env_args=()
if [[ $# -gt 0 && "$1" != --* ]]; then
  env_args=(--env-file "$1")
  shift
fi

if command -v pushctl >/dev/null; then
  exec pushctl send "${env_args[@]+"${env_args[@]}"}" --wait "$@"
fi

kit_root="$(cd "$(dirname "$0")/../../.." && pwd)"
cli_dir="${OPENPUSHHUB_CLI_DIR:-$kit_root/../openpushhub-cli}"
if [[ ! -f "$cli_dir/Package.swift" ]]; then
  >&2 echo "pushctl not found: install it from https://github.com/amine2233/openpushhub-cli"
  >&2 echo "(swift build -c release --product pushctl), or set OPENPUSHHUB_CLI_DIR to its checkout."
  exit 69
fi
exec swift run --quiet --package-path "$cli_dir" pushctl send "${env_args[@]+"${env_args[@]}"}" --wait "$@"
