import SwiftUI
import PhotosUI
import UIKit

struct ContentView: View {
    @State private var selectedTab = "Home"
    @State private var homeResetToken = 0
    @State private var discoveryIsForYou = true
    @State private var isHomeTransitioning = false
    @Namespace private var navNamespace
    @State private var showingProfileChooser = false
    @State private var newProfileName = ""
    @State private var profileStatus = ""
    @State private var selectedProfileForAction: UUID?
    @State private var editingProfileName = ""
    @State private var showingEditProfile = false
    @State private var showingDeleteProfileConfirmation = false
    @State private var selectedAvatarItem: PhotosPickerItem?
    @ObservedObject private var profiles = ProfileManager.shared
    @ObservedObject private var watchHistory = WatchHistoryStore.shared
    @ObservedObject private var myListStore = MyListStore.shared

    private let background = Color(red: 0.027, green: 0.035, blue: 0.058)
    private let surface = Color(red: 0.075, green: 0.086, blue: 0.125)
    private let accent = Color(red: 0.84, green: 0.70, blue: 0.43)

    var body: some View {
        ZStack {
            background.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                SwiftUI.Group {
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
                        ElixorDiscoveryView(
                            searchMode: false,
                            homeResetToken: homeResetToken,
                            onDiscoveryFilterChange: { isForYou in
                                discoveryIsForYou = isForYou
                            }
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)

                bottomNavigation
            }
        }
        .tint(accent)
        .fullScreenCover(isPresented: $showingProfileChooser) {
            profileChooser
        }
        .animation(.easeInOut(duration: 0.22), value: selectedTab)
        .onChange(of: profiles.activeProfileID) { _ in
            WatchHistoryStore.shared.syncProfile()
            MyListStore.shared.syncProfile()
        }
        .onChange(of: selectedAvatarItem) { item in
            guard let item else { return }
            let profileID = profiles.activeProfileID
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let sourceImage = UIImage(data: data) {
                    let longestSide = max(sourceImage.size.width, sourceImage.size.height)
                    let scale = min(1, 512 / max(longestSide, 1))
                    let targetSize = CGSize(
                        width: sourceImage.size.width * scale,
                        height: sourceImage.size.height * scale
                    )
                    let renderer = UIGraphicsImageRenderer(size: targetSize)
                    let thumbnail = renderer.image { _ in
                        sourceImage.draw(in: CGRect(origin: .zero, size: targetSize))
                    }
                    if let optimizedData = thumbnail.jpegData(compressionQuality: 0.82) {
                        profiles.updateAvatar(optimizedData, for: profileID)
                    }
                }
                selectedAvatarItem = nil
            }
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
                Image("ElixorAppIcon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .accessibilityHidden(true)

                Image("ElixorWordmark")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 205, maxHeight: 48, alignment: .leading)
                    .accessibilityLabel("Elixor — Your Personal Cinema")
            }

            Spacer()

