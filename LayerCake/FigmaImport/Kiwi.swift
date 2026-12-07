import Foundation

/// A value decoded from Kiwi, the binary format Figma saves documents in. Messages and
/// structs become objects keyed by field name, enums their value's name.
enum KiwiValue {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case bytes(Data)
    case array([KiwiValue])
    case object([String: KiwiValue])

    subscript(key: String) -> KiwiValue? {
        if case .object(let fields) = self { return fields[key] }
        return nil
    }

    var object: [String: KiwiValue]? { if case .object(let o) = self { o } else { nil } }
    var array: [KiwiValue] { if case .array(let a) = self { a } else { [] } }
    var string: String? { if case .string(let s) = self { s } else { nil } }
    var bytes: Data? { if case .bytes(let b) = self { b } else { nil } }

    var bool: Bool? {
        switch self {
        case .bool(let b): b
        case .int(let i): i != 0
        default: nil
        }
    }

    var double: Double? {
        switch self {
        case .double(let d): d
        case .int(let i): Double(i)
        default: nil
        }
    }

    var int: Int? {
        switch self {
        case .int(let i): i
        case .double(let d): Int(d)
        default: nil
        }
    }
}

/// A Kiwi schema, read from the start of a Figma document: the types its message is
/// made of, so the document can be decoded without knowing Figma's types in advance.
struct KiwiSchema {
    enum Kind: UInt8 { case enumeration = 0, structure = 1, message = 2 }

    struct Field {
        var name: String
        /// A built-in type when negative, else a definition's index.
        var type: Int
        var isArray: Bool
        /// An enum case's value, or a message field's number.
        var value: Int
    }

    struct Definition {
        var name: String
        var kind: Kind
        var fields: [Field]
        /// Message fields by number, and enum names by value.
        var fieldsByValue: [Int: Int] = [:]
    }

    enum Failure: Error { case corrupt(String) }

    private(set) var definitions: [Definition] = []
    private var indexByName: [String: Int] = [:]

    init(data: Data) throws {
        var reader = KiwiReader(data)
        let count = try reader.varUInt()
        for _ in 0..<count {
            let name = try reader.string()
            guard let kind = Kind(rawValue: try reader.byte()) else { throw Failure.corrupt("kind") }
            var fields: [Field] = []
            for _ in 0..<(try reader.varUInt()) {
                let fieldName = try reader.string()
                let type = try reader.varInt()
                let isArray = try reader.byte() == 1
                let value = try reader.varUInt()
                fields.append(Field(name: fieldName, type: type, isArray: isArray, value: value))
            }
            var definition = Definition(name: name, kind: kind, fields: fields)
            for (i, field) in fields.enumerated() { definition.fieldsByValue[field.value] = i }
            indexByName[name] = definitions.count
            definitions.append(definition)
        }
        for definition in definitions {
            for field in definition.fields where field.type >= definitions.count {
                throw Failure.corrupt("type \(field.type)")
            }
        }
    }

    /// Decodes `data` as one value of the type named `root`.
    func decode(_ root: String, from data: Data) throws -> KiwiValue {
        guard let index = indexByName[root] else { throw Failure.corrupt("no \(root)") }
        var reader = KiwiReader(data)
        return try decode(definition: index, &reader)
    }

    private func decode(definition index: Int, _ reader: inout KiwiReader) throws -> KiwiValue {
        let definition = definitions[index]
        switch definition.kind {
        case .enumeration:
            let value = try reader.varUInt()
            if let i = definition.fieldsByValue[value] { return .string(definition.fields[i].name) }
            return .int(value)
        case .structure:
            var fields: [String: KiwiValue] = [:]
            fields.reserveCapacity(definition.fields.count)
            for field in definition.fields { fields[field.name] = try decode(field, &reader) }
            return .object(fields)
        case .message:
            var fields: [String: KiwiValue] = [:]
            while true {
                let number = try reader.varUInt()
                if number == 0 { break }
                guard let i = definition.fieldsByValue[number] else { throw Failure.corrupt("field \(number) of \(definition.name)") }
                let field = definition.fields[i]
                fields[field.name] = try decode(field, &reader)
            }
            return .object(fields)
        }
    }

