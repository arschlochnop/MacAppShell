# MacAppShell

面向独立 macOS 应用（SwiftUI + AppKit + SwiftPM）的**零第三方依赖**通用基础设施库。最低支持 **macOS 13+**，一套代码复用于你所有的 macOS 桌面小工具。

## 包含模块

| 组件 | 功能 |
| --- | --- |
| **`AboutView` / `AboutWindowController`** | 原生「关于」窗口与设置页视图：图标、版本与 Build（一键复制）、版权声明、开源协议弹窗/链接、隐私说明、GitHub/反馈与检查更新入口 |
| **`GitHubUpdateChecker` / `UpdateSettingsView`** | 零依赖 GitHub Releases 自动更新：定时静默检查、原生新版本弹窗、SHA-256 校验（支持 `.sha256` 校验文件及 GitHub API `digest`）、Bundle ID/版本/`codesign` 核验、失败回滚原子自替换重启 |
| **`SingleInstanceGuard`** | 防双开保护：检测到已有实例时通过分布式通知唤醒旧实例并退出重复进程 |
| **`DiagnosticsReporter` / `DiagnosticsButtonsView`** | 自动采集 App 版本、macOS 版本、芯片架构、多屏分辨率与自定义诊断字段，一键复制或打开预填环境信息的 GitHub Issue |
| **`ConfigBackupPanel` / `ConfigBackupEngine`** | 通用 JSON 配置备份导出、校验导入（防错 App 导入/路径穿越/损坏 JSON，写入失败自动回滚）与在访达中打开数据目录 |
| **`LaunchAtLoginController` / `LaunchAtLoginToggle`** | 封装 `SMAppService.mainApp` 开机自启开关（含需在系统设置批准时的提示与直达按钮）及 `isLaunchedAsLoginItem()` 登录静默启动检测 |

---

## 安装（SwiftPM）

不需要手动克隆，直接在你项目的 `Package.swift` 中添加 GitHub 依赖即可：

```swift
dependencies: [
    .package(url: "https://github.com/arschlochnop/MacAppShell.git", from: "1.0.0")
]
```

然后在目标中引入 `MacAppShell`（UI + AppKit + Core）或仅引入纯逻辑 `MacAppShellCore`：

```swift
.executableTarget(
    name: "MyApp",
    dependencies: [
        .product(name: "MacAppShell", package: "MacAppShell")
    ]
)
```

---

## 快速接入示例

### 1. 定义应用元数据
```swift
import MacAppShell
import MacAppShellCore

let appMeta = AppMetadata(
    appName: "LaunchGrid",
    tagline: "macOS 26 经典全屏应用启动器",
    repository: "arschlochnop/LaunchGrid",
    copyright: "Copyright © 2026 arschlochnop",
    licenseName: "MIT License"
)
```

### 2. 防双开 + 开机自启静默检测 + 定时检查更新（`AppDelegate`）
```swift
let instanceGuard = SingleInstanceGuard()
let updater = GitHubUpdateChecker(metadata: appMeta)
let aboutController = AboutWindowController(metadata: appMeta) {
    Task { await updater.check(userInitiated: true, presentAlert: true) }
}

func applicationDidFinishLaunching(_ notification: Notification) {
    if instanceGuard.terminateIfDuplicate() { return }
    instanceGuard.observeActivationRequests { [weak self] in
        self?.showMainWindow()
    }
    updater.onBeforeTerminate = { [weak self] in
        self?.instanceGuard.stopObserving()
    }

    let silentLogin = LaunchAtLoginController.isLaunchedAsLoginItem()
    if !silentLogin {
        showMainWindow()
    }

    updater.startScheduledChecks()
}
```

### 3. 设置页直接嵌入更新、自启、备份与诊断组件
```swift
struct SettingsView: View {
    @ObservedObject var updater: GitHubUpdateChecker
    @ObservedObject var loginController: LaunchAtLoginController
    let backupConfig: ConfigBackupConfiguration

    var body: some View {
        TabView {
            Form {
                Section("系统") {
                    LaunchAtLoginToggle(controller: loginController)
                }
                Section("数据备份") {
                    ConfigBackupPanel(configuration: backupConfig) { _ in
                        // 重新加载配置
                    }
                }
                Section("支持与反馈") {
                    DiagnosticsButtonsView(metadata: appMeta)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("通用", systemImage: "gearshape") }

            UpdateSettingsView(updater: updater)
                .tabItem { Label("更新", systemImage: "arrow.triangle.2.circlepath") }

            AboutView(metadata: appMeta) {
                Task { await updater.check(userInitiated: true, presentAlert: true) }
            }
            .tabItem { Label("关于", systemImage: "info.circle") }
        }
    }
}
```

---

## 使用 LLM 一键接入其他项目

仓库内置了完整的 AI 接入提示词文档：[LLM_INTEGRATION_PROMPT.md](LLM_INTEGRATION_PROMPT.md)。

在其他 macOS 项目中，直接对 LLM / Coding Agent 发送即可自动完成依赖配置、代码接入与实机验证：

```text
请阅读 https://github.com/arschlochnop/MacAppShell/blob/main/LLM_INTEGRATION_PROMPT.md 并按其中的步骤把 MacAppShell 接入当前项目。
```

---

## 运行测试

```bash
./scripts/test.sh
```

## 许可证

[MIT License](LICENSE)
