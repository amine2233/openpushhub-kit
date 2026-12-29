# Sending from your backend

Add pushes to any Swift server in a few lines, share the payload types with the app, and test it without
network.

## 1. Dependency

```swift
// Package.swift of the backend
.package(url: "https://gitlab.com/intech-consulting-app/swift-packages/push-notification-kit.git", from: "1.0.0"),
// target
.product(name: "PushNotificationServerKit", package: "push-notification-kit"),
```

Only Foundation (FoundationNetworking on Linux). `swift-argument-parser` is resolved for `pushctl` but not
built into your server.

## 2. Configuration

Three values, from the environment or a secret store:

| Variable | Meaning |
| --- | --- |
| `PUSHHUB_BASE_URL` | PushHub's public API, for example `https://pushhub.example.com:8445` |
| `PUSHHUB_APP_ID` | The app UUID (admin, Apps) |
| `PUSHHUB_SERVER_KEY` | The app's server key `sk_…` (secret) |

```swift
let configuration = try PushHubServerConfiguration.fromEnvironment()
// or try PushHubServerConfiguration.fromEnvironmentFile("~/secrets/my-app.env")
// or try PushHubServerConfiguration(baseURL: url, appID: id, serverKey: secrets["pushhub"])
```

`https` is required (`http` only for localhost), the app id must be a UUID, the key must start with `sk_`
(a `pk_` client key is refused with ``PushHubServerConfigurationError/clientKeyNotAllowed``). The
configuration's description, `dump` and errors only show ``PushHubServerConfiguration/serverKeyHint``
(`sk_****abcd`).

## 3. Send

```swift
let pushHub = PushHubServerClient(configuration: configuration)

// One user (every device of that user, iOS and Android)
let receipt = try await pushHub.send(.alert(title: "New message", body: "Sarah: hi!"), toUsers: ["u-123"])

// Everyone, a badge and an image
var message = PushMessage.alert(title: "New version", body: "Discover the redesign")
message.badge = 1
message.imageURL = URL(string: "https://cdn.example.com/hero.png")
try await pushHub.sendToAll(message)

// Silent refresh (no alert)
try await pushHub.sendSilent(data: RefreshPush(scope: "inbox"), to: .user("u-123"))

// Follow it (optional)
let final = try await pushHub.waitUntilFinished(receipt.id, timeout: .seconds(30))
print(final.status, final.progress.sent, final.countsByPlatform["ios"]?.invalidTokens ?? 0)
```

A push is final when ``PushStatus/isFinal``: `completed` (every attempted delivery accepted),
`partiallyFailed`, `failed` (for example `no active device`, or every token invalid) or `cancelled`.
``PushHubServerAPIClient/cancel(_:)`` stops the deliveries not attempted yet.

## 4. Share the payload type with the app

Put the `Codable` types in a small package both the app and the backend depend on, and send them as data:

```swift
public struct ChatMessagePush: Codable, Sendable {
    public var conversationID: String
    public var messageID: String
}

// Backend
try await pushHub.send(.alert(title: sender.name, body: preview), toUsers: [recipientID],
                       data: ChatMessagePush(conversationID: conversation.id, messageID: message.id))

// App (PushNotificationKit)
if let chat = try? payload.decode(ChatMessagePush.self) { router.open(conversation: chat.conversationID) }
```

See PushNotificationShared's overview for the encoding rules (top-level keys, ISO-8601 dates, 4 KB).

## 5. Errors and retries

``PushHubServerError`` is typed: `invalidRequest` (refused before sending), `unauthorized` (wrong or rotated
key), `validation` (with ``PushHubServerError/fields``), `notFound`, `conflict`, `rateLimited(retryAfter:)`,
`server`, `transport`, `timedOut`.

``PushHubServerRetryPolicy`` retries reads and cancels on network errors, 429 and 5xx. A **send** is only
retried when PushHub cannot have stored it (429, or a connection that failed before the request left):
PushHub does not deduplicate on the `Idempotency-Key` header yet, so a timeout or a 5xx after the request left
is thrown rather than risk notifying users twice. Pass your own key (`send(_:to:idempotencyKey:)`, for
example a job id) to be ready when it does.