            Menu {
                Section("Switch profile") {
                    ForEach(profiles.profiles) { profile in
                        Button {
                            profiles.selectProfile(profile.id)
                            selectedTab = "Home"
                        } label: {
                            if profile.id == profiles.activeProfileID {
                                Label(profile.name, systemImage: "checkmark")
                            } else {
                                Text(profile.name)
                            }
                        }
                    }
                }
                Divider()
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        selectedTab = "Profile"
                    }
                } label: {
                    Label("Manage profiles", systemImage: "person.crop.circle")
                }
            } label: {
                HStack(spacing: 7) {
                    profileAvatar(for: profiles.activeProfile, size: 30)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(surface)
                .clipShape(Capsule())
                .contentShape(Capsule())
            }
            .accessibilityLabel("Switch profile")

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
                        PhotosPicker(selection: $selectedAvatarItem, matching: .images, photoLibrary: .shared()) {
                            profileAvatar(for: profiles.activeProfile, size: 62)
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: "camera.fill")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.black)
                                        .frame(width: 23, height: 23)
                                        .background(accent, in: Circle())
                                        .overlay(Circle().stroke(background, lineWidth: 2))
                                }
                        }
                        .accessibilityLabel("Change profile picture")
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
                        colors: [Color(red: 0.20, green: 0.16, blue: 0.10), Color(red: 0.075, green: 0.086, blue: 0.125), background],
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
                                        profileAvatar(for: profile, size: 42)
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
                                        profileAvatar(for: profile, size: 82)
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
        HStack(spacing: 5) {
            navigationItem("Home", icon: "house.fill")
            navigationItem("Search", icon: "magnifyingglass")
            navigationItem("Library", icon: "rectangle.stack.fill")
            navigationItem("Profile", icon: "person.crop.circle")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background {
            Capsule().fill(.ultraThinMaterial)
                .overlay(Capsule().fill(LinearGradient(colors: [Color(red: 0.10, green: 0.11, blue: 0.15).opacity(0.97), Color(red: 0.035, green: 0.044, blue: 0.070).opacity(0.98)], startPoint: .top, endPoint: .bottom)))
                .overlay(Capsule().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.045)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                .shadow(color: .black.opacity(0.42), radius: 18, x: 0, y: 8)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 5)
        .background {
            LinearGradient(colors: [background.opacity(0), background.opacity(0.92), background], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func navigationItem(_ title: String, icon: String) -> some View {
        let isSelected = selectedTab == title
        return Button {
            guard !isHomeTransitioning else { return }

            if title == "Home" {
                // Home is a no-op on For You. From any other Discovery state,
                // issue one reset request without recreating the whole screen.
                guard selectedTab != "Home" || !discoveryIsForYou else { return }
                isHomeTransitioning = true
                if selectedTab != "Home" {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        selectedTab = "Home"
                    }
                }
                homeResetToken &+= 1
                discoveryIsForYou = true

                Task { @MainActor in
                    do {
                        try await Task.sleep(nanoseconds: 380_000_000)
                    } catch {
                        return
                    }
                    isHomeTransitioning = false
                }
            } else {
                guard selectedTab != title else { return }
                withAnimation(.easeInOut(duration: 0.22)) {
                    selectedTab = title
                }
            }
        } label: {

            ZStack {
                if isSelected {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay {
                            Capsule().fill(LinearGradient(colors: [Color(red: 1.0, green: 0.91, blue: 0.70).opacity(0.40), accent.opacity(0.20), Color.white.opacity(0.035)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        }
                        .overlay {
                            Capsule().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.78), accent.opacity(0.55), Color.white.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                        }
                        .shadow(color: accent.opacity(0.20), radius: 8, x: 0, y: 2)
                        .frame(width: 112, height: 52)
                        .matchedGeometryEffect(id: "bottom-active-pill", in: navNamespace)
                        .overlay {
                            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { timeline in
                                GeometryReader { geometry in
                                    let cycle = timeline.date.timeIntervalSinceReferenceDate
                                        .truncatingRemainder(dividingBy: 3.1) / 3.1
                                    let shimmerOffset = -1.8 + (cycle * 3.6)

                                    LinearGradient(
                                        colors: [.clear, Color.white.opacity(0.30), .clear],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                    .frame(width: geometry.size.width * 0.42)
                                    .offset(x: shimmerOffset * geometry.size.width)
                                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
                                    .mask(Capsule())
                                }
                            }
                        }
                }
                VStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.50))
                        .frame(height: 30)
                    Text(title)
                        .font(.system(size: 9, weight: isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? Color(red: 0.96, green: 0.88, blue: 0.70) : Color.white.opacity(0.48))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func profileAvatar(for profile: ElixorProfile, size: CGFloat) -> some View {
        Group {
            if let data = profile.avatarData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipped()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.27)
                        .fill(LinearGradient(
                            colors: [accent, Color(red: 0.30, green: 0.22, blue: 0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                    Text(String(profile.name.prefix(1)).uppercased())
                        .font(.system(size: size * 0.48, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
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
