import Foundation

/// Semantic version: `major.minor.patch[-prerelease]`, optional leading `v`/`V`.
public struct SemanticVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public var major: Int
    public var minor: Int
    public var patch: Int
    /// Prerelease label such as `"beta.1"` or `"dev"`; `nil` indicates a stable release.
    public var prerelease: String?

    public init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        let parts = s.split(separator: "-", maxSplits: 1)
        guard let core = parts.first, !core.isEmpty else { return nil }
        let numbers = core.split(separator: ".").map { Int($0) }
        guard (1...3).contains(numbers.count),
              numbers.allSatisfy({ $0 != nil && $0! >= 0 }) else {
            return nil
        }
        self.major = numbers[0]!
        self.minor = numbers.count > 1 ? numbers[1]! : 0
        self.patch = numbers.count > 2 ? numbers[2]! : 0
        self.prerelease = parts.count > 1 ? String(parts[1]) : nil
    }

    public var description: String {
        "\(major).\(minor).\(patch)" + (prerelease.map { "-\($0)" } ?? "")
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if (lhs.major, lhs.minor, lhs.patch) != (rhs.major, rhs.minor, rhs.patch) {
            return (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
        }
        // For identical numeric version, prerelease < stable release
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil): return false
        case (_?, nil): return true
        case (nil, _?): return false
        case let (x?, y?): return x.compare(y, options: .numeric) == .orderedAscending
        }
    }
}

/// Subset of the GitHub Releases REST API response used by `GitHubUpdateChecker`.
public struct GitHubRelease: Decodable, Hashable, Sendable {
    public struct Asset: Decodable, Hashable, Sendable {
        public var name: String
        public var size: Int
        public var browserDownloadURL: URL
        /// Optional GitHub API digest field, e.g. `"sha256:<64-hex>"`.
        public var digest: String?

        public init(name: String, size: Int, browserDownloadURL: URL, digest: String? = nil) {
            self.name = name
            self.size = size
            self.browserDownloadURL = browserDownloadURL
            self.digest = digest
        }

        enum CodingKeys: String, CodingKey {
            case name, size, digest
            case browserDownloadURL = "browser_download_url"
        }
    }

    public var tagName: String
    public var name: String?
    public var body: String?
    public var htmlURL: URL
    public var draft: Bool
    public var prerelease: Bool
    public var publishedAt: Date?
    public var assets: [Asset]

    public init(
        tagName: String,
        name: String? = nil,
        body: String? = nil,
        htmlURL: URL,
        draft: Bool = false,
        prerelease: Bool = false,
        publishedAt: Date? = nil,
        assets: [Asset] = []
    ) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.draft = draft
        self.prerelease = prerelease
        self.publishedAt = publishedAt
        self.assets = assets
    }

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name, body, draft, prerelease, assets
        case htmlURL = "html_url"
        case publishedAt = "published_at"
    }

    public static func decode(_ data: Data) throws -> GitHubRelease {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(GitHubRelease.self, from: data)
    }

    public var version: SemanticVersion? {
        SemanticVersion(tagName)
    }

    /// Finds the primary `.zip` installer matching `prefix` (case-insensitive).
    public func packageAsset(prefix: String) -> Asset? {
        let lowerPrefix = prefix.lowercased()
        if !lowerPrefix.isEmpty,
           let matched = assets.first(where: {
               $0.name.lowercased().hasPrefix(lowerPrefix) && $0.name.lowercased().hasSuffix(".zip")
           }) {
            return matched
        }
        return assets.first { $0.name.lowercased().hasSuffix(".zip") }
    }

    /// Finds a sidecar `<package.name>.sha256` checksum asset if uploaded alongside the zip.
    public func checksumAsset(for package: Asset) -> Asset? {
        assets.first { $0.name == package.name + ".sha256" }
    }
}

public enum UpdateDecision: Equatable, Sendable {
    case upToDate
    case available(SemanticVersion)
    /// A newer version exists, but the user explicitly skipped it.
    case skipped(SemanticVersion)
    /// The release cannot be installed (draft, prerelease, unparseable tag, or missing zip).
    case unusable(String)
}

public enum UpdatePolicy {
    public static func decide(
        current: SemanticVersion,
        release: GitHubRelease,
        assetPrefix: String,
        skippedVersion: String?,
        requirePackageAsset: Bool = true
    ) -> UpdateDecision {
        guard !release.draft, !release.prerelease else {
            return .unusable("最新 Release 是草稿或预发布版本")
        }
        guard let latest = release.version else {
            return .unusable("无法识别版本号 \(release.tagName)")
        }
        guard current < latest else {
            return .upToDate
        }
        if requirePackageAsset && release.packageAsset(prefix: assetPrefix) == nil {
            return .unusable("Release \(release.tagName) 中没有可用的 .zip 安装包")
        }
        if let skippedVersion, SemanticVersion(skippedVersion) == latest {
            return .skipped(latest)
        }
        return .available(latest)
    }

    /// Parses `shasum -a 256` text format: `"<64-hex>  filename"`.
    public static func parseChecksum(_ text: String) -> String? {
        guard let first = text.split(whereSeparator: { $0.isWhitespace }).first else { return nil }
        let hex = first.lowercased()
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return hex
    }

    /// Parses GitHub API's asset `digest` format: `"sha256:<64-hex>"`.
    public static func parseAssetDigest(_ digest: String?) -> String? {
        guard let digest else { return nil }
        let trimmed = digest.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.hasPrefix("sha256:") else { return nil }
        let hex = String(trimmed.dropFirst("sha256:".count))
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return hex
    }
}
