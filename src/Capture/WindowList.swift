import AppKit

/// A window on screen at the moment the overlay opened.
struct WindowInfo {
    let id: CGWindowID
    /// AppKit global frame in points.
    let frame: CGRect
    let ownerName: String
}

enum WindowList {
    /// On-screen windows, front to back, that make sense to snip in Window mode.
    static func snapshot() -> [WindowInfo] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]] else { return [] }
        let primaryHeight = Geometry.primaryHeight
        let ignoredOwners: Set<String> = ["Window Server", "Dock", "Control Center", "SystemUIServer",
                                          "Notification Center", "Spotlight", "WindowManager"]
        var out: [WindowInfo] = []
        for w in raw {
            guard let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                  let qb = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            let alpha = w[kCGWindowAlpha as String] as? Double ?? 1
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            if pid == ownPID { continue }
            // Normal, floating and modal-panel layers only (no menu bar, Dock, wallpaper, cursor…).
            guard layer == 0 || layer == 3 || layer == 8 else { continue }
            guard alpha > 0.05, qb.width >= 40, qb.height >= 30 else { continue }
            if ignoredOwners.contains(owner) { continue }
            out.append(WindowInfo(id: id,
                                  frame: Geometry.appKitRect(fromQuartz: qb, primaryHeight: primaryHeight),
                                  ownerName: owner))
        }
        return out
    }
}
