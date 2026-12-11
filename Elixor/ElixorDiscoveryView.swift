
import SwiftUI

struct ElixorDiscoveryView: View {
    let searchMode: Bool

    @State private var trending: [TMDBTitle] = []
    @State private var personalizedRecommendations: [TMDBTitle] = []
    @State private var movies: [TMDBTitle] = []
    @State private var shows: [TMDBTitle] = []
    @State private var searchResults: [TMDBTitle] = []
    @State private var searchText = ""
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var selectedHomeFilter = "For You"
    @Namespace private var categoryNamespace
    @State private var shimmerOffset: CGFloat = -1.8
    @State private var isCategoryMenuPresented = false
    @State private var selectedGenre: (name: String, movieID: Int, tvID: Int)?
    @State private var topMovies: [TMDBTitle] = []
    @State private var topShows: [TMDBTitle] = []
    @State private var nowPlayingMovies: [TMDBTitle] = []
    @State private var upcomingMovies: [TMDBTitle] = []
    @State private var topRatedMovies: [TMDBTitle] = []
    @State private var airingTodayShows: [TMDBTitle] = []
    @State private var onTheAirShows: [TMDBTitle] = []
    @State private var topRatedShows: [TMDBTitle] = []
    @State private var holidayTitles: [TMDBTitle] = []
    @State private var genreResults: [TMDBTitle] = []
    @State private var genreTotalPages = 1
    @State private var genrePage = 1
    @State private var isLoadingGenreMore = false
    @State private var genreMediaType = "movie"
    @State private var spotlightIndex = 0
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var myListStore = MyListStore.shared
    @ObservedObject private var watchHistory = WatchHistoryStore.shared
    @State private var selectedResumePosition: Double = 0
    @State private var selectedResumeEpisode: ElixorWatchHistoryEntry?
    @State private var selectedTitle: TMDBTitle?
    @State private var selectedCollection: DiscoveryCollection?
    @State private var isLoading = true
    @State private var errorMessage: String?

    private let accent = Color(red: 0.84, green: 0.70, blue: 0.43)
    private let background = Color(red: 0.027, green: 0.035, blue: 0.058)

    private var spotlightItems: [TMDBTitle] {
        var items = trending
        for candidate in topMovies where !items.contains(where: {
            $0.id == candidate.id && $0.mediaType == candidate.mediaType
        }) {
            items.append(candidate)
            if items.count == 4 { break }
        }
        return Array(items.prefix(4))
    }

    private var spotlightRotationActive: Bool {
        !searchMode &&
        selectedHomeFilter == "For You" &&
        spotlightItems.count > 1 &&
        scenePhase == .active
    }

