
import SwiftUI

struct ContentView: View {
    @State private var selectedTab = "Home"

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

                // Main screen stays inside the safe area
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
        .preferredColorScheme(.dark)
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
