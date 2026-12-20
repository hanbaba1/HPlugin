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
    @State private var showingCertImport: Bool = false

    private var modules: [RegisteredModule] {
        ModuleRegistry.shared.sortedModules
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                PluginManagementView()
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("导入证书") { showingCertImport = true }
                        }
                    }
                    .sheet(isPresented: $showingCertImport) {
                        CustomCertImportSheetView()
                    }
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
/// 方案 3：系统原生带箭头气泡 Popover（由 UITabBarController 通过 UIPopoverPresentationController 呈现）
struct PluginFolderNativePopoverView: View {
    let items: [ShellTabLayout.FolderMenuItem]
    let onSelectPage: (AppLaunchPage) -> Void

    private var columns: [GridItem] {
        let count = min(max(items.count, 2), 3)
        return Array(repeating: GridItem(.fixed(76), spacing: 8), count: count)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(items) { item in
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onSelectPage(item.page)
                    } label: {
                        VStack(spacing: 5) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(item.isSelected ? Color.accentColor.opacity(0.16) : Color(UIColor.tertiarySystemFill))
                                Image(systemName: item.iconName)
                                    .font(.system(size: 20, weight: item.isSelected ? .semibold : .regular))
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(item.isSelected ? Color.accentColor : Color.primary)
                            }
                            .frame(width: 44, height: 44)

                            Text(LocalizedStringKey(item.title))
                                .font(.system(size: 11, weight: item.isSelected ? .semibold : .medium))
                                .foregroundColor(item.isSelected ? .accentColor : .primary)
                                .lineLimit(1)
                        }
                        .frame(width: 76, height: 68)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
        }
    }
}

struct ModuleUnavailableView: View {
    let moduleID: String
    let isRegistered: Bool

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: isRegistered ? "hourglass" : "puzzlepiece.extension")
                .font(.system(size: 34, weight: .light))
                .foregroundColor(.secondary)
            Text(isRegistered ? "模块加载中…" : "模块未注册")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.secondary)
            Text("id: \(moduleID)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(Color.secondary.opacity(0.7))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }
}
