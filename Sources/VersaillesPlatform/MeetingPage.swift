import Foundation

/// The page of a meeting, by the title of its tab or window: all that a browser shows of one whose microphone is closed, when it does not
/// say whether the page is connected to somebody.
public enum MeetingPage {
    /// What the title has between its separators, whole: "How to zoom in Excel - YouTube" is a video.
    private static let names: Set<String> = [
        "meet", "google meet", "microsoft teams", "teams", "zoom", "zoom meeting", "reunião zoom", "reunião do zoom", "zoom workplace",
        "webex", "cisco webex", "webex meetings", "jitsi meet", "whereby", "gotomeeting", "goto meeting", "discord", "slack", "skype",
        "whatsapp", "messenger", "telegram web",
    ]
    private static let separators: Set<Character> = ["|", "–", "—", ":", "•", "·"]

    /// "Meet - abc-defg-hij", "(3) Discord | #geral", "Reunião da equipe - Zoom": the name is a part by itself, with the counter of messages or not.
    /// A page of YouTube is a video, whatever it is about.
    public static func isTitled(_ title: String) -> Bool {
        let parts = title.lowercased().replacingOccurrences(of: " - ", with: "|").split(whereSeparator: separators.contains).map { part in
            var part = part[...]
            if let counter = part.firstIndex(of: ")"), part.drop(while: \.isWhitespace).first == "(" { part = part[part.index(after: counter)...] }
            return part.trimmingCharacters(in: .alphanumerics.inverted)
        }
        return !parts.contains("youtube") && parts.contains(where: names.contains)
    }
}
