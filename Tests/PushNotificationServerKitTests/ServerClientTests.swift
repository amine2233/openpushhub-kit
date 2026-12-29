import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization
import Testing
@testable import PushNotificationServerKit

@Suite("OpenPushHubServerClient requests")
struct ServerClientRequestTests {
    @Test("send: POST /v1/pushes with the server key, the app id, an idempotency key and the body")
    func send() async throws {
        let transport = ScriptedTransport([ServerFixtures.json(
            202,
            ServerFixtures.push(status: "queued", pending: 1)
        )])
        let receipt = try await ServerFixtures.client(transport).send(
            .alert(title: "Hi", body: "There"),
            toUsers: ["u-123"]
        )

        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://openpushhub.example.com:8445/v1/pushes")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(ServerFixtures.serverKey)")
        #expect(request.value(forHTTPHeaderField: "X-OpenPushHub-App-Id") == ServerFixtures.appID)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(UUID(uuidString: request.value(forHTTPHeaderField: "Idempotency-Key") ?? "") != nil)
        #expect(request.value(forHTTPHeaderField: "X-OpenPushHub-Client-Key") == nil)

        let body = try #require(request.bodyJSON)
        #expect(body["target"] as? NSDictionary == ["type": "users", "userIds": ["u-123"]])
        let notification = try #require(body["notification"] as? [String: Any])
        #expect(notification["title"] as? String == "Hi")
        #expect(notification["pushType"] as? String == "alert")

        #expect(receipt.id.uuidString == ServerFixtures.pushID)
        #expect(receipt.status == .queued)
        #expect(receipt.progress.pending == 1)
        #expect(receipt.countsByPlatform["ios"]?.pending == 1)
        #expect(receipt.message.data["orderId"] == .string("1234"))
        #expect(receipt.target == .users(["u-123"]))
        #expect(receipt.completedAt != nil)
    }

    @Test("a caller idempotency key is sent as is; typed data is encoded")
    func idempotencyKeyAndData() async throws {
        let transport = ScriptedTransport([ServerFixtures.json(202, ServerFixtures.push(status: "queued"))])
        struct Refresh: Codable { var scope: String }
        let client = ServerFixtures.client(transport)
        _ = try await client.send(
            PushMessage.background().withData(Refresh(scope: "inbox")),
            to: .all,
            idempotencyKey: "job-42"
        )

        let request = try #require(transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == "job-42")
        let notification = try #require(request.bodyJSON?["notification"] as? [String: Any])
        #expect(notification["data"] as? NSDictionary == ["scope": "inbox"])
        #expect(notification["contentAvailable"] as? Bool == true)
        #expect(notification["pushType"] as? String == "background")
    }

    @Test("sendSilent sends a background push with the data")
    func sendSilent() async throws {
        let transport = ScriptedTransport([ServerFixtures.json(202, ServerFixtures.push(status: "queued"))])
        struct Refresh: Codable { var kind: String }
        _ = try await ServerFixtures.client(transport).sendSilent(
            data: Refresh(kind: "refresh"),
            to: .user("u-1")
        )

        let notification = try #require(transport.requests.first?.bodyJSON?["notification"] as? [String: Any])
        #expect(notification["pushType"] as? String == "background")
        #expect(notification["title"] == nil)
        #expect(notification["data"] as? NSDictionary == ["kind": "refresh"])
    }

    @Test("status and cancel: GET / DELETE /v1/pushes/{id}")
    func statusAndCancel() async throws {
        let transport = ScriptedTransport([
            ServerFixtures.json(200, ServerFixtures.push(status: "sending", sent: 1, pending: 2)),
            ServerFixtures.json(200, ServerFixtures.push(status: "cancelled", sent: 1))
        ])
        let client = ServerFixtures.client(transport)
        let id = try #require(UUID(uuidString: ServerFixtures.pushID))

        let status = try await client.status(of: id)
        let cancelled = try await client.cancel(id)

        #expect(transport.requests.map(\.httpMethod) == ["GET", "DELETE"])
        #expect(transport.requests.map { $0.url?.path } == [
            "/v1/pushes/\(ServerFixtures.pushID)",
            "/v1/pushes/\(ServerFixtures.pushID)"
        ])
        #expect(status.status == .sending)
        #expect(status.isFinished == false)
        #expect(cancelled.status == .cancelled)
        #expect(cancelled.isFinished)
    }

    @Test("health is unauthenticated; verifyCredentials treats 404 as accepted")
    func healthAndCredentials() async throws {
        let transport = ScriptedTransport([
            ServerFixtures.json(200, #"{"status":"ok","version":"0.1.0"}"#),
            ServerFixtures.error(404, code: "not_found", reason: "push not found")
        ])
        let client = ServerFixtures.client(transport)
        let health = try await client.health()
        try await client.verifyCredentials()

        #expect(health == OpenPushHubHealth(status: "ok", version: "0.1.0"))
        #expect(transport.requests[0].url?.path == "/health")
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == nil)
        #expect(transport.requests[1].url?.path == "/v1/pushes/00000000-0000-0000-0000-000000000000")
    }

    @Test("invalid messages and targets fail before any request")
    func localValidation() async {
        let transport = ScriptedTransport([])
        let client = ServerFixtures.client(transport)
        await #expect(throws: OpenPushHubServerError.invalidRequest(.missingText)) {
            try await client.send(.alert(), to: .all)
        }
        await #expect(throws: OpenPushHubServerError.invalidRequest(.emptyTarget)) {
            try await client.send(.alert(title: "x"), toUsers: [])
        }
        await #expect(throws: OpenPushHubServerError.invalidRequest(.dataNotAnObject)) {
            try await client.send(.alert(title: "x"), to: .all, data: [1, 2])
        }
        #expect(transport.requests.isEmpty)
    }
}

