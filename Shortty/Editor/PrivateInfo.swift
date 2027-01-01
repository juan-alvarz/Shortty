import Foundation

/// What Blur Private Info hides in a line of text: emails, phone numbers, card numbers and API keys. Pure.
/// It leans toward hiding: a number that only looks like a phone or a card is hidden too.
nonisolated enum PrivateInfo {
    private static let detector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType([.link, .phoneNumber]).rawValue)
    private static let patterns = [
        #"[\w.+%-]+@[\w-]*(?:…|\.\.)"#, // an email cut short by the app that shows it
        #"(?<!\d)(?:\d{4}[ -]?\d{4}[ -]?\d{4}[ -]?\d{4}|\d{4}[ -]?\d{6}[ -]?\d{5})(?!\d)"#, // cards: 4-4-4-4, or 4-6-5 (Amex)
        // Keys by how they start: sk-, pk- and rk- · GitHub, GitLab, Slack · AWS · Google · JWT.
        #"\b(?:[spr]k[-_][\w-]{16,}|(?:gh[a-z]|github_pat|glpat|xox[a-z])[-_][\w-]{10,}|AKIA[A-Z0-9]{12,}|AIza[\w-]{20,}|eyJ[\w-]{10,}[\w.-]*)"#,
        // Any other key: a long run of letters and digits mixed, or a long value after "key", "token" or "secret".
        #"(?<![A-Za-z0-9])(?=[A-Za-z0-9]*[A-Za-z])(?=[A-Za-z]*\d[A-Za-z]*\d)[A-Za-z0-9]{20,}"#,
        #"(?i)(?<=(?:key|token|secret)["']?\s{0,2}[:=]\s{0,2}["']?)(?=\S*\d)[\w+/=.-]{16,}"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    /// Where it is in `line`, left to right; touching finds count as one.
    static func ranges(in line: String) -> [Range<String.Index>] {
        let whole = NSRange(line.startIndex..., in: line)
        let emailsAndPhones = detector.matches(in: line, range: whole).filter { $0.resultType == .phoneNumber || $0.url?.scheme == "mailto" }
        var hidden = IndexSet()
        for match in emailsAndPhones + patterns.flatMap({ $0.matches(in: line, range: whole) }) { hidden.insert(integersIn: Range(match.range)!) }
        return hidden.rangeView.compactMap { Range(NSRange($0), in: line) }
    }
}
