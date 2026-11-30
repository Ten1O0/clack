import Foundation

enum URLCommand: Equatable {
    case on, off, toggle, profile(String), volume(Double)

    static func parse(_ url: URL) -> Self? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "clack",
              let action = components.host?.lowercased(),
              components.user == nil, components.password == nil, components.port == nil,
              components.query == nil, components.fragment == nil else { return nil }

        let path = components.path
        if path.isEmpty {
            switch action {
            case "on": return .on
            case "off": return .off
            case "toggle": return .toggle
            default: return nil
            }
        }

        guard path.hasPrefix("/") else { return nil }
        let argument = path.dropFirst()
        guard !argument.contains("/") else { return nil }

        switch action {
        case "profile":
            let id = String(argument)
            return PackCatalog.info(id) == nil ? nil : .profile(id)
        case "volume":
            guard let percent = Double(argument), percent.isFinite else { return nil }
            return .volume(min(max(percent, 0), 100) / 100)
        default:
            return nil
        }
    }
}