@Suite("OpenPushHubServerClient errors")
struct ServerClientErrorTests {
    func failure(_ answer: ScriptedTransport.Answer) async -> OpenPushHubServerError? {
        let client = ServerFixtures.client(ScriptedTransport([answer]), retryPolicy: .none)
        do {
            _ = try await client.status(of: UUID())
            return nil
        } catch {
            return error
        }
    }

    @Test("401 / 403 → unauthorized")
    func unauthorized() async throws {
        let error = try #require(await failure(ServerFixtures.error(
            401,
            code: "unauthorized",
            reason: "missing or unknown server key"
        )))
        guard case let .unauthorized(apiError) = error else { Issue.record("got \(error)"); return }

        #expect(apiError.reason == "missing or unknown server key")
        #expect(error.errorDescription?.contains(ServerFixtures.serverKey) == false)
        let forbidden = try #require(await failure(ServerFixtures.error(
            403,
            code: "forbidden",
            reason: "nope"
        )))
        #expect(forbidden.apiError?.statusCode == 403)
    }

    @Test("422 → validation with the fields")
    func validation() async throws {
        let error = try #require(await failure(ServerFixtures.error(
            422,
            code: "validation_failed",
            reason: "invalid notification",
            fields: #"{"title":["an alert needs a title or a body"]}"#
        )))
        guard case .validation = error else { Issue.record("got \(error)"); return }

        #expect(error.fields == ["title": ["an alert needs a title or a body"]])
        #expect(error.errorDescription?.contains("title: an alert needs a title or a body") == true)
    }

    @Test("404 → notFound, 409 → conflict, 500 → server, 429 → rateLimited(Retry-After)")
    func otherStatuses() async {
        #expect(await failure(ServerFixtures.error(404, code: "not_found", reason: "x"))?.apiError?
            .code == .notFound)
        if case .conflict? = await failure(ServerFixtures.error(
            409,
            code: "conflict",
            reason: "push already completed"
        )) {} else {
            Issue.record("expected conflict")
        }
        if case .server? = await failure(ServerFixtures.json(500, "oops")) {}
        else { Issue.record("expected server") }
        #expect(await failure(ServerFixtures.error(
            429,
            code: "rate_limited",
            reason: "slow down",
            headers: ["Retry-After": "12"]
        ))
            == .rateLimited(retryAfter: .seconds(12)))
    }

    @Test("an unreadable 2xx body → invalidResponse")
    func invalidBody() async {
        guard case .invalidResponse? = await failure(ServerFixtures.json(200, "{}")) else {
            Issue.record("expected invalidResponse")
            return
        }
    }

    @Test("a transport failure → transport")
    func transport() async {
        let error = await failure(.failure(HTTPTransportError(URLError(.timedOut))))
        #expect(error == .transport(HTTPTransportError(URLError(.timedOut))))
        #expect(error?.isTransient == true)
    }
}

@Suite("OpenPushHubServerClient retries")
struct ServerClientRetryTests {
    let pushID = UUID(uuidString: ServerFixtures.pushID)!

    @Test("GET is retried on 503 and network errors, with backoff")
    func getRetried() async throws {
        let transport = ScriptedTransport([
            ServerFixtures.error(503, code: "unavailable", reason: "busy"),
            .failure(HTTPTransportError(URLError(.timedOut))),
            ServerFixtures.json(200, ServerFixtures.push(status: "completed", sent: 1))
        ])
        let sleeper = RecordingSleeper()
        let receipt = try await ServerFixtures.client(transport, sleeper: sleeper).status(of: pushID)
        #expect(receipt.status == .completed)
        #expect(transport.requests.count == 3)
        #expect(sleeper.recorded == [.milliseconds(500), .seconds(1)])
    }

