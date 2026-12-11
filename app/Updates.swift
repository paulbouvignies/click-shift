// Looks for a newer version on GitHub, at launch and then once a day.
// This is the only network request of the app. It sends nothing about the user or the ride.
import Foundation

struct Release: Decodable, Equatable {
    let tag: String
    let page: URL

    enum CodingKeys: String, CodingKey {
        case tag = "tag_name"
        case page = "html_url"
    }

    var version: String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }

    /// 1.10.0 is newer than 1.9.2. Anything that is not MAJOR.MINOR.PATCH is never newer.
    func isNewer(than current: String) -> Bool {
        func numbers(_ version: String) -> [Int]? {
            let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            return parts.count == 3 && parts.allSatisfy { $0 != nil && $0! >= 0 } ? parts.map { $0! } : nil
        }
        guard let new = numbers(version), let old = numbers(current) else { return false }
        return old.lexicographicallyPrecedes(new)
    }

    /// The page is opened in the browser: accept only the releases of this project.
    var isTrusted: Bool { page.absoluteString.hasPrefix(Updates.releases.absoluteString + "/") }
}

final class Updates {
    static let releases = URL(string: "https://github.com/paulbouvignies/click-shift/releases")!
    static let latest = URL(string: "https://api.github.com/repos/paulbouvignies/click-shift/releases/latest")!

    private(set) var available: Release?
    var onAvailable: ((Release) -> Void)?
    private let source: URL, current: String
    private let session = URLSession(configuration: .ephemeral)  // no cookies, nothing kept on disk
    private var timer: Timer?

    init(source: URL = Updates.latest, current: String = App.version) {
        self.source = source
        self.current = current
    }

    /// Off with: defaults write local.click-shift checkUpdates -bool NO
    func start() {
        if UserDefaults.standard.object(forKey: "checkUpdates") as? Bool == false { return }
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in self?.check() }
    }

    func check() {
        var request = URLRequest(url: source, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { [weak self] data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let release = data.flatMap { try? JSONDecoder().decode(Release.self, from: $0) }
            DispatchQueue.main.async {
                guard let self else { return }
                guard status == 200, let release else {  // offline, or no release yet (404): try again tomorrow
                    return Log.write("updates: no answer (\(error?.localizedDescription ?? "status \(status)"))")
                }
                Log.write("updates: latest is \(release.version)")
                guard release.isTrusted, release.isNewer(than: self.current), release != self.available else { return }
                self.available = release
                self.onAvailable?(release)
            }
        }.resume()
    }
}
