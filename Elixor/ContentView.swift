import SwiftUI

struct ContentView: View {
    @State private var selectedTab = "Home"
    @State private var showingProfiles = false
    @State private var newProfileName = ""
    @State private var profileStatus = ""

    @ObservedObject private var profiles = ProfileManager.shared

    private let background = Color(
        red: 0.035,
        green: 0.04,
        blue: 0.055
    )

    private let accent = Color(
        red: 0.35,
        green: 0.55,
        blue: 1.0
    )

    var body: some View {
        ZStack {
            background
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                Group {
                    if selectedTab == "Settings" {
                        ScrollView {
                            TorBoxSettingsView()
                                .frame(
                                    maxWidth: .infinity,
                                    minHeight: 600,
                                    alignment: .topLeading
                                )
                                .padding(.horizontal, 20)
                                .padding(.top, 12)
                        }

                    } else if selectedTab == "Library" {
                        TorBoxLibraryView()

                    } else {
                        ElixorDiscoveryView(
                            searchMode: selectedTab == "Search"
                        )
                    }
                }
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity
                )

                bottomNavigation
            }
        }
        .sheet(isPresented: $showingProfiles) {
            profileSwitcher
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .preferredColorScheme(.dark)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(
                            LinearGradient(
                                colors: [
                                    accent,
                                    Color(red: 0.20, green: 0.30, blue: 0.75)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 37, height: 37)

                    Text("E")
                        .font(.system(size: 23, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                }

                Text("ELIXOR")
                    .font(.system(size: 21, weight: .black, design: .rounded))
                    .tracking(2.5)
                    .foregroundStyle(.white)
            }

            Spacer(minLength: 8)

            Button {
                showingProfiles = true
            } label: {
                HStack(spacing: 7) {
                    Text(String(profiles.activeProfile.name.prefix(1)).uppercased())
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 29, height: 29)
                        .background(accent.opacity(0.85))
                        .clipShape(Circle())

                    Text(profiles.activeProfile.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .padding(.leading, 5)
                .padding(.trailing, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.08))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Switch profile")

            Button {
                selectedTab = "Settings"
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.08))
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

    private var profileSwitcher: some View {
        NavigationStack {
            ZStack {
                background.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Who's watching?")
                            .font(.system(size: 25, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.top, 8)

                        LazyVGrid(
                            columns: [
                                GridItem(.flexible()),
                                GridItem(.flexible())
                            ],
                            spacing: 16
                        ) {
                            ForEach(profiles.profiles) { profile in
                                Button {
                                    profiles.selectProfile(profile.id)
                                    showingProfiles = false
                                } label: {
                                    VStack(spacing: 9) {
                                        ZStack(alignment: .bottomTrailing) {
                                            RoundedRectangle(cornerRadius: 17)
                                                .fill(
                                                    LinearGradient(
                                                        colors: [
                                                            accent.opacity(0.95),
                                                            Color(red: 0.18, green: 0.25, blue: 0.58)
                                                        ],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                                .frame(width: 76, height: 76)
                                                .overlay {
                                                    Text(String(profile.name.prefix(1)).uppercased())
                                                        .font(.system(size: 34, weight: .bold))
                                                        .foregroundStyle(.white)
                                                }

                                            if profile.id == profiles.activeProfileID {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 21))
                                                    .foregroundStyle(.green)
                                                    .background(background, in: Circle())
                                                    .offset(x: 5, y: 5)
                                            }
                                        }

                                        Text(profile.name)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        profile.id == profiles.activeProfileID
                                            ? Color.white.opacity(0.09)
                                            : Color.clear
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Divider().overlay(.white.opacity(0.12))

                        Text("Add a profile")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)

                        HStack(spacing: 10) {
                            TextField("Profile name", text: $newProfileName)
                                .textInputAutocapitalization(.words)
                                .autocorrectionDisabled()
                                .padding(14)
                                .background(Color.white.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 12))

                            Button {
                                if profiles.createProfile(named: newProfileName) {
                                    newProfileName = ""
                                    profileStatus = ""
                                    showingProfiles = false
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
                            Text(profileStatus)
                                .font(.system(size: 12))
                                .foregroundStyle(.orange)
                        }

                        Text("Each profile keeps its own debrid account credentials.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(20)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        showingProfiles = false
                    }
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
            navigationItem("Library", icon: "bookmark.fill")
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(
            Color(red: 0.055, green: 0.06, blue: 0.08)
        )
        .overlay(alignment: .top) {
            Rectangle()
                .fill(.white.opacity(0.08))
                .frame(height: 1)
        }
    }

    private func navigationItem(
        _ title: String,
        icon: String
    ) -> some View {
        Button {
            selectedTab = title
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 18))

                Text(title)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(
                selectedTab == title ? accent : .gray
            )
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }
}
