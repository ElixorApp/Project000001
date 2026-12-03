import SwiftUI

struct MyListView: View {
    @ObservedObject private var store = MyListStore.shared
    @State private var selectedFilter = "All"

    private let accent = Color(red: 0.35, green: 0.55, blue: 1.0)
    private let filters = ["All", "Movies", "Shows"]

    private var filteredTitles: [TMDBTitle] {
        switch selectedFilter {
        case "Movies": return store.titles.filter { !$0.isTV }
        case "Shows": return store.titles.filter { $0.isTV }
        default: return store.titles
        }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                header
                HStack(spacing: 8) {
                    ForEach(filters, id: \.self) { filter in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { selectedFilter = filter }
                        } label: {
                            Text(filter)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(selectedFilter == filter ? .white : .white.opacity(0.62))
                                .padding(.horizontal, 17)
                                .padding(.vertical, 9)
                                .background(Capsule().fill(selectedFilter == filter ? accent : Color.white.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }

                if filteredTitles.isEmpty {
                    emptyState
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 13) {
                            ForEach(filteredTitles) { title in savedTitleRow(title) }
                        }
                        .padding(.bottom, 24)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .background(Color.black.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text("My List").font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
                Text("\(store.titles.count) saved \(store.titles.count == 1 ? "title" : "titles")")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "bookmark.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 43, height: 43)
                .background(accent.opacity(0.13), in: Circle())
        }
    }

    private var emptyState: some View {
        VStack(spacing: 13) {
            Spacer(minLength: 50)
            Image(systemName: "bookmark").font(.system(size: 42, weight: .light)).foregroundStyle(accent.opacity(0.85))
            Text(selectedFilter == "All" ? "Your list starts here" : "No \(selectedFilter.lowercased()) saved yet")
                .font(.system(size: 19, weight: .bold)).foregroundStyle(.white)
            Text("Save movies and shows with the + My List button. They’ll be waiting here whenever you’re ready.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).lineSpacing(4).frame(maxWidth: 280)
            Spacer(minLength: 50)
        }
        .frame(maxWidth: .infinity)
    }

    private func savedTitleRow(_ title: TMDBTitle) -> some View {
        HStack(spacing: 13) {
            NavigationLink {
                ElixorTitleDetailView(title: title)
            } label: {
                HStack(spacing: 13) {
                    Group {
                        if let url = title.posterURL {
                            AsyncImage(url: url) { phase in
                                if let image = phase.image { image.resizable().scaledToFill() }
                                else { posterPlaceholder }
                            }
                        } else { posterPlaceholder }
                    }
                    .frame(width: 76, height: 108).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 9))

                    VStack(alignment: .leading, spacing: 7) {
                        Text(title.displayTitle).font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white).lineLimit(2)
                        Text([title.isTV ? "TV SHOW" : "MOVIE", title.releaseYear]
                            .filter { !$0.isEmpty }.joined(separator: "  •  "))
                            .font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(accent)
                        if let overview = title.overview, !overview.isEmpty {
                            Text(overview).font(.system(size: 11)).foregroundStyle(.white.opacity(0.62))
                                .lineLimit(3).multilineTextAlignment(.leading)
                        }
                        if let rating = title.vote_average, rating > 0 {
                            Label(String(format: "%.1f", rating), systemImage: "star.fill")
                                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.yellow)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.35))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { store.remove(title) }
            } label: {
                Image(systemName: "minus.circle.fill").font(.system(size: 21))
                    .foregroundStyle(.white.opacity(0.65)).frame(width: 34, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(title.displayTitle) from My List")
        }
        .padding(11).background(Color.white.opacity(0.055))
        .clipShape(RoundedRectangle(cornerRadius: 15))
    }

    private var posterPlaceholder: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.25, blue: 0.48), .black],
                                 startPoint: .topTrailing, endPoint: .bottomLeading))
    }
}