    @Test("POST is NOT retried after a 5xx or a timeout: OpenPushHub may have stored the push")
    func postNotRetriedWhenAmbiguous() async {
        for answer in [
            ServerFixtures.error(503, code: "unavailable", reason: "busy"),
            ScriptedTransport.Answer.failure(HTTPTransportError(URLError(.timedOut)))
        ] {
            let transport = ScriptedTransport([
                answer,
                ServerFixtures.json(202, ServerFixtures.push(status: "queued"))
            ])
            await #expect(throws: OpenPushHubServerError.self) {
                try await ServerFixtures.client(transport).sendToAll(.alert(title: "x"))
            }
            #expect(transport.requests.count == 1)
        }
    }

    @Test("POST is retried on 429 and when the connection failed before sending, with the same key")
    func postRetriedWhenSafe() async throws {
        let transport = ScriptedTransport([
            ServerFixtures.error(429, code: "rate_limited", reason: "slow", headers: ["Retry-After": "2"]),
            .failure(HTTPTransportError(URLError(.cannotConnectToHost))),
            ServerFixtures.json(202, ServerFixtures.push(status: "queued"))
        ])
        let sleeper = RecordingSleeper()
        _ = try await ServerFixtures.client(transport, sleeper: sleeper).sendToAll(.alert(title: "x"))
        #expect(transport.requests.count == 3)
        #expect(sleeper.recorded == [.seconds(2), .seconds(1)])
        let keys = Set(transport.requests.compactMap { $0.value(forHTTPHeaderField: "Idempotency-Key") })
        #expect(keys.count == 1)
    }

    @Test("a Retry-After longer than maxDelay is thrown, not waited")
    func retryAfterTooLong() async {
        let transport = ScriptedTransport([
            ServerFixtures.error(429, code: "rate_limited", reason: "slow", headers: ["Retry-After": "120"])
        ])
        await #expect(throws: OpenPushHubServerError.rateLimited(retryAfter: .seconds(120))) {
            try await ServerFixtures.client(transport).status(of: pushID)
        }
        #expect(transport.requests.count == 1)
    }

    @Test("4xx and cancellation are never retried")
    func notRetried() async {
        let transport = ScriptedTransport([
            ServerFixtures.error(401, code: "unauthorized", reason: "bad key"),
            .failure(HTTPTransportError(URLError(.cancelled)))
        ])
        let client = ServerFixtures.client(transport)
        await #expect(throws: OpenPushHubServerError.self) { try await client.status(of: pushID) }
        await #expect(throws: OpenPushHubServerError.self) { try await client.status(of: pushID) }
        #expect(transport.requests.count == 2)
    }
}

@Suite("waitUntilFinished")
struct WaitTests {
    let pushID = UUID(uuidString: ServerFixtures.pushID)!

    @Test("polls until final and reports each change once")
    func waitsUntilFinal() async throws {
        let transport = ScriptedTransport([
            ServerFixtures.json(200, ServerFixtures.push(status: "queued", pending: 1)),
            ServerFixtures.json(200, ServerFixtures.push(status: "queued", pending: 1)),
            ServerFixtures.json(200, ServerFixtures.push(status: "sending", pending: 1)),
            ServerFixtures.json(
                200,
                ServerFixtures.push(status: "failed", invalidTokens: 1, error: "1 device token invalid")
            )
        ])
        let seen = Recorder<PushStatus>()
        let final = try await ServerFixtures.client(transport).waitUntilFinished(
            pushID,
            timeout: .seconds(5),
            pollInterval: .milliseconds(1),
            onProgress: { seen.append($0.status) }
        )
        #expect(final.status == .failed)
        #expect(final.progress.invalidTokens == 1)
        #expect(final.error == "1 device token invalid")
        #expect(seen.values == [.queued, .sending, .failed])
        #expect(transport.requests.count == 4)
    }

    @Test("throws timedOut with the last receipt")
    func timesOut() async throws {
        let answers = Array(
            repeating: ServerFixtures.json(200, ServerFixtures.push(status: "sending", pending: 3)),
            count: 200
        )
        let client = ServerFixtures.client(ScriptedTransport(answers))
        let error = await #expect(throws: OpenPushHubServerError.self) {
            try await client.waitUntilFinished(
                pushID,
                timeout: .milliseconds(30),
                pollInterval: .milliseconds(5)
            )
        }
        guard case let .timedOut(receipt)? = error
        else { Issue.record("got \(String(describing: error))"); return }

        #expect(receipt.status == .sending)
        #expect(receipt.progress.pending == 3)
    }
}

/// Collects values from a `@Sendable` closure.
final class Recorder<Value: Sendable>: Sendable {
    private let storage = Synchronization.Mutex<[Value]>([])

    var values: [Value] {
        storage.withLock { $0 }
    }

    func append(_ value: Value) {
        storage.withLock { $0.append(value) }
    }
}
