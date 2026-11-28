import SwiftUI
import PopcornKit

/// A cast or crew member's page (`CatalogRoute.person`): their movies and
/// shows from TMDB, the most watched first, as the catalogue's posters.
/// Opened from a title's « Cast & Crew » when a TMDB key is set.
struct PersonGridView: View {
    let person: Actor

    @State private var titles: [Media]?
    /// TMDB did not answer: « TMDB isn't answering » and Try Again.
    @State private var failed = false
    /// Bumped by each request: an older answer is dropped.
    @State private var loads = 0
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        PosterGridReader { metrics in
            ScrollView {
                if failed {
                    ContentUnavailableView {
                        Text("Person.Unanswered")
                    } description: {
                        Text("Person.Unanswered.Detail")
                    } actions: {
                        Button("Try Again") { load() }
                    }
                    .padding(.top, 60)
                } else if let titles {
                    if titles.isEmpty {
                        ContentUnavailableView {
                            Text("No results")
                        } description: {
                            Text(String.localizedStringWithFormat("We didn't turn anything up for %@. Try something else.".localized,
                                                                  person.name.quotedForDisplay()))
                        }
                        .padding(.top, 60)
                    } else {
                        LazyVGrid(columns: metrics.columns, alignment: .leading, spacing: PosterGrid.lineSpacing) {
                            ForEach(titles, id: \.id) { media in
                                if let route = MediaRoute(media: media, zoomID: "person/\(media.id)") {
                                    NavigationLink(value: route) {
                                        PosterCard(item: GridCard.item(media), size: metrics.cellSize, zoomID: "person/\(media.id)", media: media)
                                    }
                                    .buttonStyle(HomeCardButtonStyle())
                                }
                            }
                        }
                        .padding(.horizontal, metrics.sideInset)
                        .padding(.top, 8)
                    }
                } else {
                    ProgressView().padding(.top, 60)
                }
            }
            .scrollTopShade()
        }
        .navigationTitle(Text(verbatim: person.name))
        .navigationBarTitleDisplayMode(horizontalSizeClass == .regular ? .inline : .large)
        .accessibilityIdentifier("Person.\(person.imdbId)")
        .task(id: person.imdbId) {
            guard titles == nil, !failed else { return }
            load()
        }
        // A kids profile: its titles shown as their ratings come.
        .onReceive(NotificationCenter.default.publisher(for: ContentRatingStore.didChangeNotification)) { _ in
            if ContentRestriction.current != nil, titles != nil { load(quietly: true) }
        }
    }

    /// The person's titles from TMDB; nil (no answer): `failed`. `quietly`
    /// (ratings learned): the titles shown stay until the new answer, and
    /// stay if there is none.
    private func load(quietly: Bool = false) {
        loads += 1
        let asked = loads
        if !quietly {
            failed = false
            titles = nil
        }
        DetailExtras.titles(of: person) { answer in
            guard asked == loads, !(quietly && answer == nil) else { return }
            titles = answer
            failed = answer == nil
        }
    }
}
