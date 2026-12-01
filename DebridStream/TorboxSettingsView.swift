
import SwiftUI

struct TorBoxSettingsView: View {
    @State private var apiKey = ""
    @State private var connectionStatus = "Not connected"
    @State private var isTesting = false

    @State private var tmdbToken = ""
    @State private var tmdbStatus = "Not connected"
    @State private var isTestingTMDB = false

    private let accent = Color(red: 0.35, green: 0.55, blue: 1.0)

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {

            // MARK: - TorBox

            VStack(alignment: .leading, spacing: 18) {
                Text("Connections")
                    .font(.system(size: 28, weight: .bold))

                Text("Manage your streaming and discovery services.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)

                connectionHeading(
                    title: "TorBox",
                    subtitle: "Streaming provider"
                )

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
                        apiKey.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        )
                    )

                    connectionStatus = saved
                        ? "API key saved securely"
                        : "Could not save API key"
                } label: {
                    settingsButton("Save TorBox API Key")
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
                            connectionStatus = error.localizedDescription
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isTesting {
                            ProgressView().tint(.white)
                        }

                        Text(isTesting ? "Testing..." : "Test TorBox Connection")
                    }
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.white.opacity(0.10))
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(isTesting)

                statusText(connectionStatus)
            }

            Divider().overlay(.white.opacity(0.12))

            // MARK: - TMDB

            VStack(alignment: .leading, spacing: 18) {
                connectionHeading(
                    title: "The Movie Database",
                    subtitle: "Movie and TV discovery"
                )

                Text("TMDB provides Elixor with movie posters, descriptions, cast information, ratings and recommendations.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 9) {
                    Text("API READ ACCESS TOKEN")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.5)

                    SecureField(
                        "Paste your TMDB Read Access Token",
                        text: $tmdbToken
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(15)
                    .background(Color.white.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                Button {
                    let saved = TMDBService.shared.saveAccessToken(
                        tmdbToken
                    )

                    tmdbStatus = saved
                        ? "TMDB token saved securely"
                        : "Could not save TMDB token"
                } label: {
                    settingsButton("Save TMDB Token")
                }

                Button {
                    Task {
                        isTestingTMDB = true
                        defer { isTestingTMDB = false }

                        do {
                            let connected = try await TMDBService.shared.testConnection()
                            tmdbStatus = connected
                                ? "Connected to TMDB"
                                : "TMDB connection failed"
                        } catch {
                            tmdbStatus = error.localizedDescription
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isTestingTMDB {
                            ProgressView().tint(.white)
                        }

                        Text(isTestingTMDB ? "Testing..." : "Test TMDB Connection")
                    }
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.white.opacity(0.10))
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(isTestingTMDB)

                statusText(tmdbStatus)

                Link(
                    "Get a free TMDB API token",
                    destination: URL(
                        string: "https://www.themoviedb.org/settings/api"
                    )!
                )
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
            }

            Divider().overlay(.white.opacity(0.12))

            VStack(alignment: .leading, spacing: 8) {
                Text("ABOUT ELIXOR")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.5)

                Text("Movie and television metadata provided by TMDB.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                Link(
                    "TMDB",
                    destination: URL(string: "https://www.themoviedb.org/")!
                )
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
            }
        }
        .padding(22)
        .preferredColorScheme(.dark)
    }

    private func connectionHeading(
        title: String,
        subtitle: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 19, weight: .bold))

            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(accent)
        }
    }

    private func settingsButton(_ title: String) -> some View {
        Text(title)
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity)
            .padding()
            .background(accent)
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func statusText(_ status: String) -> some View {
        Text(status)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(
                status.hasPrefix("Connected") ? .green : .secondary
            )
    }
}
