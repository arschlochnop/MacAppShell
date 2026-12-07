import Foundation

public struct DiagnosticsField: Equatable, Sendable {
    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

public struct DiagnosticsSnapshot: Equatable, Sendable {
    public var appName: String
    public var appVersion: String
    public var buildNumber: String
    public var macOSVersion: String
    public var architecture: String
    public var displays: [String]
    public var extraFields: [DiagnosticsField]

    public init(
        appName: String,
        appVersion: String,
        buildNumber: String,
        macOSVersion: String,
        architecture: String,
        displays: [String] = [],
        extraFields: [DiagnosticsField] = []
    ) {
        self.appName = appName
        self.appVersion = appVersion
        self.buildNumber = buildNumber
        self.macOSVersion = macOSVersion
        self.architecture = architecture
        self.displays = displays
        self.extraFields = extraFields
    }

    public func formatMarkdown() -> String {
        var lines: [String] = [
            "- **App**: \(appName) \(appVersion) (Build \(buildNumber))",
            "- **macOS**: \(macOSVersion)",
            "- **Architecture**: \(architecture)"
        ]
        if !displays.isEmpty {
            lines.append("- **Displays**: \(displays.joined(separator: ", "))")
        }
        for field in extraFields {
            lines.append("- **\(field.label)**: \(field.value)")
        }
        return lines.joined(separator: "\n")
    }
}

public enum DiagnosticsBuilder {
    /// Builds a GitHub New Issue URL pre-populated with formatted environment diagnostics.
    public static func makeGitHubIssueURL(
        repository: String,
        title: String = "",
        labels: [String] = ["bug"],
        snapshot: DiagnosticsSnapshot
    ) -> URL? {
        var components = URLComponents(string: "https://github.com/\(repository)/issues/new")
        let body = """
        ### 问题描述 / Description
        <!-- 请在这里描述你遇到的问题或建议 -->


        ### 复现步骤 / Steps to Reproduce
        1. 
        2. 

        ### 环境信息 / Environment
        \(snapshot.formatMarkdown())
        """

        var queryItems: [URLQueryItem] = []
        if !title.isEmpty {
            queryItems.append(URLQueryItem(name: "title", value: title))
        }
        if !labels.isEmpty {
            queryItems.append(URLQueryItem(name: "labels", value: labels.joined(separator: ",")))
        }
        queryItems.append(URLQueryItem(name: "body", value: body))
        components?.queryItems = queryItems
        return components?.url
    }
}
