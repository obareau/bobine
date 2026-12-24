import Foundation

/// Une station de l'annuaire.
struct Station: Codable, Equatable, Identifiable {
    var id: String, name: String, url: String, place = "", tags = ""
    /// Le nom sans la liste de mots-clés que certaines stations y collent.
    var short: String {
        guard name.count > 36 else { return name }
        for cut in [" - ", " | ", " – ", " || ", ",", " ("] { if let r = name.range(of: cut), name.distance(from: name.startIndex, to: r.lowerBound) > 4 { return String(name[..<r.lowerBound]) } }
        return name
    }
}

/// Radio Browser, annuaire libre.
enum Directory {
    static let genres: [(String, String)] = [("Ambient", "ambient"), ("Drone", "drone"), ("Rock", "rock"), ("Soul", "soul"), ("Électro", "electronic"), ("Reggae", "reggae"), ("Classique", "classical"), ("Voix", "talk"), ("Infos", "news"),
        ("Opéra", "opera"), ("Chants sacrés", "gregorian"), ("Jazz", "jazz"), ("Folk", "folk"), ("Expérimental", "experimental"), ("Techno", "techno"), ("Au hasard", "")]
    static let countries: [(String, String)] = [("Tous pays", ""), ("France", "FR"), ("Belgique", "BE"), ("Suisse", "CH"), ("Canada", "CA"), ("Allemagne", "DE"), ("Royaume-Uni", "GB"),
        ("Italie", "IT"), ("Espagne", "ES"), ("Portugal", "PT"), ("Norvège", "NO"), ("Islande", "IS"), ("Pologne", "PL"), ("Grèce", "GR"), ("Turquie", "TR"), ("Maroc", "MA"), ("Mali", "ML"),
        ("Sénégal", "SN"), ("Égypte", "EG"), ("Iran", "IR"), ("Inde", "IN"), ("Japon", "JP"), ("Corée du Sud", "KR"), ("Mongolie", "MN"), ("Indonésie", "ID"), ("Brésil", "BR"), ("Argentine", "AR"), ("États-Unis", "US"), ("Australie", "AU")]
    static let page = 24
    private static let hosts = ["de1.api.radio-browser.info", "fi1.api.radio-browser.info", "all.api.radio-browser.info"]

    private static func get(_ url: URL, _ done: @escaping (Data?) -> Void) {
        var r = URLRequest(url: url, timeoutInterval: 12); r.setValue("radio-client/1.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r) { d, h, _ in
            done((h as? HTTPURLResponse)?.statusCode == 200 ? d : nil)
        }.resume()
    }

    static func radios(tag: String, country: String, text: String, done: @escaping ([Station]?) -> Void) { radios(tag, country, text, hosts, done) }
    private static func radios(_ tag: String, _ country: String, _ text: String, _ left: [String], _ done: @escaping ([Station]?) -> Void) {
        guard let host = left.first else { done(nil); return }
        var c = URLComponents(string: "https://\(host)/json/stations/search")!
        c.queryItems = [("limit", "120"), ("hidebroken", "true"), ("order", tag.isEmpty && text.isEmpty ? "random" : "clickcount"), ("reverse", "true"),
                        ("tag", tag), ("countrycode", country), ("name", text)].filter { !$0.1.isEmpty }.map { URLQueryItem(name: $0.0, value: $0.1) }
        get(c.url!) { d in
            guard let d, let list = parseRadios(d) else { radios(tag, country, text, Array(left.dropFirst()), done); return }
            done(Array(list.prefix(page)))
        }
    }
    static func parseRadios(_ d: Data) -> [Station]? {
        guard let a = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return nil }
        var seen = Set<String>()
        return a.compactMap { s in
            let codec = (s["codec"] as? String ?? "").uppercased(), url = s["url_resolved"] as? String ?? ""
            let name = (s["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard ["MP3", "AAC", "AAC+"].contains(codec), (s["hls"] as? Int ?? 0) == 0, !url.contains(".m3u"), !url.contains(".pls"),
                  let u = URL(string: url), ["http", "https"].contains(u.scheme ?? ""), !name.isEmpty, seen.insert(name.lowercased()).inserted else { return nil }
            return Station(id: s["stationuuid"] as? String ?? url, name: name, url: url, place: s["country"] as? String ?? "",
                           tags: (s["tags"] as? String ?? "").split(separator: ",").prefix(3).joined(separator: ", "))
        }
    }
}
