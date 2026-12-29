import Foundation
import PushNotificationKitTesting
import Testing

/// A backend use case, as an integrator writes it: it depends on the protocol, not on HTTP.
struct ChatNotifier {
    let openPushHub: any OpenPushHubServerAPIClient

    func messageReceived(
        conversationID: String,
        from sender: String,
        to recipient: String
    ) async throws -> PushReceipt {
        try await openPushHub.send(
            .alert(title: sender, body: "New message"),
            toUsers: [recipient],
            data: ChatMessagePush(
                conversationID: conversationID,
                messageID: 1,
                sentAt: Date(timeIntervalSince1970: 0),
                isUrgent: false,
                mentions: [],
                preview: nil
            )
        )
    }
}

@Suite("FakeOpenPushHubServerClient")
struct FakeServerClientTests {
    @Test("records sends with their typed data")
    func recordsSends() async throws {
        let fake = FakeOpenPushHubServerClient()
        let receipt = try await ChatNotifier(openPushHub: fake).messageReceived(
            conversationID: "c-1",
            from: "Sarah",
            to: "u-2"
        )

        let sent = try #require(fake.sends.first)
        #expect(sent.target == .users(["u-2"]))
        #expect(sent.message.title == "Sarah")
        #expect(try sent.decodeData(ChatMessagePush.self).conversationID == "c-1")
        #expect(receipt.status == .queued)
        #expect(fake.calls == [.send(sent.message, sent.target)])
    }

    @Test("status completes by default; wait returns at once")
    func defaultStatus() async throws {
        let fake = FakeOpenPushHubServerClient()
        let receipt = try await fake.sendToAll(.alert(title: "x"))
        let final = try await fake.waitUntilFinished(receipt.id, pollInterval: .milliseconds(1))
        #expect(final.status == .completed)
        #expect(final.progress.sent == 1)
    }

    @Test("scripted outcomes and errors")
    func scripted() async throws {
        let fake = FakeOpenPushHubServerClient()
        fake.onSend { _, _ throws(OpenPushHubServerError) in
            throw .rateLimited(retryAfter: .seconds(3))
        }
        await #expect(throws: OpenPushHubServerError.rateLimited(retryAfter: .seconds(3))) {
            try await fake.sendToAll(.alert(title: "x"))
        }
        fake.onStatus { id, read in
            .fixture(id: id, status: read < 2 ? .sending : .partiallyFailed)
        }
        let final = try await fake.waitUntilFinished(UUID(), pollInterval: .milliseconds(1))
        #expect(final.status == .partiallyFailed)
    }

    @Test("validation runs like the real client")
    func validates() async {
        let fake = FakeOpenPushHubServerClient()
        await #expect(throws: OpenPushHubServerError.invalidRequest(.missingText)) {
            try await fake.sendToAll(.alert())
        }
        #expect(fake.sends.isEmpty)
    }

    @Test("cancel and unknown pushes")
    func cancel() async throws {
        let fake = FakeOpenPushHubServerClient()
        let receipt = try await fake.sendToAll(.alert(title: "x"))
        #expect(try await fake.cancel(receipt.id).status == .cancelled)
        await #expect(throws: OpenPushHubServerError.self) { try await fake.status(of: UUID()) }
    }
}
