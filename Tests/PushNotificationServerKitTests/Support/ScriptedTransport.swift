import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization
@testable import PushNotificationServerKit

/// An ``HTTPTransport`` answering from a script and recording every request.
final class ScriptedTransport: HTTPTransport, Sendable {
    enum Answer: Sendable {
        case response(HTTPResponse)
        case failure(HTTPTransportError)
    }

    private let state: Mutex<(answers: [Answer], requests: [URLRequest])>

    init(_ answers: [Answer]) {
        self.state = Mutex((answers, []))
    }

    var requests: [URLRequest] {
        state.withLock { $0.requests }
    }

    func send(_ request: URLRequest) async throws(HTTPTransportError) -> HTTPResponse {
        let answer = state.withLock { state in
            state.requests.append(request)
            return state.answers.isEmpty ? nil : state.answers.removeFirst()
        }
        switch answer {
        case let .response(response)?: return response
        case let .failure(error)?: throw error
        case nil: throw HTTPTransportError(code: -1, message: "no scripted answer left")
        }
    }
}

/// Records the retry delays instead of sleeping.
final class RecordingSleeper: Sendable {
    private let delays = Mutex<[Duration]>([])

    var recorded: [Duration] {
        delays.withLock { $0 }
    }

    func sleep(_ duration: Duration) {
        delays.withLock { $0.append(duration) }
    }
}

enum ServerFixtures {
    static let appID = "838AFBB7-0045-4D85-9BBA-5FF938009546"
    static let serverKey = "sk_ServerKey0123456789abcdefghijABCDEFGHIJwxyz"
    static let pushID = "1B4E28BA-2FA1-11D2-883F-0016D3CCA427"

    static let configuration = try! OpenPushHubServerConfiguration(
        baseURL: "https://openpushhub.example.com:8445",
        appID: appID,
        serverKey: serverKey
    )

    static func client(
        _ transport: ScriptedTransport,
        sleeper: RecordingSleeper = RecordingSleeper(),
        retryPolicy: OpenPushHubServerRetryPolicy = .default
    ) -> OpenPushHubServerClient {
        OpenPushHubServerClient(
            configuration: configuration,
            transport: transport,
            retryPolicy: retryPolicy,
            sleep: { sleeper.sleep($0) }
        )
    }

    static func json(_ status: Int, _ body: String, headers: [String: String] = [:]) -> ScriptedTransport
        .Answer {
        .response(HTTPResponse(
            statusCode: status,
            headers: headers.merging(["Content-Type": "application/json"]) { first, _ in first },
            body: Data(body.utf8)
        ))
    }

    static func error(
        _ status: Int,
        code: String,
        reason: String,
        fields: String? = nil,
        headers: [String: String] = [:]
    ) -> ScriptedTransport.Answer {
        let fieldsJSON = fields.map { #","fields":\#($0)"# } ?? ""
        return json(
            status,
            #"{"error":true,"reason":"\#(reason)","code":"\#(code)"\#(fieldsJSON)}"#,
            headers: headers
        )
    }

    static func push(
        status: String,
        sent: Int = 0,
        failed: Int = 0,
        invalidTokens: Int = 0,
        pending: Int = 0,
        error: String? = nil
    ) -> String {
        let total = sent + failed + invalidTokens + pending
        let errorJSON = error.map { "\"\($0)\"" } ?? "null"
        let counts = """
        {"total":\(total),"pending":\(pending),"sent":\(sent),"failed":\(failed),"invalidTokens":\(
            invalidTokens
        ),"cancelled":0,"skipped":0}
        """
        return """
        {"id":"\(pushID)","appId":"\(appID)","source":"api","status":"\(status)",
         "target":{"type":"users","userIds":["u-123"]},
         "notification":{"title":"Hi","body":"There","sound":"default","contentAvailable":false,"mutableContent":false,
           "pushType":"alert","priority":"high","data":{"orderId":"1234"}},
         "targeted":\(total),"sent":\(sent),"failed":\(failed),"invalidTokens":\(invalidTokens),"pending":\(
             pending
         ),
         "cancelled":0,"skipped":0,"progress":\(counts),"countsByPlatform":{"ios":\(counts)},"series":1,
         "error":\(
             errorJSON
         ),"createdAt":"2026-12-29T08:00:00Z","startedAt":null,"completedAt":"2026-12-29T08:00:01.250Z"}
        """
    }
}

extension URLRequest {
    var bodyJSON: [String: Any]? {
        httpBody.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    }
}
