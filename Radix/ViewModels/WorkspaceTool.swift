import Foundation

/// Tools shown in the sidebar that replace the scan workspace in the detail pane.
nonisolated enum WorkspaceTool: String, CaseIterable, Identifiable, Sendable {
    case clean
    case largeFiles
    case aiUsage
    case systemMonitor

    nonisolated var id: String { rawValue }

    /// Sidebar selection tag. Namespaced so it can never collide with a scan
    /// target ID (which is a file path).
    nonisolated var sidebarID: String { "tool:\(rawValue)" }

    nonisolated static func tool(forSidebarID id: String) -> WorkspaceTool? {
        allCases.first { $0.sidebarID == id }
    }

    nonisolated var title: String {
        switch self {
        case .clean:
            String(localized: "Clean", comment: "Sidebar tool grouping cleanable data by risk.")
        case .aiUsage:
            String(localized: "AI Usage", comment: "Sidebar tool showing disk space used by AI tools.")
        case .largeFiles:
            String(localized: "Large Files", comment: "Sidebar tool listing the biggest files above a size threshold.")
        case .systemMonitor:
            String(localized: "System Monitor", comment: "Sidebar tool showing live system statistics.")
        }
    }

    nonisolated var subtitle: String {
        switch self {
        case .clean:
            String(localized: "Caches & leftovers by risk", comment: "Subtitle for the Clean sidebar tool.")
        case .aiUsage:
            String(localized: "Models, caches & running tools", comment: "Subtitle for the AI Usage sidebar tool.")
        case .largeFiles:
            String(localized: "Biggest files, one batch", comment: "Subtitle for the Large Files sidebar tool.")
        case .systemMonitor:
            String(localized: "Live CPU, memory & network", comment: "Subtitle for the System Monitor sidebar tool.")
        }
    }

    nonisolated var symbolName: String {
        switch self {
        case .clean: "bubbles.and.sparkles"
        case .aiUsage: "sparkles"
        case .largeFiles: "doc.text.magnifyingglass"
        case .systemMonitor: "gauge.with.dots.needle.67percent"
        }
    }
}

nonisolated enum MenuBarHealthPreference {
    nonisolated static let storageKey = "showMenuBarHealth"
    nonisolated static let defaultValue = true

    nonisolated static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: storageKey) as? Bool ?? defaultValue
    }
}