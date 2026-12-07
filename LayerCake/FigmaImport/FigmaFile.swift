import Foundation

/// A Figma `.fig` file opened up: its document, decoded with the schema it carries, and
/// its images by hash. A `.fig` file is a zip of `canvas.fig` (the document), `images/`
/// (named by SHA-1 hash) and a thumbnail; old files are a bare `canvas.fig`.
struct FigmaFile {
    enum Failure: LocalizedError {
        case notFigma
        case corrupt(String)

        var errorDescription: String? {
            switch self {
            case .notFigma: "This isn't a Figma file."
            case .corrupt(let detail): "The Figma file couldn't be read (\(detail))."
            }
        }
    }

    /// The decoded document: `nodeChanges`, every node in a flat list, and `blobs`.
    let document: KiwiValue
    /// Image files by their hash, as named in image paints.
    let images: [String: Data]

    /// A file made from an already decoded document, as tests build them.
    init(document: KiwiValue, images: [String: Data] = [:]) {
        self.document = document
        self.images = images
    }

    init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        try self.init(data: data)
    }

    init(data: Data) throws {
        var canvas = data
        var images: [String: Data] = [:]
        if data.starts(with: Array("PK".utf8)) {
            let zip = try ZipArchive(data: data)
            guard let entry = zip.entries.first(where: { $0.name == "canvas.fig" }) else { throw Failure.notFigma }
            canvas = try zip.contents(of: entry)
            for entry in zip.entries where entry.name.hasPrefix("images/") {
                images[String(entry.name.dropFirst("images/".count))] = try zip.contents(of: entry)
            }
        }
        document = try Self.decodeCanvas(canvas)
        self.images = images
    }

    /// Reads `canvas.fig`: the header, then the schema and the document, each a
    /// little-endian length and compressed bytes.
    static func decodeCanvas(_ data: Data) throws -> KiwiValue {
        let bytes = [UInt8](data)
        guard bytes.count > 12, bytes.starts(with: Array("fig-kiwi".utf8)) else { throw Failure.notFigma }
        var offset = 12
        var chunks: [Data] = []
        while offset + 4 <= bytes.count {
            let length = Int(UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
                             | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24)
            offset += 4
            guard offset + length <= bytes.count else { throw Failure.corrupt("truncated") }
            chunks.append(Data(bytes[offset..<offset + length]))
            offset += length
        }
        guard chunks.count >= 2 else { throw Failure.corrupt("missing document") }
        let schema = try KiwiSchema(data: try inflate(chunks[0]))
        return try schema.decode("Message", from: try inflate(chunks[1]))
    }

    /// Undoes either compression Figma uses: zstd, or raw deflate.
    static func inflate(_ data: Data) throws -> Data {
        if Zstd.isCompressed(data) { return try Zstd.decompress(data) }
        do {
            return try (data as NSData).decompressed(using: .zlib) as Data
        } catch {
            throw Failure.corrupt("unknown compression")
        }
    }
}

/// Just enough of the zip format to read a Figma file: entries stored or deflated.
struct ZipArchive {
    struct Entry {
        var name: String
        var method: UInt16
        var compressedSize: Int
        var size: Int
        var headerOffset: Int
    }

    let data: Data
    let entries: [Entry]

    init(data: Data) throws {
        self.data = data
        let count = data.count
        // The end-of-central-directory record is in the last 64 KB or so.
        var end: Int?
        var i = count - 22
        while i >= max(0, count - 65_557) {
            if Self.u32(data, i) == 0x0605_4B50 { end = i; break }
            i -= 1
        }
        guard let end else { throw FigmaFile.Failure.corrupt("no zip directory") }
        var entryCount = Int(Self.u16(data, end + 10))
        var directory = Int(Self.u32(data, end + 16))
        // Zip64: the real numbers are in the zip64 end record.
        if directory == 0xFFFF_FFFF || entryCount == 0xFFFF, end >= 20, Self.u32(data, end - 20) == 0x0706_4B50 {
            let record = Int(Self.u64(data, end - 12))
            entryCount = Int(Self.u64(data, record + 32))
            directory = Int(Self.u64(data, record + 48))
        }
        var entries: [Entry] = []
        var p = directory
        for _ in 0..<entryCount {
            guard p + 46 <= count, Self.u32(data, p) == 0x0201_4B50 else { throw FigmaFile.Failure.corrupt("bad zip entry") }
            let method = Self.u16(data, p + 10)
            var compressed = Int(Self.u32(data, p + 20))
            var size = Int(Self.u32(data, p + 24))
            let nameLength = Int(Self.u16(data, p + 28))
            let extraLength = Int(Self.u16(data, p + 30))
            let commentLength = Int(Self.u16(data, p + 32))
            var offset = Int(Self.u32(data, p + 42))
            let name = String(decoding: data[data.startIndex + p + 46 ..< data.startIndex + p + 46 + nameLength], as: UTF8.self)
            // Zip64 sizes and offset, in that order, for the fields that overflowed.
            var e = p + 46 + nameLength
            let extraEnd = e + extraLength
            while e + 4 <= extraEnd {
                let id = Self.u16(data, e), length = Int(Self.u16(data, e + 2))
                if id == 1 {
                    var f = e + 4
                    if size == 0xFFFF_FFFF { size = Int(Self.u64(data, f)); f += 8 }
                    if compressed == 0xFFFF_FFFF { compressed = Int(Self.u64(data, f)); f += 8 }
                    if offset == 0xFFFF_FFFF { offset = Int(Self.u64(data, f)) }
                }
                e += 4 + length
            }
            entries.append(Entry(name: name, method: method, compressedSize: compressed, size: size, headerOffset: offset))
            p = extraEnd + commentLength
        }
        self.entries = entries
    }

    func contents(of entry: Entry) throws -> Data {
        let h = entry.headerOffset
        guard Self.u32(data, h) == 0x0403_4B50 else { throw FigmaFile.Failure.corrupt("bad zip header") }
        let start = h + 30 + Int(Self.u16(data, h + 26)) + Int(Self.u16(data, h + 28))
        guard start + entry.compressedSize <= data.count else { throw FigmaFile.Failure.corrupt("truncated zip") }
        let bytes = data.subdata(in: data.startIndex + start ..< data.startIndex + start + entry.compressedSize)
        switch entry.method {
        case 0: return bytes
        case 8: return try (bytes as NSData).decompressed(using: .zlib) as Data
        default: throw FigmaFile.Failure.corrupt("zip method \(entry.method)")
        }
    }

    private static func u16(_ d: Data, _ i: Int) -> UInt16 {
        let s = d.startIndex + i
        return UInt16(d[s]) | UInt16(d[s + 1]) << 8
    }

    private static func u32(_ d: Data, _ i: Int) -> UInt32 {
        let s = d.startIndex + i
        return UInt32(d[s]) | UInt32(d[s + 1]) << 8 | UInt32(d[s + 2]) << 16 | UInt32(d[s + 3]) << 24
    }

    private static func u64(_ d: Data, _ i: Int) -> UInt64 {
        UInt64(u32(d, i)) | UInt64(u32(d, i + 4)) << 32
    }
}
