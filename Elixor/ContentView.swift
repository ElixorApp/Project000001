import SwiftUI

struct ContentView: View {
    @State private var selectedTab = "Home"
    @State private var libraryNavigationIdentity = UUID()
    @State private var showingProfileChooser = false
    @State private var newProfileName = ""
    @State private var profileStatus = ""
    @State private var selectedProfileForAction: UUID?
    @State private var editingProfileName = ""
    @State private var showingEditProfile = false
    @State private var showingDeleteProfileConfirmation = false
    @ObservedObject private var profiles = ProfileManager.shared
    @ObservedObject private var watchHistory = WatchHistoryStore.shared
    @ObservedObject private var myListStore = MyListStore.shared

    private let background = Color(red: 0.027, green: 0.035, blue: 0.058)
    private let surface = Color(red: 0.075, green: 0.086, blue: 0.125)
    private let accent = Color(red: 0.66, green: 0.65, blue: 1.0)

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
                            .id(libraryNavigationIdentity)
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
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11)
                        .fill(Color.white.opacity(0.045))
                        .frame(width: 42, height: 42)
                        .overlay {
                            RoundedRectangle(cornerRadius: 11)
                                .strokeBorder(accent.opacity(0.55), lineWidth: 1)
                        }
                    Text("e")
                        .font(.system(size: 31, weight: .medium, design: .serif))
                        .italic()
                        .foregroundStyle(accent)
                        .offset(y: -2)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("elixor")
                        .font(.system(size: 27, weight: .medium, design: .serif))
                        .tracking(0.8)
                        .foregroundStyle(Color(red: 0.96, green: 0.95, blue: 0.92))
                    Text("YOUR PERSONAL CINEMA")
                        .font(.system(size: 7, weight: .bold))
                        .tracking(2.05)
                        .foregroundStyle(accent.opacity(0.82))
                }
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
        TorBoxSettingsView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var profileHub: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 23) {
                pageHeading("Your Cinema", subtitle: "Your profiles, your taste, your personal cinema.")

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
                        colors: [Color(red: 0.18, green: 0.16, blue: 0.34), Color(red: 0.075, green: 0.086, blue: 0.125), background],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(accent.opacity(0.18), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 20))

                HStack(spacing: 10) {
                    profileStat(value: "\(watchHistory.recentlyWatched.count)", label: "WATCHED", icon: "play.rectangle")
                    profileStat(value: "\(watchHistory.continueWatching.count)", label: "IN PROGRESS", icon: "clock")
                    profileStat(value: "\(myListStore.titles.count)", label: "SAVED", icon: "bookmark")
                }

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

    private func profileStat(value: String, label: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(accent)
            Text(value)
                .font(.system(size: 22, weight: .medium, design: .serif))
                .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))
            Text(label)
                .font(.system(size: 8, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(.white.opacity(0.42))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(surface)
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.07), lineWidth: 1))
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
            navigationItem("Home", icon: "house.fill")
            navigationItem("Search", icon: "magnifyingglass")
            navigationItem("Library", icon: "rectangle.stack.fill")
            navigationItem("Profile", icon: "person.crop.circle.fill")
        }
        .padding(.top, 12)
        .padding(.bottom, 9)
        .background(.ultraThinMaterial)
        .background(Color(red: 0.035, green: 0.044, blue: 0.070))
        .overlay(alignment: .top) {
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
        }
    }

    private func navigationItem(_ title: String, icon: String) -> some View {
        Button {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                if title == "Library", selectedTab == "Library" {
                    // Recreate the Library navigation stack so tapping its tab
                    // always returns to the Library landing page.
                    libraryNavigationIdentity = UUID()
                } else {
                    selectedTab = title
                }
            }
        } label: {
            VStack(spacing: 4) {
                Capsule()
                    .fill(selectedTab == title ? accent : .clear)
                    .frame(width: 20, height: 2)
                    .padding(.bottom, 2)
                Image(systemName: icon)
                    .font(.system(size: 19, weight: selectedTab == title ? .semibold : .regular))
                    .scaleEffect(selectedTab == title ? 1.04 : 1.0)
                    .animation(.spring(response: 0.32, dampingFraction: 0.72), value: selectedTab)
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
        VStack(alignment: .leading, spacing: 6) {
            Text("ELIXOR · PERSONAL CINEMA")
                .font(.system(size: 9, weight: .bold))
                .tracking(2.2)
                .foregroundStyle(accent)
            Text(title)
                .font(.system(size: 31, weight: .medium, design: .serif))
                .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.52))
        }
        .padding(.bottom, 5)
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


/// Shared tactile response for interactive Elixor cards and controls.
struct ElixorPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.spring(response: 0.23, dampingFraction: 0.72), value: configuration.isPressed)
    }
}
