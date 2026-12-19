import Foundation
import ZIPFoundation
import Security

struct HSignCert: Identifiable, Codable {
    var id: UUID
    var name: String
    var teamName: String
    var appID: String
    var expiry: Date?

    var folder: URL { HSignPaths.certs.appendingPathComponent(id.uuidString) }
    var p12URL: URL { folder.appendingPathComponent("cert.p12") }
    var provURL: URL { folder.appendingPathComponent("profile.mobileprovision") }
    var isWildcard: Bool { appID.hasSuffix(".*") || appID.hasSuffix("*") }
}

struct HSignPlugin: Identifiable {
    var id: String { url.lastPathComponent }
    var url: URL
    var name: String { url.deletingPathExtension().lastPathComponent }
    var kind: String { url.pathExtension.lowercased() }
    var sizeText: String { HSignPaths.sizeText(url) }
}

struct HSignIPA: Identifiable {
    var id: String { url.path }
    var url: URL
    var info: HSignIPAInfo?
    var sizeText: String { HSignPaths.sizeText(url) }
    var displayName: String { info?.name ?? url.deletingPathExtension().lastPathComponent }
}

enum HSignPaths {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var certs: URL { documents.appendingPathComponent("HSignCerts") }
    static var ipas: URL { documents.appendingPathComponent("HSignIPAs") }
    static var plugins: URL { documents.appendingPathComponent("HSignPlugins") }
    static var signed: URL { documents.appendingPathComponent("HSignSigned") }

    static func ensureFolders() {
        for dir in [certs, ipas, plugins, signed] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    static func sizeText(_ url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        let size = Int64(values?.fileSize ?? 0)
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    static func uniqueURL(in folder: URL, fileName: String) -> URL {
        var candidate = folder.appendingPathComponent(fileName)
        let base = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var i = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base)-\(i)" : "\(base)-\(i).\(ext)")
            i += 1
        }
        return candidate
    }
}

/// Certificate passwords live in the HSignKeychain, not in plain files.
enum HSignKeychain {
    static func set(_ value: String, for key: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecAttrService as String: "com.hanzhenghang.hsigner.cert",
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecAttrService as String: "com.hanzhenghang.hsigner.cert",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func delete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecAttrService as String: "com.hanzhenghang.hsigner.cert",
        ]
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
final class HSignStore: ObservableObject {
    @Published var certs: [HSignCert] = []
    @Published var plugins: [HSignPlugin] = []
    @Published var ipas: [HSignIPA] = []
    @Published var signedIPAs: [HSignIPA] = []
    @Published var selectedCertID: UUID?
    @Published var selectedIPAPath: String?
    @Published var selectedPluginIDs: Set<String> = []
    @Published var selectedTab = 0
    @Published var isSigning = false
    @Published var log = ""
    @Published var message: String?

    init() {
        HSignPaths.ensureFolders()
        reload()
    }

    var selectedCert: HSignCert? { certs.first { $0.id == selectedCertID } ?? certs.first }
    var selectedIPA: HSignIPA? { ipas.first { $0.url.path == selectedIPAPath } }

    func reload() {
        HSignPaths.ensureFolders()
        let fm = FileManager.default
        // Certificates
        var loaded: [HSignCert] = []
        if let folders = try? fm.contentsOfDirectory(at: HSignPaths.certs, includingPropertiesForKeys: nil) {
            for folder in folders {
                let meta = folder.appendingPathComponent("meta.json")
                if let data = try? Data(contentsOf: meta),
                   let cert = try? JSONDecoder().decode(HSignCert.self, from: data) {
                    loaded.append(cert)
                }
            }
        }
        certs = loaded.sorted { $0.name < $1.name }
        if selectedCertID == nil { selectedCertID = certs.first?.id }
        // Plugins
        plugins = listFiles(HSignPaths.plugins, exts: ["dylib", "deb"]).map { HSignPlugin(url: $0) }
        // IPAs
        ipas = listFiles(HSignPaths.ipas, exts: ["ipa", "tipa"]).map {
            HSignIPA(url: $0, info: HSignZipReader.ipaInfo(from: $0))
        }
        signedIPAs = listFiles(HSignPaths.signed, exts: ["ipa"]).map {
            HSignIPA(url: $0, info: HSignZipReader.ipaInfo(from: $0))
        }
    }

    private func listFiles(_ folder: URL, exts: [String]) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files
            .filter { exts.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    // MARK: Import

    private func copyIn(_ source: URL, to folder: URL) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let dest = HSignPaths.uniqueURL(in: folder, fileName: source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: dest)
        return dest
    }

    func importIPA(_ url: URL) {
        do {
            let dest = try copyIn(url, to: HSignPaths.ipas)
            reload()
            selectedIPAPath = dest.path
            selectedTab = 0
            message = "IPA 已导入"
        } catch {
            message = "导入失败：\(error.localizedDescription)"
        }
    }

