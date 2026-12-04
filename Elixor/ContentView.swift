import SwiftUI

struct ContentView: View {
    @State private var selectedTab = "Home"
    @State private var showingProfileChooser = false
    @State private var newProfileName = ""
    @State private var profileStatus = ""
    @State private var selectedProfileForAction: UUID?
    @State private var editingProfileName = ""
    @State private var showingEditProfile = false
    @State private var showingDeleteProfileConfirmation = false
    @ObservedObject private var profiles = ProfileManager.shared

    private let background = Color(red: 0.025, green: 0.03, blue: 0.045)
    private let surface = Color(red: 0.075, green: 0.085, blue: 0.115)
    private let accent = Color(red: 0.38, green: 0.57, blue: 1.0)

    var body: some View {
        ZStack {
            background.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                Group {
                    switch selectedTab {
                    case "Settings":
                        settingsScreen
                    case "Library":
                        MyListView()
                    case "Profile":
                        profileHub
                    case "Search":
                        ElixorDiscoveryView(searchMode: true)
                    default:
                        ElixorDiscoveryView(searchMode: false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(selectedTab)
                .transition(.opacity.combined(with: .move(edge: .bottom)))

                bottomNavigation
            }
        }
        .fullScreenCover(isPresented: $showingProfileChooser) {
            profileChooser
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: selectedTab)
        .onChange(of: profiles.activeProfileID) { _ in
            WatchHistoryStore.shared.syncProfile()
        }
        .alert("Edit profile name", isPresented: $showingEditProfile) {
            TextField("Profile name", text: $editingProfileName)
            Button("Save") {
                if let id = selectedProfileForAction,
                   !profiles.renameProfile(id, to: editingProfileName) {
                    profileStatus = "Choose a unique name with 1–24 characters."
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Choose a name up to 24 characters. Names must be unique.")
        }
        .alert("Delete this profile?", isPresented: $showingDeleteProfileConfirmation) {
            Button("Delete", role: .destructive) {
                if let id = selectedProfileForAction {
                    _ = profiles.deleteProfile(id)
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This removes the profile and its saved TorBox key from this device. Your other profiles will stay untouched.")
        }
        .preferredColorScheme(.dark)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(LinearGradient(
                            colors: [accent, Color(red: 0.22, green: 0.31, blue: 0.72)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .frame(width: 35, height: 35)
                    Image(systemName: "sparkle")
                        .font(.system(size: 17, weight: .black))
                        .foregroundStyle(.white)
                }

                Text("ELIXOR")
                    .font(.system(size: 20, weight: .black, design: .rounded))
                    .tracking(2.4)
                    .foregroundStyle(.white)
            }

            Spacer()

            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { selectedTab = "Profile" }
            } label: {
                HStack(spacing: 7) {
                    profileAvatar(for: profiles.activeProfile.name, size: 30)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(surface)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open profile hub")

            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { selectedTab = "Settings" }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 37, height: 37)
                    .background(surface)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(background)
    }

    private var settingsScreen: some View {
        VStack(alignment: .leading, spacing: 8) {
            pageHeading("Settings", subtitle: "Make Elixor yours.")
                .padding(.horizontal, 20)
                .padding(.top, 10)
            TorBoxSettingsView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var profileHub: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 23) {
                pageHeading("Your space", subtitle: "Profiles, preferences, and everything Elixor.")

                VStack(alignment: .leading, spacing: 15) {
                    HStack(spacing: 14) {
                        profileAvatar(for: profiles.activeProfile.name, size: 62)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("CURRENT PROFILE")
                                .font(.system(size: 9, weight: .bold))
                                .tracking(1.8)
                                .foregroundStyle(accent)
                            Text(profiles.activeProfile.name)
                                .font(.system(size: 21, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        Spacer()
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(accent)
                    }

                    Button {
                        showingProfileChooser = true
                    } label: {
                        HStack {
                            Image(systemName: "person.2.fill")
                            Text("Switch profile")
                            Spacer()
                            Image(systemName: "arrow.right")
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(15)
                        .background(accent.opacity(0.22))
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                    }
                    .buttonStyle(.plain)
                }
                .padding(17)
                .background(
                    LinearGradient(
                        colors: [Color(red: 0.12, green: 0.17, blue: 0.29), surface],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 13) {
                    sectionHeading("YOUR PROFILES")
                    Text("Use the ••• menu on any profile to edit its name or delete it.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(profiles.profiles) { profile in
                            HStack(spacing: 7) {
                                Button {
                                    profiles.selectProfile(profile.id)
                                    selectedTab = "Home"
                                } label: {
                                    HStack(spacing: 10) {
                                        profileAvatar(for: profile.name, size: 42)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(profile.name)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            Text(profile.id == profiles.activeProfileID ? "Active" : "Profile")
                                                .font(.system(size: 10))
                                                .foregroundStyle(profile.id == profiles.activeProfileID ? accent : .secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Menu {
                                    Button {
                                        selectedProfileForAction = profile.id
                                        editingProfileName = profile.name
                                        showingEditProfile = true
                                    } label: {
                                        Label("Edit name", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        selectedProfileForAction = profile.id
                                        showingDeleteProfileConfirmation = true
                                    } label: {
                                        Label("Delete profile", systemImage: "trash")
                                    }
                                    .disabled(profiles.profiles.count <= 1)
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.75))
                                        .frame(width: 30, height: 42)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel("Manage \(profile.name)")
                            }
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(surface)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(profile.id == profiles.activeProfileID ? accent.opacity(0.65) : .clear, lineWidth: 1)
                            }
                        }
                    }
                    Button {
                        showingProfileChooser = true
                    } label: {
                        Label("Add another profile", systemImage: "plus.circle")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.top, 3)
                    }
                    .buttonStyle(.plain)
                }

                VStack(spacing: 0) {
                    profileMenuRow("App settings", subtitle: "Providers, sources, and playback", icon: "slider.horizontal.3") {
                        selectedTab = "Settings"
                    }
                    Divider().overlay(.white.opacity(0.08))
                    profileMenuRow("Playback diagnostics", subtitle: "Tools for troubleshooting", icon: "waveform.path") {
                        selectedTab = "Settings"
                    }
                    Divider().overlay(.white.opacity(0.08))
                    profileMenuRow("About Elixor", subtitle: "Built for your next favorite", icon: "sparkles") {
                        selectedTab = "Settings"
                    }
                }
                .padding(.horizontal, 14)
                .background(surface)
                .clipShape(RoundedRectangle(cornerRadius: 17))
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 35)
        }
    }

    private var profileChooser: some View {
        NavigationStack {
            ZStack {
                background.ignoresSafeArea()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 22) {
                        VStack(spacing: 8) {
                            Text("Who's watching?")
                                .font(.system(size: 27, weight: .bold))
                                .foregroundStyle(.white)
                            Text("Choose a profile to make Elixor yours.")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 25)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 20) {
                            ForEach(profiles.profiles) { profile in
                                Button {
                                    profiles.selectProfile(profile.id)
                                    showingProfileChooser = false
                                    selectedTab = "Home"
                                } label: {
                                    VStack(spacing: 10) {
                                        profileAvatar(for: profile.name, size: 82)
                                            .overlay(alignment: .bottomTrailing) {
                                                if profile.id == profiles.activeProfileID {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .font(.system(size: 21))
                                                        .foregroundStyle(accent)
                                                        .background(background, in: Circle())
                                                }
                                            }
                                        Text(profile.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(Color.white.opacity(0.035))
                                    .clipShape(RoundedRectangle(cornerRadius: 17))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        VStack(alignment: .leading, spacing: 11) {
                            Text("CREATE A PROFILE")
                                .font(.system(size: 10, weight: .bold))
                                .tracking(1.6)
                                .foregroundStyle(accent)
                            HStack(spacing: 10) {
                                TextField("Profile name", text: $newProfileName)
                                    .textInputAutocapitalization(.words)
                                    .autocorrectionDisabled()
                                    .padding(14)
                                    .background(surface)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                Button {
                                    if profiles.createProfile(named: newProfileName) {
                                        newProfileName = ""
                                        profileStatus = ""
                                        showingProfileChooser = false
                                        selectedTab = "Home"
                                    } else {
                                        profileStatus = "Enter a unique profile name."
                                    }
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 17, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 48, height: 48)
                                        .background(accent)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                            }
                            if !profileStatus.isEmpty {
                                Text(profileStatus).font(.system(size: 12)).foregroundStyle(.orange)
                            }
                        }
                        .padding(.top, 12)
                    }
                    .padding(22)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { showingProfileChooser = false }
                        .foregroundStyle(accent)
                }
            }
            .toolbarBackground(background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
    }

    private var bottomNavigation: some View {
        HStack(spacing: 0) {
            navigationItem("Home", icon: "house")
            navigationItem("Search", icon: "magnifyingglass")
            navigationItem("Library", icon: "rectangle.stack")
            navigationItem("Profile", icon: "person.crop.circle")
        }
        .padding(.top, 11)
        .padding(.bottom, 8)
        .background(Color(red: 0.045, green: 0.052, blue: 0.072))
        .overlay(alignment: .top) {
            Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
        }
    }

    private func navigationItem(_ title: String, icon: String) -> some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { selectedTab = title }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                Text(title)
                    .font(.system(size: 10, weight: selectedTab == title ? .bold : .medium))
            }
            .foregroundStyle(selectedTab == title ? accent : .gray)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func profileAvatar(for name: String, size: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27)
                .fill(LinearGradient(
                    colors: [accent, Color(red: 0.20, green: 0.28, blue: 0.62)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
            Text(String(name.prefix(1)).uppercased())
                .font(.system(size: size * 0.48, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.27))
    }

    private func pageHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 29, weight: .bold))
                .foregroundStyle(.white)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .padding(.bottom, 8)
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold))
            .tracking(1.7)
            .foregroundStyle(.white.opacity(0.6))
    }

    private func profileMenuRow(
        _ title: String,
        subtitle: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(accent)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.vertical, 15)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
