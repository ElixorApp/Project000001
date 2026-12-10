import SwiftUI

struct TorBoxSettingsView: View {
    @State private var apiKey = ""
    @State private var hasSavedAPIKey = false
    @State private var connectionStatus = "Not connected"
    @State private var isTesting = false

    @State private var tmdbToken = ""
    @State private var hasSavedTMDBToken = false
    @State private var tmdbStatus = "Not connected"
    @State private var isTestingTMDB = false

    // Stream add-on state
    @State private var addonURL = ""
    @State private var addons: [StreamAddon] = []
    @State private var addonStatus = ""
    @State private var isAddingAddon = false

    @ObservedObject private var profiles = ProfileManager.shared
    @ObservedObject private var subtitlePreferences = SubtitlePreferences.shared
    private let accent = Color(red: 0.84, green: 0.70, blue: 0.43)

    @State private var selectedSettingsSection: String?

    var body: some View {
        Group {
            if let section = selectedSettingsSection {
                settingsDetail(for: section)
            } else {
                settingsHome
            }
        }
        .onAppear {
            addons = StreamProviderService.shared.getAddons()
            hasSavedAPIKey = TorBoxService.shared.hasSavedAPIKey
            hasSavedTMDBToken = TMDBService.shared.hasSavedAccessToken
            if hasSavedAPIKey { connectionStatus = "Key saved securely on this device" }
            if hasSavedTMDBToken { tmdbStatus = "Token saved securely on this device" }
        }
        .onChange(of: profiles.activeProfileID) { _ in
            apiKey = ""
            hasSavedAPIKey = TorBoxService.shared.hasSavedAPIKey
            connectionStatus = hasSavedAPIKey
                ? "Key saved securely for this profile"
                : "No TorBox key saved for this profile"
        }
        .preferredColorScheme(.dark)
    }

