
import SwiftUI

struct ContentView: View {
    @State private var selectedTab = "Home"
    @State private var searchText = ""

    private let background = Color(red: 0.035, green: 0.04, blue: 0.055)
    private let panel = Color(red: 0.085, green: 0.095, blue: 0.12)
    private let accent = Color(red: 0.35, green: 0.55, blue: 1.0)

    var body: some View {
        ZStack {
            background.ignoresSafeArea()

            VStack(spacing: 0) {
                if selectedTab == "Settings" {
                    ScrollView {
                        TorBoxSettingsView()
                            .frame(maxWidth: .infinity, minHeight: 600, alignment: .topLeading)
                            .padding(.horizontal, 20)
                            .padding(.top, 12)
                    }
                } else if selectedTab == "Library" {
                    TorBoxLibraryView()
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 25) {
                            header
                            searchBar
                            featuredSection
                            continueWatching
                            discoverSection
                            servicesSection
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                        .padding(.bottom, 30)
                    }
                }

                bottomNavigation
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Elixor Branding

    private var header: some View {
        HStack {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.35, green: 0.55, blue: 1.0),
                                    Color(red: 0.20, green: 0.30, blue: 0.75)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 43, height: 43)

                    Text("E")
                        .font(.system(size: 27, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("ELIXOR")
                        .font(.system(size: 23, weight: .black, design: .rounded))
                        .tracking(3)
                        .foregroundStyle(.white)

                    Text("ENTERTAINMENT")
                        .font(.system(size: 8, weight: .bold))
                        .tracking(2.5)
                        .foregroundStyle(accent)
                }
            }

            Spacer()

            Image(systemName: "person.crop.circle")
                .font(.system(size: 27))
                .foregroundStyle(.white.opacity(0.85))
        }
        .padding(.vertical, 8)
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.gray)

            TextField("Search movies and TV shows", text: $searchText)
                .font(.system(size: 15))
                .tint(accent)
        }
        .padding(15)
        .background(panel)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var featuredSection: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [
                    Color(red: 0.15, green: 0.22, blue: 0.38),
                    Color(red: 0.07, green: 0.09, blue: 0.16),
                    Color.black
                ],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )

            VStack(alignment: .leading, spacing: 10) {
                Text("WELCOME TO ELIXOR")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(2)
                    .foregroundStyle(accent)

                Text("Entertainment,\nwithout limits.")
                    .font(.system(size: 29, weight: .bold))
                    .foregroundStyle(.white)

                Text("Your movies and series. All in one place.")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.7))

                HStack(spacing: 7) {
                    Image(systemName: "play.fill")
                    Text("EXPLORE")
                }
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(accent)
                .clipShape(Capsule())
                .padding(.top, 5)
            }
            .padding(22)
        }
        .frame(height: 235)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .stroke(.white.opacity(0.07), lineWidth: 1)
        }
    }

    private var continueWatching: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading(
                "Continue Watching",
                subtitle: "Pick up where you left off"
            )

            HStack(spacing: 13) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(panel)

                    Image(systemName: "play.rectangle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(accent)
                }
                .frame(width: 90, height: 65)

                VStack(alignment: .leading, spacing: 5) {
                    Text("Nothing here yet")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)

                    Text("Your recently watched titles will appear here.")
                        .font(.system(size: 11))
                        .foregroundStyle(.gray)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()
            }
            .padding(13)
            .background(panel.opacity(0.75))
            .clipShape(RoundedRectangle(cornerRadius: 15))
        }
    }

    private var discoverSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeading(
                "Discover",
                subtitle: "Find something worth watching"
            )

            HStack(spacing: 12) {
                discoverCard(
                    title: "Movies",
                    detail: "Explore films",
                    icon: "film",
                    colors: [.indigo, .blue]
                )

                discoverCard(
                    title: "TV Shows",
                    detail: "Explore series",
                    icon: "tv",
                    colors: [.purple, .pink]
                )
            }
        }
    }

    private func discoverCard(
        title: String,
        detail: String,
        icon: String,
        colors: [Color]
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 25, weight: .medium))
                .foregroundStyle(.white)

            Spacer(minLength: 8)

            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)

            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 125, alignment: .leading)
        .background(
            LinearGradient(
                colors: colors.map { $0.opacity(0.65) },
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 17))
    }

    private var servicesSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeading(
                "Streaming Providers",
                subtitle: "Your connected services"
            )

            VStack(spacing: 0) {
                serviceRow("Real-Debrid", icon: "bolt.fill")
                Divider().overlay(.white.opacity(0.08))
                serviceRow("AllDebrid", icon: "cloud.fill")
                Divider().overlay(.white.opacity(0.08))
                serviceRow("Premiumize", icon: "sparkles")
                Divider().overlay(.white.opacity(0.08))
                serviceRow("TorBox", icon: "server.rack")
            }
            .padding(.horizontal, 14)
            .background(panel)
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }

    private func serviceRow(_ name: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(accent)
                .frame(width: 25)

            Text(name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)

            Spacer()

            Text("Not connected")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.gray)

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.gray)
        }
        .padding(.vertical, 15)
    }

    private func sectionHeading(
        _ title: String,
        subtitle: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(.white)

            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.gray)
        }
    }

    private var bottomNavigation: some View {
        HStack(spacing: 0) {
            navigationItem("Home", icon: "house.fill")
            navigationItem("Search", icon: "magnifyingglass")
            navigationItem("Library", icon: "bookmark.fill")
            navigationItem("Settings", icon: "gearshape.fill")
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Color(red: 0.055, green: 0.06, blue: 0.08))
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
            .foregroundStyle(selectedTab == title ? accent : .gray)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }
}
