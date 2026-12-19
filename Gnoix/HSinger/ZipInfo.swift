import Foundation
import ZIPFoundation

struct HSignIPAInfo {
    var name: String
    var bundleID: String
    var version: String
    var build: String
}

/// Reads Info.plist / provisioning profile metadata for the signing tab.
/// Reuses ZIPFoundation (already a host dependency) instead of a second zip lib.
enum HSignZipReader {
    static func ipaInfo(from fileURL: URL) -> HSignIPAInfo? {
        guard let archive = Archive(url: fileURL, accessMode: .read) else { return nil }
        for entry in archive {
            let path = entry.path
            let parts = path.split(separator: "/")
            guard parts.count == 3, parts[0] == "Payload",
                  parts[1].hasSuffix(".app"), parts[2] == "Info.plist" else { continue }
            var data = Data()
            _ = try? archive.extract(entry) { data.append($0) }
            guard let plist = try? PropertyListSerialization.propertyList(
                from: data, format: nil) as? [String: Any] else { continue }
            return HSignIPAInfo(
                name: (plist["CFBundleDisplayName"] as? String)
                    ?? (plist["CFBundleName"] as? String) ?? "",
                bundleID: (plist["CFBundleIdentifier"] as? String) ?? "",
                version: (plist["CFBundleShortVersionString"] as? String) ?? "1.0",
                build: (plist["CFBundleVersion"] as? String) ?? "1")
        }
        return nil
    }
}

struct HSignProvisionInfo {
    var name: String
    var teamName: String
    var appID: String
    var expiry: Date?
}

extension HSignProvisionInfo {
    /// mobileprovision is a CMS blob wrapping an XML plist; pull the plist out.
    static func parse(_ raw: Data) -> HSignProvisionInfo? {
        guard true,
              let text = String(data: raw, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>") else { return nil }
        let xml = String(text[start.lowerBound..<end.upperBound])
        guard let data = xml.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(
                from: data, format: nil) as? [String: Any] else { return nil }
        let entitlements = plist["Entitlements"] as? [String: Any]
        return HSignProvisionInfo(
            name: (plist["Name"] as? String) ?? "",
            teamName: (plist["TeamName"] as? String) ?? "",
            appID: (entitlements?["application-identifier"] as? String) ?? "",
            expiry: plist["ExpirationDate"] as? Date)
    }
}
