import Foundation

/// A sentence that asks for a move at the chessboard on the screen and for nothing else. It takes one look, and no model has
/// to work out what is meant.
enum ChessRequest: Equatable {
    case show, play

    /// - Parameter sure: only what can mean nothing else. "What's the best move?" may be about a job as well: the chat knows.
    init?(_ text: String, sure: Bool = false) {
        let text = MacCommand.asked(text)
        if Self.plays.matches(text) { self = .play } else if Self.shows.matches(text) { self = .show } else if sure { return nil }
        else if Self.mayPlay.matches(text) { self = .play } else if Self.mayShow.matches(text) { self = .show } else { return nil }
    }

    /// Whether it says whose move is meant. Only who reads it knows what to make of that.
    static func namesSide(_ text: String) -> Bool { sides.matches(text) }
    private static let sides = HandsPattern(#"\b(?:white|black|бел(?:ы[ехм]|ыми)|ч[её]рн(?:ы[ехм]|ыми))\b"#)

    /// What may stand behind it.
    private static let tail = #"(?:,?\s+(?:here|now|please|in chess|with an? arrow|(?:on|in) (?:the|this|my) (?:chess ?)?(?:board|screen|position|game)|for (?:me|white|black)"#
        + #"|тут|здесь|сейчас|теперь|пожалуйста|стрелк(?:ой|ами)|стрелочк(?:ой|ами)|в шахматах|(?:на|в) (?:этой )?(?:шахматной )?(?:доске|партии|позиции|игре)|на экране|(?:on|at|на|в) (?:сайте )?(?:chess\.com|lichess(?:\.org)?)"#
        + #"|(?:за|для|у) (?:меня|белых|ч[её]рных)))*\s*[.!?]*$"#
    private static let shows = HandsPattern(
        #"^(?:(?:show|find)\s+(?:me\s+)?(?:the\s+|my\s+)?(?:best|strongest)\s+(?:chess\s+)?moves?|what(?:['’]s| is)\s+(?:the\s+|my\s+)?best\s+chess\s+move"#
            + #"|(?:(?:покажи|подскажи|найди|скажи|дай|нарисуй)(?:те)?,?\s+(?:мне,?\s+)?(?:стрел(?:к|очк)(?:ой|ами)\s+)?)?(?:как(?:ой|ие)\s+(?:(?:тут|здесь|сейчас|у меня)\s+)?)?(?:самы[йе]\s+)?(?:наи)?лучш(?:ий\s+ход|ие\s+ходы)"#
            + #"|(?:(?:покажи|подскажи|скажи)(?:те)?,?\s+(?:мне,?\s+)?)?какой\s+ход\s+(?:(?:тут|здесь|сейчас|самый)\s+)*лучш(?:е|ий)"#
            + #"|(?:покажи|подскажи)(?:те)?\s+(?:мне\s+)?ход"#
            + #"|(?:(?:под)?скажи(?:те)?,?\s+)?(?:(?:чем|куда)\s+(?:(?:мне|лучше|тут|здесь|сейчас)\s+)*ходить|чем\s+(?:(?:мне|лучше|тут|здесь|сейчас)\s+)*(?:пойти|сходить|походить)))"# + tail)
    private static let plays = HandsPattern(
        #"^(?:(?:make|play)\s+(?:the|my)\s+(?:next\s+)?best\s+(?:chess\s+)?move|(?:make|play)\s+(?:a|the|my|one)\s+(?:next\s+)?(?:chess\s+)?move\s+for\s+me"#
            + #"|(?:сделай|сыграй)(?:те)?\s+(?:за меня\s+)?(?:(?:этот|один|следующий|самый|лучший|мой)\s+)*ход|(?:с|по)?ходи(?:те)?\s+за\s+(?:меня|белых|ч[её]рных))"# + tail)
    private static let mayShow = HandsPattern(#"^(?:(?:tell|give)\s+me\s+|what(?:['’]s| is)\s+)?(?:the\s+|my\s+)?best\s+moves?"# + tail)
    private static let mayPlay = HandsPattern(#"^(?:make|play)\s+(?:a|the|my|one)\s+(?:next\s+)?(?:chess\s+)?move"# + tail)
}
