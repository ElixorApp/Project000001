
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
        ZStack {
            background.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    heroSection
                    actionButtons
                        .padding(.top, 18)
                    detailTabBar
                        .padding(.top, 26)
                    Group {
                        switch selectedDetailTab {
                        case "Episodes":
                            tvSeasonsSection
                        case "Cast & Crew":
                            castSection
                        case "Extras":
                            extrasSection
                        case "Related":
                            recommendationsSection
                        default:
                            overviewContent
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
        .fullScreenCover(isPresented: $showPlayer) {
            if let streamURL {
                ElixorPlayerView(
                    url: streamURL,
                    title: playerDisplayTitle ?? currentTitle.displayTitle,
                    streams: $availableStreams,
                    historyTitle: currentTitle,
                    resumePosition: playerDisplayTitle == nil ? effectiveResumePosition : selectedEpisodeResumePosition,
                    historySeasonNumber: playerDisplayTitle == nil ? nil : activeEpisodeSeasonNumber,
                    historyEpisodeNumber: playerDisplayTitle == nil ? nil : activeEpisodeNumber,
                    historyEpisodeName: playerDisplayTitle == nil ? nil : activeEpisodeName,
                    nextEpisode: playerDisplayTitle == nil ? nil : nextEpisodeForPlayback,
                    onPlayNextEpisode: playerDisplayTitle == nil ? nil : { episode in
                        Task { await playEpisode(episode) }
                    }
                )
            }
        }
        .task(id: currentTitle.id) { await loadTitleInformation() }
        .preferredColorScheme(.dark)
    }

    private var detailTabBar: some View {
        let tabs = currentTitle.isTV
            ? ["Episodes", "Overview", "Cast & Crew", "Related"]
            : ["Overview", "Cast & Crew", "Extras", "Related"]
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
            metadataSection
            if !cast.isEmpty { castSection }
            if !recommendations.isEmpty { recommendationsSection }
        }
    }

    private var extrasSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("EXTRAS")
            Text("Trailers and behind-the-scenes features will appear here when available.")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.58))
                .padding(.horizontal, 22)
        }
    }
\n    private var heroSection: some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { geometry in
                Group {
                    if let url = currentTitle.backdropURL {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else { heroPlaceholder }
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
                Text(currentTitle.isTV ? "ELIXOR ORIGINAL SERIES" : "ELIXOR CINEMA")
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
                    Label(currentTitle.rating, systemImage: "star.fill")
                        .foregroundStyle(accent)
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

    private var heroPlaceholder: some View {    private var heroPlaceholder: some View {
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

            HStack(spacing: 10) {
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
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.white.opacity(0.07))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(accent.opacity(0.38), lineWidth: 0.8))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { selectedDetailTab = "Related" }
                } label: {
                    Label("Related", systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.white.opacity(0.07))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.16), lineWidth: 0.8))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 22)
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
        playerDisplayTitle = nil
        playbackError = nil
        availableStreams = []
        streamURL = nil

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
            playbackError = ElixorPlaybackError.noPlayableSources.localizedDescription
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

            let (newDetails, newCast, newRecommendations) = try await (
                detailTask,
                castTask,
                recommendationTask
            )

            details = newDetails
            cast = newCast
            recommendations = newRecommendations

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
