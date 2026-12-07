import Foundation

/// Centralized identity & links describing a macOS app, shared across AboutView,
/// GitHubUpdateChecker, DiagnosticsReporter, and ConfigBackupPanel.
public struct AppMetadata: Equatable, Sendable {
    public var appName: String
    public var tagline: String?
    /// GitHub repository in `"owner/repo"` form (e.g. `"arschlochnop/LaunchGrid"`).
    public var repository: String
    public var copyright: String
    public var licenseName: String
    public var licenseText: String?
    public var homepageURL: URL?
    public var releasesURL: URL?
    public var issuesURL: URL?
    public var licenseURL: URL?
    /// Expected prefix for `.zip` release packages (defaults to `appName`).
    public var releaseAssetPrefix: String
    /// `.app` bundle name inside the release zip (defaults to `"\(appName).app"`).
    public var appBundleName: String
    /// Short privacy note displayed on the About view.
    public var privacyNote: String?

    public init(
        appName: String,
        tagline: String? = nil,
        repository: String,
        copyright: String,
        licenseName: String = "MIT License",
        licenseText: String? = nil,
        homepageURL: URL? = nil,
        releasesURL: URL? = nil,
        issuesURL: URL? = nil,
        licenseURL: URL? = nil,
        releaseAssetPrefix: String? = nil,
        appBundleName: String? = nil,
        privacyNote: String? = "除主动检查更新外不产生任何网络请求，数据完全保存在本地。"
    ) {
        self.appName = appName
        self.tagline = tagline
        self.repository = repository
        self.copyright = copyright
        self.licenseName = licenseName
        self.licenseText = licenseText

        let repoBase = "https://github.com/\(repository)"
        self.homepageURL = homepageURL ?? URL(string: repoBase)
        self.releasesURL = releasesURL ?? URL(string: "\(repoBase)/releases")
        self.issuesURL = issuesURL ?? URL(string: "\(repoBase)/issues")
        self.licenseURL = licenseURL ?? URL(string: "\(repoBase)/blob/main/LICENSE")
        self.releaseAssetPrefix = releaseAssetPrefix ?? appName
        self.appBundleName = appBundleName ?? "\(appName).app"
        self.privacyNote = privacyNote
    }

    public static func currentAppVersion(in bundle: Bundle = .main) -> String {
        bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0-dev"
    }

    public static func currentBuildNumber(in bundle: Bundle = .main) -> String {
        bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }
}
