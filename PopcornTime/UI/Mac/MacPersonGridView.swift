import SwiftUI
import PopcornKit

/// A cast or crew member's page (`MacRoute.person`): their movies and shows
/// from TMDB, the most watched first, as the catalogue's posters. Opened
/// from a title's « Cast & Crew » when a TMDB key is set.
struct MacPersonGridView: View {
    let person: Actor

    @State private var titles: [Media]?
    /// TMDB did not answer: « TMDB isn't answering » and Try Again.
    @State private var failed = false
    /// Bumped by each request: an older answer is dropped.
    @State private var loads = 0
    @State private var width = MacPosterGrid.defaultWidth

    var body: some View {
        let grid = MacPosterGrid(width: width)
        ScrollView {
            MacPageTitle(title: Text(verbatim: person.name), sideInset: grid.sideInset)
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
                    LazyVGrid(columns: grid.columns, alignment: .leading, spacing: MacPosterGrid.rowSpacing) {
                        ForEach(titles, id: \.id) { media in
                            if let movie = media as? Movie {
                                MacPosterLink(item: movie, size: grid.cellSize)
                            } else if let show = media as? Show {
                                MacPosterLink(item: show, size: grid.cellSize)
                            }
                        }
                    }
                    .padding(.horizontal, grid.sideInset)
                    .padding(.top, 14)
                    .padding(.bottom, 28)
                    .macGridKeysSection(ids: titles.map(\.id), columns: grid.columnCount) { id in
                        titles.first { $0.id == id }
                    }
                }
            } else {
                ProgressView().controlSize(.small).padding(.top, 60)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .macGridWidth($width)
        .modifier(MacGridKeyboard())
        .macPageBackground()
        .navigationTitle(Text(verbatim: person.name))
        .modifier(MacNoBarTitle())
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
