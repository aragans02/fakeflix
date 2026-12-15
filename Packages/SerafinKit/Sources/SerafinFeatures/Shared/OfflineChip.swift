import SerafinDesign
import SwiftUI

/// The small marker a screen shows above what's downloaded while there's no connection or no server: the reason in
/// a capsule, and Try Again when there's something to try. The screen under it keeps its usual look.
struct OfflineChip: View {
    let title: String
    var systemImage = "wifi.slash"
    var isRetrying = false
    var retry: (() -> Void)?

    var body: some View {
        HStack(spacing: Spacing.small) {
            Label(title, systemImage: systemImage)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.thinMaterial, in: .capsule)
            if let retry {
                Button {
                    retry()
                } label: {
                    if isRetrying {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text(String(localized: "Try Again", bundle: .module, comment: "Button that asks the server again."))
                    }
                }
                .font(.footnote)
                .disabled(isRetrying)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// "Offline", the marker's usual words.
    static var offline: String {
        String(localized: "Offline", bundle: .module, comment: "Marker over downloads shown with no connection.")
    }
}
