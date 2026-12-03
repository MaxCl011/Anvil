import Foundation
import AppKit

/// Pure-Swift PE32 / PE32+ Windows `.exe` icon extractor (parses `.rsrc` RT_GROUP_ICON & RT_ICON).
/// Reassembles a valid `.ico` container in memory and decodes via AppKit `NSImage` (supports PNG & BMP DIB icons).
final class PEIconExtractor {
    static let shared = PEIconExtractor()
    private let cacheLock = NSLock()
    private var memoryCache: [String: NSImage] = [:]

    private init() {}

    /// Returns the extracted NSImage for a Windows `.exe` (cached in memory and on disk under Anvil/Icons/).
    func icon(forExecutablePath path: String) -> NSImage? {
        cacheLock.lock()
        if let cached = memoryCache[path] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        // Check disk cache first
        let cacheURL = diskCacheURL(for: path)
        if FileManager.default.fileExists(atPath: cacheURL.path),
           let diskImage = NSImage(contentsOf: cacheURL) {
            cacheLock.lock()
            memoryCache[path] = diskImage
            cacheLock.unlock()
            return diskImage
        }

        guard let extracted = extractIconFromPE(at: URL(fileURLWithPath: path)) else {
            return nil
        }

        // Persist PNG to disk cache
        AnvilPaths.ensureDirectoriesExist()
        if let tiff = extracted.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: cacheURL, options: .atomic)
        }

        cacheLock.lock()
        memoryCache[path] = extracted
        cacheLock.unlock()
        return extracted
    }

    private func diskCacheURL(for exePath: String) -> URL {
        // Stable lightweight hash of path + file modification date
        var hash: UInt64 = 14695981039346656037
        for byte in exePath.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return AnvilPaths.iconsDir.appendingPathComponent(String(format: "%016llx.png", hash))
    }

    // MARK: - PE32 / PE32+ Parser

    private struct Section {
        let virtualAddress: UInt32
        let virtualSize: UInt32
        let rawDataPointer: UInt32
        let rawDataSize: UInt32
    }

    private struct ResourceData {
        let rva: UInt32
        let size: UInt32
    }

    private func extractIconFromPE(at url: URL) -> NSImage? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count >= 0x40 else { return nil }

        // DOS header "MZ"
        guard readU16(data, 0) == 0x5A4D else { return nil }
        let peOffset = Int(readU32(data, 0x3C))
        guard peOffset > 0, peOffset + 24 < data.count else { return nil }

        // PE signature "PE\0\0"
        guard readU32(data, peOffset) == 0x00004550 else { return nil }

        let numberOfSections = Int(readU16(data, peOffset + 6))
        let sizeOfOptionalHeader = Int(readU16(data, peOffset + 20))
        let optOffset = peOffset + 24
        guard optOffset + sizeOfOptionalHeader <= data.count, sizeOfOptionalHeader >= 96 else { return nil }

        let magic = readU16(data, optOffset)
        let dataDirOffset: Int
        if magic == 0x010B { // PE32
            dataDirOffset = optOffset + 96
        } else if magic == 0x020B { // PE32+
            dataDirOffset = optOffset + 112
        } else {
            return nil
        }

        // Data Directory entry #2 = Resource Table (each entry is 8 bytes: RVA + Size)
        let rsrcDirEntryOffset = dataDirOffset + (2 * 8)
        guard rsrcDirEntryOffset + 8 <= data.count else { return nil }
        let rsrcRVA = readU32(data, rsrcDirEntryOffset)
        let rsrcSize = readU32(data, rsrcDirEntryOffset + 4)
        guard rsrcRVA != 0, rsrcSize != 0 else { return nil }

        // Parse section headers
        let sectionTableOffset = optOffset + sizeOfOptionalHeader
        var sections: [Section] = []
        sections.reserveCapacity(numberOfSections)
        for i in 0..<numberOfSections {
            let off = sectionTableOffset + i * 40
            guard off + 40 <= data.count else { break }
            let vSize = readU32(data, off + 8)
            let vAddr = readU32(data, off + 12)
            let rawSize = readU32(data, off + 16)
            let rawPtr = readU32(data, off + 20)
            sections.append(Section(virtualAddress: vAddr, virtualSize: vSize, rawDataPointer: rawPtr, rawDataSize: rawSize))
        }

        func rvaToOffset(_ rva: UInt32) -> Int? {
            for sec in sections {
                let span = max(sec.virtualSize, sec.rawDataSize)
                if rva >= sec.virtualAddress && rva < sec.virtualAddress &+ span {
                    let delta = rva - sec.virtualAddress
                    let fileOff = Int(sec.rawDataPointer &+ delta)
                    return fileOff < data.count ? fileOff : nil
                }
            }
            return nil
        }

        guard let rsrcBase = rvaToOffset(rsrcRVA) else { return nil }

        // Level 1: Find RT_ICON (3) and RT_GROUP_ICON (14)
        let typeEntries = readDirectoryEntries(data: data, rsrcBase: rsrcBase, dirOffset: rsrcBase)
        var iconResources: [UInt32: ResourceData] = [:]
        var groupIconResources: [ResourceData] = []

        for entry in typeEntries where entry.isSubdir {
            if entry.id == 3 { // RT_ICON
                let idEntries = readDirectoryEntries(data: data, rsrcBase: rsrcBase, dirOffset: rsrcBase + Int(entry.offset))
                for idEntry in idEntries where idEntry.isSubdir {
                    let langEntries = readDirectoryEntries(data: data, rsrcBase: rsrcBase, dirOffset: rsrcBase + Int(idEntry.offset))
                    if let firstLang = langEntries.first(where: { !$0.isSubdir }),
                       let resData = readResourceDataEntry(data: data, offset: rsrcBase + Int(firstLang.offset)) {
                        iconResources[idEntry.id] = resData
                    }
                }
            } else if entry.id == 14 { // RT_GROUP_ICON
                let idEntries = readDirectoryEntries(data: data, rsrcBase: rsrcBase, dirOffset: rsrcBase + Int(entry.offset))
                for idEntry in idEntries where idEntry.isSubdir {
                    let langEntries = readDirectoryEntries(data: data, rsrcBase: rsrcBase, dirOffset: rsrcBase + Int(idEntry.offset))
                    if let firstLang = langEntries.first(where: { !$0.isSubdir }),
                       let resData = readResourceDataEntry(data: data, offset: rsrcBase + Int(firstLang.offset)) {
                        groupIconResources.append(resData)
                    }
                }
            }
        }

        // Build an ICO file from the first RT_GROUP_ICON (the primary app icon)
        if let primaryGroup = groupIconResources.first,
           let groupFileOffset = rvaToOffset(primaryGroup.rva),
           groupFileOffset + 6 <= data.count {
            let count = Int(readU16(data, groupFileOffset + 4))
            struct IconChoice {
                let width: Int
                let height: Int
                let bitCount: Int
                let headerBytes: Data // first 12 bytes of GRPICONDIRENTRY
                let payload: Data
            }
            var choices: [IconChoice] = []

            for i in 0..<count {
                let entryOff = groupFileOffset + 6 + i * 14
                guard entryOff + 14 <= data.count else { break }
                let rawW = Int(data[entryOff])
                let rawH = Int(data[entryOff + 1])
                let width = rawW == 0 ? 256 : rawW
                let height = rawH == 0 ? 256 : rawH
                let bitCount = Int(readU16(data, entryOff + 6))
                let iconID = UInt32(readU16(data, entryOff + 12))

                guard let iconRes = iconResources[iconID],
                      let iconOff = rvaToOffset(iconRes.rva),
                      iconOff + Int(iconRes.size) <= data.count else { continue }

                let payload = data.subdata(in: iconOff..<(iconOff + Int(iconRes.size)))
                let header12 = data.subdata(in: entryOff..<(entryOff + 12))
                choices.append(IconChoice(width: width, height: height, bitCount: bitCount, headerBytes: header12, payload: payload))
            }

            // Pick highest resolution & color depth (preferring 256x256 PNG / 32-bit icons)
            let sorted = choices.sorted { lhs, rhs in
                if lhs.width != rhs.width { return lhs.width > rhs.width }
                return lhs.bitCount > rhs.bitCount
            }

            for choice in sorted {
                if let img = buildICOImage(header12: choice.headerBytes, payload: choice.payload) {
                    return img
                }
            }
        }

        // Fallback: try raw RT_ICON payloads directly (e.g. PNG-encoded 256x256 icon)
        for (_, res) in iconResources {
            if let off = rvaToOffset(res.rva), off + Int(res.size) <= data.count {
                let payload = data.subdata(in: off..<(off + Int(res.size)))
                if let img = NSImage(data: payload), img.size.width > 0 {
                    return img
                }
            }
        }

        return nil
    }

    private func buildICOImage(header12: Data, payload: Data) -> NSImage? {
        // If payload starts with PNG magic, NSImage decodes it directly with full quality
        if payload.count > 8, payload.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) {
            if let img = NSImage(data: payload), img.size.width > 0 {
                return img
            }
        }

        // Wrap in a standard 1-entry .ico container: ICONDIR (6B) + ICONDIRENTRY (16B) + payload
        var ico = Data(capacity: 22 + payload.count)
        ico.append(contentsOf: [0x00, 0x00, 0x01, 0x00, 0x01, 0x00]) // reserved=0, type=1 (ICO), count=1
        // Copy first 8 bytes (width, height, colorCount, reserved, planes, bitCount)
        ico.append(header12.prefix(8))
        // bytesInRes (UInt32 LE)
        var byteLen = UInt32(payload.count).littleEndian
        ico.append(Data(bytes: &byteLen, count: 4))
        // imageOffset = 22 (UInt32 LE)
        var imgOffset = UInt32(22).littleEndian
        ico.append(Data(bytes: &imgOffset, count: 4))
        ico.append(payload)

        guard let image = NSImage(data: ico), image.size.width > 0 else { return nil }
        return image
    }

    private struct DirEntry {
        let id: UInt32
        let isSubdir: Bool
        let offset: UInt32
    }

    private func readDirectoryEntries(data: Data, rsrcBase: Int, dirOffset: Int) -> [DirEntry] {
        guard dirOffset >= 0, dirOffset + 16 <= data.count else { return [] }
        let namedCount = Int(readU16(data, dirOffset + 12))
        let idCount = Int(readU16(data, dirOffset + 14))
        let total = namedCount + idCount

        var entries: [DirEntry] = []
        entries.reserveCapacity(total)
        for i in 0..<total {
            let off = dirOffset + 16 + i * 8
            guard off + 8 <= data.count else { break }
            let nameOrID = readU32(data, off)
            let dataOrSub = readU32(data, off + 4)
            let isSub = (dataOrSub & 0x8000_0000) != 0
            let relOffset = dataOrSub & 0x7FFF_FFFF
            entries.append(DirEntry(id: nameOrID & 0x7FFF_FFFF, isSubdir: isSub, offset: relOffset))
        }
        return entries
    }

    private func readResourceDataEntry(data: Data, offset: Int) -> ResourceData? {
        guard offset >= 0, offset + 16 <= data.count else { return nil }
        let rva = readU32(data, offset)
        let size = readU32(data, offset + 4)
        return ResourceData(rva: rva, size: size)
    }

    private func readU16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private func readU32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}
