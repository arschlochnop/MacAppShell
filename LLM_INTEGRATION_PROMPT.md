# MacAppShell LLM 一键接入提示词

本文档可直接复制发送给任意编程 LLM / Agent（Claude Code、Cursor、Codex、Antigravity 等），用于将 [`MacAppShell`](https://github.com/arschlochnop/MacAppShell) 快速接入你的其他 macOS 项目。

> 也可以直接在目标项目中发送一句话：
> `请阅读 https://github.com/arschlochnop/MacAppShell/blob/main/LLM_INTEGRATION_PROMPT.md 并按其中的步骤把 MacAppShell 接入当前项目。`

---

## 标准完整版提示词（直接复制以下内容）

````markdown
请为当前 macOS 项目接入公共 SwiftPM 库 `MacAppShell`（`https://github.com/arschlochnop/MacAppShell.git`，版本 `from: "1.0.0"`，要求 macOS 13+ / Swift 6），补齐「防双开、GitHub Releases 在线更新、关于窗口、开机自启、配置备份与恢复、诊断信息反馈、标准 macOS 菜单」全套基础设施。

## 0. 项目参数（未填写项请先读取当前仓库 `Package.swift` / `Info.plist` / `LICENSE` / `git remote` 自动推断）
- 应用名称：`[自动推断或填写，例如 MyApp]`
- 一句话简介（tagline）：`[自动推断或填写]`
- GitHub 仓库（`owner/repo`）：`[自动推断或填写，例如 arschlochnop/MyApp]`
- 版权声明：`[例如 Copyright © 2026 arschlochnop]`
- 开源协议：`[默认 MIT License，并尽量读取仓库 LICENSE 全文]`
- 需要纳入备份的 JSON 配置文件及目录：`[自动查找项目持久化目录与 *.json 文件；若项目无本地 JSON 配置文件则跳过 ConfigBackupPanel]`
- 应用形态：`[自动判断：常规窗口/Dock 应用 或 菜单栏 LSUIElement 应用]`

## 1. 添加依赖（支持 SwiftPM 与 Xcode 工程）
- **SwiftPM (`Package.swift`)**：
  - `dependencies` 增加：`.package(url: "https://github.com/arschlochnop/MacAppShell.git", from: "1.0.0")`
  - App 可执行 target 增加：
    - `.product(name: "MacAppShell", package: "MacAppShell")`
    - `.product(name: "MacAppShellCore", package: "MacAppShell")`
  - 若项目有独立纯逻辑 Core target，保持其零 UI 依赖，不要把 `MacAppShell` 引入纯逻辑层。
- **Xcode 工程**：通过 Swift Package 依赖添加上述仓库并链接 `MacAppShell` 与 `MacAppShellCore`。

## 2. 集中定义应用元信息
新建 `AppMetadata` 配置文件（例如 `AppMetadataConfig.swift`）：
```swift
import MacAppShellCore

enum AppShellConfig {
    static let metadata = AppMetadata(
        appName: "...",
        tagline: "...",
        repository: "owner/repo",
        copyright: "Copyright © 2026 ...",
        licenseName: "MIT License",
        licenseText: "...",          // 建议内嵌 LICENSE 全文，点击可弹窗查看
        releaseAssetPrefix: "...",   // 与 GitHub Release 的 .zip 文件名前缀一致
        appBundleName: "MyApp.app"   // 解压后的 .app 名称
    )
}
```

## 3. 按模块完整接入（严格使用以下公开 API）

1. **防双开与唤醒旧实例（`SingleInstanceGuard`）**
   - 在 `applicationDidFinishLaunching` 最开头执行 `if singleInstanceGuard.terminateIfDuplicate() { return }`（若项目有 `#if DEBUG` 测试参数如 `--data-dir` / `--allow-multiple`，调试测试模式可跳过）。
   - 调用 `singleInstanceGuard.observeActivationRequests { ... }`，收到重复启动唤醒请求时显示/聚焦主窗口（菜单栏应用则弹出 popover 或设置窗口）。
   - **关键联动**：必须设置 `updater.onBeforeTerminate = { [weak self] in self?.singleInstanceGuard.stopObserving() }`，防止在线更新重启时被防双开拦截。

2. **开机自启动（`LaunchAtLoginController` + `LaunchAtLoginToggle`）**
   - 用 `LaunchAtLoginController()` 替代项目内已有的手写 `SMAppService` 代码（删除重复旧文件）。
   - 启动时通过 `LaunchAtLoginController.isLaunchedAsLoginItem()` 判断是否为开机静默拉起，避免开机弹窗打断用户。
   - 在设置页中直接嵌入 `LaunchAtLoginToggle(controller: launchAtLoginController)`，打开设置窗口时调用 `launchAtLoginController.refresh()`。

3. **GitHub Releases 自动检查更新与安全自替换（`GitHubUpdateChecker` + `UpdateSettingsView`）**
   - 初始化 `let updater = GitHubUpdateChecker(metadata: AppShellConfig.metadata)`。
   - 应用启动后调用 `updater.startScheduledChecks()`（后台静默每 6 小时检查一次）。
   - 在设置窗口新增「更新」标签页，直接嵌入 `UpdateSettingsView(updater: updater)`。
   - 菜单栏/托盘菜单提供「检查更新…」入口，点击调用 `Task { await updater.check(userInitiated: true, presentAlert: true) }`。
   - 检查打包脚本与 `Info.plist`：确保 `CFBundleIdentifier` 与语义化 `CFBundleShortVersionString` 正确写入；若项目有打包脚本，补充生成 `<releaseAssetPrefix>-v<version>-macOS-*.zip` 及其 `.sha256` 校验文件（`shasum -a 256`）的能力。

4. **关于窗口（`AboutView` + `AboutWindowController`）**
   - 实例化 `AboutWindowController(metadata:extraDiagnostics:onCheckForUpdates:)` 并接入菜单栏「关于 `<AppName>`」（以及 Dock / 状态栏菜单）。
   - 可选：在设置窗口增加「关于」标签页嵌入 `AboutView`。

5. **配置备份与恢复（`ConfigBackupPanel`）**
   - 若项目有本地 JSON 配置文件，在设置页「通用」或「数据」分区嵌入：
     ```swift
     ConfigBackupPanel(
         configuration: ConfigBackupConfiguration(
             appName: AppShellConfig.metadata.appName,
             dataDirectory: dataDirectoryURL,
             fileNames: ["settings.json", ...]
         )
     ) { _ in
         // 必须：导入完成后立即重载内存状态、UI 及热键/监听等，不要要求用户重启
     }
     ```

6. **诊断信息与一键反馈（`DiagnosticsReporter` + `DiagnosticsButtonsView`）**
   - 提供一个 `extraDiagnostics() -> [DiagnosticsField]` 闭包，补充本项目关键运行状态（如核心配置摘要、权限状态、数据条数等，不要包含任何敏感隐私信息）。
   - 在设置页「关于」或「支持与诊断」分区嵌入 `DiagnosticsButtonsView(metadata: AppShellConfig.metadata, extraFields: extraDiagnostics)`。

7. **补齐标准 macOS 菜单**
   - 常规应用补齐：`App 菜单`（关于 / 检查更新… / 设置… `⌘,` / 退出 `⌘Q`）、`编辑`（剪切/拷贝/粘贴/全选）、`窗口`（最小化 `⌘M` / 关闭窗口 `⌘W`）、`帮助`（GitHub 主页 / 反馈问题…）及 Dock 右键菜单。
   - 菜单栏（`LSUIElement`）应用在状态栏菜单中提供：设置… / 检查更新… / 关于 / 反馈问题… / 退出。

## 4. 验收要求（全部实际执行后再汇报）
1. 拉取远程 `MacAppShell` 并零警告编译通过，提交包含 `Package.resolved`。
2. 运行项目全部单元测试并确认全部通过；若改动了数据重载逻辑（如 `reloadFromStore`），确认无回归。
3. 构建 `.app` 包后实机核验：
   - 设置窗口中各新标签页/区块布局完整、无明显遮挡或截断；
   - `SingleInstanceGuard` 防双开实测生效（重复启动第 2 个实例自动退出且不杀掉第 1 个实例）；
   - `codesign --verify --deep --strict` 校验通过；
   - 若仓库已有公开 Release，实测一次在线检查更新连通性。
4. 汇报变更文件清单、实测结果以及未自动化覆盖的手动检查项，不要在未执行测试的情况下声称完成。
````

---

## 极简触发版（给可直接读取本仓库的 Agent 用）

````markdown
请为当前 macOS 项目接入我的公共 SwiftPM 库 `https://github.com/arschlochnop/MacAppShell.git`（`from: "1.0.0"`），先读取该库公开 API 与当前项目结构，完整接入以下 6 项能力并替换项目中重复的手写实现：
1. `SingleInstanceGuard`（防双开 + 唤醒旧实例，并联动 `updater.onBeforeTerminate`）
2. `GitHubUpdateChecker` + `UpdateSettingsView`（零依赖 GitHub Releases 检查更新与安全自替换，顺手检查打包脚本是否产出 `zip` + `.sha256`）
3. `AboutView` + `AboutWindowController`（关于窗口、MIT/开源协议弹窗、版本复制）
4. `LaunchAtLoginController` + `LaunchAtLoginToggle`（开机自启 + `isLaunchedAsLoginItem()` 静默启动检测）
5. `ConfigBackupPanel`（本地 JSON 配置导出/导入/打开目录，导入后立即热重载状态）
6. `DiagnosticsReporter` + `DiagnosticsButtonsView`（环境诊断复制 + 预填 GitHub Issue）+ 补齐标准 macOS 菜单。

接入完成后请实际编译、运行全部单元测试、打包 `.app` 并实机验证防双开与界面效果，再汇报结果。
````
