import SwiftUI

struct ExpiryBannerView: View {
    let info: ExpiryInfo
    @State private var showFallback = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Signing expires soon", systemImage: "clock.badge.exclamationmark")
                .font(.headline)
            Text(info.summaryText)
                .font(.subheadline)
            HStack(spacing: 12) {
                Button("Refresh in AltStore") {
                    if !ExpiryManager.openAltStore() {
                        showFallback = true
                    }
                }
                .buttonStyle(.borderedProminent)
                Button("How refresh works") {
                    showFallback = true
                }
                .buttonStyle(.bordered)
            }
            if showFallback {
                Text(ExpiryManager.refreshFallbackText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Signing expiry warning. \(info.summaryText)")
    }
}
