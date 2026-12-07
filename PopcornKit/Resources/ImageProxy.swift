import Foundation

/// The address a source's image is kept at.
///
/// YTS's images are on a host that moves (`yts.mx`, `yts.bz`, `yts.gg`, then
/// `yts.pw` in December 2026, whatever the API host) and that French ISPs do
/// not resolve. They used to go through the public resizing proxy
/// `images.weserv.nl`, which has refused every YTS host since then
/// ("Domain or TLD blocked by policy"). A YTS image is now kept as listed,
/// and the image loader asks metahub's picture of the same title (by IMDb id,
/// registered in `ArtworkAlternates`) first, the YTS address last, for the
/// networks that reach it (`ArtworkURL.sources`).
public enum ImageProxy {

    /// A YTS image host: `yts.<tld>` or a host under it (`img.yts.pw`).
    public static func isYTSHost(_ host: String) -> Bool {
        let labels = host.lowercased().split(separator: ".")
        return labels.count >= 2 && labels[labels.count - 2] == "yts"
    }

    /// The YTS image a URL shows: the URL itself on a YTS host, or the address
    /// inside an `images.weserv.nl` / `wsrv.nl` URL an older version wrapped
    /// (kept in a watch list, a download, Continue Watching…). Nil for any
    /// other address.
    public static func ytsImage(_ url: URL) -> URL? {
        guard let host = url.host?.lowercased() else { return nil }
        if isYTSHost(host) { return url }
        guard host == "images.weserv.nl" || host == "wsrv.nl",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let inner = items.first(where: { $0.name == "url" })?.value, !inner.isEmpty else { return nil }
        // weserv also takes an address without its scheme.
        let address = inner.contains("://") ? inner : "https://" + inner
        guard let unwrapped = URL(string: address), let innerHost = unwrapped.host, isYTSHost(innerHost) else { return nil }
        return unwrapped
    }

    /// `rawURL` as the models keep it: a YTS image as listed (unwrapped when
    /// an older version proxied it), any other address unchanged.
    public static func proxied(_ rawURL: String?) -> String? {
        guard let raw = rawURL, !raw.isEmpty, let url = URL(string: raw),
              let yts = ytsImage(url) else { return rawURL }
        return yts.absoluteString
    }
}
