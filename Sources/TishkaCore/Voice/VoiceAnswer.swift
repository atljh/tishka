import Foundation

/// A no to "May I?" from Tishka's hands.
///
/// A voice can stop him; it can never let him go on: a sound does not say whose it is, so Allow
/// takes a hand. There is no yes here for that reason. A no is one word anywhere in what was said,
/// however much was said around it: cancelling by mistake costs a question, and that is accepted.
public enum VoiceAnswer {
    static let no: Set<String> = [
        "no", "nope", "nah", "not", "never", "nevermind", "dont", "doesnt", "didnt", "cant", "couldnt", "wont", "wouldnt", "shouldnt",
        "mustnt", "isnt", "cancel", "stop", "deny", "abort", "wait", "hold", "leave", "forget", "enough",
        "нет", "не", "неа", "ни", "никогда", "нельзя", "отмена", "отмени", "отмените", "отменить", "отменяй", "отбой", "запрети", "запрещаю",
        "стоп", "стой", "стойте", "постой", "подожди", "подождите", "погоди", "погодите", "хватит", "довольно", "оставь", "против",
        "прекрати", "прекратите", "перестань", "перестаньте", "остановись", "остановитесь",
    ]
    /// Politeness and his name: beside a "stop" typed into the chat they change nothing (`Brain`).
    static let beside: Set<String> = ["please", "thanks", "tishka", "пожалуйста", "спасибо", "тишка"]

    /// Somebody said no.
    public static func isNo(_ text: String) -> Bool { NoiseFilter.words(text).contains(where: no.contains) }
}
