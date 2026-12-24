import CoreGraphics
import Foundation

public enum VectorTileError: Error {
    case malformed
}

/// Tuile vectorielle au format Mapbox Vector Tile (MVT 2), lue sans bibliothèque externe.
public struct VectorTile: Sendable {
    public let layers: [String: Layer]

    public static let empty = VectorTile(layers: [:])

    init(layers: [String: Layer]) {
        self.layers = layers
    }

    public init(data: Data) throws {
        var layers: [String: Layer] = [:]
        try data.withUnsafeBytes { raw in
            var reader = ProtobufReader(raw)
            while let field = try reader.nextField() {
                if field == 3 {
                    let layer = try Layer(reader.bytes())
                    layers[layer.name] = layer
                } else {
                    try reader.skip()
                }
            }
        }
        self.layers = layers
    }

    public enum Value: Sendable, Equatable {
        case string(String)
        case number(Double)
        case bool(Bool)
    }

    public enum GeometryType: Int, Sendable {
        case unknown, point, line, polygon
    }

    public struct Layer: Sendable {
        public let name: String
        /// Largeur de la tuile dans l'unité des coordonnées (4096 en général).
        public let extent: Double
        public let features: [Feature]
        let keys: [String: Int]
        let values: [Value]

        fileprivate init(_ raw: UnsafeRawBufferPointer) throws {
            var reader = ProtobufReader(raw)
            var name = ""
            var extent = 4096.0
            var keys: [String: Int] = [:]
            var keyCount = 0
            var values: [Value] = []
            var features: [Feature] = []
            while let field = try reader.nextField() {
                switch field {
                case 1: name = try reader.string()
                case 2: if let feature = try Feature(reader.bytes()) { features.append(feature) }
                case 3:
                    keys[try reader.string()] = keyCount
                    keyCount += 1
                case 4: values.append(try Self.value(reader.bytes()))
                case 5: extent = Double(try reader.varint())
                default: try reader.skip()
                }
            }
            guard extent > 0 else { throw VectorTileError.malformed }
            self.name = name
            self.extent = extent
            self.keys = keys
            self.values = values
            self.features = features
        }

        private static func value(_ raw: UnsafeRawBufferPointer) throws -> Value {
            var reader = ProtobufReader(raw)
            var value = Value.string("")
            while let field = try reader.nextField() {
                switch field {
                case 1: value = .string(try reader.string())
                case 2: value = .number(Double(Float(bitPattern: try reader.fixed32())))
                case 3: value = .number(Double(bitPattern: try reader.fixed64()))
                case 4: value = .number(Double(Int64(bitPattern: try reader.varint())))
                case 5: value = .number(Double(try reader.varint()))
                case 6: value = .number(Double(zigzag(try reader.varint())))
                case 7: value = .bool(try reader.varint() != 0)
                default: try reader.skip()
                }
            }
            return value
        }

        /// Attribut d'un élément, ou `nil` s'il ne le porte pas.
        public func value(_ key: String, of feature: Feature) -> Value? {
            guard let index = keys[key] else { return nil }
            var i = 0
            while i + 1 < feature.tags.count {
                if Int(feature.tags[i]) == index {
                    let v = Int(feature.tags[i + 1])
                    return v < values.count ? values[v] : nil
                }
                i += 2
            }
            return nil
        }

        public func string(_ key: String, of feature: Feature) -> String? {
            if case .string(let text)? = value(key, of: feature) { text } else { nil }
        }

        /// Nombre, y compris écrit sous forme de texte (altitudes d'OpenStreetMap).
        public func number(_ key: String, of feature: Feature) -> Double? {
            switch value(key, of: feature) {
            case .number(let number)?: number
            case .string(let text)?: Double(text)
            default: nil
            }
        }
    }

    public struct Feature: Sendable {
        public let type: GeometryType
        /// Points, lignes ou contours, en unités de la tuile.
        public let parts: [[CGPoint]]
        /// Emprise de `parts`.
        public let bounds: CGRect
        let tags: [UInt32]

