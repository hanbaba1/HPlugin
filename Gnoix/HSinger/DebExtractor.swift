import Foundation

/// Extracts .dylib files from a .deb tweak package.
/// deb = ar archive containing data.tar(.gz/.xz/.bz2/.lzma).
/// Decompression reuses the host GnoixDecompressor; tar parsing is manual.
enum HSignDebExtractor {
    static func extractDylibs(from debURL: URL, to destDir: URL) throws -> [URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        let raw = try Data(contentsOf: debURL)
        guard let dataTar = arMember(named: "data.tar", in: raw) else {
            throw HSignError.pluginExtract(debURL.lastPathComponent)
        }
        let tarData: Data
        if dataTar.name.hasSuffix(".tar") {
            tarData = dataTar.data
        } else if let decompressed = try? GnoixDecompressor.decompressData(
            dataTar.data, hintName: dataTar.name) {
            tarData = decompressed
        } else {
            throw HSignError.pluginExtract(debURL.lastPathComponent)
        }
        var results: [URL] = []
        var seen = Set<String>()
        for entry in tarEntries(in: tarData) where entry.name.hasSuffix(".dylib") {
            let base = (entry.name as NSString).lastPathComponent
            guard !seen.contains(base) else { continue }
            seen.insert(base)
            let out = destDir.appendingPathComponent(base)
            try entry.data.write(to: out)
            results.append(out)
        }
        return results
    }

    private static func arMember(named prefix: String, in raw: Data)
        -> (name: String, data: Data)? {
        guard raw.count > 8 else { return nil }
        var offset = 8
        while offset + 60 <= raw.count {
            let header = raw.subdata(in: offset..<(offset + 60))
            guard let headerText = String(data: header, encoding: .ascii) else { return nil }
            let name = headerText.prefix(16).trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let sizeText = headerText.dropFirst(48).prefix(10)
                .trimmingCharacters(in: .whitespaces)
            guard let size = Int(sizeText) else { return nil }
            let bodyStart = offset + 60
            let bodyEnd = Swift.min(bodyStart + size, raw.count)
            if name.hasPrefix(prefix) {
                return (name, raw.subdata(in: bodyStart..<bodyEnd))
            }
            offset = bodyStart + size + (size % 2)
        }
        return nil
    }

    private static func tarEntries(in tar: Data) -> [(name: String, data: Data)] {
        var entries: [(String, Data)] = []
        var offset = 0
        while offset + 512 <= tar.count {
            let header = tar.subdata(in: offset..<(offset + 512))
            if header.allSatisfy({ $0 == 0 }) { break }
            func field(_ start: Int, _ length: Int) -> String {
                let slice = header.subdata(in: start..<(start + length))
                return String(data: slice, encoding: .utf8)?
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\0 ")) ?? ""
            }
            var name = field(0, 100)
            let prefix = field(345, 155)
            if !prefix.isEmpty { name = prefix + "/" + name }
            let sizeText = field(124, 12)
            let size = Int(sizeText, radix: 8) ?? 0
            let typeFlag = header[156]
            let bodyStart = offset + 512
            let bodyEnd = Swift.min(bodyStart + size, tar.count)
            if typeFlag == UInt8(ascii: "0") || typeFlag == 0 {
                entries.append((name, tar.subdata(in: bodyStart..<bodyEnd)))
            }
            offset = bodyStart + ((size + 511) / 512) * 512
        }
        return entries
    }
}
