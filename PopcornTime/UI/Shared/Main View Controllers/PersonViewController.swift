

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
    }
    
    override func load(page: Int) {
        guard !collectionViewController.isLoading else { return }
        collectionViewController.isLoading = true
        let group = DispatchGroup()
        
        let completion: ([AnyHashable], NSError?) -> Void = { [unowned self] (data, error) in
            self.collectionViewController.dataSources[0] += data
            self.collectionViewController.dataSources[0].unique()
            self.collectionViewController.error = error
            group.leave()
        }
        
        group.enter()
        // A kids profile: the titles rated for it.
        let restriction = ContentRestriction.current
        TraktManager.shared.getMediaCredits(forPersonWithId: currentItem.imdbId, mediaType: Show.self) { results, error in
            guard let restriction else { return completion(results, error) }
            restriction.admit(results) { completion($0, error) }
        }

        group.enter()
        TraktManager.shared.getMediaCredits(forPersonWithId: currentItem.imdbId, mediaType: Movie.self) { results, error in
            guard let restriction else { return completion(results, error) }
            restriction.admit(results) { completion($0, error) }
        }
        
        group.notify(queue: .main) { [unowned self] in
            self.collectionViewController.isLoading = false
            self.collectionView?.reloadData()
        }
    }
    
    override func collectionView(isEmptyForUnknownReason collectionView: UICollectionView) {
        collectionViewController.showMessage(title: "No results".localized,
                                             body: .localizedStringWithFormat("We didn't turn anything up for %@. Try something else.".localized, currentItem.name.quotedForDisplay()))
    }
}
