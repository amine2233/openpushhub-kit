# CLIExample: write your own push command line

A small command-line tool, `notify`, built with
[swift-argument-parser](https://github.com/apple/swift-argument-parser) on top of
`PushNotificationServerKit`. It shows how a project writes **its own** CLI on the SDK (an ops tool, a
script for support, a CI step) with a clean split between parsing and sending.

> Need a ready-made tool instead? `pushctl` from
> [openpushhub-cli](https://github.com/amine2233/openpushhub-cli) covers every target (`--user`,
> `--device`, `--all`), images, badges, `cancel`, `--json` output and more.

```text
notify user <user-id> (--title <title> | --body <body>)... [--data <json>] [--wait [--timeout <s>]]
notify user <user-id> --silent [--data <json>]
notify status <push-id>
```

## Architecture

```text
Sources/
  notify/          main.swift: the composition root (process environment, stdout/stderr, URLSession)
  NotifyCommands/  ArgumentParser commands: validate input, resolve the configuration, print, exit codes
  NotifyCore/      the Notifier port + OpenPushHubNotifier, its adapter over OpenPushHubServerAPIClient
Tests/
  NotifyTests/     runs the real commands in-process over FakeOpenPushHubServerClient
```

- The commands only talk to the `Notifier` protocol, in the CLI's own words (`OutgoingNotification`,
  `NotificationReceipt`, `NotifierError`). `OpenPushHubNotifier` is the one place that knows the kit.
- `NotifyContext` carries everything taken from the outside world (environment, notifier factory,
  output), so a test runs `Notify.run(arguments:context:)` without a process, a network or a real key.
- Exit codes tell "fix the input" (64, 65, 78) from "retry later" (69) and from the outcome of a push
  with `--wait` (2 partially failed, 3 failed, 4 cancelled, 5 timeout). They match `pushctl`'s.

## Configuration

The kit's three variables, from the environment, then from an env file (`--env-file`, default
`$OPENPUSHHUB_ENV_FILE`); the environment wins:

```bash
# ~/secrets/my-app.env, chmod 600, outside any repository
OPENPUSHHUB_BASE_URL=https://push.example.com
OPENPUSHHUB_APP_ID=00000000-0000-0000-0000-000000000000
OPENPUSHHUB_SERVER_KEY=sk_...
```

The server key is **never** a flag: a flag value ends up in the shell history and in `ps`. `notify`
rejects `--server-key`, and the kit never prints the key (`sk_****abcd` at most).

## Build and run

From this directory (Linux or macOS 15+, Swift 6):

```bash
swift build
swift run notify --help

export OPENPUSHHUB_ENV_FILE=~/secrets/my-app.env
swift run notify user u-123 --title "Order shipped" --body "On its way" --data '{"orderId":"1234"}' --wait
swift run notify user u-123 --silent --data '{"kind":"refresh"}'
swift run notify status <push-id>

swift test
```

The package depends on the kit by local path (`.package(path: "../..")`), so it always builds against
this checkout. In your own project, depend on the released package instead:

```swift
.package(url: "https://github.com/amine2233/openpushhub-kit.git", from: "1.0.0"),
.package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.6.0"),
```

`swift-argument-parser` is a dependency of this example only: the kit itself has no dependency.