    private var spotlightRotationKey: String {
        "\(spotlightRotationActive)-\(spotlightIndex)"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Keep primary discovery navigation outside the scrolling content so
            // vertical scroll gesture handling can never swallow its taps.
            if !searchMode {
                homeCategoryBar
                    .zIndex(10)
            }

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 19) {
                    if searchMode {
                        searchField
                        searchContent
                    } else {
                        if selectedHomeFilter == "For You", !spotlightItems.isEmpty {
                            featuredCard(spotlightItems[min(spotlightIndex, spotlightItems.count - 1)])
                                .id(spotlightItems[min(spotlightIndex, spotlightItems.count - 1)].id)
                                .transition(.opacity)
                                .animation(.easeInOut(duration: 0.45), value: spotlightIndex)
                        }

                        // Curated Worlds must not depend on TMDB's trending request
                        // succeeding; keep the section visible during loading and
                        // when the feed endpoint temporarily fails.
                        if selectedHomeFilter == "For You" {
                            worldsSection
                        }

                        if isLoading && trending.isEmpty {
                            loadingView
                        } else if let errorMessage, trending.isEmpty {
                            errorView(errorMessage)
                        } else {
                            if selectedHomeFilter == "For You" {
                                if !watchHistory.continueWatching.isEmpty {
                                    continueWatchingRow
                                }
                                posterRow(title: "Picked For You", items: forYouPickedItems)
                                posterRow(title: "Top 10 Movies", items: forYouTopMovieItems, ranked: true)
                                posterRow(title: "Top 10 Shows", items: forYouTopShowItems, ranked: true)
                                posterRow(title: "Trending This Week", items: forYouTrendingItems)
                                posterRow(title: "In Theaters Now", items: forYouNowPlayingItems)
                            } else if selectedHomeFilter == "Movies" {
                                posterRow(title: "Top 10 Movies · TMDB Popularity", items: forYouTopMovieItems, ranked: true)
                                posterRow(title: "Popular Movies", items: moviePopularItems)
                                posterRow(title: "Now Playing in Theaters", items: movieNowPlayingItems)
                                posterRow(title: "Coming Soon", items: movieUpcomingItems)
                                posterRow(title: "Top Rated Movies", items: movieTopRatedItems)
                                posterRow(title: "Trending This Week", items: movieTrendingItems)
                            } else if selectedHomeFilter == "Shows" {
                                posterRow(title: "Top 10 Shows · TMDB Popularity", items: forYouTopShowItems, ranked: true)
                                posterRow(title: "Popular Shows", items: showPopularItems)
                                posterRow(title: "Trending Shows", items: showTrendingItems)
                                posterRow(title: "Airing Today", items: showAiringTodayItems)
                                posterRow(title: "Currently On Air", items: showOnAirItems)
                                posterRow(title: "Top Rated Shows", items: showTopRatedItems)
                            } else if selectedGenre != nil {
                                selectedGenreGrid
                            }

                            if !isLoading, trending.isEmpty && movies.isEmpty && shows.isEmpty {
                                errorView(errorMessage ?? "Your discovery feed is empty.")
                            }
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 30)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(background)
        .fullScreenCover(item: $selectedCollection) { collection in
            DiscoveryCollectionView(
                title: collection.title,
                items: collection.items,
                genreID: collection.genreID,
                mediaType: collection.mediaType,
                totalPages: collection.totalPages
            )
        }
        .task {
            watchHistory.syncProfile()
            await loadDiscovery()
        }
        .task(id: recommendationSeedKey) {
            await loadPersonalizedRecommendations()
        }
        .task(id: spotlightRotationKey) {
            guard spotlightRotationActive else { return }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 7_000_000_000)
                } catch {
                    return
                }
                guard !Task.isCancelled, spotlightRotationActive else { return }
                withAnimation(.easeInOut(duration: 0.45)) {
                    spotlightIndex = (spotlightIndex + 1) % spotlightItems.count
                }
            }
        }
        .onDisappear {
            searchTask?.cancel()
            searchTask = nil
        }
        .fullScreenCover(item: $selectedTitle) { title in
            ElixorTitleDetailView(title: title, resumePosition: selectedResumePosition, resumeEpisode: selectedResumeEpisode)
        }
        .preferredColorScheme(.dark)
    }

    private var homeCategoryBar: some View {
        VStack(spacing: 12) {
            categoryFilterPills
            if isCategoryMenuPresented {
                categoryPickerPanel
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.top, 5)
        .onAppear {
            withAnimation(.linear(duration: 2.8).repeatForever(autoreverses: false)) {
                shimmerOffset = 1.8
            }
        }
    }

    private var categoryFilterPills: some View {
        HStack(spacing: 4) {
            ForEach(["For You", "Movies", "Shows"], id: \.self) { category in
                Button {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                        selectedHomeFilter = category
                        selectedGenre = nil
                        isCategoryMenuPresented = false
                    }
                } label: {
                    categoryFilterLabel(category)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
            Button {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                    isCategoryMenuPresented.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Explore")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(isCategoryMenuPresented ? 180 : 0))
                }
                .foregroundStyle(isCategoryMenuPresented || selectedGenre != nil ? Color.white : Color.white.opacity(0.72))
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background {
                    Capsule()
                        .fill(Color.white.opacity(isCategoryMenuPresented ? 0.12 : 0.045))
                        .overlay(Capsule().strokeBorder(
                            LinearGradient(colors: [accent.opacity(isCategoryMenuPresented ? 0.65 : 0.28), Color.white.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1
                        ))
                }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        }
        .padding(5)
        .background {
            Capsule().fill(.ultraThinMaterial)
                .overlay(Capsule().fill(Color(red: 0.055, green: 0.065, blue: 0.095).opacity(0.88)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 15, x: 0, y: 7)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func categoryFilterLabel(_ category: String) -> some View {
        let selected = selectedHomeFilter == category
        ZStack {
            if selected {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(
                        LinearGradient(
                            colors: [
                                Color(red: 1.0, green: 0.91, blue: 0.70).opacity(0.38),
                                Color(red: 0.82, green: 0.65, blue: 0.34).opacity(0.17),
                                Color.white.opacity(0.035)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    ))
                    .overlay(Capsule().strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.72), accent.opacity(0.62), Color.white.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    ))
                    .shadow(color: accent.opacity(0.20), radius: 10, x: 0, y: 3)
                    .matchedGeometryEffect(id: "discovery-active-pill", in: categoryNamespace)
                    .overlay {
                        GeometryReader { geometry in
                            LinearGradient(
                                colors: [.clear, Color.white.opacity(0.42), .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: geometry.size.width * 0.48)
                            .offset(x: shimmerOffset * geometry.size.width)
                            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
                            .mask(Capsule())
                        }
                    }
            }
            Text(category)
                .font(.system(size: 12, weight: selected ? .bold : .semibold))
                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.60))
                .padding(.horizontal, 10)
                .frame(height: 34)
        }
    }

    private var categoryPickerPanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("EXPLORE BY GENRE")
                        .font(.system(size: 9, weight: .bold)).tracking(1.8).foregroundStyle(accent)
                    Text("Find your next world")
                        .font(.system(size: 19, weight: .medium, design: .serif)).foregroundStyle(.white)
                }
                Spacer()
                Text("TMDB")
                    .font(.system(size: 8, weight: .bold)).tracking(1).foregroundStyle(.white.opacity(0.38))
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                ForEach(genreOptions, id: \.name) { genre in
                    genrePickerButton(genre)
                }
            }
        }
        .padding(15)
        .background {
            RoundedRectangle(cornerRadius: 20).fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 20).fill(
                    LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.018)], startPoint: .topLeading, endPoint: .bottomTrailing)
                ))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(0.24), accent.opacity(0.20), Color.white.opacity(0.045)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1
                ))
                .shadow(color: .black.opacity(0.42), radius: 22, x: 0, y: 12)
        }
        .padding(.horizontal, 17)
    }

    private func genrePickerButton(_ genre: (name: String, movieID: Int, tvID: Int)) -> some View {
        Button {
            Task {
                let mediaType = selectedHomeFilter == "Shows" ? "tv" : "movie"
                selectedGenre = genre
                genreMediaType = mediaType
                genrePage = 1
                selectedHomeFilter = "Categories"
                spotlightIndex = 0
                isCategoryMenuPresented = false
                await loadGenre(genre, mediaType: mediaType)
            }
        } label: {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(LinearGradient(colors: [accent.opacity(0.75), accent.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 3, height: 25)
                Text(genre.name).font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.38))
            }
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 10).padding(.vertical, 10)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.075), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var genreOptions: [(name: String, movieID: Int, tvID: Int)] {
        [
            ("Action", 28, 10759), ("Adventure", 12, 10759),
            ("Animation", 16, 16), ("Comedy", 35, 35),
            ("Crime", 80, 80), ("Documentary", 99, 99),
            ("Drama", 18, 18), ("Family", 10751, 10751),
            ("Fantasy", 14, 10765), ("Horror", 27, 0),
            ("Mystery", 9648, 9648), ("Romance", 10749, 0),
            ("Science Fiction", 878, 10765), ("Thriller", 53, 0),
            ("Holiday", -1, -1)
        ]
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
                    scheduleSearch(newValue)
                }

            if !searchText.isEmpty {
                Button {
                    searchTask?.cancel()
                    searchTask = nil
                    searchText = ""
                    searchResults = []
                    searchError = nil
                    isSearching = false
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
        } else if isSearching {
            VStack(spacing: 10) {
                ProgressView().tint(accent)
                Text("Finding your next favorite…")
                    .font(.system(size: 12))
                    .foregroundStyle(.gray)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 35)
        } else if searchError != nil {
            Text("Search couldn't load. Check your connection and try again.")
                .font(.system(size: 13))
                .foregroundStyle(.gray)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 30)
                .padding(.top, 35)
        } else if searchResults.isEmpty {
            Text("No results found for “\(searchText)”")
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

    private var continueWatchingRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Continue Watching")
                    .font(.system(size: 22, weight: .medium, design: .serif))
                    .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))
                Spacer()
                Button {
                    selectedCollection = DiscoveryCollection(title: "Continue Watching", items: watchHistory.continueWatching.map(\.title))
                } label: {
                    HStack(spacing: 4) {
                        Text("See All")
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                    }.font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
                }.buttonStyle(.plain)
            }.padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 11) {
                    ForEach(watchHistory.continueWatching) { entry in
                        Button {
                            selectedResumePosition = entry.isEpisode ? 0 : entry.position
                            selectedResumeEpisode = entry.isEpisode ? entry : nil
                            selectedTitle = entry.title
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack(alignment: .bottomLeading) {
                                    Group {
                                        if let url = entry.title.backdropURL ?? entry.title.posterURL {
                                            AsyncImage(url: url) { phase in
                                                if let image = phase.image { image.resizable().scaledToFill() }
                                                else { Rectangle().fill(Color.white.opacity(0.08)) }
                                            }
                                        } else {
                                            Rectangle().fill(Color.white.opacity(0.08))
                                        }
                                    }
                                    .frame(width: 226, height: 112).clipped()
                                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                                        .padding(8).background(.black.opacity(0.45), in: Circle())
                                        .padding(9)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                                HStack(spacing: 8) {
                                    ProgressView(value: entry.progress).tint(accent).frame(width: 105)
                                    Spacer(minLength: 0)
                                    Text("\(Int(entry.progress * 100))%")
                                        .font(.system(size: 9, weight: .medium, design: .rounded))
                                        .foregroundStyle(.white.opacity(0.62))
                                }
                                Text(entry.isEpisode ? "\(entry.episodeCode ?? "") · \(entry.episodeName ?? entry.title.displayTitle)" : entry.title.displayTitle)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                                    .frame(width: 226, alignment: .leading)
                            }.frame(width: 226, alignment: .leading)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 20)
            }
        }
    }

    private func featuredCard(_ item: TMDBTitle) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .leading) {
                GeometryReader { geometry in
                    Group {
                        if let url = item.backdropURL ?? item.posterURL {
                            AsyncImage(url: url) { phase in
                                if let image = phase.image { image.resizable().scaledToFill() }
                                else { featuredPlaceholder }
                            }
                        } else { featuredPlaceholder }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                }
                LinearGradient(
                    stops: [
                        .init(color: background.opacity(0.97), location: 0),
                        .init(color: background.opacity(0.82), location: 0.38),
                        .init(color: background.opacity(0.12), location: 0.78),
                        .init(color: background.opacity(0.30), location: 1)
                    ],
                    startPoint: .leading, endPoint: .trailing
                )
                LinearGradient(colors: [.clear, background.opacity(0.82)], startPoint: .center, endPoint: .bottom)

                VStack(alignment: .leading, spacing: 10) {
                    Text("S P O T L I G H T")
                        .font(.system(size: 9, weight: .bold)).tracking(2.8).foregroundStyle(accent)
                    Text(item.displayTitle)
                        .font(.system(size: 34, weight: .semibold, design: .serif))
                        .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 235, alignment: .leading)
                    HStack(spacing: 7) {
                        if !item.releaseYear.isEmpty { Text(item.releaseYear) }
                        Text("·")
                        Text(item.isTV ? "SERIES" : "MOVIE")
                        Text("·")
                        Label(item.rating, systemImage: "star.fill")
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                    if let overview = item.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(3).multilineTextAlignment(.leading)
                            .frame(maxWidth: 235, alignment: .leading)
                    }
                    HStack(spacing: 9) {
                        Button {
                            selectedResumePosition = 0
                            selectedTitle = item
                        } label: {
                            Label("Play", systemImage: "play.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 22).padding(.vertical, 11)
                                .background(accent, in: RoundedRectangle(cornerRadius: 9))
                        }
                        Button {
                            selectedTitle = item
                        } label: {
                            Text("Details")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 20).padding(.vertical, 10)
                                .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.7), lineWidth: 1))
                        }
                    }.buttonStyle(.plain).padding(.top, 2)

                }
                .padding(.leading, 22).padding(.vertical, 24)
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 8) {
                    ForEach(Array(spotlightItems.indices), id: \.self) { index in
                        Button {
                            withAnimation(.easeInOut(duration: 0.35)) {
                                spotlightIndex = index
                            }
                        } label: {
                            Capsule()
                                .fill(index == spotlightIndex ? accent : .white.opacity(0.48))
                                .frame(width: index == spotlightIndex ? 15 : 6, height: 6)
                                .contentShape(Rectangle().inset(by: -8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Show spotlight \(index + 1)")
                    }
                }
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity)
            }
            .frame(height: 392)
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
        .padding(.horizontal, 0)
        .simultaneousGesture(
            DragGesture(minimumDistance: 35)
                .onEnded { value in
                    guard spotlightItems.count > 1 else { return }
                    if value.translation.width < -40 {
                        withAnimation(.easeInOut(duration: 0.35)) {
                            spotlightIndex = (spotlightIndex + 1) % spotlightItems.count
                        }
                    } else if value.translation.width > 40 {
                        withAnimation(.easeInOut(duration: 0.35)) {
                            spotlightIndex = (spotlightIndex - 1 + spotlightItems.count) % spotlightItems.count
                        }
                    }
                }
        )
    }

    private func editorialHeading(eyebrow: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(eyebrow.uppercased()).font(.system(size: 9, weight: .bold)).tracking(2.2).foregroundStyle(accent)
            Text(title).font(.system(size: 27, weight: .medium, design: .serif)).foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))
            Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.48))
        }.padding(.horizontal, 21).padding(.top, 4)
    }

    private var worldsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            editorialHeading(eyebrow: "CURATED FOR THE MOMENT", title: "Elixor Collections", detail: "A little world for every kind of movie night")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 11) {
                    worldTile("After Dark", detail: "Mystery · Thriller", symbol: "moon.stars.fill", colors: [Color(red: 0.20, green: 0.17, blue: 0.34), Color(red: 0.06, green: 0.08, blue: 0.15)], artwork: worldArtwork(genreIDs: [9648, 53])) { chooseWorld("Mystery") }
                    worldTile("Other Worlds", detail: "Sci-fi · Fantasy", symbol: "sparkles", colors: [Color(red: 0.12, green: 0.27, blue: 0.39), Color(red: 0.08, green: 0.10, blue: 0.20)], artwork: worldArtwork(genreIDs: [878, 14])) { chooseWorld("Science Fiction") }
                    worldTile("The Human Story", detail: "Drama · Biography", symbol: "heart.text.square.fill", colors: [Color(red: 0.36, green: 0.22, blue: 0.25), Color(red: 0.12, green: 0.09, blue: 0.14)], artwork: worldArtwork(genreIDs: [18])) { chooseWorld("Drama") }
                    worldTile("Weekend Cinema", detail: "Adventure · Comedy", symbol: "sun.max.fill", colors: [Color(red: 0.36, green: 0.29, blue: 0.17), Color(red: 0.13, green: 0.12, blue: 0.12)], artwork: worldArtwork(genreIDs: [12, 35])) { chooseWorld("Adventure") }
                }.padding(.horizontal, 20)
            }
        }
    }

    private func worldArtwork(genreIDs: [Int]) -> URL? {
        let candidates = trending + topMovies + nowPlayingMovies + topShows
        return candidates.first(where: { title in
            guard title.backdropURL != nil, let ids = title.genre_ids else { return false }
            return !Set(ids).isDisjoint(with: genreIDs)
        })?.backdropURL
    }

    private func worldTile(_ title: String, detail: String, symbol: String, colors: [Color], artwork: URL?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                Image(systemName: symbol).font(.system(size: 21, weight: .light)).foregroundStyle(.white.opacity(0.92))
                Spacer(minLength: 10)
                Text(title).font(.system(size: 16, weight: .medium, design: .serif)).foregroundStyle(.white)
                Text(detail.uppercased()).font(.system(size: 8, weight: .bold)).tracking(1.1).foregroundStyle(.white.opacity(0.70))
            }
            .padding(15)
            .frame(width: 168, height: 128, alignment: .leading)
            .background {
                ZStack {
                    LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    if let artwork {
                        GeometryReader { geometry in
                            AsyncImage(url: artwork) { phase in
                                if let image = phase.image {
                                    image
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: geometry.size.width, height: geometry.size.height)
                                        .clipped()
                                } else {
                                    Color.clear
                                }
                            }
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                        }
                    }
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.10), location: 0),
                            .init(color: .black.opacity(0.30), location: 0.42),
                            .init(color: .black.opacity(0.88), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
            .shadow(color: accent.opacity(0.08), radius: 10, x: 0, y: 4)
        }
        .buttonStyle(.plain)
    }

    private func chooseWorld(_ name: String) {
        guard let genre = genreOptions.first(where: { $0.name == name }) else { return }
        selectedGenre = genre
        selectedHomeFilter = "Categories"
        Task { await loadGenre(genre, mediaType: "movie") }
    }

    private func isInMyList(_ item: TMDBTitle) -> Bool {
        myListStore.contains(item)
    }

    private func toggleMyList(_ item: TMDBTitle) {
        myListStore.toggle(item)
    }

    private var selectedGenreGrid: some View {
        let items = selectedGenre?.name == "Holiday" ? holidayTitles : genreResults
        return VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .firstTextBaseline) {
                Text(selectedGenre?.name ?? "Categories")
                    .font(.system(size: 23, weight: .medium, design: .serif))
                    .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))
                Spacer()
                Text("\(items.count) titles")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .padding(.horizontal, 20)

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ],
                alignment: .center,
                spacing: 18
            ) {
                ForEach(items) { item in
                    posterCard(item, width: nil)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .onAppear {
                            if item.id == items.last?.id {
                                Task { await loadNextGenrePageIfNeeded() }
                            }
                        }
                }
            }
            .padding(.horizontal, 20)

            if isLoadingGenreMore {
                ProgressView().tint(accent).padding(.vertical, 18)
            } else if selectedGenre?.name != "Holiday", genrePage < genreTotalPages {
                Button("Load More") {
                    Task { await loadNextGenrePageIfNeeded() }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else if items.isEmpty {
                Text("No titles found in this category.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
            }
        }
    }

    @MainActor
    private func loadNextGenrePageIfNeeded() async {
        guard let genre = selectedGenre,
              genre.name != "Holiday",
              genrePage < genreTotalPages,
              !isLoadingGenreMore else { return }
        let nextPage = genrePage + 1
        let genreID = genreMediaType == "tv" ? genre.tvID : genre.movieID
        guard genreID > 0 else { return }

        isLoadingGenreMore = true
        defer { isLoadingGenreMore = false }
        do {
            let page = try await TMDBService.shared.fetchByGenrePage(
                genreID,
                mediaType: genreMediaType,
                page: nextPage
            )
            let existingIDs = Set(genreResults.map { "\($0.mediaType)-\($0.id)" })
            genreResults.append(contentsOf: page.results.filter {
                !existingIDs.contains("\($0.mediaType)-\($0.id)")
            })
            genrePage = nextPage
            genreTotalPages = page.totalPages
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func loadGenre(_ genre: (name: String, movieID: Int, tvID: Int), mediaType: String) async {
        genrePage = 1
        isLoadingGenreMore = false
        genreResults = []
        holidayTitles = []
        do {
            if genre.name == "Holiday" {
                holidayTitles = try await TMDBService.shared.fetchHolidayTitles()
                return
            }

            let genreID = mediaType == "tv" ? genre.tvID : genre.movieID
            guard genreID > 0 else {
                genreResults = []
                return
            }
            let page = try await TMDBService.shared.fetchByGenrePage(genreID, mediaType: mediaType, page: 1)
            genreResults = page.results
            genrePage = 1
            genreTotalPages = page.totalPages
        } catch {
            errorMessage = error.localizedDescription
        }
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

    private var recommendationSeeds: [TMDBTitle] {
        // Start from recency, not feedback weight alone. Sorting only by
        // feedback allowed a few repeatedly watched superhero titles to
        // monopolize all seed slots and hide newer interests such as anime.
        var seen = Set<String>()
        let recentTitles = watchHistory.recentlyWatched.compactMap { entry -> TMDBTitle? in
            let title = entry.title
            let key = "\(title.mediaType)-\(title.id)"
            guard seen.insert(key).inserted else { return nil }
            return title
        }

        // Greedily include titles that introduce genres not represented yet.
        // This keeps the profile responsive to different kinds of viewing
        // while preserving recency and using feedback later in ranking.
        var selected: [TMDBTitle] = []
        var representedGenres = Set<Int>()
        for title in recentTitles {
            let genres = Set(title.genre_ids ?? [])
            let addsGenre = !genres.isEmpty && !genres.isSubset(of: representedGenres)
            if selected.count < 10 && (selected.count < 3 || addsGenre) {
                selected.append(title)
                representedGenres.formUnion(genres)
            }
            if selected.count == 10 { break }
        }

        if selected.count < 10 {
            for title in recentTitles where !selected.contains(where: {
                $0.id == title.id && $0.mediaType == title.mediaType
            }) {
                selected.append(title)
                if selected.count == 10 { break }
            }
        }
        return selected
    }

    private var recommendationSeedKey: String {
        let seeds = recommendationSeeds
            .map { "\($0.mediaType)-\($0.id)" }
            .joined(separator: ",")
        let watched = Set(watchHistory.recentlyWatched.map {
            "\($0.title.mediaType)-\($0.title.id)"
        }).sorted().joined(separator: ",")
        let saved = Set(myListStore.lists.flatMap(\.titles).map {
            "\($0.mediaType)-\($0.id)"
        }).sorted().joined(separator: ",")
        // Restart the feed whenever watch history or any saved collection changes.
        return "\(selectedHomeFilter)|\(seeds)|W:\(watched)|S:\(saved)|F:\(watchHistory.feedbackRevision)"
    }

    @MainActor
    private func loadPersonalizedRecommendations() async {
        personalizedRecommendations = []

        let seeds = recommendationSeeds
        guard selectedHomeFilter == "For You", !seeds.isEmpty else { return }

        let taskKey = recommendationSeedKey
        let watchedKeys = Set(watchHistory.recentlyWatched.map {
            "\($0.title.mediaType)-\($0.title.id)"
        })
        let savedKeys = Set(myListStore.lists.flatMap(\.titles).map {
            "\($0.mediaType)-\($0.id)"
        })

        var candidates: [String: TMDBTitle] = [:]
        var matchWeights: [String: Double] = [:]
        var rankTotals: [String: Double] = [:]
        var popularityTotals: [String: Double] = [:]
        var firstSeenOrder: [String] = []
        var animeCandidateKeys = Set<String>()
        var genreAffinityTotals: [Int: Double] = [:]
        var genreAffinityCounts: [Int: Int] = [:]

        func addCandidate(_ item: TMDBTitle, weight: Double, rank: Int, anime: Bool = false) {
            let key = "\(item.mediaType)-\(item.id)"
            guard !watchedKeys.contains(key), !savedKeys.contains(key) else { return }
            if candidates[key] == nil {
                candidates[key] = item
                firstSeenOrder.append(key)
            }
            matchWeights[key, default: 0] += weight
            rankTotals[key, default: 0] += Double(rank) * weight
            popularityTotals[key, default: 0] += (item.popularity ?? 0) * weight
            if anime { animeCandidateKeys.insert(key) }
        }

        // Build a weighted profile from recent viewing, resolving missing TMDB genres.
        for seed in seeds {
            guard !Task.isCancelled, recommendationSeedKey == taskKey else { return }
            let seedWeight = watchHistory.recommendationWeight(for: seed)
            var seedGenreIDs = seed.genre_ids ?? []
            if seedGenreIDs.isEmpty {
                do {
                    let details = try await TMDBService.shared.fetchTitleDetails(for: seed)
                    seedGenreIDs = details.genres?.map(\.id) ?? []
                } catch {
                    print("Elixor genre profile error (\(seed.displayTitle)): \(error.localizedDescription)")
                }
            }
            for genreID in Set(seedGenreIDs) {
                genreAffinityTotals[genreID, default: 0] += seedWeight
                genreAffinityCounts[genreID, default: 0] += 1
            }

            do {
                let results = try await TMDBService.shared.fetchRecommendations(for: seed)
                for (rank, item) in results.enumerated() {
                    addCandidate(item, weight: seedWeight, rank: rank)
                }
            } catch {
                print("Elixor recommendations seed error (\(seed.displayTitle)): \(error.localizedDescription)")
            }
        }

        guard !Task.isCancelled, recommendationSeedKey == taskKey else { return }

        // Recommendations endpoints are not enough: discover new titles from
        // learned genres in BOTH movies and TV, so interests can cross formats.
        let discoveredGenres = genreAffinityTotals.keys.sorted {
            let left = genreAffinityTotals[$0, default: 0] / Double(max(1, genreAffinityCounts[$0, default: 1]))
            let right = genreAffinityTotals[$1, default: 0] / Double(max(1, genreAffinityCounts[$1, default: 1]))
            return left > right
        }.prefix(4)

        for genreID in discoveredGenres {
            guard !Task.isCancelled, recommendationSeedKey == taskKey else { return }
            let profileWeight = genreAffinityTotals[genreID, default: 0] /
                Double(max(1, genreAffinityCounts[genreID, default: 1]))
            for mediaType in ["movie", "tv"] {
                do {
                    let response = try await TMDBService.shared.fetchByGenrePage(
                        genreID,
                        mediaType: mediaType,
                        page: 1
                    )
                    for (rank, item) in response.results.prefix(30).enumerated() {
                        addCandidate(item, weight: 0.55 + profileWeight * 0.25, rank: rank)
                    }
                } catch {
                    print("Elixor genre discovery error genre=\(genreID) media=\(mediaType): \(error.localizedDescription)")
                }
            }

            // TMDB classifies anime under Animation rather than a dedicated Anime genre.
            // Add Japanese-language animation explicitly when Animation is in the profile.
            if genreID == 16 {
                do {
                    let response = try await TMDBService.shared.fetchByGenrePage(
                        16,
                        mediaType: "tv",
                        page: 1,
                        originCountry: "JP",
                        originalLanguage: "ja"
                    )
                    for (rank, item) in response.results.prefix(30).enumerated() {
                        addCandidate(item, weight: 1.35 + profileWeight * 0.25, rank: rank, anime: true)
                    }
                } catch {
                    print("Elixor anime discovery error: \(error.localizedDescription)")
                }
                do {
                    let response = try await TMDBService.shared.fetchByGenrePage(
                        16,
                        mediaType: "movie",
                        page: 1,
                        originCountry: "JP",
                        originalLanguage: "ja"
                    )
                    for (rank, item) in response.results.prefix(30).enumerated() {
                        addCandidate(item, weight: 1.25 + profileWeight * 0.25, rank: rank, anime: true)
                    }
                } catch {
                    print("Elixor anime movie discovery error: \(error.localizedDescription)")
                }
            }
        }

        guard !Task.isCancelled, recommendationSeedKey == taskKey else { return }

        func genreAffinityScore(for key: String) -> Double {
            guard let item = candidates[key],
                  let genreIDs = item.genre_ids,
                  !genreIDs.isEmpty else { return 0 }
            let scores = genreIDs.compactMap { genreID -> Double? in
                guard let total = genreAffinityTotals[genreID],
                      let count = genreAffinityCounts[genreID],
                      count > 0 else { return nil }
                return total / Double(count)
            }
            guard !scores.isEmpty else { return 0 }
            return scores.reduce(0, +) / Double(scores.count)
        }

        let orderIndex = Dictionary(uniqueKeysWithValues: firstSeenOrder.enumerated().map { ($1, $0) })
        let orderedKeys = firstSeenOrder.sorted { lhs, rhs in
            let leftMatches = matchWeights[lhs, default: 0]
            let rightMatches = matchWeights[rhs, default: 0]
            let leftScore = leftMatches + genreAffinityScore(for: lhs) * 0.85
            let rightScore = rightMatches + genreAffinityScore(for: rhs) * 0.85
            if abs(leftScore - rightScore) > 0.0001 { return leftScore > rightScore }
            let leftRank = rankTotals[lhs, default: 0] / max(0.25, leftMatches)
            let rightRank = rankTotals[rhs, default: 0] / max(0.25, rightMatches)
            if leftRank != rightRank { return leftRank < rightRank }
            let leftPopularity = popularityTotals[lhs, default: 0] / max(0.25, leftMatches)
            let rightPopularity = popularityTotals[rhs, default: 0] / max(0.25, rightMatches)
            if leftPopularity != rightPopularity { return leftPopularity > rightPopularity }
            return orderIndex[lhs, default: 0] < orderIndex[rhs, default: 0]
        }

        // Keep the row genuinely mixed. Japanese animation is important when
        // present in the profile, but it must not crowd out the other interests.
        var selectedKeys: [String] = []
        var selectedMediaCounts: [String: Int] = [:]
        var selectedAnimationCount = 0
        var selectedAnimeCount = 0

        for key in orderedKeys {
            guard selectedKeys.count < 12, let item = candidates[key] else { continue }
            let isAnime = animeCandidateKeys.contains(key)
            let isAnimation = item.genre_ids?.contains(16) ?? false
            let mediaType = item.mediaType

            // Cap anime-specific results and general animation separately.
            if isAnime && selectedAnimeCount >= 4 { continue }
            if isAnimation && selectedAnimationCount >= 6 { continue }

            // Prevent either movies or TV from taking the whole row when both exist.
            if selectedMediaCounts[mediaType, default: 0] >= 8 { continue }

            selectedKeys.append(key)
            selectedMediaCounts[mediaType, default: 0] += 1
            if isAnimation { selectedAnimationCount += 1 }
            if isAnime { selectedAnimeCount += 1 }
        }

        // Fill any remaining spaces without the media-type cap, while retaining
        // the animation caps and the global watched/My List exclusions.
        if selectedKeys.count < 12 {
            for key in orderedKeys where !selectedKeys.contains(key) {
                guard selectedKeys.count < 12, let item = candidates[key] else { continue }
                let isAnime = animeCandidateKeys.contains(key)
                let isAnimation = item.genre_ids?.contains(16) ?? false
                if isAnime && selectedAnimeCount >= 4 { continue }
                if isAnimation && selectedAnimationCount >= 6 { continue }
                selectedKeys.append(key)
                if isAnimation { selectedAnimationCount += 1 }
                if isAnime { selectedAnimeCount += 1 }
            }
        }
        personalizedRecommendations = selectedKeys.compactMap { candidates[$0] }
    }

    // Keep a title from reappearing across discovery shelves. Media type is
    // part of the key because a movie and TV entry may share a TMDB numeric ID.
    private func discoveryTitleKey(_ item: TMDBTitle) -> String {
        "\(item.mediaType)-\(item.id)"
    }

    private func uniqueDiscoveryTitles(_ items: [TMDBTitle], excluding excluded: Set<String> = []) -> [TMDBTitle] {
        var seen = excluded
        return items.filter { seen.insert(discoveryTitleKey($0)).inserted }
    }

    private var continueWatchingTitleKeys: Set<String> {
        Set(watchHistory.continueWatching.map { discoveryTitleKey($0.title) })
    }

    private var watchedTitleKeys: Set<String> {
        Set(watchHistory.recentlyWatched.map { discoveryTitleKey($0.title) })
    }

    private var savedTitleKeys: Set<String> {
        Set(myListStore.lists.flatMap(\.titles).map(discoveryTitleKey))
    }

    private var forYouTopMovieItems: [TMDBTitle] {
        Array(uniqueDiscoveryTitles(topMovies.filter { !$0.isTV }).prefix(10))
    }

    private var forYouTopShowItems: [TMDBTitle] {
        Array(uniqueDiscoveryTitles(topShows.filter(\.isTV)).prefix(10))
    }

    private var forYouPickedItems: [TMDBTitle] {
        let source = personalizedRecommendations.isEmpty ? (topRatedMovies + topRatedShows) : personalizedRecommendations
        let excluded = Set(spotlightItems.map(discoveryTitleKey))
            .union(continueWatchingTitleKeys)
            .union(watchedTitleKeys)
            .union(savedTitleKeys)
            .union(forYouTopMovieItems.map(discoveryTitleKey))
            .union(forYouTopShowItems.map(discoveryTitleKey))
        return uniqueDiscoveryTitles(source, excluding: excluded)
    }

    private var forYouTrendingItems: [TMDBTitle] {
        let used = Set(spotlightItems.map(discoveryTitleKey))
            .union(continueWatchingTitleKeys)
            .union(forYouPickedItems.map(discoveryTitleKey))
            .union(forYouTopMovieItems.map(discoveryTitleKey))
            .union(forYouTopShowItems.map(discoveryTitleKey))
        return uniqueDiscoveryTitles(trending, excluding: used)
    }

    private var forYouNowPlayingItems: [TMDBTitle] {
        let used = Set(spotlightItems.map(discoveryTitleKey))
            .union(continueWatchingTitleKeys)
            .union(forYouPickedItems.map(discoveryTitleKey))
            .union(forYouTopMovieItems.map(discoveryTitleKey))
            .union(forYouTopShowItems.map(discoveryTitleKey))
            .union(forYouTrendingItems.map(discoveryTitleKey))
        return uniqueDiscoveryTitles(nowPlayingMovies.filter { !$0.isTV }, excluding: used)
    }

    private var moviePopularItems: [TMDBTitle] {
        uniqueDiscoveryTitles(movies.filter { !$0.isTV }, excluding: Set(forYouTopMovieItems.map(discoveryTitleKey)))
    }

    private var movieNowPlayingItems: [TMDBTitle] {
        let used = Set(forYouTopMovieItems.map(discoveryTitleKey)).union(moviePopularItems.map(discoveryTitleKey))
        return uniqueDiscoveryTitles(nowPlayingMovies.filter { !$0.isTV }, excluding: used)
    }

    private var movieUpcomingItems: [TMDBTitle] {
        let used = Set(forYouTopMovieItems.map(discoveryTitleKey))
            .union(moviePopularItems.map(discoveryTitleKey))
            .union(movieNowPlayingItems.map(discoveryTitleKey))
        return uniqueDiscoveryTitles(upcomingMovies.filter { !$0.isTV }, excluding: used)
    }

    private var movieTopRatedItems: [TMDBTitle] {
        let used = Set(forYouTopMovieItems.map(discoveryTitleKey))
            .union(moviePopularItems.map(discoveryTitleKey))
            .union(movieNowPlayingItems.map(discoveryTitleKey))
            .union(movieUpcomingItems.map(discoveryTitleKey))
        return uniqueDiscoveryTitles(topRatedMovies.filter { !$0.isTV }, excluding: used)
    }

    private var movieTrendingItems: [TMDBTitle] {
        let used = Set(forYouTopMovieItems.map(discoveryTitleKey))
            .union(moviePopularItems.map(discoveryTitleKey))
            .union(movieNowPlayingItems.map(discoveryTitleKey))
            .union(movieUpcomingItems.map(discoveryTitleKey))
            .union(movieTopRatedItems.map(discoveryTitleKey))
        return uniqueDiscoveryTitles(trending.filter { !$0.isTV }, excluding: used)
    }

    private var showPopularItems: [TMDBTitle] {
        uniqueDiscoveryTitles(shows.filter(\.isTV), excluding: Set(forYouTopShowItems.map(discoveryTitleKey)))
    }

    private var showTrendingItems: [TMDBTitle] {
        let used = Set(forYouTopShowItems.map(discoveryTitleKey)).union(showPopularItems.map(discoveryTitleKey))
        return uniqueDiscoveryTitles(trending.filter(\.isTV), excluding: used)
    }

    private var showAiringTodayItems: [TMDBTitle] {
        let used = Set(forYouTopShowItems.map(discoveryTitleKey))
            .union(showPopularItems.map(discoveryTitleKey))
            .union(showTrendingItems.map(discoveryTitleKey))
        return uniqueDiscoveryTitles(airingTodayShows.filter(\.isTV), excluding: used)
    }

    private var showOnAirItems: [TMDBTitle] {
        let used = Set(forYouTopShowItems.map(discoveryTitleKey))
            .union(showPopularItems.map(discoveryTitleKey))
            .union(showTrendingItems.map(discoveryTitleKey))
            .union(showAiringTodayItems.map(discoveryTitleKey))
        return uniqueDiscoveryTitles(onTheAirShows.filter(\.isTV), excluding: used)
    }

    private var showTopRatedItems: [TMDBTitle] {
        let used = Set(forYouTopShowItems.map(discoveryTitleKey))
            .union(showPopularItems.map(discoveryTitleKey))
            .union(showTrendingItems.map(discoveryTitleKey))
            .union(showAiringTodayItems.map(discoveryTitleKey))
            .union(showOnAirItems.map(discoveryTitleKey))
        return uniqueDiscoveryTitles(topRatedShows.filter(\.isTV), excluding: used)
    }

    private func posterRow(title: String, items: [TMDBTitle], ranked: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                if !items.isEmpty {
                    Button {
                        if let selectedGenre, selectedGenre.name == title, selectedGenre.name != "Holiday" {
                            let mediaType = genreMediaType
                            let genreID = mediaType == "tv" ? selectedGenre.tvID : selectedGenre.movieID
                            selectedCollection = DiscoveryCollection(
                                title: title,
                                items: items,
                                genreID: genreID > 0 ? genreID : nil,
                                mediaType: mediaType,
                                totalPages: genreTotalPages
                            )
                        } else {
                            selectedCollection = DiscoveryCollection(title: title, items: items)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("See All")
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(items.prefix(ranked ? 10 : min(items.count, 12)).enumerated()), id: \.element.id) { index, item in
                        posterCard(item, width: 125, rank: ranked ? index + 1 : nil)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private func posterCard(_ item: TMDBTitle, width: CGFloat?, rank: Int? = nil) -> some View {
        Button {
            selectedResumePosition = 0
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
                .overlay(alignment: .topLeading) {
                    if let rank {
                        Text("#\(rank)")
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color(red: 0.98, green: 0.91, blue: 0.73))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(.black.opacity(0.80), in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(
                                    Color(red: 0.84, green: 0.70, blue: 0.43).opacity(0.82),
                                    lineWidth: 1
                                )
                            )
                            .padding(7)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(.white.opacity(0.10), lineWidth: 1)
                }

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
            async let topMoviesTask = TMDBService.shared.fetchTopMovies()
            async let topShowsTask = TMDBService.shared.fetchTopTV()
            async let nowPlayingTask = TMDBService.shared.fetchNowPlayingMovies()
            async let upcomingTask = TMDBService.shared.fetchUpcomingMovies()
            async let topRatedMoviesTask = TMDBService.shared.fetchTopRatedMovies()
            async let airingTodayTask = TMDBService.shared.fetchAiringTodayTV()
            async let onTheAirTask = TMDBService.shared.fetchOnTheAirTV()
            async let topRatedShowsTask = TMDBService.shared.fetchTopRatedTV()

            let (newTrending, newMovies, newShows, newTopMovies, newTopShows,
                 newNowPlaying, newUpcoming, newTopRatedMovies, newAiringToday,
                 newOnTheAir, newTopRatedShows) = try await (
                trendingTask, moviesTask, showsTask, topMoviesTask, topShowsTask,
                nowPlayingTask, upcomingTask, topRatedMoviesTask, airingTodayTask,
                onTheAirTask, topRatedShowsTask
            )

            trending = newTrending
            movies = newMovies
            shows = newShows
            topMovies = newTopMovies
            topShows = newTopShows
            nowPlayingMovies = newNowPlaying
            upcomingMovies = newUpcoming
            topRatedMovies = newTopRatedMovies
            airingTodayShows = newAiringToday
            onTheAirShows = newOnTheAir
            topRatedShows = newTopRatedShows
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    @MainActor
    private func scheduleSearch(_ rawQuery: String) {
        searchTask?.cancel()

        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchResults = []
            searchError = nil
            isSearching = false
            return
        }

        isSearching = true
        searchError = nil
        searchTask = Task { @MainActor in
            do {
                // Wait until typing pauses so each keystroke does not trigger a TMDB request.
                try await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }

                let results = try await TMDBService.shared.searchTitles(query)
                guard !Task.isCancelled,
                      searchText.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }

                searchResults = results
                isSearching = false
                searchTask = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                      searchText.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
                searchError = error.localizedDescription
                isSearching = false
                searchTask = nil
            }
        }
    }
}

// MARK: - Full Screen Title Details

struct ElixorTitleDetailView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var currentTitle: TMDBTitle
    private let resumePosition: Double
    private let resumeEpisode: ElixorWatchHistoryEntry?
    @State private var selectedEpisodeResumePosition: Double = 0
    @ObservedObject private var myListStore = MyListStore.shared
    @ObservedObject private var watchHistory = WatchHistoryStore.shared
    @State private var details: TMDBTitleDetails?
    @State private var cast: [TMDBCastMember] = []
    @State private var recommendations: [TMDBTitle] = []
    @State private var extras: [TMDBVideo] = []
    @State private var seasons: [TMDBSeasonSummary] = []
    @State private var selectedSeasonNumber: Int?
    @State private var episodes: [TMDBEpisode] = []
    @State private var expandedEpisodeID: Int?
    @State private var isLoadingEpisodes = false
    @State private var loadingEpisodeID: Int?
    @State private var playerDisplayTitle: String?
    @State private var activeEpisodeSeasonNumber: Int?
    @State private var activeEpisodeNumber: Int?
    @State private var activeEpisodeName: String?
    @State private var playbackRequestID = UUID()
    @State private var nextEpisodeForPlayback: TMDBEpisode?
    @State private var didAutoResumeEpisode = false
    @State private var isLoading = true

    @State private var isPreparingPlayback = false
    @State private var playbackStartupDate: Date?
    @State private var playbackError: String?
    @State private var streamURL: URL?
    @State private var availableStreams: [ElixorStreamCandidate] = []
    @State private var showPlayer = false
    @State private var selectedDetailTab = "Overview"
    @State private var showDownloadSources = false
    @State private var isFindingDownloadSources = false
    @State private var downloadStreams: [ElixorStreamCandidate] = []
    @State private var downloadSeasonNumber: Int?
    @State private var downloadEpisodeNumber: Int?
    @State private var downloadEpisodeName: String?
    @State private var downloadError: String?
    @State private var showDownloadConfirmation = false
    @State private var downloadConfirmationTask: Task<Void, Never>?

    private let accent = Color(red: 0.91, green: 0.70, blue: 0.38)
    private let background = Color(red: 0.035, green: 0.04, blue: 0.055)

    init(title: TMDBTitle, resumePosition: Double = 0, resumeEpisode: ElixorWatchHistoryEntry? = nil) {
        _currentTitle = State(initialValue: title)
        self.resumePosition = resumePosition
        self.resumeEpisode = resumeEpisode
        _selectedEpisodeResumePosition = State(initialValue: resumeEpisode?.position ?? 0)
    }

    private var effectiveResumePosition: Double {
        resumePosition > 15 ? resumePosition : watchHistory.resumePosition(for: currentTitle)
    }

    // Recover the latest saved episode when a show is opened from My List,
    // where no history entry was explicitly passed into this detail view.
    private var effectiveResumeEpisode: ElixorWatchHistoryEntry? {
        if let resumeEpisode { return resumeEpisode }
        guard currentTitle.isTV else { return nil }
        return watchHistory.recentlyWatched.first {
            $0.isEpisode &&
            $0.title.id == currentTitle.id &&
            $0.title.mediaType == currentTitle.mediaType
        }
    }

    var body: some View {
        ZStack {
            background.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    heroSection
                    actionButtons.padding(.top, 18)
                    detailTabBar.padding(.top, 26)
                    Group {
                        switch selectedDetailTab {
                        case "Episodes": tvSeasonsSection
                        case "Cast & Crew": castSection
                        case "Trailers": extrasSection
                        case "Related": recommendationsSection
                        default: overviewContent
                        }
                    }
                    .padding(.top, 24)
                    .padding(.bottom, 48)
                }
            }
            .ignoresSafeArea(edges: .top)


        }
        .alert("Unable to play title", isPresented: Binding(
            get: { playbackError != nil },
            set: { if !$0 { playbackError = nil } }
        )) {
            Button("OK", role: .cancel) { playbackError = nil }
        } message: {
            Text(playbackError ?? "Something went wrong.")
        }
        .alert("Unable to find download sources", isPresented: Binding(
            get: { downloadError != nil },
            set: { if !$0 { downloadError = nil } }
        )) {
            Button("OK", role: .cancel) { downloadError = nil }
        } message: {
            Text(downloadError ?? "Try another title or episode.")
        }
        .sheet(isPresented: $showDownloadSources) {
            downloadSourcePicker
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
        }
        .overlay(alignment: .top) {
            if showDownloadConfirmation {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Added to Downloads").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                        Text("You can track progress in your Downloads library.").font(.system(size: 10)).foregroundStyle(.white.opacity(0.65))
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 15))
                .overlay(RoundedRectangle(cornerRadius: 15).stroke(accent.opacity(0.45), lineWidth: 1))
                .padding(.horizontal, 20).padding(.top, 58)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(30)
            }
        }
        .fullScreenCover(isPresented: $showPlayer) {
            ElixorPlaybackLaunchView(
                url: streamURL,
                title: playerDisplayTitle ?? currentTitle.displayTitle,
                historyTitle: currentTitle,
                resumePosition: playerDisplayTitle == nil ? effectiveResumePosition : selectedEpisodeResumePosition,
                historySeasonNumber: playerDisplayTitle == nil ? nil : activeEpisodeSeasonNumber,
                historyEpisodeNumber: playerDisplayTitle == nil ? nil : activeEpisodeNumber,
                historyEpisodeName: playerDisplayTitle == nil ? nil : activeEpisodeName,
                startupStartedAt: playbackStartupDate,
                nextEpisode: playerDisplayTitle == nil ? nil : nextEpisodeForPlayback,
                onPlayNextEpisode: playerDisplayTitle == nil ? nil : { episode in
                    Task { await playEpisode(episode) }
                },
                streams: $availableStreams
            )
        }
        .task(id: currentTitle.id) { await loadTitleInformation() }
        .preferredColorScheme(.dark)
    }

    private var detailTabBar: some View {
        let tabs = currentTitle.isTV
            ? ["Episodes", "Overview", "Cast & Crew", "Trailers", "Related"]
            : ["Overview", "Cast & Crew", "Trailers", "Related"]
        return HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { tab in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { selectedDetailTab = tab }
                } label: {
                    VStack(spacing: 12) {
                        Text(tab)
                            .font(.system(size: 13, weight: selectedDetailTab == tab ? .semibold : .medium))
                            .foregroundStyle(selectedDetailTab == tab ? .white : .white.opacity(0.58))
                        Rectangle()
                            .fill(selectedDetailTab == tab ? accent : .clear)
                            .frame(height: 2)
                            .shadow(color: accent.opacity(0.7), radius: 5)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) }
    }

    private var overviewContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            if let overview = currentTitle.overview, !overview.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeading("THE STORY")
                    Text(overview)
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.78))
                        .lineSpacing(5)
                        .padding(.horizontal, 22)
                }
            }
            ratingsSection
            metadataSection
        }
    }

    private var ratingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("TMDB COMMUNITY RATING")
            ratingCard(
                title: "TMDB",
                score: currentTitle.rating,
                subtitle: "Community",
                symbol: "star.fill",
                color: accent
            )
            .padding(.horizontal, 22)
        }
    }

    private func ratingCard(title: String, score: String, subtitle: String, symbol: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
            HStack(spacing: 7) {
                Image(systemName: symbol).foregroundStyle(color)
                Text(score)
                    .font(.system(size: 23, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            Text(subtitle)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.48))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.white.opacity(0.055))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(.white.opacity(0.10), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 13))
    }

    private var extrasSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeading("OFFICIAL TRAILERS")
            if extras.isEmpty && isLoading {
                ProgressView().tint(accent).padding(.horizontal, 22)
            } else if extras.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("No videos available yet")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Official trailers will appear here when available.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.58))
                }
                .padding(.horizontal, 22)
            } else {
                LazyVStack(spacing: 15) {
                    ForEach(extras) { video in
                        if let url = video.youtubeURL {
                            Link(destination: url) {
                                HStack(spacing: 12) {
                                    ZStack(alignment: .center) {
                                        AsyncImage(url: video.thumbnailURL) { phase in
                                            if let image = phase.image {
                                                image.resizable().scaledToFill()
                                            } else {
                                                Rectangle().fill(Color.white.opacity(0.08))
                                            }
                                        }
                                        Image(systemName: "play.circle.fill")
                                            .font(.system(size: 31))
                                            .foregroundStyle(.white)
                                            .shadow(color: .black.opacity(0.7), radius: 8)
                                    }
                                    .frame(width: 142, height: 82)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(video.type.uppercased())
                                            .font(.system(size: 9, weight: .bold))
                                            .tracking(1.1)
                                            .foregroundStyle(accent)
                                        Text(video.name)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(2)
                                        Text(video.site)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.white.opacity(0.48))
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.6))
                                }
                                .padding(.horizontal, 22)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var heroSection: some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { geometry in
                Group {
                    if let url = currentTitle.backdropURL {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image { image.resizable().scaledToFill() }
                            else { heroPlaceholder }
                        }
                    } else { heroPlaceholder }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
            }
            .frame(height: 575)

            LinearGradient(stops: [
                .init(color: .black.opacity(0.42), location: 0.0),
                .init(color: .clear, location: 0.28),
                .init(color: background.opacity(0.22), location: 0.52),
                .init(color: background.opacity(0.94), location: 0.82),
                .init(color: background, location: 1.0)
            ], startPoint: .top, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 13) {
                Text(currentTitle.isTV ? "ELIXOR SERIES" : "ELIXOR CINEMA")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(3.4)
                    .foregroundStyle(accent)
                Text(currentTitle.displayTitle.uppercased())
                    .font(.system(size: 34, weight: .light, design: .serif))
                    .tracking(2.5)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.55), radius: 12)
                HStack(spacing: 10) {
                    if !currentTitle.releaseYear.isEmpty { Text(currentTitle.releaseYear) }
                    Label(currentTitle.rating, systemImage: "star.fill").foregroundStyle(accent)
                    Text(currentTitle.isTV ? "SERIES" : "FILM")
                    if let runtime = details?.displayRuntime, !runtime.isEmpty { Text(runtime) }
                    if let genres = details?.genreNames, let first = genres.first { Text(first.uppercased()) }
                }
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.78))
                if let overview = currentTitle.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineSpacing(4)
                        .lineLimit(3)
                        .frame(maxWidth: 330, alignment: .leading)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 18)

            VStack {
                HStack(spacing: 15) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(.black.opacity(0.38), in: Circle())
                    }
                    Spacer()
                    Text("E L I X O R")
                        .font(.system(size: 17, weight: .regular, design: .serif))
                        .tracking(4)
                        .foregroundStyle(accent)
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                }
                .padding(.horizontal, 20)
                .padding(.top, 54)
                Spacer()
            }
        }
        .frame(height: 575)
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
            HStack(spacing: 10) {
            Button {
                Task {
                    if let effectiveResumeEpisode {
                        await playSavedEpisode(effectiveResumeEpisode)
                    } else if currentTitle.isTV {
                        if episodes.isEmpty,
                           let firstSeason = seasons.first(where: { $0.season_number == 1 }) ?? seasons.first {
                            await loadSeason(firstSeason.season_number)
                        }
                        if let firstEpisode = episodes
                            .filter({ $0.episode_number > 0 })
                            .sorted(by: { $0.episode_number < $1.episode_number })
                            .first {
                            await playEpisode(firstEpisode)
                        } else {
                            playbackError = "Elixor couldn't load the first episode. Try selecting Season 1 manually."
                        }
                    } else {
                        await playCurrentTitle()
                    }
                }
            } label: {
                HStack(spacing: 9) {
                    if isPreparingPlayback {
                        ProgressView()
                            .tint(.black)
                    } else {
                        Image(systemName: "play.fill")
                    }

                    let hasResumePoint = effectiveResumeEpisode != nil
                        ? (effectiveResumeEpisode?.resumePosition ?? 0) > 15
                        : effectiveResumePosition > 15
                    Text(isPreparingPlayback ? "Finding your stream..." : (hasResumePoint ? (effectiveResumeEpisode != nil ? "Resume Episode" : "Resume") : "Play"))
                }
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(LinearGradient(colors: [Color(red: 1.0, green: 0.86, blue: 0.58), accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isPreparingPlayback)
            .frame(maxWidth: .infinity)

            if !currentTitle.isTV {
            Button {
                Task { await beginDownloadFlow() }
            } label: {
                VStack(spacing: 6) {
                    if isFindingDownloadSources {
                        ProgressView().tint(accent)
                    } else {
                        Image(systemName: "arrow.down.to.line")
                            .font(.system(size: 19, weight: .semibold))
                    }
                    Text("DOWNLOAD").font(.system(size: 8, weight: .bold)).tracking(0.8)
                }
                .foregroundStyle(accent)
                .frame(width: 82, height: 52)
                .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(accent.opacity(0.42), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(isFindingDownloadSources || isPreparingPlayback)
            }
            }

            Menu {
                ForEach(myListStore.lists) { list in
                    Button {
                        if myListStore.contains(currentTitle, in: list.id) {
                            myListStore.remove(currentTitle, from: list.id)
                        } else {
                            myListStore.add(currentTitle, to: list.id)
                        }
                    } label: {
                        Label(list.name, systemImage: myListStore.contains(currentTitle, in: list.id) ? "checkmark.circle.fill" : "plus.circle")
                    }
                }
            } label: {
                Label("Add to List", systemImage: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.white.opacity(0.07))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(accent.opacity(0.38), lineWidth: 0.8))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(.horizontal, 22)
    }

    private var downloadSourcePicker: some View {
        NavigationStack {
            ZStack {
                background.ignoresSafeArea()
                if downloadStreams.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle").font(.system(size: 32)).foregroundStyle(accent)
                        Text("No sources found").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                        Text("Try again in a moment or choose another episode.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.58))
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Choose a source to save offline. Some providers only offer streaming links, which may not support direct downloads.")
                                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.58)).padding(.bottom, 4)
                            ForEach(downloadStreams, id: \.id) { stream in
                                Button {
                                    ElixorDownloadManager.shared.enqueue(
                                        url: stream.url,
                                        title: currentTitle,
                                        displayTitle: currentTitle.displayTitle,
                                        seasonNumber: downloadSeasonNumber,
                                        episodeNumber: downloadEpisodeNumber,
                                        episodeName: downloadEpisodeName
                                    )
                                    showDownloadSources = false
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { showDownloadConfirmation = true }
                                    downloadConfirmationTask?.cancel()
                                    downloadConfirmationTask = Task { @MainActor in
                                        try? await Task.sleep(nanoseconds: 2_800_000_000)
                                        guard !Task.isCancelled else { return }
                                        withAnimation(.easeInOut(duration: 0.22)) { showDownloadConfirmation = false }
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "arrow.down.circle.fill").font(.system(size: 23)).foregroundStyle(accent)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(stream.streamName).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                                            Text(stream.providerName).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                                        }
                                        Spacer()
                                        Text("DOWNLOAD").font(.system(size: 9, weight: .bold)).tracking(0.7).foregroundStyle(accent)
                                    }
                                    .padding(13)
                                    .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(18)
                    }
                }
            }
            .navigationTitle("Download Source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { showDownloadSources = false }.foregroundStyle(accent)
                }
            }
        }
    }

    @MainActor
    private func beginDownloadFlow(for requestedEpisode: TMDBEpisode? = nil) async {
        guard !isFindingDownloadSources else { return }
        isFindingDownloadSources = true
        downloadError = nil
        downloadStreams = []
        downloadSeasonNumber = nil
        downloadEpisodeNumber = nil
        downloadEpisodeName = nil
        defer { isFindingDownloadSources = false }

        if currentTitle.isTV {
            let episode: TMDBEpisode?
            if let requestedEpisode {
                episode = requestedEpisode
            } else if let resume = effectiveResumeEpisode {
                if let resumeSeasonNumber = resume.seasonNumber,
                   selectedSeasonNumber != resumeSeasonNumber {
                    await loadSeason(resumeSeasonNumber)
                }
                episode = episodes.first { $0.season_number == resume.seasonNumber && $0.episode_number == resume.episodeNumber }
            } else {
                if episodes.isEmpty, let firstSeason = seasons.first(where: { $0.season_number == 1 }) ?? seasons.first {
                    await loadSeason(firstSeason.season_number)
                }
                episode = episodes.filter { $0.episode_number > 0 }.sorted { $0.episode_number < $1.episode_number }.first
            }
            guard let episode else {
                downloadError = "Elixor couldn't load an episode to download. Open Episodes and choose a season first."
                return
            }
            downloadSeasonNumber = episode.season_number
            downloadEpisodeNumber = episode.episode_number
            downloadEpisodeName = episode.name
            downloadStreams = await ElixorPlaybackService.shared.findStreams(
                for: currentTitle,
                seasonNumber: episode.season_number,
                episodeNumber: episode.episode_number
            ) { stream in
                if !downloadStreams.contains(where: { $0.id == stream.id }) { downloadStreams.append(stream) }
            }
        } else {
            downloadStreams = await ElixorPlaybackService.shared.findStreams(for: currentTitle) { stream in
                if !downloadStreams.contains(where: { $0.id == stream.id }) { downloadStreams.append(stream) }
            }
        }
        if downloadStreams.isEmpty {
            downloadError = "No sources were found for download. Check your enabled providers and try again."
        } else {
            showDownloadSources = true
        }
    }

    private var tvSeasonsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeading("EPISODES")

            if seasons.isEmpty && isLoading {
                ProgressView().tint(accent).padding(.horizontal, 22)
            } else if seasons.isEmpty {
                Text("Season information unavailable.")
                    .font(.system(size: 12))
                    .foregroundStyle(.gray)
                    .padding(.horizontal, 22)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 9) {
                        ForEach(seasons) { season in
                            Button {
                                Task { await loadSeason(season.season_number) }
                            } label: {
                                Text(season.name.isEmpty ? "Season \(season.season_number)" : season.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(selectedSeasonNumber == season.season_number ? .black : .white)
                                    .padding(.horizontal, 15)
                                    .padding(.vertical, 10)
                                    .background(selectedSeasonNumber == season.season_number ? accent : Color.white.opacity(0.10))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 22)
                }

                if isLoadingEpisodes {
                    ProgressView().tint(accent).padding(.vertical, 20)
                } else if episodes.isEmpty {
                    Text("No episodes available for this season.")
                        .font(.system(size: 12))
                        .foregroundStyle(.gray)
                        .padding(.horizontal, 22)
                } else {
                    LazyVStack(spacing: 13) {
                        ForEach(episodes) { episode in
                            HStack(alignment: .top, spacing: 12) {
                                Button {
                                    Task { await playEpisode(episode) }
                                } label: {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.08))
                                        if let url = episode.stillURL {
                                            AsyncImage(url: url) { phase in
                                                if let image = phase.image { image.resizable().scaledToFill() }
                                                else { Image(systemName: "play.rectangle").foregroundStyle(.gray) }
                                            }
                                        } else {
                                            Image(systemName: "play.rectangle").foregroundStyle(.gray)
                                        }
                                        if loadingEpisodeID == episode.id {
                                            ProgressView().tint(.white).padding(8).background(.black.opacity(0.6)).clipShape(Circle())
                                        } else {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(.white)
                                                .padding(10)
                                                .background(.black.opacity(0.65))
                                                .clipShape(Circle())
                                        }
                                    }
                                    .frame(width: 142, height: 82)
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                                }
                                .buttonStyle(.plain)
                                .disabled(loadingEpisodeID != nil)

                                Button {
                                    withAnimation(.easeInOut(duration: 0.22)) {
                                        expandedEpisodeID = expandedEpisodeID == episode.id ? nil : episode.id
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text("\(episode.displayCode)  ·  \(episode.name)")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(.white)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        HStack(spacing: 8) {
                                            if !episode.displayRuntime.isEmpty { Text(episode.displayRuntime) }
                                            if !episode.rating.isEmpty {
                                                Label(episode.rating, systemImage: "star.fill").foregroundStyle(.yellow)
                                            }
                                        }
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.55))
                                        if let overview = episode.overview, !overview.isEmpty {
                                            Text(overview)
                                                .font(.system(size: 10))
                                                .foregroundStyle(.white.opacity(0.72))
                                                .lineLimit(expandedEpisodeID == episode.id ? nil : 3)
                                                .multilineTextAlignment(.leading)
                                            HStack(spacing: 4) {
                                                Text(expandedEpisodeID == episode.id ? "Show less" : "Read full description")
                                                Image(systemName: expandedEpisodeID == episode.id ? "chevron.up" : "chevron.down")
                                            }
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(accent)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(loadingEpisodeID != nil)
                                Button {
                                    Task { await beginDownloadFlow(for: episode) }
                                } label: {
                                    Image(systemName: isFindingDownloadSources && downloadSeasonNumber == episode.season_number && downloadEpisodeNumber == episode.episode_number ? "hourglass" : "arrow.down.to.line")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(accent)
                                        .frame(width: 36, height: 36)
                                        .background(accent.opacity(0.12), in: Circle())
                                        .overlay(Circle().stroke(accent.opacity(0.35), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .disabled(isFindingDownloadSources || loadingEpisodeID != nil)
                                .accessibilityLabel("Download \(episode.displayCode)")
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .background(Color.white.opacity(0.055))
                            .clipShape(RoundedRectangle(cornerRadius: 13))
                        }
                    }
                    .padding(.horizontal, 22)
                }
            }
        }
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
                            extras = []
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

    @MainActor
    private func loadSeason(_ seasonNumber: Int, force: Bool = false) async {
        guard force || selectedSeasonNumber != seasonNumber || episodes.isEmpty else { return }
        selectedSeasonNumber = seasonNumber
        episodes = []
        isLoadingEpisodes = true
        defer { isLoadingEpisodes = false }
        do {
            let season = try await TMDBService.shared.fetchTVSeason(
                showID: currentTitle.id,
                seasonNumber: seasonNumber
            )
            guard selectedSeasonNumber == seasonNumber else { return }
            episodes = season.episodes.sorted { $0.episode_number < $1.episode_number }
        } catch {
            print("Elixor season load error: \(error.localizedDescription)")
        }
    }

    @MainActor
    private func playSavedEpisode(_ entry: ElixorWatchHistoryEntry) async {
        guard !isPreparingPlayback,
              let seasonNumber = entry.seasonNumber,
              let episodeNumber = entry.episodeNumber else { return }

        isPreparingPlayback = true
        defer { isPreparingPlayback = false }

        let savedEpisodeIsLoaded = episodes.contains {
            $0.season_number == seasonNumber && $0.episode_number == episodeNumber
        }
        if selectedSeasonNumber != seasonNumber || !savedEpisodeIsLoaded {
            // Recents can outlive the in-memory season cache. Reload the exact
            // season rather than trusting a stale episode array from another view.
            await loadSeason(seasonNumber, force: true)
        }

        guard let episode = episodes.first(where: {
            $0.season_number == seasonNumber && $0.episode_number == episodeNumber
        }) else {
            playbackError = "Elixor couldn't find S\(String(format: "%02d", seasonNumber))E\(String(format: "%02d", episodeNumber)) in the show's episode list. Try opening that season and selecting the episode directly."
            return
        }

        await playEpisode(episode, resumePositionOverride: entry.resumePosition)
    }

    @MainActor
    private func playEpisode(_ episode: TMDBEpisode, resumePositionOverride: Double? = nil) async {
        guard loadingEpisodeID == nil else { return }
        loadingEpisodeID = episode.id
        let requestID = UUID()
        playbackRequestID = requestID
        ElixorDiagnostics.shared.log("EPISODE_REQUEST title=\(currentTitle.displayTitle) season=\(episode.season_number) episode=\(episode.episode_number) code=\(episode.displayCode)")
        selectedEpisodeResumePosition = resumePositionOverride ?? watchHistory.resumePosition(for: currentTitle, seasonNumber: episode.season_number, episodeNumber: episode.episode_number)
        activeEpisodeSeasonNumber = episode.season_number
        activeEpisodeNumber = episode.episode_number
        activeEpisodeName = episode.name
        nextEpisodeForPlayback = nil
        Task { @MainActor in
            let requestedSeason = episode.season_number
            let requestedEpisode = episode.episode_number
            let foundNextEpisode = await findNextEpisode(after: episode)
            // A slower lookup from the previous episode must never overwrite the
            // next-episode target for the episode that is now playing.
            guard activeEpisodeSeasonNumber == requestedSeason,
                  activeEpisodeNumber == requestedEpisode else { return }
            nextEpisodeForPlayback = foundNextEpisode
            ElixorDiagnostics.shared.log("NEXT_EPISODE_LOOKUP current=S\(requestedSeason)E\(requestedEpisode) next=\(foundNextEpisode?.displayCode ?? "none")")
        }
        playerDisplayTitle = "\(currentTitle.displayTitle) · \(episode.displayCode) · \(episode.name)"
        playbackError = nil
        let playerAlreadyPresented = showPlayer
        availableStreams = []
        if !playerAlreadyPresented {
            streamURL = nil
            // Request landscape before presenting the full-screen launch surface.
            // Requesting rotation from the presented view's onAppear made iOS
            // rotate during the modal transition, which caused a visible hitch.
            // Let the scene finish rotating before presenting the full-screen
            // launch view. Presenting in the same run loop as the geometry request
            // makes SwiftUI lay out the opening in portrait, then rotate it in place.
            await ElixorOrientation.setAndWait(.landscape)
            showPlayer = true
        }
        defer { loadingEpisodeID = nil }

        var didSelectInitialStream = false
        let streams = await ElixorPlaybackService.shared.findStreams(
            for: currentTitle,
            seasonNumber: episode.season_number,
            episodeNumber: episode.episode_number
        ) { stream in
            guard playbackRequestID == requestID else {
                ElixorDiagnostics.shared.log("STALE_STREAM_IGNORED requested=\(episode.displayCode) source=\(stream.streamName)")
                return
            }
            ElixorDiagnostics.shared.log("EPISODE_STREAM_SELECTED requested=\(episode.displayCode) source=\(stream.streamName)")
            if !availableStreams.contains(where: { $0.id == stream.id }) {
                availableStreams.append(stream)
            }
            if !didSelectInitialStream {
                didSelectInitialStream = true
                // Persist the newly selected episode immediately so Continue Watching
                // updates during in-place autoplay handoffs, before 10 seconds elapse.
                watchHistory.recordPlaybackStarted(
                    for: currentTitle,
                    seasonNumber: episode.season_number,
                    episodeNumber: episode.episode_number,
                    episodeName: episode.name
                )
                streamURL = stream.url
                showPlayer = true
            }
        }

        guard playbackRequestID == requestID else { return }
        if streams.isEmpty && streamURL == nil {
            ElixorDiagnostics.shared.log("EPISODE_STREAMS_EMPTY requested=\(episode.displayCode)")
            if !playerAlreadyPresented { showPlayer = false }
            playbackError = "No playable sources were found for \(episode.displayCode). Check your enabled providers."
            playerDisplayTitle = nil
        }
    }

    @MainActor
    private func findNextEpisode(after episode: TMDBEpisode) async -> TMDBEpisode? {
        if episode.season_number == selectedSeasonNumber,
           let index = episodes.firstIndex(where: { $0.id == episode.id }),
           episodes.indices.contains(index + 1) {
            return episodes[index + 1]
        }

        let laterSeasons = seasons
            .filter { $0.season_number > episode.season_number }
            .sorted { $0.season_number < $1.season_number }

        for season in laterSeasons {
            do {
                let details = try await TMDBService.shared.fetchTVSeason(
                    showID: currentTitle.id,
                    seasonNumber: season.season_number
                )
                if let firstEpisode = details.episodes
                    .filter({ $0.episode_number > 0 })
                    .sorted(by: { $0.episode_number < $1.episode_number })
                    .first {
                    return firstEpisode
                }
            } catch {
                print("Elixor next episode lookup error: \(error.localizedDescription)")
            }
        }
        return nil
    }

    @MainActor
    private func playCurrentTitle() async {
        guard !isPreparingPlayback else { return }

        isPreparingPlayback = true
        playbackStartupDate = Date()
        playerDisplayTitle = nil
        playbackError = nil
        availableStreams = []
        streamURL = nil
        // Start the scene rotation before presenting the full-screen launch.
        // This keeps the orientation change out of the modal presentation animation.
        // Wait for the actual scene orientation, not an arbitrary animation
        // delay, before presenting the player cover.
        await ElixorOrientation.setAndWait(.landscape)
        showPlayer = true

        defer {
            isPreparingPlayback = false
        }

        let streams = await ElixorPlaybackService.shared.findStreams(
            for: currentTitle
        ) { stream in
            if !availableStreams.contains(where: { $0.id == stream.id }) {
                availableStreams.append(stream)
            }

            if streamURL == nil {
                streamURL = stream.url
                showPlayer = true
            }
        }

        if streams.isEmpty && streamURL == nil {
            showPlayer = false
            playbackError = ElixorPlaybackError.noPlayableSources.localizedDescription
            playbackStartupDate = nil
        }
    }

    @MainActor
    private func loadTitleInformation() async {
        isLoading = true
        seasons = []
        episodes = []
        selectedSeasonNumber = nil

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
            async let extrasTask = TMDBService.shared.fetchVideos(for: currentTitle)

            let (newDetails, newCast, newRecommendations, newExtras) = try await (
                detailTask,
                castTask,
                recommendationTask,
                extrasTask
            )

            details = newDetails
            cast = newCast
            recommendations = newRecommendations
            extras = newExtras

            if currentTitle.isTV {
                seasons = (newDetails.seasons ?? []).sorted { $0.season_number < $1.season_number }
                let initialSeason = seasons.first(where: { $0.season_number == 1 }) ?? seasons.first
                if let initialSeason {
                    await loadSeason(initialSeason.season_number)
                }
                if let effectiveResumeEpisode, !didAutoResumeEpisode,
                   let seasonNumber = effectiveResumeEpisode.seasonNumber,
                   let episodeNumber = effectiveResumeEpisode.episodeNumber {
                    didAutoResumeEpisode = true
                    if selectedSeasonNumber != seasonNumber {
                        await loadSeason(seasonNumber)
                    }
                    if let episode = episodes.first(where: {
                        $0.season_number == seasonNumber && $0.episode_number == episodeNumber
                    }) {
                        await playEpisode(episode, resumePositionOverride: effectiveResumeEpisode.resumePosition)
                    }
                }
            }

        } catch {
            print("Elixor title detail error: \(error.localizedDescription)")
        }

        isLoading = false
    }
}


