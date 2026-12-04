//  Settings → About → Diagnostics (General on a Mac): save the full
//  diagnostic log and hand it to the share sheet. See `DiagnosticLog`.

#if !os(tvOS)
import SwiftUI

struct DiagnosticLogSection: View {
    @State private var saving = false
    @State private var saved: URL?
    @State private var failed = false

    var body: some View {
        Section {
            Button {
                saving = true
                failed = false
                Task {
                    let url = await DiagnosticLog.save()
                    saved = url
                    failed = url == nil
                    saving = false
                }
            } label: {
                if saving {
                    ProgressView().accessibilityIdentifier(TestID.Settings.aboutSaveLogBusy)
                } else {
                    Label("Save Full Diagnostic Log", systemImage: "doc.text.magnifyingglass")
                }
            }
            .disabled(saving)
            .accessibilityIdentifier(TestID.Settings.aboutSaveLog)

            if let saved {
                ShareLink(item: saved) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Share Log")
                            Text("\(Date().formatted(date: .abbreviated, time: .shortened)) · \(Format.bytes(size(saved)))")
                                .font(.caption).foregroundStyle(Theme.textDim)
                        }
                        Spacer()
                        Image(systemName: "square.and.arrow.up").foregroundStyle(Theme.accent)
                    }
                }
                .accessibilityIdentifier(TestID.Settings.aboutShareLog)
            }
        } header: {
            Text("Diagnostics")
        } footer: {
            Text(failed
                 ? "The log couldn't be written. Check that this device has space free and try again."
                 : SettingsCopy.diagnosticLog.text)
        }
    }

    private func size(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
}
#endif
