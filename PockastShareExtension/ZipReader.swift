import Foundation

/// Minimal ZIP archive reader supporting Stored (method 0) and Deflated (method 8) entries.
struct ZipReader {
    private let data: Data

    init(data: Data) { self.data = data }

    /// Returns the decompressed contents of the named file, or nil if not found / unsupported.
    func extract(filename: String) -> Data? {
        guard let entry = locateEntry(named: filename) else { return nil }

        // Skip local file header to find actual compressed bytes
        guard entry.localOffset + 30 <= data.count else { return nil }
        let fileNameLen = Int(readUInt16(at: entry.localOffset + 26))
        let extraLen    = Int(readUInt16(at: entry.localOffset + 28))
        let dataStart   = entry.localOffset + 30 + fileNameLen + extraLen

        guard dataStart + entry.compressedSize <= data.count else { return nil }
        let compressed = data.subdata(in: dataStart ..< dataStart + entry.compressedSize)

        switch entry.method {
        case 0: return compressed                          // Stored
        case 8: return ZlibInflate(compressed, entry.uncompressedSize)  // Deflated
        default: return nil
        }
    }

    // MARK: - Private

    private struct Entry {
        let localOffset:    Int
        let compressedSize: Int
        let uncompressedSize: Int
        let method: UInt16
    }

    private func locateEntry(named name: String) -> Entry? {
        guard let eocd = findEOCD() else { return nil }
        let cdOffset = Int(readUInt32(at: eocd + 16))
        let cdSize   = Int(readUInt32(at: eocd + 12))

        var pos = cdOffset
        while pos + 46 <= cdOffset + cdSize {
            guard readUInt32(at: pos) == 0x02014b50 else { break }

            let method           = readUInt16(at: pos + 10)
            let compressedSize   = Int(readUInt32(at: pos + 20))
            let uncompressedSize = Int(readUInt32(at: pos + 24))
            let nameLen          = Int(readUInt16(at: pos + 28))
            let extraLen         = Int(readUInt16(at: pos + 30))
            let commentLen       = Int(readUInt16(at: pos + 32))
            let localOffset      = Int(readUInt32(at: pos + 42))

            let nameStart = pos + 46
            if nameStart + nameLen <= data.count,
               let entryName = String(data: data[nameStart ..< nameStart + nameLen], encoding: .utf8),
               entryName == name {
                return Entry(localOffset: localOffset,
                             compressedSize: compressedSize,
                             uncompressedSize: uncompressedSize,
                             method: method)
            }

            pos += 46 + nameLen + extraLen + commentLen
        }
        return nil
    }

    /// Search backwards from the end of the file for the End of Central Directory signature.
    private func findEOCD() -> Int? {
        let minSearch = max(0, data.count - 65_558)
        var i = data.count - 22
        while i >= minSearch {
            if readUInt32(at: i) == 0x06054b50 { return i }
            i -= 1
        }
        return nil
    }

    private func readUInt16(at offset: Int) -> UInt16 {
        guard offset + 2 <= data.count else { return 0 }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private func readUInt32(at offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset])
             | (UInt32(data[offset + 1]) << 8)
             | (UInt32(data[offset + 2]) << 16)
             | (UInt32(data[offset + 3]) << 24)
    }
}
