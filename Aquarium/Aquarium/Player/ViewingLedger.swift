//  What the server has been told about the viewing in this player.
//
//  Jellyfin counts a play for every start report and ends the viewing at a
//  stopped one, so each viewing gets exactly one of each. A stream reopened
//  inside it — another quality, another track, a recovery, an Auto move, one
//  that failed and was tried again — reports progress. And every way out of
//  it — the player closing, the next episode, another title opened over it,
//  a hand-over to a download — goes through `close`, which says yes once.
//  Before this, a reopen that failed sent a stopped report while the viewing
//  went on, and the paths out each sent their own: one start and four stops
//  for one film (2026-12-11).

struct ViewingLedger: Equatable {
    /// The title the open viewing is of, or nil with none open.
    private(set) var openItemId: String?

    enum Report: Equatable { case start, progress }

    var isOpen: Bool { openItemId != nil }

    /// Whether a stream of `itemId` would carry on the open viewing.
    func continues(_ itemId: String) -> Bool { openItemId == itemId }

    /// A stream has opened on `itemId`: what the server is to be told.
    mutating func streamOpened(itemId: String, continuesViewing: Bool) -> Report {
        if continuesViewing, openItemId == itemId { return .progress }
        openItemId = itemId
        return .start
    }

    /// The viewing ends. True the first time after a start — send the stopped
    /// report — and false every time after, until the next start.
    mutating func close() -> Bool {
        defer { openItemId = nil }
        return openItemId != nil
    }
}