    private func decode(_ field: Field, _ reader: inout KiwiReader) throws -> KiwiValue {
        if field.isArray {
            let count = try reader.varUInt()
            if field.type == -2 { return .bytes(try reader.bytes(count)) }
            var values: [KiwiValue] = []
            values.reserveCapacity(min(count, 1 << 16))
            for _ in 0..<count { values.append(try decodeOne(field.type, &reader)) }
            return .array(values)
        }
        return try decodeOne(field.type, &reader)
    }

    private func decodeOne(_ type: Int, _ reader: inout KiwiReader) throws -> KiwiValue {
        switch type {
        case -1: return .bool(try reader.byte() != 0)
        case -2: return .int(Int(try reader.byte()))
        case -3: return .int(try reader.varInt())
        case -4: return .int(try reader.varUInt())
        case -5: return .double(Double(try reader.varFloat()))
        case -6: return .string(try reader.string())
        case -7: return .int(try reader.varInt64())
        case -8: return .int(Int(truncatingIfNeeded: try reader.varUInt64()))
        default:
            guard type >= 0 else { throw Failure.corrupt("type \(type)") }
            return try decode(definition: type, &reader)
        }
    }
}

/// Reads Kiwi's variable-length numbers, floats and strings from bytes.
struct KiwiReader {
    private let bytes: [UInt8]
    private(set) var index = 0

    init(_ data: Data) { bytes = [UInt8](data) }

    mutating func byte() throws -> UInt8 {
        guard index < bytes.count else { throw KiwiSchema.Failure.corrupt("ran out of bytes") }
        defer { index += 1 }
        return bytes[index]
    }

    mutating func bytes(_ count: Int) throws -> Data {
        guard count >= 0, index + count <= bytes.count else { throw KiwiSchema.Failure.corrupt("ran out of bytes") }
        defer { index += count }
        return Data(bytes[index..<index + count])
    }

    mutating func varUInt() throws -> Int {
        var shift = 0
        var result: UInt32 = 0
        while true {
            let b = try byte()
            result |= UInt32(b & 127) << UInt32(shift)
            shift += 7
            if b & 128 == 0 || shift >= 35 { break }
        }
        return Int(result)
    }

    mutating func varInt() throws -> Int {
        let v = UInt32(try varUInt())
        return Int(Int32(bitPattern: v & 1 != 0 ? ~(v >> 1) : v >> 1))
    }

    mutating func varUInt64() throws -> UInt64 {
        var shift: UInt64 = 0
        var result: UInt64 = 0
        while true {
            let b = try byte()
            result |= UInt64(b & 127) << shift
            shift += 7
            if b & 128 == 0 || shift >= 70 { break }
        }
        return result
    }

    mutating func varInt64() throws -> Int {
        let v = try varUInt64()
        return Int(Int64(bitPattern: v & 1 != 0 ? ~(v >> 1) : v >> 1))
    }

    /// Kiwi's float: zero as one byte, else four bytes with the exponent moved to the
    /// bottom so small numbers compress well.
    mutating func varFloat() throws -> Float {
        guard index < bytes.count else { throw KiwiSchema.Failure.corrupt("ran out of bytes") }
        if bytes[index] == 0 {
            index += 1
            return 0
        }
        guard index + 4 <= bytes.count else { throw KiwiSchema.Failure.corrupt("ran out of bytes") }
        var bits = UInt32(bytes[index]) | UInt32(bytes[index + 1]) << 8 | UInt32(bytes[index + 2]) << 16 | UInt32(bytes[index + 3]) << 24
        index += 4
        bits = (bits << 23) | (bits >> 9)
        return Float(bitPattern: bits)
    }

    mutating func string() throws -> String {
        guard let end = bytes[index...].firstIndex(of: 0) else { throw KiwiSchema.Failure.corrupt("unterminated string") }
        defer { index = end + 1 }
        return String(decoding: bytes[index..<end], as: UTF8.self)
    }
}
