import SwiftUI

/// Presents the AI explanation for one scanned folder, observing the shared
/// `FolderInsightsModel` state machine. Mirrors `GoToPathSheet` presentation
/// conventions (fixed frame, Escape-to-cancel, header close button).
struct FolderInsightsSheet: View {
    let model: FolderInsightsModel
    let onStart: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 560, height: 480)
        .onExitCommand(perform: onCancel)
        .task { onStart() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.title3)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Explain with AI")
                    .font(.headline)
                if !model.folderPath.isEmpty {
                    Text(verbatim: model.folderPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
            Button(action: onCancel) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Close"))
            .help(Text("Close"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle, .loading:
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("Analyzing folder…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        case .ready(let text):
            ScrollView {
                Text(verbatim: text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        case .unavailable:
            ContentUnavailableView(
                "Folder Not Available",
                systemImage: "questionmark.folder",
                description: Text("This folder is no longer part of the current scan.")
            )
        case .failed(let error):
            ContentUnavailableView {
                Label("Could Not Explain Folder", systemImage: "exclamationmark.triangle")
            } description: {
                Text(verbatim: error.errorDescription ?? String(localized: "The AI request failed."))
            } actions: {
                Button("Try Again", action: onStart)
            }
        }
    }
}
