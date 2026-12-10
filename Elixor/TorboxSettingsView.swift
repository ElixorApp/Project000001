import SwiftUI

struct TorBoxSettingsView: View {
    @State private var apiKey = ""
    @State private var hasSavedAPIKey = false
    @State private var connectionStatus = "Not connected"
    @State private var isTesting = false
    @State private var torBoxConnectionVerified = false

    @State private var selectedDebridCredential = ""
    @State private var selectedDebridStatus = "Not connected"
    @State private var selectedDebridVerified = false
    @State private var isTestingDebrid = false

    @State private var hasSavedTMDBToken = false
    @State private var tmdbStatus = "Checking TMDB..."
    @State private var isTestingTMDB = false
    @State private var tmdbConnectionVerified = false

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
            if hasSavedAPIKey {
                connectionStatus = "Key saved securely on this device"
                Task {
                    do {
                        torBoxConnectionVerified = try await TorBoxService.shared.testConnection()
                        connectionStatus = torBoxConnectionVerified ? "Connected and verified" : "Unable to verify TorBox"
                    } catch {
                        torBoxConnectionVerified = false
                        connectionStatus = error.localizedDescription
                    }
                }
            }
            if hasSavedTMDBToken {
                tmdbStatus = "Built-in TMDB access configured"
                Task {
                    do {
                        tmdbConnectionVerified = try await TMDBService.shared.testConnection()
                        tmdbStatus = tmdbConnectionVerified ? "Connected and verified" : "Unable to verify TMDB"
                    } catch {
                        tmdbConnectionVerified = false
                        tmdbStatus = error.localizedDescription
                    }
                }
            } else {
                tmdbStatus = "TMDB access is not configured in this build"
            }
        }
        .onChange(of: profiles.activeProfileID) { _ in
            apiKey = ""
            hasSavedAPIKey = TorBoxService.shared.hasSavedAPIKey
            torBoxConnectionVerified = false
            connectionStatus = hasSavedAPIKey
                ? "Key saved securely for this profile"
                : "No TorBox key saved for this profile"
            if hasSavedAPIKey {
                Task {
                    do {
                        torBoxConnectionVerified = try await TorBoxService.shared.testConnection()
                        connectionStatus = torBoxConnectionVerified ? "Connected and verified" : "Unable to verify TorBox"
                    } catch {
                        torBoxConnectionVerified = false
                        connectionStatus = error.localizedDescription
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var settingsHome: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 23) {
                VStack(alignment: .leading, spacing: 11) {
                    HStack {
                        Text("ELIXOR")
                            .font(.system(size: 9, weight: .heavy))
                            .tracking(2.6)
                            .foregroundStyle(accent)
                        Spacer()
                        HStack(spacing: 6) {
                            Circle()
                                .fill(accent.opacity(0.95))
                                .frame(width: 6, height: 6)
                            Text("PERSONAL CINEMA")
                                .font(.system(size: 8, weight: .bold))
                                .tracking(1.1)
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(.white.opacity(0.055), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.09), lineWidth: 1))
                    }

                    Text("Settings")
                        .font(.system(size: 35, weight: .medium, design: .serif))
                        .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))

                    Text("Fine-tune your connections, playback and viewing experience.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.58))
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 9) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                        Text("Watching as")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                        Text(profiles.activeProfile.name)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("PROFILE")
                            .font(.system(size: 8, weight: .heavy))
                            .tracking(1)
                            .foregroundStyle(accent)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.20), in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(18)
                .background {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.19, green: 0.15, blue: 0.095),
                                    Color(red: 0.095, green: 0.085, blue: 0.075),
                                    Color(red: 0.055, green: 0.065, blue: 0.09)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [accent.opacity(0.38), .white.opacity(0.10), .white.opacity(0.035)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1
                                )
                        }
                }

                VStack(alignment: .leading, spacing: 11) {
                    settingsSectionHeading("CONNECTIONS", subtitle: "Your streaming and discovery services")
                    settingsCategory(
                        "Connections",
                        subtitle: "TorBox and movie discovery services",
                        detail: "\(hasSavedAPIKey ? "TorBox key saved" : "TorBox not connected") · \(tmdbConnectionVerified ? "TMDB connected" : (hasSavedTMDBToken ? "TMDB configured" : "TMDB unavailable"))",
                        icon: "link"
                    ) { selectedSettingsSection = "Connections" }
                    settingsCategory(
                        "Stream sources",
                        subtitle: "Add and manage external JSON sources",
                        detail: "\(addons.filter { $0.isEnabled }.count) enabled",
                        icon: "play.rectangle.on.rectangle"
                    ) { selectedSettingsSection = "Stream Sources" }
                }

                VStack(alignment: .leading, spacing: 11) {
                    settingsSectionHeading("VIEWING EXPERIENCE", subtitle: "Make every session feel right")
                    settingsCategory(
                        "Subtitles",
                        subtitle: "Appearance, position, and synchronization",
                        detail: "Default delay: \(String(format: "%+.1f", subtitlePreferences.style.delay))s",
                        icon: "captions.bubble"
                    ) { selectedSettingsSection = "Subtitles" }
                }

                VStack(alignment: .leading, spacing: 11) {
                    settingsSectionHeading("HELP & SUPPORT", subtitle: "Get help and keep Elixor running smoothly")
                    settingsCategory(
                        "Support & Diagnostics",
                        subtitle: "Contact, playback reports, and troubleshooting",
                        detail: "Help center and diagnostic tools",
                        icon: "questionmark.circle"
                    ) { selectedSettingsSection = "Support" }
                }

                VStack(alignment: .leading, spacing: 11) {
                    settingsSectionHeading("ELIXOR", subtitle: "App information and acknowledgements")
                    settingsCategory(
                        "About Elixor",
                        subtitle: "Version, credits and acknowledgements",
                        detail: "Made for your personal cinema",
                        icon: "sparkles"
                    ) { selectedSettingsSection = "About" }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 30)
        }
    }

    private func settingsSectionHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 9, weight: .heavy))
                .tracking(1.8)
                .foregroundStyle(accent)
            Text(subtitle)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.48))
        }
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }

    private func settingsDetail(for section: String) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        if section == "TorBox" || AdditionalDebridProvider.allCases.contains(where: { $0.rawValue == section }) {
                            selectedSettingsSection = "Connections"
                        } else {
                            selectedSettingsSection = nil
                        }
                    }
                } label: {
                    Label(
                        section == "TorBox" || AdditionalDebridProvider.allCases.contains(where: { $0.rawValue == section }) ? "Connections" : "All settings",
                        systemImage: "chevron.left"
                    )
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)

                Text(section)
                    .font(.system(size: 29, weight: .medium, design: .serif))
                    .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))

                if section == "Connections" {
                    connectionsOverview
                } else if section == "TorBox" {
                    torBoxSection
                } else if let provider = AdditionalDebridProvider.allCases.first(where: { $0.rawValue == section }) {
                    additionalDebridSection(provider)
                } else if section == "Stream Sources" {
                    streamSourcesSection
                } else if section == "Subtitles" {
                    SubtitleSettingsPanel(style: $subtitlePreferences.style)
                } else if section == "Support" {
                    SupportAndDiagnosticsView()
                } else {
                    aboutSection
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 30)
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

    // MARK: - Connections overview

    private var connectionsOverview: some View {
        VStack(alignment: .leading, spacing: 13) {
            connectionServiceCard(
                title: "TorBox",
                subtitle: "Debrid streaming provider",
                detail: torBoxConnectionVerified ? "Connection verified" : (hasSavedAPIKey ? "API key saved · not verified" : "Add your API key to connect"),
                connected: torBoxConnectionVerified,
                icon: "link"
            ) {
                selectedSettingsSection = "TorBox"
            }
            connectionServiceCard(
                title: "TMDB",
                subtitle: "Movie and television discovery",
                detail: tmdbStatus,
                connected: tmdbConnectionVerified,
                icon: "film"
            ) {
                Task {
                    isTestingTMDB = true
                    defer { isTestingTMDB = false }
                    do {
                        tmdbConnectionVerified = try await TMDBService.shared.testConnection()
                        tmdbStatus = tmdbConnectionVerified ? "Connected and verified" : "Unable to verify TMDB"
                    } catch {
                        tmdbConnectionVerified = false
                        tmdbStatus = error.localizedDescription
                    }
                }
            }

            Text("TMDB access is supplied by the Elixor app build. You don't need to enter or manage a TMDB key.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 11) {
                Text("MORE DEBRID SERVICES")
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(1.7)
                    .foregroundStyle(accent)
                    .padding(.top, 12)

                Text("Additional providers will appear here as their sign-in, connection testing, and playback integrations are completed.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach([
                    AdditionalDebridProvider.allDebrid,
                    .premiumize,
                    .realDebrid,
                    .debridLink,
                    .offcloud
                ]) { provider in
                    connectionServiceCard(
                        title: provider.rawValue,
                        subtitle: provider.subtitle,
                        detail: AdditionalDebridService.shared.hasCredential(for: provider)
                            ? "Credential saved · test connection"
                            : "Add your own API key",
                        connected: false,
                        icon: provider.icon
                    ) {
                        selectedDebridCredential = ""
                        selectedDebridVerified = false
                        selectedDebridStatus = AdditionalDebridService.shared.hasCredential(for: provider)
                            ? "Credential saved · not yet verified"
                            : "Not connected"
                        selectedSettingsSection = provider.rawValue
                    }
                }
            }
        }
    }

    private func comingSoonServiceCard(_ title: String, subtitle: String, icon: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(accent.opacity(0.85))
                .frame(width: 46, height: 46)
                .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 5)
            Text("COMING SOON")
                .font(.system(size: 8, weight: .heavy))
                .tracking(0.7)
                .foregroundStyle(accent)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.06), lineWidth: 1))
    }

    private func connectionServiceCard(
        title: String,
        subtitle: String,
        detail: String,
        connected: Bool,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 48, height: 48)
                    .background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(detail).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 5) {
                        Circle().fill(connected ? Color.green : Color.orange).frame(width: 7, height: 7)
                        Text(connected ? "CONNECTED" : "NOT CONNECTED")
                            .font(.system(size: 8, weight: .heavy))
                            .tracking(0.7)
                            .foregroundStyle(connected ? Color.green : Color.orange)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [Color.white.opacity(0.065), Color.white.opacity(0.025)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.075), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Additional Debrid Providers

    private func additionalDebridSection(_ provider: AdditionalDebridProvider) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            connectionHeading(title: provider.rawValue, subtitle: provider.subtitle)

            Text(provider.credentialLabel.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(1.5)

            SecureField(
                AdditionalDebridService.shared.hasCredential(for: provider)
                    ? "Saved credential — enter a replacement"
                    : provider.credentialHint,
                text: $selectedDebridCredential
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(15)
            .background(Color.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Button {
                let saved = AdditionalDebridService.shared.saveCredential(selectedDebridCredential, for: provider)
                if saved {
                    selectedDebridCredential = ""
                    selectedDebridVerified = false
                    selectedDebridStatus = "Credential saved securely on this device"
                } else {
                    selectedDebridStatus = "Enter a credential before saving"
                }
            } label: {
                settingsButton("Save \(provider.rawValue) Credential")
            }

            Button {
                Task {
                    isTestingDebrid = true
                    defer { isTestingDebrid = false }
                    do {
                        selectedDebridVerified = try await AdditionalDebridService.shared.testConnection(for: provider)
                        selectedDebridStatus = selectedDebridVerified ? "Connected and verified" : "Unable to verify account"
                    } catch {
                        selectedDebridVerified = false
                        selectedDebridStatus = error.localizedDescription
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if isTestingDebrid { ProgressView().tint(.white) }
                    Text(isTestingDebrid ? "Testing..." : "Test \(provider.rawValue) Connection")
                }
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color.white.opacity(0.10))
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isTestingDebrid || !AdditionalDebridService.shared.hasCredential(for: provider))

            statusText(selectedDebridStatus)

            Text("Your credential is stored in the iOS Keychain for the active Elixor profile. Playback integration is being developed separately and will not replace or interfere with TorBox.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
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
                    torBoxConnectionVerified = false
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
                        torBoxConnectionVerified = connected
                        connectionStatus = connected
                            ? "Connected and verified"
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
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text("ELIXOR")
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(2.0)
                    .foregroundStyle(accent)

                Text("Your Personal Cinema")
                    .font(.system(size: 21, weight: .medium, design: .serif))
                    .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))

                Text("A personal media experience built around discovery, playback, and your library.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                aboutInfoRow(
                    title: "Version",
                    value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
                )
                Divider().overlay(.white.opacity(0.08))
                aboutInfoRow(
                    title: "Build",
                    value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
                )
            }
            .padding(.horizontal, 14)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 8) {
                Text("METADATA & ATTRIBUTION")
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(1.5)
                    .foregroundStyle(accent)

                Text("Movie and television metadata provided by TMDB.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)

                Link(
                    "Visit The Movie Database",
                    destination: URL(string: "https://www.themoviedb.org/")!
                )
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
            }
        }
        .padding(17)
        .background(
            LinearGradient(
                colors: [Color.white.opacity(0.055), Color.white.opacity(0.025)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 18)
        )
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.07), lineWidth: 1))
    }

    private func aboutInfoRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.88))
        }
        .padding(.vertical, 12)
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
