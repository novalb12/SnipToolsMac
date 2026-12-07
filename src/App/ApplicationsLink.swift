import Foundation

/// What is at a path, without following a link.
enum PathEntry: Equatable {
    case nothing
    case link(to: String)
    case other   // a real file or folder
}

/// Homebrew keeps SnipToolsMac in its own folder, so when it runs from there it puts a link to itself in
/// Applications. The link goes through Homebrew's `opt` folder, which always points at the newest
/// version, so it keeps working after `brew upgrade`.
@MainActor
enum ApplicationsLink {
    static let path = "/Applications/SnipToolsMac.app"

    static func update(for app: String = Bundle.main.bundleURL.resolvingSymlinksInPath().path) {
        // ".../Cellar/sniptoolsmac/<version>/SnipToolsMac.app" becomes ".../opt/sniptoolsmac/SnipToolsMac.app"
        guard let version = app.range(of: "/Cellar/sniptoolsmac/[^/]+/", options: .regularExpression) else { return }
        let destination = app.replacingCharacters(in: version, with: "/opt/sniptoolsmac/")
        let current = Outside.entry(path)
        // A copy from ./install.sh stays, and so does a link that's already right.
        guard current != .other, current != .link(to: destination) else { return }
        do {
            try Outside.makeLink(path, destination)
            Log.info("put a link to SnipToolsMac in Applications")
        } catch {
            Log.error("putting SnipToolsMac in Applications failed: \(error)")
        }
    }
}
