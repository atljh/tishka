import Foundation

/// A spoken answer to "May I?" from Tishka's hands.
///
/// Allowing something consequential by voice takes a clear yes: every word has to be one.
/// Anything that also says no ("ok, don't", "sure, cancel it", "да нет") is a no, because
/// cancelling by mistake costs a question and allowing by mistake costs whatever was asked.
public enum VoiceAnswer {
    static let maxWords = 5

    static let yes: Set<String> = [
        "yes", "yeah", "yep", "yup", "sure", "ok", "okay", "allow", "confirm", "approve", "approved", "go", "do",
        "да", "ага", "конечно", "давай", "давайте", "разрешаю", "разреши", "разрешить", "подтверждаю",
        "можно", "окей", "ок", "хорошо", "ладно", "делай", "согласен", "согласна",
    ]
    static let no: Set<String> = [
        "no", "nope", "nah", "cancel", "stop", "dont", "deny", "not", "never", "nevermind", "abort", "wait",
        "нет", "не", "неа", "отмена", "отмени", "отменить", "стоп", "стой", "нельзя", "запрети", "запрещаю",
        "отбой", "подожди", "погоди",
    ]
    /// Words that may stand beside a yes without changing it: "go ahead", "yes please", "ну давай".
    static let beside: Set<String> = [
        "it", "ahead", "please", "thanks", "that", "this", "then", "now", "for", "thing", "i", "tishka",
        "пожалуйста", "спасибо", "это", "ну", "же", "так", "уже", "тишка",
    ]

    /// `true` allow, `false` cancel, `nil` not an answer (it is an ordinary thing to say to him).
    public static func parse(_ text: String) -> Bool? {
        let words = NoiseFilter.words(text)
        guard let first = words.first, words.count <= maxWords else { return nil }
        let saysYes = words.contains(where: yes.contains)
        if no.contains(first) || (saysYes && words.contains(where: no.contains)) { return false }
        return saysYes && words.allSatisfy { yes.contains($0) || beside.contains($0) } ? true : nil
    }
}
