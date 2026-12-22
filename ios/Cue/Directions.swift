import UIKit

/// The app that shows the way. iOS has a default for this in only some countries, and no way to
/// read it, so it is asked once, where there is more than one to pick from.
enum MapApp: String, CaseIterable, Identifiable {
    case apple, google, waze

    /// Where the choice is kept.
    static let key = "maps"

    var id: Self { self }

    var name: String {
        switch self {
        case .apple: "Apple Maps"
        case .google: "Google Maps"
        case .waze: "Waze"
        }
    }

    /// The schemes are named in Info.plist too, or the system won’t say whether they are there.
    @MainActor static var installed: [MapApp] {
        allCases.filter { app in
            switch app {
            case .apple: true
            case .google: UIApplication.shared.canOpenURL(URL(string: "comgooglemaps://")!)
            case .waze: UIApplication.shared.canOpenURL(URL(string: "waze://")!)
            }
        }
    }

    /// The one that was picked, or the only one there is. Nothing when it has to be asked.
    @MainActor static func chosen(_ saved: String) -> MapApp? {
        let apps = installed
        return apps.first { $0.rawValue == saved } ?? (apps.count == 1 ? apps[0] : nil)
    }

    func directions(to place: String) -> URL? {
        let parts: (base: String, items: [URLQueryItem]) = switch self {
        case .apple: ("https://maps.apple.com/", [URLQueryItem(name: "daddr", value: place)])
        case .google: ("comgooglemaps://", [URLQueryItem(name: "daddr", value: place)])
        case .waze: ("waze://", [URLQueryItem(name: "q", value: place), URLQueryItem(name: "navigate", value: "yes")])
        }
        var link = URLComponents(string: parts.base)
        link?.queryItems = parts.items
        return link?.url
    }
}
