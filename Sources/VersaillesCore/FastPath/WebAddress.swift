import Foundation

/// The web address an "open" request names ("example.com", "https://example.com/a"), or nothing.
///
/// Only http and https ever come out, and only for a host that is a domain: dot-separated letters, digits and
/// hyphens ending in a valid top-level domain, with no user name or password in front ("paypal.com@evil.com"
/// is not paypal.com). Without the word "site", a file name must not pass for an address ("notas.md",
/// "script.py", "relatorio.zip"), so the top-level domains that are also common file extensions count only
/// when "site" was said or the scheme was written.
enum WebAddress {
    /// The URL to open for one word of the request, or nil.
    static func url(from word: String, saidSite: Bool) -> URL? {
        let lowered = word.lowercased()
        let explicit = lowered.hasPrefix("https://") || lowered.hasPrefix("http://")
        guard var components = URLComponents(string: explicit ? word : "https://" + word),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              components.user == nil, components.password == nil,
              let host = components.host?.lowercased(),
              isDomain(host, allowFileLike: saidSite || explicit) else { return nil }
        // Host names are not case sensitive; the address is opened the way browsers write it.
        components.host = host
        components.scheme = scheme
        return components.url
    }

    /// The URL for a bare host ("example.com"), as the grammar reads it when only normalized words are left.
    static func url(host: String, saidSite: Bool) -> URL? {
        url(from: host, saidSite: saidSite)
    }

    /// An https URL for an address spoken aloud ("example ponto com", "github ponto com barra versailles",
    /// "mercado livre ponto com ponto br") or written as a domain ("example.com", "example.com barra docs").
    ///
    /// Strictly https and domain-only: explicit http, other schemes, userinfo, ports, localhost, and IP addresses
    /// return nil so they keep going through the existing paths.
    static func spokenURL(words: [String], original: String? = nil, saidSite: Bool = false) -> URL? {
        guard !words.isEmpty else { return nil }
        let parts = words.split(omittingEmptySubsequences: false, whereSeparator: slashWords.contains).map(Array.init)
        guard let hostWords = parts.first, !hostWords.isEmpty else { return nil }
        let pathParts = Array(parts.dropFirst())

        let trimmed = original?.trimmingCharacters(in: CharacterSet(charactersIn: ",;!?").union(.whitespacesAndNewlines))
        let originalTokens = trimmed.map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
        let rawHostParts = originalTokens?.prefix { !slashWords.contains(TextNormalizer.normalize(String($0))) }

        let host: String
        var basePath: String?
        if let dotIndex = hostWords.firstIndex(where: { $0 == "ponto" || $0 == "dot" }) {
            guard dotIndex >= 1, dotIndex <= 5,
                  !hostWords.contains(where: spokenForbiddenWords.contains),
                  !containsAdjacent(hostWords, "dois", "pontos") else { return nil }
            if let rawHostParts, rawHostParts.joined().contains(where: ":@?#/\\".contains) { return nil }
            let nameWords = Array(hostWords[..<dotIndex])
            guard nameWords.allSatisfy({ !$0.isEmpty && $0.allSatisfy(isHostCharacter) }),
                  !nameWords.allSatisfy({ $0.allSatisfy(\.isNumber) }),
                  !nameWords.contains(where: gluedOrderWords.contains) else { return nil }
            let label = nameWords.joined()
            guard !label.hasPrefix("-"), !label.hasSuffix("-") else { return nil }
            let tail = Array(hostWords[(dotIndex + 1)...])
            guard let tld = spokenTLDs.first(where: { $0.words == tail })?.tld else { return nil }
            host = label + "." + tld
            guard isDomain(host, allowFileLike: false) else { return nil }
        } else {
            guard let rawHostParts, rawHostParts.count == 1 else { return nil }
            let candidate = rawHostParts[0].trimmingCharacters(in: CharacterSet(charactersIn: ".,;!?")).lowercased()
            guard candidate.contains("."), !candidate.contains(where: ":@?#\\".contains),
                  !candidate.contains("/") || pathParts.isEmpty,
                  let parsed = url(from: candidate, saidSite: saidSite),
                  let components = URLComponents(url: parsed, resolvingAgainstBaseURL: false),
                  components.scheme == "https", components.user == nil, components.password == nil, components.port == nil,
                  let parsedHost = components.host, parsedHost != "localhost",
                  !parsedHost.split(separator: ".").allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return nil }
            host = parsedHost
            if !components.percentEncodedPath.isEmpty { basePath = components.percentEncodedPath }
        }

