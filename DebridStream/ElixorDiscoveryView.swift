
import SwiftUI

struct ElixorDiscoveryView: View {
    let searchMode: Bool

    @State private var trending: [TMDBTitle] = []
    @State private var movies: [TMDBTitle] = []
    @State private var shows: [TMDBTitle] = []
    @State private var searchResults: [TMDBTitle] = []
    @State private var searchText = ""
    @State private var selectedTitle: TMDBTitle?
    @State private var isLoading = true
    @State private var errorMessage: String?

    private let accent = Color(red: 0.35, green: 0.55, blue: 1.0)
    private let background = Color(red: 0.035, green: 0.04, blue: 0.055)

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 25) {
                if searchMode {
                    searchField
                    searchContent
                } else {
                    if let featured = trending.first {
                        featuredCard(featured)
                    }

                    if isLoading {
                        loadingView
                    } else if let errorMessage {
                        errorView(errorMessage)
                    } else {
                        posterRow(title: "Trending This Week", items: trending)
                        posterRow(title: "Popular Movies", items: movies)
                        posterRow(title: "Popular TV Shows", items: shows)
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 30)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            header
                .padding(.top, 4)
                .padding(.bottom, 12)
                .background(background)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(background)
        .task {
            await loadDiscovery()
        }
        .sheet(item: $selectedTitle) { title in
            quickDetails(title)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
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

                Text(searchMode ? "SEARCH" : "ENTERTAINMENT")
                    .font(.system(size: 8, weight: .bold))
                    .tracking(2.5)
                    .foregroundStyle(accent)
            }

            Spacer(minLength: 8)

            Image(systemName: "person.crop.circle")
                .font(.system(size: 27))
                .foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.gray)

            TextField("Search movies and TV shows", text: $searchText)
                .font(.system(size: 15))
                .tint(accent)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onChange(of: searchText) { newValue in
                    Task {
                        await performSearch(newValue)
                    }
                }

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    searchResults = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.gray)
                }
            }
        }
        .padding(15)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    private var searchContent: some View {
        if searchText.isEmpty {
            Text("Search for a movie or series")
                .font(.system(size: 14))
                .foregroundStyle(.gray)
                .frame(maxWidth: .infinity)
                .padding(.top, 35)
        } else if searchResults.isEmpty {
            Text("No results yet")
                .font(.system(size: 14))
                .foregroundStyle(.gray)
                .frame(maxWidth: .infinity)
                .padding(.top, 35)
        } else {
            LazyVGrid(
                columns: [
                    GridItem(.flexible()),
                    GridItem(.flexible()),
                    GridItem(.flexible())
                ],
                spacing: 16
            ) {
                ForEach(searchResults) { item in
                    posterCard(item, width: nil)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(accent)

            Text("Loading your entertainment…")
                .font(.system(size: 12))
                .foregroundStyle(.gray)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 45)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 28))
                .foregroundStyle(accent)

            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(.gray)
                .multilineTextAlignment(.center)

            Button("Try Again") {
                Task {
                    await loadDiscovery()
                }
            }
            .foregroundStyle(accent)
        }
        .frame(maxWidth: .infinity)
        .padding(25)
    }

    private func featuredCard(_ item: TMDBTitle) -> some View {
        Button {
            selectedTitle = item
        } label: {
            GeometryReader { geometry in
                ZStack(alignment: .bottomLeading) {
                    if let url = item.backdropURL {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image
                                    .resizable()
                                    .scaledToFill()
                                    .frame(
                                        width: geometry.size.width,
                                        height: geometry.size.height
                                    )
                                    .clipped()
                            } else {
                                featuredPlaceholder
                            }
                        }
                    } else {
                        featuredPlaceholder
                    }

                    LinearGradient(
                        colors: [
                            .clear,
                            .black.opacity(0.35),
                            .black.opacity(0.95)
                        ],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        Text("TRENDING NOW")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(2)
                            .foregroundStyle(accent)

                        Text(item.displayTitle)
                            .font(.system(size: 27, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)

                        HStack(spacing: 10) {
                            Label(item.rating, systemImage: "star.fill")
                            Text(item.releaseYear)
                            Text(item.isTV ? "TV SERIES" : "MOVIE")
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))

                        Label("View Details", systemImage: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(accent)
                            .clipShape(Capsule())
                            .padding(.top, 4)
                    }
                    .padding(20)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 20))
            }
            .frame(height: 265)
            .padding(.horizontal, 20)
        }
        .buttonStyle(.plain)
    }

    private var featuredPlaceholder: some View {
        LinearGradient(
            colors: [
                Color(red: 0.16, green: 0.25, blue: 0.48),
                .black
            ],
            startPoint: .topTrailing,
            endPoint: .bottomLeading
        )
    }

    private func posterRow(title: String, items: [TMDBTitle]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.gray)
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        posterCard(item, width: 125)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private func posterCard(_ item: TMDBTitle, width: CGFloat?) -> some View {
        Button {
            selectedTitle = item
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if let url = item.posterURL {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                posterPlaceholder
                            }
                        }
                    } else {
                        posterPlaceholder
                    }
                }
                .frame(
                    width: width,
                    height: width == nil ? 155 : 187
                )
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 10))

                Text(item.displayTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 4) {
                    Image(systemName: "star.fill")
                        .foregroundStyle(.yellow)

                    Text(item.rating)

                    if !item.releaseYear.isEmpty {
                        Text("· " + item.releaseYear)
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(.gray)
            }
            .frame(width: width, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private var posterPlaceholder: some View {
        ZStack {
            Color.white.opacity(0.07)

            Image(systemName: "film")
                .font(.system(size: 25))
                .foregroundStyle(.gray)
        }
    }

    private func quickDetails(_ item: TMDBTitle) -> some View {
        ZStack {
            background.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let url = item.backdropURL {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                featuredPlaceholder
                            }
                        }
                        .frame(height: 190)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }

                    Text(item.displayTitle)
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(.white)

                    HStack(spacing: 12) {
                        Label(item.rating, systemImage: "star.fill")
                        Text(item.releaseYear)
                        Text(item.isTV ? "TV SERIES" : "MOVIE")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.gray)

                    Text(item.overview ?? "No description available.")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.8))
                        .lineSpacing(4)
                }
                .padding(20)
            }
        }
    }

    @MainActor
    private func loadDiscovery() async {
        guard !isLoading || trending.isEmpty else {
            return
        }

        isLoading = true
        errorMessage = nil

        do {
            async let trendingTask = TMDBService.shared.fetchTrending()
            async let moviesTask = TMDBService.shared.fetchPopularMovies()
            async let showsTask = TMDBService.shared.fetchPopularTV()

            let (newTrending, newMovies, newShows) = try await (
                trendingTask,
                moviesTask,
                showsTask
            )

            trending = newTrending
            movies = newMovies
            shows = newShows
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    @MainActor
    private func performSearch(_ query: String) async {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            searchResults = []
            return
        }

        do {
            searchResults = try await TMDBService.shared.searchTitles(query)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
