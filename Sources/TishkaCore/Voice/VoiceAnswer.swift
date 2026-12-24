import Foundation

/// A spoken answer to "May I?" from Tishka's hands.
///
/// This is the lock on his hands, so the two answers are not weighed alike. Cancelling by mistake
/// costs a question: any short utterance with a no in it is a no. Allowing by mistake costs
/// whatever was asked: a yes has to be nothing but a yes, one word or one of a few whole phrases.
/// A phrase is never put together from words that agree, because disbelief is made of the same
/// ones: «да ладно», «ага, конечно», "yeah, right".
public enum VoiceAnswer {
    static let maxWords = 5

    /// Each is a yes by itself, and when it is repeated.
    static let yes: Set<String> = [
        "yes", "yeah", "yep", "yup", "sure", "ok", "okay", "allow", "confirm", "approve", "approved",
        "да", "ага", "конечно", "давай", "давайте", "разрешаю", "разрешить", "подтверждаю",
        "можно", "окей", "ок", "хорошо", "ладно", "делай", "согласен", "согласна",
    ]
    /// Whole phrases that are a yes.
    static let phrases: Set<String> = [
        "go ahead", "yes go ahead", "yeah go ahead", "ok go ahead", "okay go ahead", "sure go ahead", "go for it",
        "do it", "yes do it", "yeah do it", "ok do it", "okay do it", "do that", "yes do that",
        "allow it", "yes allow it", "i approve", "i confirm", "of course", "yes of course", "sure thing", "yes thank you",
        "ну да", "ну давай", "ну хорошо", "да давай", "да давайте", "да делай", "да можно", "да хорошо", "да разрешаю",
        "да подтверждаю", "да согласен", "да согласна", "ок давай", "окей давай", "хорошо давай", "хорошо делай", "ладно делай",
    ]
    static let no: Set<String> = [
        "no", "nope", "nah", "not", "never", "nevermind", "dont", "cant", "wont", "shouldnt", "cancel", "stop", "deny", "abort",
        "wait", "hold", "leave", "forget",
        "нет", "не", "неа", "ни", "никогда", "нельзя", "отмена", "отмени", "отменить", "отменяй", "отбой", "запрети", "запрещаю",
        "стоп", "стой", "стойте", "постой", "подожди", "подождите", "погоди", "хватит", "прекрати", "остановись",
    ]
    /// Politeness and his name: with or without them the answer is the same.
    static let beside: Set<String> = ["please", "thanks", "tishka", "пожалуйста", "спасибо", "тишка"]

    /// `true` allow, `false` cancel, `nil` not an answer (it is an ordinary thing to say to him).
    public static func parse(_ text: String) -> Bool? {
        let words = NoiseFilter.words(text).filter { !beside.contains($0) }
        guard let first = words.first else { return nil }
        // A no at the start is an answer however long it goes on; further in, only in a short one.
        let opening = words.first { !NoiseFilter.fillers.contains($0) } ?? first
        if no.contains(opening) || (words.count <= maxWords && words.contains(where: no.contains)) { return false }
        let repeated = words.count <= maxWords && yes.contains(first) && words.allSatisfy { $0 == first }
        return (repeated || phrases.contains(words.joined(separator: " "))) && !isDoubtful(text) ? true : nil
    }

    /// The voice went up at the end, a pause cut the sentence short, or something else was in the air.
    private static func isDoubtful(_ text: String) -> Bool {
        text.contains { "?？…[](){}".contains($0) } || text.contains("..")
            || text.last { !$0.isWhitespace }.map { ",;:-–—".contains($0) } == true
    }
}
