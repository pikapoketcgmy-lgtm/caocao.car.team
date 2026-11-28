#if DEBUG
import Foundation

/// Test builds only. Lets the automatic test look inside the web page and the app, through small files in a
/// folder the test names when it starts the app. None of this is in the app that drivers install.
enum TestHook {
    private static let folder: String? = {
        guard let d = ProcessInfo.processInfo.environment["CAOCAO_TEST_DIR"], !d.isEmpty else { return nil }
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true, attributes: nil)
        return d
    }()
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
    private static var timer: Timer?
    private static var page: ((String, @escaping (String) -> Void) -> Void)?
    private static var app: ((String) -> String)?

    /// `page` runs a piece of JavaScript in the web page; `app` answers a question about the app itself.
    static func start(page: @escaping (String, @escaping (String) -> Void) -> Void, app: @escaping (String) -> String) {
        guard folder != nil else { return }
        TestHook.page = page
        TestHook.app = app
        record("test hook ready")
        let t = Timer(timeInterval: 0.25, repeats: true) { _ in
            TestHook.look()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Keeps a copy of the app's notes where the test can read them.
    static func record(_ text: String) {
        guard let d = folder, let data = (stamp.string(from: Date()) + " " + text + "\n").data(using: .utf8) else { return }
        let path = d + "/log.txt"
        if let file = FileHandle(forWritingAtPath: path) {
            file.seekToEndOfFile()
            file.write(data)
            file.closeFile()
        } else {
            FileManager.default.createFile(atPath: path, contents: data, attributes: nil)
        }
    }

    /// A question from the test is a file with three parts: a number, "page" or "app", and what to run or ask.
    private static func look() {
        guard let d = folder else { return }
        let path = d + "/cmd.txt"
        guard let data = FileManager.default.contents(atPath: path) else { return }
        try? FileManager.default.removeItem(atPath: path)
        guard let text = String(data: data, encoding: .utf8) else { return }
        let parts = text.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false).map { String($0) }
        guard parts.count == 3, !parts[0].isEmpty, parts[0].allSatisfy({ $0.isNumber }) else { return }
        let id = parts[0], kind = parts[1], what = parts[2]
        if kind == "app" {
            answer(id, app?(what) ?? "NO APP")
        } else if kind == "page", let run = page {
            run(what) { result in
                answer(id, result)
            }
        } else {
            answer(id, "CANNOT ANSWER")
        }
    }

    private static func answer(_ id: String, _ text: String) {
        guard let d = folder else { return }
        let draft = d + "/out-" + id + ".tmp", ready = d + "/out-" + id + ".txt"
        try? text.write(toFile: draft, atomically: false, encoding: .utf8)
        try? FileManager.default.moveItem(atPath: draft, toPath: ready)
    }
}
#endif
