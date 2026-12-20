import SwiftUI
import GnoixPluginKit

/// H插件：只保留插件功能。
/// - 第一页：插件管理（导入 .gnoixplugin / .zip、启停、更新、卸载）
/// - 其余页：已导入并启用的插件本身，导入后重启 App 出现
/// 容器、签名、设置等其他功能全部不呈现。
struct ContentView: View {
    @EnvironmentObject var themeManager: ThemeManager
    @State private var selectedTab: String = "__plugins__"
    @State private var lastActivatedModuleID: String = ""

    private var modules: [RegisteredModule] {
        ModuleRegistry.shared.sortedModules
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                PluginManagementView()
            }
            .tabItem {
                Label("插件", systemImage: "puzzlepiece.extension.fill")
            }
            .tag("__plugins__")

            ForEach(modules) { module in
                moduleRootView(for: module)
                    .tabItem {
                        Label(module.descriptor.title, systemImage: module.descriptor.iconSystemName)
                    }
                    .tag(module.id)
            }
        }
        .onChange(of: selectedTab) { newTab in
            if !lastActivatedModuleID.isEmpty, lastActivatedModuleID != newTab {
                ModuleRegistry.shared.notifyDeactivated(id: lastActivatedModuleID)
                lastActivatedModuleID = ""
            }
            if newTab != "__plugins__" {
                ModuleRegistry.shared.notifyActivated(id: newTab)
                lastActivatedModuleID = newTab
            }
        }
    }

    @ViewBuilder
    private func moduleRootView(for module: RegisteredModule) -> some View {
        if let instance = ModuleRegistry.shared.instance(for: module.id) {
            instance.makeRootView(context: ShellModuleContextStore.shared.context(for: module.id))
                .environmentObject(themeManager)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 34))
                    .foregroundColor(.secondary)
                Text("插件未加载")
                    .font(.system(size: 15, weight: .semibold))
                Text("彻底退出并重新打开 App 后再试。")
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