        fileprivate init?(_ raw: UnsafeRawBufferPointer) throws {
            var reader = ProtobufReader(raw)
            var type = GeometryType.unknown
            var tags: [UInt32] = []
            var parts: [[CGPoint]] = []
            while let field = try reader.nextField() {
                switch field {
                case 2:
                    var packed = ProtobufReader(try reader.bytes())
                    while !packed.isAtEnd { tags.append(UInt32(truncatingIfNeeded: try packed.varint())) }
                case 3: type = GeometryType(rawValue: Int(truncatingIfNeeded: try reader.varint())) ?? .unknown
                case 4: parts = try Self.geometry(try reader.bytes())
                default: try reader.skip()
                }
            }
            guard type != .unknown, let first = parts.first?.first else { return nil }
            var (minX, minY, maxX, maxY) = (first.x, first.y, first.x, first.y)
            for part in parts {
                for p in part {
                    minX = min(minX, p.x)
                    maxX = max(maxX, p.x)
                    minY = min(minY, p.y)
                    maxY = max(maxY, p.y)
                }
            }
            self.type = type
            self.tags = tags
            self.parts = parts
            bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }

        private static func geometry(_ raw: UnsafeRawBufferPointer) throws -> [[CGPoint]] {
            var reader = ProtobufReader(raw)
            var parts: [[CGPoint]] = []
            var current: [CGPoint] = []
            var (x, y) = (Int64(0), Int64(0))
            while !reader.isAtEnd {
                let command = try reader.varint()
                switch command & 7 {
                case 1, 2:
                    for _ in 0..<(command >> 3) {
                        x &+= zigzag(try reader.varint())
                        y &+= zigzag(try reader.varint())
                        if command & 7 == 1 {
                            if !current.isEmpty { parts.append(current) }
                            current = []
                        }
                        current.append(CGPoint(x: Double(x), y: Double(y)))
                    }
                case 7: break // contour fermé : le remplissage le referme lui-même
                default: throw VectorTileError.malformed
                }
            }
            if !current.isEmpty { parts.append(current) }
            return parts
        }
    }
}

private func zigzag(_ n: UInt64) -> Int64 {
    Int64(bitPattern: n >> 1) ^ -Int64(bitPattern: n & 1)
}

/// Lecture minimale du format Protocol Buffers ; toute donnée tronquée lève une erreur.
struct ProtobufReader {
    private let raw: UnsafeRawBufferPointer
    private var position = 0
    private var wireType = 0

    init(_ raw: UnsafeRawBufferPointer) {
        self.raw = raw
    }

    var isAtEnd: Bool { position >= raw.count }

    mutating func nextField() throws -> Int? {
        guard !isAtEnd else { return nil }
        let key = try varint()
        wireType = Int(key & 7)
        return Int(truncatingIfNeeded: key >> 3)
    }

    mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while position < raw.count, shift < 64 {
            let byte = raw[position]
            position += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        throw VectorTileError.malformed
    }

    mutating func bytes() throws -> UnsafeRawBufferPointer {
        guard wireType == 2 else { throw VectorTileError.malformed }
        let length = try varint()
        guard length <= UInt64(raw.count - position) else { throw VectorTileError.malformed }
        defer { position += Int(length) }
        return UnsafeRawBufferPointer(rebasing: raw[position..<position + Int(length)])
    }

    mutating func string() throws -> String {
        String(decoding: try bytes(), as: UTF8.self)
    }

    mutating func fixed32() throws -> UInt32 {
        guard raw.count - position >= 4 else { throw VectorTileError.malformed }
        defer { position += 4 }
        return UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: position, as: UInt32.self))
    }

    mutating func fixed64() throws -> UInt64 {
        guard raw.count - position >= 8 else { throw VectorTileError.malformed }
        defer { position += 8 }
        return UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: position, as: UInt64.self))
    }

    mutating func skip() throws {
        switch wireType {
        case 0: _ = try varint()
        case 1: _ = try fixed64()
        case 2: _ = try bytes()
        case 5: _ = try fixed32()
        default: throw VectorTileError.malformed
        }
    }
}
