import Foundation

/// A sentence that asks for a move at the chessboard on the screen and for nothing else. It takes one look, and no model has
/// to work out what is meant.
enum ChessRequest: Equatable {
    case show, play
    /// Not one move, but to the end.
    case playOn

    /// - Parameter sure: only what can mean nothing else. "What's the best move?" may be about a job as well: the chat knows.
    init?(_ text: String, sure: Bool = false) {
        let text = MacCommand.asked(text)
        if Self.playsOn.matches(text) { self = .playOn } else if Self.plays.matches(text) { self = .play } else if Self.shows.matches(text) { self = .show } else if sure, !Self.names.matches(text) { return nil }
        else if Self.mayPlayOn.matches(text) { self = .playOn } else if Self.mayPlay.matches(text) { self = .play } else if Self.mayShow.matches(text) { self = .show } else { return nil }
    }

    /// Whoever names the game can mean nothing else.
    private static let names = HandsPattern(#"\b(?:chess|lichess|шахмат\w*)"#)

    /// Whether it says whose move is meant. Only who reads it knows what to make of that.
    static func namesSide(_ text: String) -> Bool { sides.matches(text) }
    private static let sides = HandsPattern(#"\b(?:white|black|бел(?:ы[ехм]|ыми)|ч[её]рн(?:ы[ехм]|ыми))\b"#)

    /// At a chessboard a few words are enough, if every one of them belongs there: one that does not ("why", "undo", a
    /// bishop, a square, bread) may turn the sentence round, and then the chat has to read it.
    init?(atBoard text: String) {
        let words = NoiseFilter.words(MacCommand.asked(text)).map { $0.replacingOccurrences(of: "ё", with: "е") }, said = Set(words)
        guard 1...14 ~= words.count, said.isSubset(of: Self.vocabulary) else { return nil }
        let move = !said.isDisjoint(with: Self.move)
        // "What move should I play" asks and orders nothing: in English the verb looks the same.
        let orders = said.isDisjoint(with: Self.wonders)
        // «Сыграй партию» is the whole of it, and «сыграй ход в партии» one move.
        let whole = !move && !said.isDisjoint(with: ["сыграй", "сыграйте", "play"]) && !said.isDisjoint(with: ["партию", "игру", "game"])
        if !said.isDisjoint(with: Self.toTheEnd) || orders && whole || orders && (!said.isDisjoint(with: ["solve", "finish"]) || said.isSuperset(of: ["play", "until"])) { self = .playOn }
        else if !said.isDisjoint(with: Self.once) || move && (!said.isDisjoint(with: ["сделай", "делай"]) || orders && !said.isDisjoint(with: ["make", "play"])) { self = .play }
        else if (move || !said.isDisjoint(with: Self.does)) && !said.isDisjoint(with: Self.asks) || !said.isDisjoint(with: Self.hint) { self = .show }
        else { return nil }
    }
    private static func list(_ words: String) -> Set<String> { Set(words.split(whereSeparator: \.isWhitespace).map(String.init)) }
    private static let move = list("ход ходы хода ходов move moves")
    private static let toTheEnd = list("реши решай порешай дореши доиграй выиграй играй")
    private static let wonders = list("what whats which show find tell give should i")
    private static let once = list("сходи походи пойди сыграй сходите походите")
    private static let makes = list("сделай делай make play solve finish")
    private static let does = list("ходить сходить походить пойти идти делать сделать сыграть решить решать do go solution")
    private static let asks = list("какой какие какое как куда чем что покажи показать подскажи подсказать скажи найди найти нарисуй дай помоги лучший лучшие лучше следующий правильный what which show find tell give best next right strongest whats")
    private static let hint = list("подскажи подсказку hint")
    private static let vocabulary = move.union(toTheEnd).union(once).union(makes).union(does).union(asks).union(hint).union(list("""
        ну а и или тишка давай пожалуйста мне меня за я тут здесь сейчас теперь дальше еще раз один одну этот эту это эта здесь сам сама самый самые до конца на в с у моя мой мою
        доске доска экране шахматах шахматы шахматный шахматную партию партии игру игре задачу задачи задача пазл стрелкой стрелочкой стрелками стрелочками его ее следующую сильный нужно надо можно мы нам
        хочу можешь ты будет есть для теста
        a an the my me for this here now please good chess puzzle game board screen it is on with arrow until end to i should you can could yourself of in one test
        """))

    /// Whether it is about a move at chess in any words: the chat puts a request into its own.
    static func isAbout(_ text: String) -> Bool { ChessRequest(text, sure: true) != nil || game.matches(text) && moves.matches(text) }
    private static let game = HandsPattern(#"\b(?:chess|lichess|шахмат\w*)\b"#)
    private static let moves = HandsPattern(#"\b(?:(?:best|strongest|next|good|a|my) (?:chess )?moves?|puzzles?|ход(?:ы|а|ов|ить|и)?|(?:с|по)ходи(?:ть)?|задач[аиу]|пазл\w*)\b"#)

    /// How surely a tab called that has a chessboard, 0 for the most. nil: not at all. "Chessboard" is what a page about one says.
    static func rank(ofTab title: String) -> Int? { sites.matches(title) ? 0 : named.matches(title) ? 1 : nil }
    private static let sites = HandsPattern(#"\b(?:chess\.com|lichess)\b"#)
    private static let named = HandsPattern(#"\b(?:chess|шахматы)\b"#)

    /// What may stand behind it.
    private static let tail = #"(?:,?\s+(?:here|now|please|in chess|with an? arrow|(?:on|in) (?:the|this|my) (?:chess ?)?(?:board|screen|position|game)|for (?:me|white|black|a test)"#
        + #"|тут|здесь|сейчас|теперь|пожалуйста|стрелк(?:ой|ами)|стрелочк(?:ой|ами)|в шахмат(?:ах|ы)|(?:на|в) (?:этой )?(?:шахматной )?(?:доске|партии|позиции|игре)|на экране|(?:on|at|на|в) (?:сайте )?(?:chess\.com|lichess(?:\.org)?)"#
        + #"|(?:за|для|у) (?:меня|белых|ч[её]рных)|для теста))*\s*[.!?]*$"#
    private static let shows = HandsPattern(
        #"^(?:(?:show|find)\s+(?:me\s+)?(?:the\s+|my\s+)?(?:best|strongest)\s+(?:chess\s+)?moves?|what(?:['’]s| is)\s+(?:the\s+|my\s+)?best\s+chess\s+move"#
            + #"|(?:(?:покажи|подскажи|найди|скажи|дай|нарисуй)(?:те)?,?\s+(?:мне,?\s+)?(?:стрел(?:к|очк)(?:ой|ами)\s+)?)?(?:как(?:ой|ие)\s+(?:(?:тут|здесь|сейчас|у меня)\s+)?)?(?:самы[йе]\s+)?(?:наи)?лучш(?:ий\s+ход|ие\s+ходы)"#
            + #"|(?:(?:покажи|подскажи|скажи)(?:те)?,?\s+(?:мне,?\s+)?)?какой\s+ход\s+(?:(?:тут|здесь|сейчас|самый)\s+)*лучш(?:е|ий)"#
            + #"|(?:покажи|подскажи)(?:те)?\s+(?:мне\s+)?ход"#
            + #"|(?:(?:под)?скажи(?:те)?,?\s+)?(?:(?:чем|куда)\s+(?:(?:мне|лучше|тут|здесь|сейчас)\s+)*ходить|чем\s+(?:(?:мне|лучше|тут|здесь|сейчас)\s+)*(?:пойти|сходить|походить)))"# + tail)
    private static let plays = HandsPattern(
        #"^(?:(?:make|play)\s+(?:the|my)\s+(?:next\s+)?best\s+(?:chess\s+)?move|(?:make|play)\s+(?:a|the|my|one)\s+(?:next\s+)?(?:chess\s+)?move\s+for\s+me"#
            + #"|(?:сделай|сыграй)(?:те)?\s+(?:за меня\s+)?(?:(?:этот|один|следующий|самый|лучший|мой)\s+)*ход|(?:с|по)ходи(?:те)?\s+за\s+(?:меня|белых|ч[её]рных))"# + tail)
    private static let playsOn = HandsPattern(
        #"^(?:ходи(?:те)?(?:\s+(?:сам|дальше|до конца|за (?:меня|белых|ч[её]рных)))+(?:\s+и\s+(?:решай|играй|выиграй)(?:\s+(?:сам|дальше|до конца))*)?|(?:играй|доиграй|сыграй|поиграй)(?:те)?\s+(?:сам\s+)?(?:дальше\s+)?(?:(?:в\s+шахматы|партию|игру)\s+)?за\s+меня(?:\s+(?:партию|игру))?"#
            + #"|(?:реши|доиграй)(?:те)?\s+(?:(?:за меня|сам|эту|этот)\s+)*(?:шахматную\s+(?:задачу|партию)|шахматный\s+(?:пазл|этюд))|(?:solve|finish)\s+(?:this|the|my)\s+chess\s+(?:puzzle|problem|game)|(?:play|finish)\s+(?:this|the|my|a)\s+(?:chess\s+)?game\s+for\s+me)"# + tail)
    private static let mayPlayOn = HandsPattern(
        #"^(?:(?:реши|решай|доиграй)(?:те)?(?:\s+(?:сам|дальше|до конца|за меня|эту|этот|задачу|задачи|пазл|партию))*|играй(?:те)?(?:\s+(?:сам|дальше|до конца|в шахматы))+|solve\s+(?:this|the)\s+puzzle|(?:keep|go on)\s+(?:playing|solving)|play\s+on)"# + tail)
    private static let mayShow = HandsPattern(#"^(?:(?:tell|give)\s+me\s+|what(?:['’]s| is)\s+)?(?:the\s+|my\s+)?best\s+moves?"# + tail)
    private static let mayPlay = HandsPattern(#"^(?:make|play)\s+(?:a|the|my|one)\s+(?:next\s+)?(?:chess\s+)?move"# + tail)
}
