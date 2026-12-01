
import SwiftUI

struct TorBoxSettingsView: View {
    @State private var apiKey = ""
    @State private var connectionStatus = "Not connected"
    @State private var isTesting = false

    private let accent = Color(red: 0.35, green: 0.55, blue: 1.0)

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("TorBox")
                .font(.system(size: 28, weight: .bold))

            Text("Connect your TorBox account to Debrid Stream.")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 9) {
                Text("API KEY")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.5)

                SecureField("Enter your TorBox API key", text: $apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(15)
                    .background(Color.white.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Button {
                let saved = TorBoxService.shared.saveAPIKey(
                    apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                )

                connectionStatus = saved
                    ? "API key saved securely"
                    : "Could not save API key"
            } label: {
                Text("Save API Key")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(accent)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Button {
                Task {
                    isTesting = true
                    defer { isTesting = false }

                    do {
                        let connected = try await TorBoxService.shared.testConnection()
                        connectionStatus = connected
                            ? "Connected to TorBox"
                            : "Connection failed. Check your API key."
                    } catch {
                        connectionStatus = "Connection failed. Check your API key."
                    }
                }
            } label: {
                HStack {
                    if isTesting {
                        ProgressView()
                            .tint(.white)
                    }

                    Text(isTesting ? "Testing..." : "Test Connection")
                }
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color.white.opacity(0.10))
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isTesting)

            Text(connectionStatus)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(connectionStatus == "Connected to TorBox" ? .green : .secondary)

            Spacer()
        }
        .padding(22)
        .preferredColorScheme(.dark)
    }
}
