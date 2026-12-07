import Foundation
import Testing
@testable import MacAppShellCore

@Suite("更新版本与策略")
struct UpdateModelsTests {
    @Test("语义化版本解析与比较")
    func semanticVersionParsingAndComparison() throws {
        let v1 = try #require(SemanticVersion("v0.4.1"))
        let v2 = try #require(SemanticVersion("0.5.0"))
        let vBeta = try #require(SemanticVersion("0.5.0-beta.1"))
        let vShort = try #require(SemanticVersion("1.2"))

        #expect(v1.description == "0.4.1")
        #expect(vShort.description == "1.2.0")
        #expect(v1 < vBeta)
        #expect(vBeta < v2)
        #expect(v2 < vShort)
        #expect(SemanticVersion("not-a-version") == nil)
        #expect(SemanticVersion("1.2.3.4") == nil)
    }

    @Test("GitHub Release JSON 解析与资产/校验和识别")
    func githubReleaseDecodingAndChecksumParsing() throws {
        let validHash = String(repeating: "a", count: 64)
        let json = """
        {
          "tag_name": "v0.5.0",
          "name": "LaunchGrid v0.5.0",
          "body": "新增自动更新",
          "html_url": "https://github.com/arschlochnop/LaunchGrid/releases/tag/v0.5.0",
          "draft": false,
          "prerelease": false,
          "published_at": "2026-12-07T10:00:00Z",
          "assets": [
            {
              "name": "LaunchGrid-v0.5.0-macOS-universal.zip",
              "size": 2400000,
              "browser_download_url": "https://example.com/LaunchGrid-v0.5.0-macOS-universal.zip",
              "digest": "sha256:\(validHash)"
            },
            {
              "name": "LaunchGrid-v0.5.0-macOS-universal.zip.sha256",
              "size": 108,
              "browser_download_url": "https://example.com/LaunchGrid-v0.5.0-macOS-universal.zip.sha256"
            }
          ]
        }
        """

        let release = try GitHubRelease.decode(Data(json.utf8))
        #expect(release.version == SemanticVersion("0.5.0"))

        let pkg = try #require(release.packageAsset(prefix: "LaunchGrid"))
        #expect(pkg.name == "LaunchGrid-v0.5.0-macOS-universal.zip")
        #expect(release.checksumAsset(for: pkg)?.name == "LaunchGrid-v0.5.0-macOS-universal.zip.sha256")
        #expect(UpdatePolicy.parseAssetDigest(pkg.digest) == validHash)
        #expect(UpdatePolicy.parseChecksum("\(validHash.uppercased())  LaunchGrid.zip\n") == validHash)
        #expect(UpdatePolicy.parseChecksum("too-short  file.zip") == nil)
    }

    @Test("更新决策：新版本、已最新、跳过、草稿与缺包")
    func updatePolicyDecisions() throws {
        let url = URL(string: "https://github.com/arschlochnop/LaunchGrid/releases/tag/v0.5.0")!
        let asset = GitHubRelease.Asset(
            name: "LaunchGrid-v0.5.0.zip",
            size: 1000,
            browserDownloadURL: URL(string: "https://example.com/app.zip")!
        )
        let release = GitHubRelease(tagName: "v0.5.0", htmlURL: url, assets: [asset])

        let current = try #require(SemanticVersion("0.4.1"))
        let latest = try #require(SemanticVersion("0.5.0"))

        #expect(UpdatePolicy.decide(current: current, release: release, assetPrefix: "LaunchGrid", skippedVersion: nil) == .available(latest))
        #expect(UpdatePolicy.decide(current: current, release: release, assetPrefix: "LaunchGrid", skippedVersion: "0.5.0") == .skipped(latest))
        #expect(UpdatePolicy.decide(current: latest, release: release, assetPrefix: "LaunchGrid", skippedVersion: nil) == .upToDate)

        var draft = release
        draft.draft = true
        if case .unusable = UpdatePolicy.decide(current: current, release: draft, assetPrefix: "LaunchGrid", skippedVersion: nil) {
            // expected
        } else {
            Issue.record("草稿 Release 不应提示更新")
        }

        var noAsset = release
        noAsset.assets = []
        if case .unusable = UpdatePolicy.decide(current: current, release: noAsset, assetPrefix: "LaunchGrid", skippedVersion: nil) {
            // expected
        } else {
            Issue.record("缺少 zip 安装包的 Release 不应触发安装")
        }
    }
}
