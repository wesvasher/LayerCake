import Foundation
import libzstd

/// Zstandard decompression, for the documents inside newer Figma files.
enum Zstd {
    enum Failure: Error { case corrupt(String) }

    /// The bytes `data` was compressed from.
    static func decompress(_ data: Data) throws -> Data {
        guard let stream = ZSTD_createDStream() else { throw Failure.corrupt("no memory") }
        defer { ZSTD_freeDStream(stream) }
        ZSTD_initDStream(stream)
        var output = Data()
        let chunkSize = ZSTD_DStreamOutSize()
        var chunk = [UInt8](repeating: 0, count: chunkSize)
        try data.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            var input = ZSTD_inBuffer(src: source.baseAddress, size: source.count, pos: 0)
            while input.pos < input.size {
                let produced = try chunk.withUnsafeMutableBytes { buffer -> Int in
                    var out = ZSTD_outBuffer(dst: buffer.baseAddress, size: buffer.count, pos: 0)
                    let result = ZSTD_decompressStream(stream, &out, &input)
                    if ZSTD_isError(result) != 0 {
                        throw Failure.corrupt(String(cString: ZSTD_getErrorName(result)))
                    }
                    return out.pos
                }
                output.append(chunk, count: produced)
            }
            // Flush anything still held back once the input has all been read.
            while true {
                let produced = try chunk.withUnsafeMutableBytes { buffer -> Int in
                    var out = ZSTD_outBuffer(dst: buffer.baseAddress, size: buffer.count, pos: 0)
                    let result = ZSTD_decompressStream(stream, &out, &input)
                    if ZSTD_isError(result) != 0 {
                        throw Failure.corrupt(String(cString: ZSTD_getErrorName(result)))
                    }
                    return out.pos
                }
                if produced == 0 { break }
                output.append(chunk, count: produced)
            }
        }
        return output
    }

    /// Whether `data` starts like a zstd frame.
    static func isCompressed(_ data: Data) -> Bool {
        data.prefix(4) == Data([0x28, 0xB5, 0x2F, 0xFD])
    }
}