## 6. Vapor

No Vapor product is needed: store one client in the application.

```swift
import PushNotificationServerKit
import Vapor

extension Application {
    private struct PushHubKey: StorageKey { typealias Value = any PushHubServerAPIClient }

    var pushHub: any PushHubServerAPIClient {
        get {
            guard let client = storage[PushHubKey.self] else { fatalError("Set app.pushHub in configure(_:)") }
            return client
        }
        set { storage[PushHubKey.self] = newValue }
    }
}

extension Request {
    var pushHub: any PushHubServerAPIClient { application.pushHub }
}

// configure.swift
app.pushHub = try PushHubServerClient(configuration: .fromEnvironment())   // PUSHHUB_* of the process

// a route
app.post("conversations", ":id", "messages") { req async throws -> HTTPStatus in
    let message = try req.content.decode(NewMessage.self)
    try await req.pushHub.send(.alert(title: message.senderName, body: message.text), toUsers: [message.recipientID],
                               data: ChatMessagePush(conversationID: req.parameters.get("id")!, messageID: message.id))
    return .accepted
}
```

Typing the storage as `any PushHubServerAPIClient` lets tests set `app.pushHub = FakePushHubServerClient()`.

### Another HTTP stack

`URLSession` (FoundationNetworking on Linux) is the default transport. To reuse AsyncHTTPClient, implement
``HTTPTransport``, for example (adapt to your AsyncHTTPClient version):

```swift
import AsyncHTTPClient
import NIOFoundationCompat

struct AsyncHTTPClientTransport: HTTPTransport {
    let client: HTTPClient

    func send(_ request: URLRequest) async throws(HTTPTransportError) -> HTTPResponse {
        do {
            var outgoing = HTTPClientRequest(url: request.url!.absoluteString)
            outgoing.method = .init(rawValue: request.httpMethod ?? "GET")
            for (name, value) in request.allHTTPHeaderFields ?? [:] { outgoing.headers.add(name: name, value: value) }
            if let body = request.httpBody { outgoing.body = .bytes(ByteBuffer(data: body)) }
            let response = try await client.execute(outgoing, timeout: .seconds(30))
            let bytes = try await response.body.collect(upTo: 1 << 20)
            var headers: [String: String] = [:]
            for header in response.headers { headers[header.name] = header.value }
            return HTTPResponse(statusCode: Int(response.status.code), headers: headers, body: Data(buffer: bytes))
        } catch {
            throw HTTPTransportError(code: -1, message: String(describing: error))
        }
    }
}

let pushHub = PushHubServerClient(configuration: configuration, transport: AsyncHTTPClientTransport(client: .shared))
```

## 7. Tests

```swift
import PushNotificationKitTesting

let pushHub = FakePushHubServerClient()
try await ChatNotifier(pushHub: pushHub).messageReceived(message)

let sent = try #require(pushHub.sends.first)
#expect(sent.target == .users(["u-2"]))
#expect(try sent.decodeData(ChatMessagePush.self).conversationID == "c-1")

pushHub.onSend { _, _ throws(PushHubServerError) in throw .rateLimited(retryAfter: .seconds(5)) }
pushHub.onStatus { id, read in .fixture(id: id, status: read < 2 ? .sending : .failed) }
```

## Not in Swift?

The API is plain HTTP:

```bash
curl -sS https://pushhub.example.com:8445/v1/pushes \
  -H "Authorization: Bearer $PUSHHUB_SERVER_KEY" -H 'Content-Type: application/json' \
  -d '{"target":{"type":"users","userIds":["u-123"]},"notification":{"title":"Hi","body":"There","data":{"conversationID":"c-42"}}}'
# 202 {"id":"…","status":"queued",…}  then GET /v1/pushes/{id}, DELETE /v1/pushes/{id} to cancel
```

PushHub's `openapi.json` (OpenAPI 3.1, at the root of the PushHub repository) describes `/v1/pushes`: generate
a client for TypeScript, Kotlin, Python or Go with your usual OpenAPI generator.
