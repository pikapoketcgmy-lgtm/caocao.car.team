import Foundation
import os

/// The app's notes about what it is doing, readable in the iPhone's system log.
/// Nothing private goes in here: no login, and no positions.
enum Log {
    private static let system = Logger(subsystem: "io.github.pikapoketcgmy.caocaodriver", category: "app")

    static func note(_ text: String) {
        system.notice("\(text, privacy: .public)")
        #if DEBUG
        TestHook.record(text)
        #endif
    }
}
