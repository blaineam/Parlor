// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Identifies one import run for `.sheet(item:)`.
struct ImportRun: Identifiable { let id = UUID(); let progress: ImportProgress }

/// Small import status sheet: current step, per-entry results, Stop / Done. parlor-design can restyle it freely;
/// everything it shows comes from `ImportProgress`.
struct ImportProgressView: View {
    let progress: ImportProgress
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(progress.isFinished ? (progress.wasCancelled ? "Import stopped" : "Import finished") : "Importing").font(.headline)
            if progress.isFinished {
                Text("Added \(progress.added) · \(progress.duplicates) already in your library · \(progress.problems.count) not imported").font(.subheadline)
            } else {
                ProgressView(value: progress.total == 0 ? nil : progress.fraction)
                Text(progress.current.isEmpty ? progress.phase : "\(progress.phase): \(progress.current)").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            List(progress.items) { item in
                HStack {
                    Text(item.name).lineLimit(1)
                    Spacer()
                    Text(label(item.status)).font(.footnote).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.trailing)
                }
            }
            .frame(minHeight: 180)
            HStack {
                Spacer()
                if progress.isFinished { doneButton }
                else { Button("Stop") { progress.cancel() } }
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 520, height: 420)
        #endif
        .interactiveDismissDisabled(!progress.isFinished)
    }

    @ViewBuilder private var doneButton: some View {
        #if os(tvOS)
        Button("Done", action: onClose)
        #else
        Button("Done", action: onClose).keyboardShortcut(.defaultAction)
        #endif
    }

    private func label(_ s: ImportProgress.Status) -> String {
        switch s {
        case .waiting: "Waiting"
        case .working: "Importing"
        case .added: "Added"
        case .duplicate: "Already in library"
        case .unsupported(let r), .failed(let r): r
        }
    }
}
