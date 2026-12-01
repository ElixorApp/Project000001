
import SwiftUI
import AVKit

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
        .fullScreenCover(item: $selectedTitle) { title in
            ElixorTitleDetailView(title: title)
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

// MARK: - Full Screen Title Details

struct ElixorTitleDetailView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var currentTitle: TMDBTitle
    @State private var details: TMDBTitleDetails?
    @State private var cast: [TMDBCastMember] = []
    @State private var recommendations: [TMDBTitle] = []
    @State private var isLoading = true

    // Playback state
    @State private var isPreparingPlayback = false
    @State private var playbackError: String?
    @State private var player: AVPlayer?
    @State private var showPlayer = false

    private let accent = Color(red: 0.35, green: 0.55, blue: 1.0)
    private let background = Color(red: 0.035, green: 0.04, blue: 0.055)

    init(title: TMDBTitle) {
        _currentTitle = State(initialValue: title)
    }

    var body: some View {
        ZStack {
            background.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    heroSection
                    titleInformation
                    actionButtons

                    if let overview = currentTitle.overview,
                       !overview.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            sectionHeading("OVERVIEW")

                            Text(overview)
                                .font(.system(size: 14))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineSpacing(5)
                        }
                    }

                    metadataSection
                    castSection
                    recommendationsSection
                }
                .padding(.bottom, 45)
            }
            .ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .topLeading) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(.black.opacity(0.55))
                    .clipShape(Circle())
            }
            .padding(.leading, 18)
            .padding(.top, 12)
        }
        .alert("Unable to play title", isPresented: Binding(
            get: { playbackError != nil },
            set: { if !$0 { playbackError = nil } }
        )) {
            Button("OK", role: .cancel) {
                playbackError = nil
            }
        } message: {
            Text(playbackError ?? "Something went wrong.")
        }
        .fullScreenCover(isPresented: $showPlayer) {
            if let player {
                ElixorPlayerView(
                    player: player,
                    title: currentTitle.displayTitle
                )
            }
        }
        .task(id: currentTitle.id) {
            await loadTitleInformation()
        }
        .preferredColorScheme(.dark)
    }

    private var heroSection: some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { geometry in
                Group {
                    if let url = currentTitle.backdropURL {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                heroPlaceholder
                            }
                        }
                    } else {
                        heroPlaceholder
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
            }
            .frame(height: 390)

            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.15),
                    .init(color: background.opacity(0.65), location: 0.55),
                    .init(color: background, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 8) {
                Text(currentTitle.isTV ? "ELIXOR SERIES" : "ELIXOR FILM")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(3)
                    .foregroundStyle(accent)

                Text(currentTitle.displayTitle)
                    .font(.system(size: 32, weight: .black))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.4), radius: 8)

                HStack(spacing: 12) {
                    Label(currentTitle.rating, systemImage: "star.fill")
                        .foregroundStyle(.yellow)

                    if !currentTitle.releaseYear.isEmpty {
                        Text(currentTitle.releaseYear)
                    }

                    Text(currentTitle.isTV ? "TV SERIES" : "MOVIE")
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 12)
        }
        .frame(height: 390)
    }

    private var heroPlaceholder: some View {
        LinearGradient(
            colors: [
                Color(red: 0.16, green: 0.25, blue: 0.48),
                .black
            ],
            startPoint: .topTrailing,
            endPoint: .bottomLeading
        )
    }

    private var titleInformation: some View {
        HStack(alignment: .top, spacing: 15) {
            if let url = currentTitle.posterURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        posterPlaceholder
                    }
                }
                .frame(width: 105, height: 155)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            VStack(alignment: .leading, spacing: 9) {
                Text(currentTitle.displayTitle)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.white)

                if let runtime = details?.displayRuntime,
                   !runtime.isEmpty {
                    Label(runtime, systemImage: "clock")
                        .foregroundStyle(.white.opacity(0.65))
                }

                if let genres = details?.genreNames,
                   !genres.isEmpty {
                    Text(genres.joined(separator: "  •  "))
                        .foregroundStyle(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if isLoading {
                    ProgressView()
                        .tint(accent)
                        .scaleEffect(0.8)
                }
            }
            .font(.system(size: 12, weight: .medium))

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            Button {
                Task {
                    await playCurrentTitle()
                }
            } label: {
                HStack(spacing: 9) {
                    if isPreparingPlayback {
                        ProgressView()
                            .tint(.black)
                    } else {
                        Image(systemName: "play.fill")
                    }

                    Text(isPreparingPlayback ? "Finding your stream..." : "Play")
                }
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isPreparingPlayback)

            HStack(spacing: 10) {
                Button {
                    // My List functionality will be connected next.
                } label: {
                    Label("My List", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.white.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                Button {
                    // Recommendations are shown below.
                } label: {
                    Label("More Like This", systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.white.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 22)
    }

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("DETAILS")

            HStack {
                Text("Release year")
                Spacer()
                Text(currentTitle.releaseYear.isEmpty ? "Unknown" : currentTitle.releaseYear)
            }

            HStack {
                Text("Content type")
                Spacer()
                Text(currentTitle.isTV ? "Television" : "Movie")
            }

            HStack {
                Text("TMDB rating")
                Spacer()
                Label(currentTitle.rating, systemImage: "star.fill")
                    .foregroundStyle(.yellow)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white.opacity(0.7))
        .padding(.horizontal, 22)
    }

    private var castSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeading("CAST")

            if cast.isEmpty && isLoading {
                ProgressView()
                    .tint(accent)
                    .padding(.horizontal, 22)
            } else if cast.isEmpty {
                Text("Cast information unavailable.")
                    .font(.system(size: 12))
                    .foregroundStyle(.gray)
                    .padding(.horizontal, 22)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(cast) { member in
                            VStack(alignment: .leading, spacing: 5) {
                                Group {
                                    if let url = member.profileURL {
                                        AsyncImage(url: url) { phase in
                                            if let image = phase.image {
                                                image
                                                    .resizable()
                                                    .scaledToFill()
                                            } else {
                                                castPlaceholder
                                            }
                                        }
                                    } else {
                                        castPlaceholder
                                    }
                                }
                                .frame(width: 92, height: 112)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 10))

                                Text(member.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .frame(width: 92, alignment: .leading)

                                if let character = member.character {
                                    Text(character)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.gray)
                                        .lineLimit(2)
                                        .frame(width: 92, alignment: .leading)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 22)
                }
            }
        }
    }

    private var recommendationsSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeading("MORE LIKE THIS")

            if recommendations.isEmpty && isLoading {
                ProgressView()
                    .tint(accent)
                    .padding(.horizontal, 22)
            } else if recommendations.isEmpty {
                Text("No recommendations available.")
                    .font(.system(size: 12))
                    .foregroundStyle(.gray)
                    .padding(.horizontal, 22)
            } else {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible()),
                        GridItem(.flexible()),
                        GridItem(.flexible())
                    ],
                    spacing: 16
                ) {
                    ForEach(recommendations) { item in
                        Button {
                            currentTitle = item
                            details = nil
                            cast = []
                            recommendations = []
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
                                .frame(height: 155)
                                .frame(maxWidth: .infinity)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 9))

                                Text(item.displayTitle)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 22)
            }
        }
    }

    private var posterPlaceholder: some View {
        ZStack {
            Color.white.opacity(0.08)
            Image(systemName: "film")
                .font(.system(size: 24))
                .foregroundStyle(.gray)
        }
    }

    private var castPlaceholder: some View {
        ZStack {
            Color.white.opacity(0.08)
            Image(systemName: "person.fill")
                .font(.system(size: 28))
                .foregroundStyle(.gray)
        }
    }

    private func sectionHeading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .tracking(2)
            .foregroundStyle(accent)
            .padding(.horizontal, 22)
    }

    // MARK: - TorBox Playback

    @MainActor
    private func playCurrentTitle() async {
        guard !isPreparingPlayback else { return }

        isPreparingPlayback = true
        playbackError = nil

        defer {
            isPreparingPlayback = false
        }

        do {
            let torrents = try await TorBoxService.shared.getTorrents()
            let wantedTitle = normalizedTitle(currentTitle.displayTitle)

            guard !wantedTitle.isEmpty else {
                throw PlaybackSetupError.notFound
            }

            let matchingTorrent = torrents.first { torrent in
                let candidate = normalizedTitle(torrent.displayName)

                return !candidate.isEmpty &&
                    (candidate.contains(wantedTitle) ||
                     wantedTitle.contains(candidate))
            }

            guard let torrent = matchingTorrent else {
                throw PlaybackSetupError.notFound
            }

            guard let files = torrent.files, !files.isEmpty else {
                throw PlaybackSetupError.noFiles
            }

            let supportedExtensions = [
                "mp4", "m4v", "mkv", "avi", "mov", "webm", "ts"
            ]

            let videoFiles = files.filter { file in
                let fileExtension = URL(fileURLWithPath: file.displayName)
                    .pathExtension
                    .lowercased()

                return supportedExtensions.contains(fileExtension)
            }

            guard let selectedFile = videoFiles.max(by: {
                ($0.size ?? 0) < ($1.size ?? 0)
            }) else {
                throw PlaybackSetupError.noVideo
            }

            let streamURL = try TorBoxService.shared.makeStreamingURL(
                torrentID: torrent.id,
                fileID: selectedFile.id
            )

            let newPlayer = AVPlayer(url: streamURL)
            player = newPlayer
            showPlayer = true

        } catch {
            playbackError = error.localizedDescription
        }
    }

    private func normalizedTitle(_ value: String) -> String {
        value
            .folding(
                options: [.diacriticInsensitive, .caseInsensitive],
                locale: .current
            )
            .components(
                separatedBy: CharacterSet.alphanumerics.inverted
            )
            .joined()
    }

    private enum PlaybackSetupError: LocalizedError {
        case notFound
        case noFiles
        case noVideo

        var errorDescription: String? {
            switch self {
            case .notFound:
                return "This title wasn't found in your TorBox library. Make sure it's added and cached in TorBox."

            case .noFiles:
                return "TorBox found the title, but didn't return its file list. Refresh your TorBox library and try again."

            case .noVideo:
                return "The matching TorBox item doesn't contain a supported video file."
            }
        }
    }

    // MARK: - TMDB Information

    @MainActor
    private func loadTitleInformation() async {
        isLoading = true

        do {
            async let detailTask = TMDBService.shared.fetchTitleDetails(
                for: currentTitle
            )

            async let castTask = TMDBService.shared.fetchCast(
                for: currentTitle
            )

            async let recommendationTask = TMDBService.shared.fetchRecommendations(
                for: currentTitle
            )

            let (newDetails, newCast, newRecommendations) = try await (
                detailTask,
                castTask,
                recommendationTask
            )

            details = newDetails
            cast = newCast
            recommendations = newRecommendations

        } catch {
            print("Elixor title detail error: \(error.localizedDescription)")
        }

        isLoading = false
    }
}