        var encodedPath: [String] = []
        if !pathParts.isEmpty {
            let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))
            for segmentWords in pathParts {
                guard !segmentWords.isEmpty, segmentWords.count <= 2 else { return nil }
                let segment = segmentWords.joined(separator: "-")
                guard segment != ".", segment != "..", !segment.contains(where: "@:?#/\\".contains),
                      let encoded = segment.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
                encodedPath.append(encoded)
            }
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        if !encodedPath.isEmpty {
            components.percentEncodedPath = "/" + encodedPath.joined(separator: "/")
        } else if let basePath {
            components.percentEncodedPath = basePath
        }
        guard components.user == nil, components.password == nil, components.port == nil,
              let url = components.url, url.scheme == "https" else { return nil }
        return url
    }

    /// Whether `words` contain a spoken web domain ("edample ponto com", "example dot com"),
    /// so search never sends those words to a search engine.
    static func containsSpokenDomain(_ words: [String]) -> Bool {
        for index in words.indices.dropFirst() where words[index] == "ponto" || words[index] == "dot" {
            let tail = words[(index + 1)...]
            if spokenTLDs.contains(where: { tail.starts(with: $0.words) }) { return true }
        }
        return false
    }

    private static func isHostCharacter(_ char: Character) -> Bool {
        char.isASCII && (char.isLetter || char.isNumber || char == "-")
    }

    private static func containsAdjacent(_ words: [String], _ first: String, _ second: String) -> Bool {
        zip(words, words.dropFirst()).contains { $0 == first && $1 == second }
    }

    private static let slashWords: Set<String> = ["barra", "slash"]
    private static let spokenForbiddenWords: Set<String> = ["arroba", "at", "porta", "port", "localhost", "http", "https"]
    private static let gluedOrderWords: Set<String> = CalledByName.imperatives.union(SearchSites.enterVerbs).union(["depois", "then", "agora"])
    private static let spokenTLDs: [(words: [String], tld: String)] = [
        (["com", "ponto", "br"], "com.br"),
        (["com", "dot", "br"], "com.br"),
        (["gov", "ponto", "br"], "gov.br"),
        (["gov", "dot", "br"], "gov.br"),
        (["com"], "com"),
        (["org"], "org"),
        (["net"], "net"),
        (["br"], "br"),
        (["io"], "io"),
        (["dev"], "dev"),
        (["app"], "app"),
        (["ai"], "ai"),
    ]

    static func isDomain(_ host: String, allowFileLike: Bool) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.count >= 2, host.count <= 253 else { return false }
        for label in labels {
            guard !label.isEmpty, label.count <= 63, !label.hasPrefix("-"), !label.hasSuffix("-"),
                  label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return false }
        }
        guard let tld = labels.last else { return false }
        if fileLike.contains(tld) { return allowFileLike }
        return generic.contains(tld) || countries.contains(tld)
    }

    /// Top-level domains that are also file extensions people open by name.
    private static let fileLike: Set<String> = ["md", "py", "sh", "rs", "pl", "cc", "zip", "mov", "ps", "pm", "so", "ml"]

    private static let generic: Set<String> = [
        "com", "org", "net", "edu", "gov", "mil", "int", "info", "biz", "name", "pro", "aero", "asia", "coop",
        "museum", "travel", "jobs", "mobi", "tel", "cat", "xxx", "post", "app", "dev", "page", "new", "online",
        "site", "tech", "store", "shop", "blog", "cloud", "news", "xyz", "top", "club", "live", "life", "world",
        "today", "space", "website", "fun", "art", "design", "studio", "agency", "email", "digital", "network",
        "solutions", "media", "link", "click", "wiki", "games", "game", "video", "photo", "photos", "social",
        "team", "tools", "works", "zone", "center", "company", "group", "global", "legal", "bank", "money",
    ]

    /// Every two-letter country-code domain (ISO 3166), minus the ones in `fileLike`.
    private static let countries: Set<String> = Set((
        "ac ad ae af ag ai al am ao aq ar as at au aw ax az ba bb bd be bf bg bh bi bj bm bn bo br bs bt bw by bz "
        + "ca cd cf cg ch ci ck cl cm cn co cr cu cv cw cx cy cz de dj dk dm do dz ec ee eg er es et eu fi fj fk "
        + "fm fo fr ga gd ge gf gg gh gi gl gm gn gp gq gr gs gt gu gw gy hk hn hr ht hu id ie il im in io iq ir "
        + "is it je jm jo jp ke kg kh ki km kn kp kr kw ky kz la lb lc li lk lr ls lt lu lv ly ma mc md me mg mh "
        + "mk mm mn mo mp mq mr ms mt mu mv mw mx my mz na nc ne nf ng ni nl no np nr nu nz om pa pe pf pg ph pk "
        + "pn pr pt pw qa re ro ru rw sa sb sc sd se sg si sk sl sm sn sr ss st su sv sx sy sz tc td tf tg th tj "
        + "tk tl tm tn to tr tt tv tw tz ua ug uk us uy uz va vc ve vg vi vn vu wf ws ye yt za zm zw"
    ).split(separator: " ").map(String.init))
}
