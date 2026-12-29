import Foundation

/// Who receives a push: every device of the app, the devices of some users, or some devices.
///
/// Wire format: `{"type":"all"}`, `{"type":"users","userIds":[…]}`, `{"type":"devices","deviceIds":[…]}`.
public enum PushTarget: Sendable, Hashable, Codable {
    /// Every device of the app, logged in or not.
    case all
    /// Every device attached to one of these external user ids (`identify(userId:)` in the app).
    case users([String])
    /// These OpenPushHub device ids.
    case devices([UUID])

    /// The maximum number of user or device ids in one push.
    public static let maxIDs = 10_000
    /// The maximum length of a user id.
    public static let maxUserIDLength = 256

    /// The devices of one user.
    public static func user(_ userID: String) -> PushTarget {
        .users([userID])
    }

    /// Checks the target the way OpenPushHub does, before any request.
    ///
    /// - Throws: ``PushMessageValidationError``.
    public func validate() throws(PushMessageValidationError) {
        switch self {
        case .all:
            return
        case let .users(ids):
            guard !ids.isEmpty else { throw .emptyTarget }
            guard ids.count <= Self.maxIDs else { throw .tooManyTargetIDs(ids.count) }

            if let invalid = ids.first(where: { $0.isEmpty || $0.count > Self.maxUserIDLength }) {
                throw .invalidUserID(invalid)
            }
        case let .devices(ids):
            guard !ids.isEmpty else { throw .emptyTarget }
            guard ids.count <= Self.maxIDs else { throw .tooManyTargetIDs(ids.count) }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case userIds
        case deviceIds
    }

    /// Decodes the OpenPushHub wire format.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "all":
            self = .all
        case "users":
            self = try .users(container.decode([String].self, forKey: .userIds))
        case "devices":
            self = try .devices(container.decode([UUID].self, forKey: .deviceIds))
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "unknown target type \(other)"
            )
        }
    }

    /// Encodes the OpenPushHub wire format.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .all:
            try container.encode("all", forKey: .type)
        case let .users(ids):
            try container.encode("users", forKey: .type)
            try container.encode(ids, forKey: .userIds)
        case let .devices(ids):
            try container.encode("devices", forKey: .type)
            try container.encode(ids, forKey: .deviceIds)
        }
    }
}

extension PushTarget: CustomStringConvertible {
    /// `all`, `users u-1, u-2` or `devices <uuid>, …` (at most 3 ids, then `+N`).
    public var description: String {
        func list(_ ids: [String]) -> String {
            let shown = ids.prefix(3).joined(separator: ", ")
            return ids.count > 3 ? "\(shown) +\(ids.count - 3)" : shown
        }
        return switch self {
        case .all: "all"
        case let .users(ids): "users \(list(ids))"
        case let .devices(ids): "devices \(list(ids.map(\.uuidString)))"
        }
    }
}
