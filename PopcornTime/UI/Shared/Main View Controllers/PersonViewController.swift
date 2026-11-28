

import Foundation
import PopcornKit

class PersonViewController: MainViewController {
    
    var currentItem: Person!
    
    // tvOS Exclusive
    
    @IBOutlet var titleLabel: UILabel?
    
    override func viewDidLoad() {
        // Set the title BEFORE super.viewDidLoad so MainViewController's
        // installInBodyHeader (called from super) reads the actor name and
        // displays it in the in-body header rather than the storyboard
        // placeholder text.
        navigationItem.title = currentItem.name

        super.viewDidLoad()

        titleLabel?.text = currentItem.name
        collectionViewController.paginated = false
        // A kids profile: its titles shown as their ratings come.
        ratingsObserver = ContentRatingsObserver { [weak self] in self?.reloadForRatings() }
    }

    private var ratingsObserver: ContentRatingsObserver?
    /// Bumped by each request: an older answer is dropped.
    private var loads = 0
    
    override func load(page: Int) {
        guard !collectionViewController.isLoading else { return }
        collectionViewController.isLoading = true
        loads += 1
        let asked = loads
        // Their movies and shows from TMDB (Trakt, which gave them, refuses
        // the app's key). No answer: the page says TMDB isn't answering and
        // offers Try Again (`retryLoading`), not « No results ».
        DetailExtras.titles(of: currentItem) { [weak self] titles in
            guard let self, asked == self.loads else { return }
            self.collectionViewController.isLoading = false
            guard let titles else {
                return self.collectionViewController.loadFailed(DetailExtras.unansweredError)
            }
            self.collectionViewController.dataSources[0] += titles.compactMap { $0 as? AnyHashable }
            self.collectionViewController.dataSources[0].unique()
            self.collectionView?.reloadData()
        }
    }
    
    /// Ratings learned (a kids profile): the titles asked again, those now
    /// known to be rated for it added in place. Not while a load or an
    /// error is on screen; an unanswered request leaves the page as it is.
    private func reloadForRatings() {
        guard viewIfLoaded?.window != nil, !collectionViewController.isLoading, collectionViewController.error == nil else { return }
        loads += 1
        let asked = loads
        DetailExtras.titles(of: currentItem) { [weak self] titles in
            guard let self, asked == self.loads, let titles else { return }
            var list = titles.compactMap { $0 as? AnyHashable }
            list.unique()
            guard self.collectionViewController.dataSources[0] != list else { return }
            self.collectionViewController.dataSources[0] = list
            self.collectionViewController.reloadDataKeepingFocus()
        }
    }

    override func collectionView(isEmptyForUnknownReason collectionView: UICollectionView) {
        collectionViewController.showMessage(title: "No results".localized,
                                             body: .localizedStringWithFormat("We didn't turn anything up for %@. Try something else.".localized, currentItem.name.quotedForDisplay()))
    }
}
