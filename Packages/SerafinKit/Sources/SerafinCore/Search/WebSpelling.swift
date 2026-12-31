import Foundation

/// How something is really spelt, for names the library has nothing like, from the titles of Wikipedia's articles in
/// the language it's typed in. Only what was typed is sent, with no account or anything about the user.
enum WebSpelling {
    /// `term` as it was probably meant, or nil when it's right already, nothing is like it or there's no answer.
    static func correction(of term: String) async -> String? {
        guard term.count >= 4, term.count <= 80, NetworkConditions.shared.kind != .offline,
            let url = address(for: term)
        else { return nil }
        guard let (data, response) = try? await OutsideSearch.data(from: url, using: session),
            (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return SearchSuggestions.correction(of: term, from: titles(in: data))
    }

    /// The titles in Wikipedia's answer, without what tells apart articles of one name, such as "(film)".
    static func titles(in data: Data) -> [String] {
        guard let answer = try? JSONSerialization.jsonObject(with: data) as? [Any], answer.count > 1,
            let titles = answer[1] as? [String]
        else { return [] }
        return titles.map { title in
            guard let bracket = title.range(of: " (", options: .backwards), title.hasSuffix(")") else { return title }
            return String(title[..<bracket.lowerBound])
        }
    }

    static func address(for term: String) -> URL? {
        var components = URLComponents(string: "https://\(language(of: term)).wikipedia.org/w/api.php")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "opensearch"), URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "profile", value: "fuzzy"), URLQueryItem(name: "limit", value: "8"),
            // An article's own title, not a misspelling that leads to it.
            URLQueryItem(name: "redirects", value: "resolve"),
            URLQueryItem(name: "search", value: term),
        ]
        return components?.url
    }

    /// The Wikipedia for a script that says which language it is, and otherwise the English one, which has the names of
    /// films and artists from everywhere.
    static func language(of term: String) -> String {
        for scalar in term.unicodeScalars {
            switch scalar.value {
            case 0x0B80...0x0BFF: return "ta"
            case 0x0900...0x097F: return "hi"
            case 0x0C00...0x0C7F: return "te"
            case 0x0D00...0x0D7F: return "ml"
            case 0x0C80...0x0CFF: return "kn"
            case 0x0980...0x09FF: return "bn"
            case 0x0D80...0x0DFF: return "si"
            case 0x3040...0x30FF: return "ja"
            case 0xAC00...0xD7AF: return "ko"
            case 0x0400...0x04FF: return "ru"
            case 0x0370...0x03FF: return "el"
            case 0x0590...0x05FF: return "he"
            case 0x0600...0x06FF: return "ar"
            case 0x0E00...0x0E7F: return "th"
            case 0x4E00...0x9FFF: return "zh"
            default: continue
            }
        }
        return "en"
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": "Fakeflix/1.0", "Accept": "application/json"]
        configuration.timeoutIntervalForRequest = 5
        return URLSession(configuration: configuration)
    }()
}
