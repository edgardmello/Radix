import SwiftUI

/// Clean-by-risk workspace: one scan groups regenerable data, personal files
/// and irreplaceable data into categories; every removal goes to the Trash.
struct CleanView: View {
    @ObservedObject var model: CleanModel
    let revealInFinder: (URL) -> Void
    let scanFolder: (URL) -> Void
    let trash: ([URL]) async -> [URL]
    let close: () -> Void

    @State private var isConfirmingTrash = false
    @State private var isMovingToTrash = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(WorkspaceTool.clean.title)
        .confirmationDialog(
            String(
                format: String(localized: "Move %lld files to the Trash?", comment: "Confirmation title for trashing selected large files."),
                model.selectedItems.count
            ),
            isPresented: $isConfirmingTrash,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Move to Trash", comment: "Confirm button for trashing selected large files."), role: .destructive) {
                moveToTrash()
            }
        } message: {
            Text(
                String(
                    format: String(localized: "%@ will be moved to the Trash. You can restore them from there.", comment: "Confirmation message for trashing selected large files."),
                    RadixFormatters.size(model.selectedSize)
                )
            )
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: WorkspaceTool.clean.symbolName)
                .font(.title2)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(WorkspaceTool.clean.title)
                    .font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                model.refresh()
            } label: {
                Label(String(localized: "Scan again", comment: "Button to rescan for large files."), systemImage: "arrow.clockwise")
            }
            .disabled(model.isScanning)

            Button(action: close) {
                Image(systemName: "xmark")
            }
            .help(String(localized: "Back to scan workspace", comment: "Tooltip for closing a tool view."))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var subtitle: String {
        if model.isScanning && model.categories.isEmpty {
            return String(localized: "Scanning cleanable data…", comment: "Progress subtitle while scanning clean categories.")
        }
        let total = RadixFormatters.size(model.totalCleanableSize)
        if let scannedAt = model.scannedAt {
            return String(
                format: String(localized: "%@ cleanable · scanned %@", comment: "Clean summary: total size and relative scan time."),
                total, RadixFormatters.date(scannedAt)
            )
        }
        return String(
            format: String(localized: "%@ cleanable", comment: "Clean summary without a scan time."),
            total
        )
    }

    @ViewBuilder
    private var content: some View {
        if model.isScanning && model.categories.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text(String(localized: "Scanning cleanable data…", comment: "Progress subtitle while scanning clean categories."))
                    .foregroundStyle(.secondary)
                if model.examinedItemCount > 0 {
                    Text(
                        String(
                            format: String(localized: "%lld files examined", comment: "Progress count of files examined during the large-files scan."),
                            model.examinedItemCount
                        )
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.categories.allSatisfy({ $0.items.isEmpty }) {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(String(localized: "Nothing to clean", comment: "Empty state when no clean candidates were found."))
                    .font(.headline)
                Text(String(localized: "Your Mac is tidy. Scan again anytime.", comment: "Empty state hint for the clean tool."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(CleanRisk.allCases, id: \.self) { risk in
                        riskSection(risk)
                    }
                }
                .padding(16)
            }
        }
    }

    @ViewBuilder
    private func riskSection(_ risk: CleanRisk) -> some View {
        let categories = model.items(for: risk)
        if !categories.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: risk.symbolName)
                        .foregroundStyle(risk.tint)
                    Text(risk.title)
                        .font(.headline)
                    Text(RadixFormatters.size(model.size(for: risk)))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Text(risk.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(categories, id: \.id) { category in
                    categoryCard(category)
                }
            }
        }
    }

    private func categoryCard(_ category: CleanCategoryResult) -> some View {
        let isExpanded = model.expandedCategory == category.id
        let selectedCount = category.items.filter { model.selectedIDs.contains($0.url) }.count
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    model.expandedCategory = isExpanded ? nil : category.id
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Image(systemName: category.id.symbolName)
                        .foregroundStyle(.secondary)
                    Text(category.id.title)
                        .font(.callout.weight(.medium))
                    if selectedCount > 0 {
                        Text(verbatim: "\(selectedCount)")
                            .font(.caption2.monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                    Spacer()
                    Text(
                        String(
                            format: String(localized: "%lld items · %@", comment: "Clean category summary: item count and total size."),
                            category.items.count, RadixFormatters.size(category.totalSize)
                        )
                    )
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider()
                HStack(spacing: 10) {
                    Button(String(localized: "Select all", comment: "Button to select every item in a clean category.")) {
                        model.selectAll(in: category.id)
                    }
                    .font(.caption)
                    Button(String(localized: "Deselect all", comment: "Button to clear the selection in a clean category.")) {
                        model.clearSelection(in: category.id)
                    }
                    .font(.caption)
                    .disabled(selectedCount == 0)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                Divider()
                ForEach(category.items) { item in
                    itemRow(item)
                    if item.id != category.items.last?.id {
                        Divider().padding(.leading, 40)
                    }
                }
            }
        }
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    private func itemRow(_ item: CleanItem) -> some View {
        HStack(spacing: 8) {
            Toggle(
                isOn: Binding(
                    get: { model.selectedIDs.contains(item.url) },
                    set: { _ in model.toggleSelection(item.url) }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text((item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .contextMenu {
                Button(String(localized: "Reveal in Finder", comment: "Context menu item to show a file in Finder.")) {
                    revealInFinder(item.url)
                }
                Button(String(localized: "Scan in Sektora", comment: "Context menu item to scan a folder in Sektora.")) {
                    scanFolder(item.url.deletingLastPathComponent())
                }
            }
            Spacer()
            Text(RadixFormatters.size(item.allocatedSize))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if !model.selectedItems.isEmpty {
                Text(
                    String(
                        format: String(localized: "%lld selected · %@", comment: "Selection summary: count and total size."),
                        model.selectedItems.count, RadixFormatters.size(model.selectedSize)
                    )
                )
                .font(.callout.monospacedDigit())
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.quaternary, in: Capsule())
            }
            Spacer()
            Button(String(localized: "Clear", comment: "Button to clear the large files selection.")) {
                model.clearSelection()
            }
            .disabled(model.selectedItems.isEmpty)
            Button {
                isConfirmingTrash = true
            } label: {
                if isMovingToTrash {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label(String(localized: "Move to Trash", comment: "Confirm button for trashing selected large files."), systemImage: "trash")
                }
            }
            .disabled(model.selectedItems.isEmpty || isMovingToTrash)
            .keyboardShortcut(.delete, modifiers: [])
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func moveToTrash() {
        let urls = model.selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        isMovingToTrash = true
        Task {
            let moved = await trash(urls)
            model.removeItems(moved)
            isMovingToTrash = false
        }
    }
}

// MARK: - Presentation metadata

extension CleanRisk {
    var title: String {
        switch self {
        case .safe:
            String(localized: "Safe to clean", comment: "Risk group title for regenerable data.")
        case .review:
            String(localized: "Review before cleaning", comment: "Risk group title for personal files.")
        case .care:
            String(localized: "Handle with care", comment: "Risk group title for irreplaceable data.")
        }
    }

    var subtitle: String {
        switch self {
        case .safe:
            String(localized: "Regenerable data — apps recreate it as needed.", comment: "Risk group description for regenerable data.")
        case .review:
            String(localized: "Your files — look before removing.", comment: "Risk group description for personal files.")
        case .care:
            String(localized: "Cannot be recreated — keep backups.", comment: "Risk group description for irreplaceable data.")
        }
    }

    var symbolName: String {
        switch self {
        case .safe: "checkmark.shield"
        case .review: "eye"
        case .care: "exclamationmark.triangle"
        }
    }

    var tint: Color {
        switch self {
        case .safe: .green
        case .review: .orange
        case .care: .red
        }
    }
}

extension CleanCategoryID {
    var title: String {
        switch self {
        case .userCaches:
            String(localized: "User Caches", comment: "Clean category for per-app caches.")
        case .browserCaches:
            String(localized: "Browser Caches", comment: "Clean category for browser caches.")
        case .systemLogs:
            String(localized: "System Logs", comment: "Clean category for user-level logs.")
        case .xcodeDerivedData:
            String(localized: "Xcode Derived Data", comment: "Clean category for Xcode build intermediates.")
        case .packageCaches:
            String(localized: "Package Manager Caches", comment: "Clean category for npm, Yarn, Homebrew, Cargo and Gradle caches.")
        case .oldDownloads:
            String(localized: "Old Downloads", comment: "Clean category for downloads older than 90 days.")
        case .duplicateDownloads:
            String(localized: "Duplicate Downloads", comment: "Clean category for same-content files in Downloads.")
        case .iosBackups:
            String(localized: "iOS Backups", comment: "Clean category for local iPhone and iPad backups.")
        case .xcodeArchives:
            String(localized: "Xcode Archives", comment: "Clean category for Xcode app archives.")
        case .dockerData:
            String(localized: "Docker Data", comment: "Clean category for Docker virtual machine data.")
        }
    }

    var symbolName: String {
        switch self {
        case .userCaches: "internaldrive"
        case .browserCaches: "globe"
        case .systemLogs: "doc.text"
        case .xcodeDerivedData: "hammer"
        case .packageCaches: "shippingbox"
        case .oldDownloads: "arrow.down.circle"
        case .duplicateDownloads: "doc.on.doc"
        case .iosBackups: "iphone"
        case .xcodeArchives: "archivebox"
        case .dockerData: "cube"
        }
    }
}