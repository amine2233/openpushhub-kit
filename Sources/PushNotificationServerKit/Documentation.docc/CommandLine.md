# Sending from the command line

`pushctl` sends pushes from a terminal, a CI job or a shell script. It is built on PushNotificationServerKit:
same configuration, same types, same errors.

## Install

```bash
# Mintfile of a project (the user's convention): one line, then `mint bootstrap`
ssh://git@github.com/amine2233/openpushhub-kit.git@1.0.0
mint run openpushhub-kit pushctl --help

# Or from a checkout
swift build -c release --product pushctl && cp "$(swift build -c release --show-bin-path)/pushctl" ~/.local/bin/
mise run "pushctl install"          # the same, from this repository
```

## Configuration

Highest precedence first:

1. `--base-url`, `--app-id`;
2. the environment: `OPENPUSHHUB_BASE_URL`, `OPENPUSHHUB_APP_ID`, `OPENPUSHHUB_SERVER_KEY`;
3. `--env-file <path>` (default `$OPENPUSHHUB_ENV_FILE`), a dotenv file with the same three names.

The server key is **never** a flag value (it would land in the shell history and the process list): put it
in the environment or the file, or pipe it with `--server-key-stdin` (which wins over the environment).

```bash
pushctl config check --env-file ~/secrets/my-app.env
# Configuration
#   base URL      https://openpushhub.example.com:8445  (file ~/secrets/my-app.env)
#   app id        838AFBB7-…                       (file ~/secrets/my-app.env)
#   server key    sk_****abcd                      (file ~/secrets/my-app.env)
# OpenPushHub
#   health        ok, version 0.1.0
#   server key    accepted
```

## Commands

```bash
pushctl send (--all | --user U… | --device D…) --title T --body B [--subtitle S] [--badge N]
             [--sound NAME | --silent-sound] [--image-url URL] [--category C] [--thread-id T]
             [--data '{"k":"v"}' | --data-file f.json] [--background] [--priority high|normal]
             [--ttl SECONDS] [--collapse-id ID] [--idempotency-key K] [--wait] [--timeout SECONDS] [--json]
pushctl status <push-id> [--watch] [--timeout SECONDS] [--json]
pushctl cancel <push-id> [--json]
pushctl config check [--json]
```

With `--wait` (or `status --watch`) a progress line follows the push on standard error
(`sending: ios 3 sent, 1 failed, 6 pending | android …`), then the summary goes to standard output. `--json`
prints OpenPushHub's Push object instead (and errors as `{"error":true,"reason":…,"code":…,"exitCode":…}` on
standard error), for `jq`.

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | done; with `--wait` / `--watch`: `completed` |
| 2 / 3 / 4 | the push finished `partiallyFailed` / `failed` / `cancelled` |
| 5 | `--timeout` elapsed (the push goes on) |
| 10 / 11 | not found / conflict (cancelling a finished push) |
| 64 | bad command line |
| 65 | notification, data or target refused (locally or 422) |
| 66 | unreadable env file or data file |
| 69 | OpenPushHub unreachable or failing (network, 5xx) |
| 75 | rate limited |
| 77 | server key refused (401 / 403) |
| 78 | missing or invalid configuration (including a `pk_` client key) |
| 1 | anything else |

## Examples

```bash
export OPENPUSHHUB_ENV_FILE=~/secrets/my-app.env
pushctl send --user u-123 --title "Order shipped" --body "On its way" --data '{"orderId":"1234"}' --wait
pushctl send --all --title "Maintenance" --body "Tonight 22:00-23:00" --collapse-id maintenance
pushctl send --user u-123 --background --data '{"kind":"refresh"}'     # silent push
id=$(pushctl send --all --title Hi --json | jq -r .id) && pushctl cancel "$id"
vault kv get -field=server_key secret/openpushhub | pushctl config check --server-key-stdin
```
