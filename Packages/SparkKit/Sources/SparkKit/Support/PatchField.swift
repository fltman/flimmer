import Foundation

/// One field of a PATCH body that can be set or cleared. Wrap it in an `Optional`: `nil`
/// leaves the field out (unchanged on the server), `.clear` sends an explicit JSON `null`.
public enum PatchField<Value: Encodable & Sendable & Equatable>: Encodable, Sendable, Equatable {
    case set(Value)
    case clear

    /// `.set` for a value, `.clear` for `nil`.
    public init(_ value: Value?) {
        self = value.map(PatchField.set) ?? .clear
    }

    /// The new value (`nil` when cleared).
    public var value: Value? {
        if case .set(let v) = self { return v }
        return nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .set(let v): try c.encode(v)
        case .clear: try c.encodeNil()
        }
    }
}

extension PatchField: ExpressibleByUnicodeScalarLiteral, ExpressibleByExtendedGraphemeClusterLiteral, ExpressibleByStringLiteral
where Value == String {
    public init(stringLiteral value: String) { self = .set(value) }
}