private struct DiscoveryCollection: Identifiable {
    let id = UUID()
    let title: String
    let items: [TMDBTitle]
    let genreID: Int?
    let mediaType: String?
    let totalPages: Int

    init(title: String, items: [TMDBTitle], genreID: Int? = nil, mediaType: String? = nil, totalPages: Int = 1) {
        self.title = title
        self.items = items
        self.genreID = genreID
        self.mediaType = mediaType
        self.totalPages = totalPages
    }
}

private struct DiscoveryCollectionView: View {
    let title: String
    let items: [TMDBTitle]
    let genreID: Int?
    let mediaType: String?
    let totalPages: Int
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTitle: TMDBTitle?
    @State private var displayedItems: [TMDBTitle]
    @State private var nextPage = 2
    @State private var isLoadingMore = false
    @State private var loadError: String?
    private let columns = [GridItem(.flexible(), spacing: 13), GridItem(.flexible(), spacing: 13), GridItem(.flexible(), spacing: 13)]

    init(title: String, items: [TMDBTitle], genreID: Int? = nil, mediaType: String? = nil, totalPages: Int = 1) {
        self.title = title
        self.items = items
        self.genreID = genreID
        self.mediaType = mediaType
        self.totalPages = totalPages
        _displayedItems = State(initialValue: items)
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: columns, alignment: .center, spacing: 19) {
                    ForEach(displayedItems) { item in
                        Button {
                            selectedTitle = item
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Group {
                                    if let url = item.posterURL {
                                        AsyncImage(url: url) { phase in
                                            if let image = phase.image { image.resizable().scaledToFill() }
                                            else { placeholder }
                                        }
                                    } else { placeholder }
                                }
                                .frame(height: 158)
                                .frame(maxWidth: .infinity)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                                Text(item.displayTitle)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text([item.rating, item.releaseYear].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                                    .font(.system(size: 9))
                                    .foregroundStyle(.gray)
                            }
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if item.id == displayedItems.last?.id {
                                Task { await loadNextPageIfNeeded() }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 15)
                .padding(.bottom, 12)

                if isLoadingMore {
                    ProgressView()
                        .tint(.white)
                        .padding(.vertical, 22)
                } else if let loadError {
                    VStack(spacing: 8) {
                        Text(loadError)
                            .font(.system(size: 11))
                            .foregroundStyle(.gray)
                            .multilineTextAlignment(.center)
                        Button("Try loading more") {
                            Task { await loadNextPageIfNeeded() }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(red: 0.35, green: 0.55, blue: 1.0))
                    }
                    .padding(.vertical, 18)
                } else if genreID != nil && nextPage <= totalPages {
                    Button("Load More") {
                        Task { await loadNextPageIfNeeded() }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(red: 0.35, green: 0.55, blue: 1.0))
                    .padding(.vertical, 18)
                } else if genreID != nil && displayedItems.count > 0 {
                    Text("You're all caught up")
                        .font(.system(size: 10))
                        .foregroundStyle(.gray)
                        .padding(.vertical, 18)
                }
            }
            .background(Color(red: 0.035, green: 0.04, blue: 0.055).ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
            .fullScreenCover(item: $selectedTitle) { item in
                ElixorTitleDetailView(title: item)
            }
        }
        .preferredColorScheme(.dark)
    }

    @MainActor
    private func loadNextPageIfNeeded() async {
        guard let genreID, let mediaType,
              nextPage <= totalPages,
              !isLoadingMore else { return }
        isLoadingMore = true
        loadError = nil
        defer { isLoadingMore = false }

        do {
            let page = try await TMDBService.shared.fetchByGenrePage(
                genreID,
                mediaType: mediaType,
                page: nextPage
            )
            let existingIDs = Set(displayedItems.map(\.id))
            let newItems = page.results.filter { !existingIDs.contains($0.id) }
            displayedItems.append(contentsOf: newItems)
            nextPage += 1
        } catch {
            loadError = "Couldn't load more titles. Check your connection and try again."
            print("Elixor genre pagination error: \(error.localizedDescription)")
        }
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(LinearGradient(colors: [Color.white.opacity(0.1), .black],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Image(systemName: "film").foregroundStyle(.gray))
    }
}
