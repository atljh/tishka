import Foundation

extension Island {
    /// Session tiles across restarts: what finished while Tishka was closed still waits for you.
    /// On disk: ids, project and agent names, titles, states, badges and times of the coding
    /// sessions. No activity lines, no questions, no cards, no chat, nothing of his own hands.
    enum StateFile {
        static let atMostEvery: TimeInterval = 2
        /// Sixteen sessions take a few kilobytes. Anything much larger is not ours.
        static let maxBytes = 1 << 20

        struct Saved: Codable, Equatable {
            var id: String
            var agent: String?
            var project: String?
            var title: String?
            var app: String?
            var state: Session.State
            var badge: Badge?
            /// Seconds since 1970.
            var turnSince: Double
            var last: Double
            var unseen: Bool
        }

        private struct File: Codable {
            var version = 1
            var sessions: [Saved]
        }

        /// What of `sessions` is worth keeping. A question does not survive a restart: a session
        /// that waits is kept as done. A dismissed tile is not kept at all, and neither are his
        /// own hands: whatever they were doing ended with the app.
        static func saved(_ sessions: [Session]) -> [Saved] {
            sessions.filter { !$0.hidden && !$0.isHands }.map {
                // `last` to the minute: expiry needs no more, and a session at work then costs one
                // write a minute instead of one every two seconds.
                Saved(id: $0.id, agent: $0.agent, project: $0.project, title: $0.title, app: $0.app,
                      state: $0.state == .waiting ? .done : $0.state, badge: $0.badge,
                      turnSince: $0.turnSince.timeIntervalSince1970,
                      last: ($0.last.timeIntervalSince1970 / 60).rounded(.down) * 60, unseen: $0.unseen)
            }
        }

        /// The sessions in `file`, and what the file held (to notice that it needs rewriting).
        /// A missing, unreadable or foreign file is no sessions. Those that have expired since go
        /// with the island's first look at the clock, like any other.
        static func load(_ file: URL, now: Date) -> (sessions: [Session], onDisk: [Saved]) {
            guard let handle = try? FileHandle(forReadingFrom: file) else { return ([], []) }   // nothing kept yet
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: maxBytes + 1), data.count <= maxBytes,
                  let decoded = try? JSONDecoder().decode(File.self, from: data), decoded.version == 1 else {
                Log.info("island: the state file is not one of ours, starting without it")
                return ([], [])
            }
            var sessions: [Session] = []
            for saved in decoded.sessions.suffix(Sessions.cap) {
                guard let session = session(saved, now: now) else { continue }
                sessions.removeAll { $0.id == session.id }   // named twice: the later word counts
                sessions.append(session)
            }
            return (sessions, decoded.sessions)
        }

        /// A record from disk is checked like anything else that comes from outside.
        private static func session(_ saved: Saved, now: Date) -> Session? {
            guard !saved.id.isEmpty, saved.id.utf8.count <= 256, saved.id != SessionID.ambient, saved.id != SessionID.hands,
                  saved.last.isFinite, saved.turnSince.isFinite else { return nil }
            let last = min(Date(timeIntervalSince1970: saved.last), now)   // a clock that ran ahead must not keep it for ever
            var session = Session(id: saved.id, turnSince: min(Date(timeIntervalSince1970: saved.turnSince), last), last: last)
            session.agent = Text.clamp(saved.agent, Text.title)
            session.project = Text.clamp(saved.project, Text.title)
            session.title = Text.clamp(saved.title, Text.title)
            session.app = Text.clamp(saved.app, 200)
            session.state = saved.state == .waiting ? .done : saved.state
            session.unseen = saved.unseen
            if var badge = saved.badge {
                badge.text = Text.clamp(badge.text, Text.line) ?? ""
                badge.url = Text.webLink(badge.url)
                session.badge = badge
            }
            return session
        }

        // MARK: Writing

        /// Writes happen here, one after the other, off the main actor.
        static let queue = DispatchQueue(label: "tishka.island.state", qos: .utility)
        /// Say that saving fails once, not every two seconds. Touched only on `queue`.
        nonisolated(unsafe) private static var failing = false

        /// The whole file or nothing, and the user's alone.
        // ponytail: not synced, and 0600 only once it is in place (the 0700 directory covers the moment
        // before). A power cut may cost the tiles; open(2) with the mode, and fsync, if they ever hold more.
        static func save(_ saved: [Saved], to file: URL) {
            guard let data = try? JSONEncoder().encode(File(sessions: saved)) else { return }
            queue.async {
                do {
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])
                    try data.write(to: file, options: .atomic)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                    failing = false
                } catch {
                    if !failing { Log.error("island: could not save the state file: \(error.localizedDescription)") }
                    failing = true
                }
            }
        }
    }
}