    private var settingsHome: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("ELIXOR · CONTROL ROOM")
                                .font(.system(size: 9, weight: .bold))
                                .tracking(2.2)
                                .foregroundStyle(accent)
                            Text("Settings")
                                .font(.system(size: 34, weight: .medium, design: .serif))
                                .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))
                            Text("Your cinema, tuned to the way you watch.")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.58))
                        }
                        Spacer(minLength: 8)
                        ZStack {
                            Circle()
                                .fill(RadialGradient(colors: [accent.opacity(0.28), accent.opacity(0.02), .clear], center: .center, startRadius: 3, endRadius: 48))
                                .frame(width: 96, height: 96)
                            Circle().strokeBorder(accent.opacity(0.28), lineWidth: 1).frame(width: 69, height: 69)
                            Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1).frame(width: 85, height: 85)
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 26, weight: .light))
                                .foregroundStyle(LinearGradient(colors: [.white, accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                        }
                        .frame(width: 96, height: 96)
                    }

                    HStack(spacing: 9) {
                        Image(systemName: "person.crop.circle.fill")
                            .foregroundStyle(accent)
                        Text("ACTIVE PROFILE")
                            .font(.system(size: 8, weight: .bold))
                            .tracking(1.4)
                            .foregroundStyle(.white.opacity(0.48))
                        Text(profiles.activeProfile.name)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(accent)
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
                    .background(Color.black.opacity(0.22), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                }
                .padding(17)
                .background {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.18, green: 0.145, blue: 0.095),
                                    Color(red: 0.085, green: 0.079, blue: 0.073),
                                    Color(red: 0.045, green: 0.052, blue: 0.072)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(colors: [accent.opacity(0.40), Color.white.opacity(0.12), Color.white.opacity(0.035)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                    lineWidth: 1
                                )
                        }
                        .shadow(color: .black.opacity(0.32), radius: 22, x: 0, y: 12)
                }

                VStack(alignment: .leading, spacing: 12) {
                    settingsSectionHeading("CONNECTIONS", subtitle: "Services powering your discovery and streams")
                    settingsCategory(
                        "TorBox",
                        subtitle: "Primary streaming provider",
                        detail: hasSavedAPIKey ? "API key saved securely" : "Not connected",
                        icon: "externaldrive.fill"
                    ) { selectedSettingsSection = "Connections" }
                    settingsCategory(
                        "TMDB",
                        subtitle: "Movies, shows, artwork and recommendations",
                        detail: hasSavedTMDBToken ? "Access token saved securely" : "Not connected",
                        icon: "film"
                    ) { selectedSettingsSection = "Connections" }
                }

                VStack(alignment: .leading, spacing: 12) {
                    settingsSectionHeading("PLAYBACK EXPERIENCE", subtitle: "Control what plays and how it looks")
                    settingsCategory(
                        "Stream sources",
                        subtitle: "Add and manage external JSON sources",
                        detail: "\(addons.filter { $0.isEnabled }.count) enabled",
                        icon: "play.rectangle.on.rectangle"
                    ) { selectedSettingsSection = "Stream Sources" }
                    settingsCategory(
                        "Audio & subtitles",
                        subtitle: "Preferred languages and subtitle appearance",
                        detail: "Default delay: \(String(format: "%+.1f", subtitlePreferences.style.delay))s",
                        icon: "waveform.and.mic"
                    ) { selectedSettingsSection = "Subtitles" }
                    settingsCategory(
                        "Playback diagnostics",
                        subtitle: "MPV information and troubleshooting tools",
                        detail: "Playback diagnostics",
                        icon: "waveform.path"
                    ) { selectedSettingsSection = "Playback" }
                }

                VStack(alignment: .leading, spacing: 12) {
                    settingsSectionHeading("ELIXOR", subtitle: "App details and acknowledgements")
                    settingsCategory(
                        "About Elixor",
                        subtitle: "Version information and credits",
                        detail: "Built for your next favorite",
                        icon: "sparkles"
                    ) { selectedSettingsSection = "About" }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
    }

    private func settingsSectionHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .tracking(1.8)
                .foregroundStyle(accent.opacity(0.92))
            Text(subtitle)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.42))
        }
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }

    private func settingsDetail(for section: String) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        selectedSettingsSection = nil
                    }
                } label: {
                    Label("All settings", systemImage: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)

                Text(section == "Playback" ? "Playback & diagnostics" : section)
                    .font(.system(size: 29, weight: .medium, design: .serif))
                    .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))

                if section == "Connections" {
                    torBoxSection
                    Divider().overlay(.white.opacity(0.12))
                    tmdbSection
                } else if section == "Stream Sources" {
                    streamSourcesSection
                } else if section == "Subtitles" {
                    SubtitleSettingsPanel(style: $subtitlePreferences.style)
                } else if section == "Playback" {
                    PlaybackDiagnosticsView()
                } else {
                    aboutSection
                }
            }
            .padding(22)
        }
    }

    private func settingsCategory(
        _ title: String,
        subtitle: String,
        detail: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 44, height: 44)
                    .background(accent.opacity(0.13))
                    .clipShape(RoundedRectangle(cornerRadius: 13))

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(detail)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(accent)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [Color.white.opacity(0.065), Color.white.opacity(0.025)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.075), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - TorBox

    private var torBoxSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            connectionHeading(
                title: "TorBox",
                subtitle: "Primary streaming provider"
            )

            VStack(alignment: .leading, spacing: 9) {
                Text("API KEY")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.5)

                SecureField(
                    hasSavedAPIKey ? "Saved key — enter a new key to replace" : "Enter your TorBox API key",
                    text: $apiKey
                )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(15)
                    .background(Color.white.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Button {
                let saved = TorBoxService.shared.saveAPIKey(apiKey)
                if saved {
                    apiKey = ""
                    hasSavedAPIKey = true
                }
                connectionStatus = saved
                    ? "API key saved securely on this device"
                    : "Enter a non-empty API key to save"
            } label: {
                settingsButton(hasSavedAPIKey ? "Update TorBox API Key" : "Save TorBox API Key")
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
    }

    // MARK: - TMDB

    private var tmdbSection: some View {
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
                    hasSavedTMDBToken ? "Saved token — enter a new token to replace" : "Paste your TMDB Read Access Token",
                    text: $tmdbToken
                )
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(15)
                .background(Color.white.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Button {
                let saved = TMDBService.shared.saveAccessToken(tmdbToken)
                if saved {
                    tmdbToken = ""
                    hasSavedTMDBToken = true
                }
                tmdbStatus = saved
                    ? "TMDB token saved securely on this device"
                    : "Enter a non-empty token to save"
            } label: {
                settingsButton(hasSavedTMDBToken ? "Update TMDB Token" : "Save TMDB Token")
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
    }

    // MARK: - Stream Sources

    private var streamSourcesSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            connectionHeading(
                title: "Stream Sources",
                subtitle: "Manage built-in and custom JSON scrapers"
            )

            Text("PureFire, Torrentio, and MediaFusion are included automatically. Add a custom PureFire scraper collection JSON URL or a Stremio add-on manifest URL below. Enabled sources are searched together.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 9) {
                Text("JSON / SCRAPER URL")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.5)

                TextField(
                    "https://example.com/scrapers.json or /manifest.json",
                    text: $addonURL
                )
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(15)
                .background(Color.white.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Button {
                Task {
                    await addAddon()
                }
            } label: {
                HStack(spacing: 8) {
                    if isAddingAddon {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "plus")
                    }

                    Text(isAddingAddon ? "Checking source..." : "Add JSON / Scraper")
                }
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .padding()
                .background(accent)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(
                isAddingAddon ||
                addonURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )

            if !addonStatus.isEmpty {
                Text(addonStatus)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(
                        addonStatus.hasPrefix("Added") ? .green : .secondary
                    )
            }

            if addons.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 25))
                        .foregroundStyle(.secondary)

                    Text("No additional sources")
                        .font(.system(size: 14, weight: .semibold))

                    Text("TorBox remains your primary provider. Add-ons you install will appear here.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(22)
                .background(Color.white.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            } else {
                VStack(spacing: 0) {
                    ForEach(addons) { addon in
                        addonRow(addon)

                        if addon.id != addons.last?.id {
                            Divider()
                                .overlay(.white.opacity(0.10))
                        }
                    }
                }
                .padding(.horizontal, 14)
                .background(Color.white.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }

            Text("\(addons.filter { $0.isEnabled }.count) of \(addons.count) add-ons enabled")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private func addonRow(_ addon: StreamAddon) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "play.rectangle.on.rectangle")
                .font(.system(size: 20))
                .foregroundStyle(accent)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 4) {
                Text(addon.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)

                Text(addon.manifestURL)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            Toggle(
                "Enabled",
                isOn: Binding(
                    get: {
                        addons.first(where: { $0.id == addon.id })?.isEnabled ?? false
                    },
                    set: { newValue in
                        StreamProviderService.shared.setEnabled(
                            newValue,
                            for: addon.id
                        )
                        refreshAddons()
                    }
                )
            )
            .labelsHidden()
            .tint(accent)
        }
        .padding(.vertical, 13)
        .contextMenu {
            Button(role: .destructive) {
                StreamProviderService.shared.removeAddon(addon.id)
                refreshAddons()
            } label: {
                Label("Remove Source", systemImage: "trash")
            }
        }
        .swipeActions {
            Button(role: .destructive) {
                StreamProviderService.shared.removeAddon(addon.id)
                refreshAddons()
            } label: {
                Label("Remove", systemImage: "trash")
            }
        }
    }

    @MainActor
    private func addAddon() async {
        guard !isAddingAddon else { return }

        isAddingAddon = true
        addonStatus = ""

        defer {
            isAddingAddon = false
        }

        do {
            let addon = try await StreamProviderService.shared.addAddon(
                manifestURLString: addonURL
            )

            refreshAddons()
            addonURL = ""
            addonStatus = "Added \(addon.name) successfully"
        } catch {
            addonStatus = error.localizedDescription
        }
    }

    private func refreshAddons() {
        addons = StreamProviderService.shared.getAddons()
    }

    // MARK: - About

    private var aboutSection: some View {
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

    // MARK: - Shared UI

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