    func importPlugin(_ url: URL) {
        do {
            _ = try copyIn(url, to: HSignPaths.plugins)
            reload()
            message = "插件已导入"
        } catch {
            message = "导入失败：\(error.localizedDescription)"
        }
    }

    func importCert(p12: URL, prov: URL, password: String, name: String) {
        do {
            let id = UUID()
            let folder = HSignPaths.certs.appendingPathComponent(id.uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let p12Scoped = p12.startAccessingSecurityScopedResource()
            defer { if p12Scoped { p12.stopAccessingSecurityScopedResource() } }
            let provScoped = prov.startAccessingSecurityScopedResource()
            defer { if provScoped { prov.stopAccessingSecurityScopedResource() } }
            try FileManager.default.copyItem(at: p12, to: folder.appendingPathComponent("cert.p12"))
            try FileManager.default.copyItem(at: prov, to: folder.appendingPathComponent("profile.mobileprovision"))
            let provData = (try? Data(contentsOf: prov)) ?? Data()
            let info = HSignProvisionInfo.parse(provData)
            let cert = HSignCert(
                id: id,
                name: name.isEmpty ? (info.name.isEmpty ? "我的证书" : info.name) : name,
                teamName: info.teamName,
                appID: info.appID,
                expiry: info.expiry
            )
            let meta = try JSONEncoder().encode(cert)
            try meta.write(to: folder.appendingPathComponent("meta.json"))
            HSignKeychain.set(password, for: id.uuidString)
            reload()
            selectedCertID = id
            message = "证书已保存"
        } catch {
            message = "证书导入失败：\(error.localizedDescription)"
        }
    }

    /// Save a certificate obtained in-app (Apple ID 申请) as a cert entry.
    func saveCert(p12Data: Data, provData: Data, password: String, name: String) {
        do {
            let id = UUID()
            let folder = HSignPaths.certs.appendingPathComponent(id.uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try p12Data.write(to: folder.appendingPathComponent("cert.p12"))
            try provData.write(to: folder.appendingPathComponent("profile.mobileprovision"))
            let info = HSignProvisionInfo.parse(provData)
            let cert = HSignCert(id: id, name: name, teamName: info.teamName,
                                   appID: info.appID, expiry: info.expiry)
            let meta = try JSONEncoder().encode(cert)
            try meta.write(to: folder.appendingPathComponent("meta.json"))
            HSignKeychain.set(password, for: id.uuidString)
            reload()
            selectedCertID = id
            message = "证书已保存"
        } catch {
            message = "证书保存失败：\(error.localizedDescription)"
        }
    }

    func deleteCert(_ cert: HSignCert) {
        try? FileManager.default.removeItem(at: cert.folder)
        HSignKeychain.delete(cert.id.uuidString)
        if selectedCertID == cert.id { selectedCertID = nil }
        reload()
    }

    func deleteFile(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        reload()
    }

    /// Files opened from the Files app / share sheet land here.
    func handleIncoming(_ url: URL) {
        switch url.pathExtension.lowercased() {
        case "ipa", "tipa":
            importIPA(url)
        case "dylib", "deb":
            importPlugin(url)
            selectedTab = 2
        default:
            message = "不支持的文件类型：\(url.lastPathComponent)"
        }
    }

    // MARK: Signing

    func sign(customName: String, customBundleID: String,
              removeExtensions: Bool, weakInject: Bool) {
        guard let cert = selectedCert else {
            message = "先去「证书」页导入证书"
            selectedTab = 1
            return
        }
        guard let ipa = selectedIPA else {
            message = "先导入一个 IPA"
            return
        }
        guard !isSigning else { return }
        isSigning = true
        log = "开始签名 \(ipa.displayName)…\n"
        let password = HSignKeychain.get(cert.id.uuidString)
        let chosenPlugins = plugins.filter { selectedPluginIDs.contains($0.id) }
        // Explicit (non-wildcard) profile, e.g. Apple ID free cert: the app's
        // bundle ID must match the profile, so rewrite it automatically.
        var effectiveBundleID = customBundleID
        if effectiveBundleID.isEmpty, !cert.isWildcard, cert.appID.contains(".") {
            effectiveBundleID = String(cert.appID.drop(while: { $0 != "." }).dropFirst())
        }

        Task.detached(priority: .userInitiated) {
            let result = HSignEngine.sign(
                ipa: ipa.url, cert: cert, password: password,
                plugins: chosenPlugins,
                customName: customName, customBundleID: effectiveBundleID,
                removeExtensions: removeExtensions, weakInject: weakInject
            ) { line in
                Task { @MainActor in self.log += line + "\n" }
            }
            await MainActor.run {
                self.isSigning = false
                self.reload()
                switch result {
                case .success(let out):
                    self.log += "\n签名完成：\(out.lastPathComponent)\n去「已签名」页点安装。\n"
                    self.message = "签名完成"
                    self.selectedTab = 3
                case .failure(let error):
                    self.log += "\n签名失败：\(error.localizedDescription)\n"
                    self.message = "签名失败，看日志"
                }
            }
        }
    }
}

enum HSignError: LocalizedError {
    case engine(Int32)
    case pluginExtract(String)
    var errorDescription: String? {
        switch self {
        case .engine(let code): return "签名引擎返回 \(code)，多半是证书/描述文件/密码对不上"
        case .pluginExtract(let name): return "插件 \(name) 解包失败，里面没找到 dylib"
        }
    }
}

@_silgen_name("HSignInjectDylib")
private func hsignInjectDylib(_ executablePath: NSString, _ dylibName: NSString,
                              _ weakInject: Bool) -> Bool

/// IPA 签名导出引擎（合并版）：解包 → 改名/改包名/移除扩展 → 注入插件
/// → 复用宿主 ZSignBridge 签名 → 重新打包。不引入第二套签名引擎。
enum HSignEngine {
    static func sign(ipa: URL, cert: HSignCert, password: String,
                     plugins: [HSignPlugin],
                     customName: String, customBundleID: String,
                     removeExtensions: Bool, weakInject: Bool,
                     log: @escaping (String) -> Void) -> Result<URL, Error> {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory
            .appendingPathComponent("hsign-\(UUID().uuidString)")
        let unzipDir = workDir.appendingPathComponent("unzipped")
        try? fm.createDirectory(at: unzipDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        // 收集要注入的 dylib（deb 先解包）
        var dylibs: [URL] = []
        for plugin in plugins {
            if plugin.kind == "dylib" {
                dylibs.append(plugin.url)
            } else if plugin.kind == "deb" {
                let dest = workDir.appendingPathComponent("deb-\(plugin.name)")
                do {
                    let extracted = try HSignDebExtractor.extractDylibs(from: plugin.url, to: dest)
                    if extracted.isEmpty { return .failure(HSignError.pluginExtract(plugin.name)) }
                    log("插件 \(plugin.name)：解出 \(extracted.count) 个 dylib")
                    dylibs.append(contentsOf: extracted)
                } catch {
                    return .failure(HSignError.pluginExtract(plugin.name))
                }
            }
        }

        do {
            log("正在解包 IPA…")
            try fm.unzipItem(at: ipa, to: unzipDir)
            let payload = unzipDir.appendingPathComponent("Payload")
            let apps = try fm.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "app" }
            guard let appURL = apps.first else {
                return .failure(HSignError.engine(-1))
            }

            if removeExtensions {
                try? fm.removeItem(at: appURL.appendingPathComponent("PlugIns"))
                log("已移除扩展")
            }

            // 改名 / 改包名
            let infoURL = appURL.appendingPathComponent("Info.plist")
            var plist = (try? PropertyListSerialization.propertyList(
                from: Data(contentsOf: infoURL), format: nil)) as? [String: Any] ?? [:]
            if !customName.isEmpty {
                plist["CFBundleDisplayName"] = customName
                plist["CFBundleName"] = customName
            }
            if !customBundleID.isEmpty {
                plist["CFBundleIdentifier"] = customBundleID
            }
            if !customName.isEmpty || !customBundleID.isEmpty {
                let data = try PropertyListSerialization.data(
                    fromPropertyList: plist, format: .binary, options: 0)
                try data.write(to: infoURL)
            }

            // 注入插件 dylib
            if !dylibs.isEmpty {
                let frameworks = appURL.appendingPathComponent("Frameworks")
                try? fm.createDirectory(at: frameworks, withIntermediateDirectories: true)
                let executableName = (plist["CFBundleExecutable"] as? String) ?? ""
                let executable = appURL.appendingPathComponent(executableName)
                for dylib in dylibs {
                    let dest = frameworks.appendingPathComponent(dylib.lastPathComponent)
                    try? fm.removeItem(at: dest)
                    try fm.copyItem(at: dylib, to: dest)
                    let ok = hsignInjectDylib(executable.path as NSString,
                                              dylib.lastPathComponent as NSString,
                                              weakInject)
                    log(ok ? "已注入 \(dylib.lastPathComponent)"
                           : "注入 \(dylib.lastPathComponent) 失败（主程序可能没有空余加载命令）")
                }
            }

            log("正在签名…")
            var signError: NSError?
            let signed = ZSignBridge.signAppFolder(
                appURL.path, p12Path: cert.p12URL.path,
                password: password.isEmpty ? nil : password,
                provisionPath: cert.provURL.path,
                bundleId: customBundleID.isEmpty ? nil : customBundleID,
                error: &signError)
            guard signed else {
                log(signError?.localizedDescription ?? "签名失败")
                return .failure(HSignError.engine(-2))
            }

            let baseName = ipa.deletingPathExtension().lastPathComponent
            let outURL = HSignPaths.uniqueURL(in: HSignPaths.signed,
                                              fileName: "\(baseName)-signed.ipa")
            log("正在打包…")
            try fm.zipItem(at: unzipDir, to: outURL, shouldKeepParent: false)
            return .success(outURL)
        } catch {
            log(error.localizedDescription)
            return .failure(error)
        }
    }
}
