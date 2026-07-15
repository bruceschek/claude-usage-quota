import Foundation

/// Minimal ZIP writer producing *stored* (uncompressed, method 0) entries.
///
/// An .xlsx file is just a ZIP of XML parts. Stored entries are fully valid —
/// Excel and Numbers open them without complaint — so we avoid pulling in zlib
/// or the Compression framework just to deflate. The only non-trivial piece is
/// CRC32, which each ZIP entry header requires; it's the standard reflected
/// table-based algorithm.
enum ZipArchive {
    struct Entry {
        let name: String
        let data: Data
    }

    /// Build a ZIP archive from the given entries (order preserved).
    static func archive(_ entries: [Entry]) -> Data {
        var output = Data()
        var central = Data()
        var offsets: [Int] = []

        for entry in entries {
            offsets.append(output.count)
            let nameBytes = Array(entry.name.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)

            // Local file header.
            output.append(le32(0x0403_4b50))   // signature
            output.append(le16(20))            // version needed
            output.append(le16(0))             // flags
            output.append(le16(0))             // method 0 = stored
            output.append(le16(0))             // mod time
            output.append(le16(0))             // mod date
            output.append(le32(crc))
            output.append(le32(size))          // compressed size
            output.append(le32(size))          // uncompressed size
            output.append(le16(UInt16(nameBytes.count)))
            output.append(le16(0))             // extra field length
            output.append(contentsOf: nameBytes)
            output.append(entry.data)
        }

        // Central directory.
        let centralStart = output.count
        for (i, entry) in entries.enumerated() {
            let nameBytes = Array(entry.name.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)

            central.append(le32(0x0201_4b50))  // central dir signature
            central.append(le16(20))           // version made by
            central.append(le16(20))           // version needed
            central.append(le16(0))            // flags
            central.append(le16(0))            // method
            central.append(le16(0))            // mod time
            central.append(le16(0))            // mod date
            central.append(le32(crc))
            central.append(le32(size))
            central.append(le32(size))
            central.append(le16(UInt16(nameBytes.count)))
            central.append(le16(0))            // extra length
            central.append(le16(0))            // comment length
            central.append(le16(0))            // disk number start
            central.append(le16(0))            // internal attrs
            central.append(le32(0))            // external attrs
            central.append(le32(UInt32(offsets[i])))
            central.append(contentsOf: nameBytes)
        }
        output.append(central)

        // End of central directory record.
        output.append(le32(0x0605_4b50))
        output.append(le16(0))                 // disk number
        output.append(le16(0))                 // disk with central dir
        output.append(le16(UInt16(entries.count)))
        output.append(le16(UInt16(entries.count)))
        output.append(le32(UInt32(central.count)))
        output.append(le32(UInt32(centralStart)))
        output.append(le16(0))                 // comment length

        return output
    }

    // MARK: - Little-endian helpers

    private static func le16(_ v: UInt16) -> Data {
        Data([UInt8(v & 0xff), UInt8((v >> 8) & 0xff)])
    }

    private static func le32(_ v: UInt32) -> Data {
        Data([
            UInt8(v & 0xff),
            UInt8((v >> 8) & 0xff),
            UInt8((v >> 16) & 0xff),
            UInt8((v >> 24) & 0xff),
        ])
    }

    // MARK: - CRC32 (reflected, polynomial 0xEDB88320)

    private static let crcTable: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}
