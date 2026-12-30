# Sending from the command line

`pushctl` sends pushes from a terminal, a CI job or a shell script. It is built on PushNotificationServerKit
(same configuration, same types, same errors) and lives in its own package,
[openpushhub-cli](https://github.com/amine2233/openpushhub-cli), so this SDK has no dependency on
`swift-argument-parser`.

## Install

```bash
git clone https://github.com/amine2233/openpushhub-cli.git && cd openpushhub-cli
swift build -c release --product pushctl
```

Installation with mint, every option and the exit codes: the
[openpushhub-cli README](https://github.com/amine2233/openpushhub-cli#readme).

## Configuration

`pushctl` reads the same variables as ``OpenPushHubServerConfiguration/fromEnvironment(_:)``. Highest precedence
first:

1. `--base-url`, `--app-id`;
2. the environment: `OPENPUSHHUB_BASE_URL`, `OPENPUSHHUB_APP_ID`, `OPENPUSHHUB_SERVER_KEY`;
3. `--env-file <path>` (default `$OPENPUSHHUB_ENV_FILE`), a dotenv file with the same three names.

The server key is **never** a flag value (it would land in the shell history and the process list): put it
in the environment or the file, or pipe it with `--server-key-stdin`.

## Examples

```bash
export OPENPUSHHUB_ENV_FILE=~/secrets/my-app.env
pushctl config check
pushctl send --user u-123 --title "Order shipped" --body "On its way" --data '{"orderId":"1234"}' --wait
pushctl send --user u-123 --background --data '{"kind":"refresh"}'     # silent push
pushctl status <push-id> --watch
```

## Writing your own command line

When a project needs its own tool (fixed targets, its own payload types, an ops or support script), build
it on PushNotificationServerKit directly. The
[CLIExample](https://github.com/amine2233/openpushhub-kit/tree/main/Examples/CLIExample) package does it
with swift-argument-parser: `notify user <id> --title --body [--data json] [--silent] [--wait]` and
`notify status <push-id>`. Its commands talk to a small `Notifier` protocol whose adapter wraps
``OpenPushHubServerAPIClient``; the configuration comes from the same `OPENPUSHHUB_*` variables or an env
file (never the key as a flag); its tests run the commands in-process over `FakeOpenPushHubServerClient`.
