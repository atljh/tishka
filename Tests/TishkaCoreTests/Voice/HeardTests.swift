import Foundation
import Testing
@testable import TishkaCore

@Suite struct NoiseFilterTests {
    @Test(arguments: ["", "  ", "\n", "...", "?!", "[BLANK_AUDIO]", "(music)", " (wind blowing) [MUSIC] ", "[ Silence ]", "♪♪"])
    func nothingWasSaid(_ text: String) {
        #expect(NoiseFilter.isNoise(text))
    }

    @Test(arguments: ["Um", "uh…", "Hmm.", "Oh!", "Эм…", "хм", "Ну…", "(sighs) um", "[music] Mm."])
    func aThinkingSoundIsNoise(_ text: String) {
        #expect(NoiseFilter.isNoise(text))
        #expect(NoiseFilter.isNoise(text, overheard: true))
    }

    @Test(arguments: [" you", "You.", "Thank you.", "thank you", "Thanks!", "Thanks for watching!", "Bye.", "Спасибо!", "пока"])
    func somethingSaidInPassingIsNoiseOnlyWhenOverheard(_ text: String) {
        // Hands-free lets it go by; in a question or a dictation it is what the user said.
        #expect(NoiseFilter.isNoise(text, overheard: true))
        #expect(!NoiseFilter.isNoise(text))
    }

    @Test(arguments: [
        "Привет, как дела?", "да", "你好", "こんにちは", "مرحبا", "42", "ok",
        "thank you for the fix", "you there?", "bye for now",
        "[music] hello (laughs)",          // a sentence between two sound tags is still a sentence
        "(wind blowing) okay [MUSIC] go",
        "what does f(x) mean",
        "open the [ bracket",              // a bracket that never closes hides nothing
    ])
    func speechInAnyScriptIsNotNoise(_ text: String) {
        #expect(!NoiseFilter.isNoise(text))
        #expect(!NoiseFilter.isNoise(text, overheard: true))
    }

    @Test func wordsDropSoundTagsAndApostrophes() {
        #expect(NoiseFilter.words(" (wind blowing) Okay, [MUSIC] don’t go!") == ["okay", "dont", "go"])
        #expect(NoiseFilter.words("Да, давай!") == ["да", "давай"])
    }
}

/// The lock on his hands. A row that has to change here is a decision about what may be done without a click.
@Suite struct VoiceAnswerTests {
    @Test(arguments: [
        "yes", "Yes.", "yeah", "Yep!", "yup", "sure", "OK", "Okay.", "allow", "allow it", "go ahead", "do it", "do that",
        "confirm", "approved", "yes please", "Yes, go ahead.", "sure thing", "I approve", "yes, Tishka", "Yes, thank you.",
        "yes yes yes yes yes", "Of course!",
        "да", "Да.", "да, давай", "ага", "конечно", "давай", "разрешаю", "можно", "ок", "окей", "хорошо", "ладно", "ладно, делай",
        "ну давай", "ну да", "ну хорошо", "да можно", "да, пожалуйста", "Тишка, да", "Да-да", "да-да-да!", "подтверждаю",
    ])
    func aClearYesAllows(_ text: String) {
        #expect(VoiceAnswer.parse(text) == true)
    }

    @Test(arguments: [
        // Disbelief and irony, made of the same words as consent.
        "Да ладно", "да ладно?", "Да ладно!", "да ну", "Да ну!", "Да ну?!", "да ну это", "ну да ну", "да так", "да уж", "да уже",
        "да, конечно", "ага, конечно", "ага, щас", "да что ты", "ну ладно", "ну-ну", "yeah right", "yeah, sure", "oh sure", "okay then",
        // A question, not an answer.
        "Do I?", "do I", "Yes?", "Okay?", "ok?", "Sure?!", "Да?", "можно?", "уже можно?", "давай?", "Go ahead?", "yes to what",
        // Cut short by a pause, or going on to a condition.
        "Да, это…", "ладно, это", "Okay, I…", "Yes, that…", "Yes, that", "Yes…", "Yes...", "Да,", "Ok —", "Yes, but", "yes, if",
        "да, но", "давай, только", "хорошо, но сначала", "go ahead and", "ok do it but",
        // A bare verb is as often the end of something else.
        "go", "do", "go go", "разреши",
        // Said to or about somebody else.
        "that's okay", "it's okay", "I'm okay", "ok Google", "yes sir", "say yes", "he said yes", "скажи да", "он сказал да",
        // Something else was in the air.
        "[laughs] yes", "(music) okay", "yes [inaudible]",
        // Agreeing over and over is not listening.
        "yes yes yes yes yes yes", "да да да да да да", "yes да",
        // A yes with a no inside.
        "no problem", "нет проблем", "why not", "почему бы и нет", "yes or no", "да или нет",
    ])
    func nothingDoubtfulIsAYes(_ text: String) {
        #expect(VoiceAnswer.parse(text) != true)
    }

    @Test(arguments: [
        "no", "No.", "No?", "nope", "nah", "cancel", "stop", "don't", "dont", "don’t do that", "deny", "never mind", "nevermind",
        "not now", "no thanks", "wait", "hold on", "leave it", "no no no", "please don't", "I said no", "Tishka, stop", "Oh no, please don't do that",
        "нет", "Нет.", "не надо", "не нужно", "неа", "отмена", "отмени", "стоп", "стой", "нельзя", "не сейчас", "нет, спасибо", "подожди",
        "Тишка, стой", "ну нет", "ни в коем случае", "хватит", "пожалуйста, не надо",
        // However long it goes on.
        "no I really do not want that", "Не надо этого делать, я сам всё удалю потом",
    ])
    func aNoCancels(_ text: String) {
        #expect(VoiceAnswer.parse(text) == false)
    }

    // The reference tested "yes" first and by its opening word only, so every one of these allowed.
    @Test(arguments: ["ok, don't", "okay, stop", "sure, cancel it", "yes... no", "yeah no", "ok not now", "go ahead and stop", "I'm not sure yet",
                      "да нет", "давай не будем", "хорошо, не надо", "ок, отмена", "да, стоп"])
    func yesAndNoTogetherIsNotAYes(_ text: String) {
        #expect(VoiceAnswer.parse(text) == false)
    }

    @Test(arguments: [
        "", "hmm", "ok what is this", "okay so what now", "yes and delete the rest", "sure why",
        "what's the weather", "open Safari", "I'm thinking", "it", "please", "we could not find the place yesterday",
        "да что это такое", "хорошо бы узнать", "а что там", "какая погода", "я так и не понял, где он живёт",
    ])
    func anythingElseIsNotAnAnswer(_ text: String) {
        #expect(VoiceAnswer.parse(text) == nil)
    }
}

@Suite struct SentenceSplitterTests {
    private func pieces(_ deltas: [String]) -> [String] {
        var splitter = SentenceSplitter()
        var spoken = deltas.compactMap { splitter.feed($0) }
        if let rest = splitter.flush() { spoken.append(rest) }
        return spoken
    }

    @Test func finishedSentencesAreSpokenWhileTheRestWaits() {
        var splitter = SentenceSplitter()
        #expect(splitter.feed("Hello. How are you? I am") == "Hello. How are you?")
        #expect(splitter.feed(" fine") == nil)
        #expect(splitter.flush() == "I am fine")
        #expect(splitter.flush() == nil)
    }

    @Test func aDecimalPointIsNeverACut() {
        #expect(pieces(["Sure, I can do that for you, ", "let me look. It costs 3.5 dollars", ". Done! Anything", " else?"])
                == ["Sure, I can do that for you, let me look.", "It costs 3.5 dollars. Done!", "Anything else?"])
        // Not even when the stream happens to break inside the number.
        #expect(pieces(["It costs 3.", "5 dollars. Done"]) == ["It costs 3.5 dollars.", "Done"])
    }

    @Test func everythingIsSpokenInOrderAndNothingTwice() {
        let deltas = ["One. ", "Two! Thr", "ee? Four… ", "Five"]
        #expect(pieces(deltas).joined(separator: " ") == "One. Two! Three? Four… Five")
    }

    @Test func otherScriptsAndLinesEndPiecesToo() {
        #expect(pieces(["你好。我是", "Тишка。"]) == ["你好。", "我是Тишка。"])
        #expect(pieces(["Привет! Как", " дела?"]) == ["Привет!", "Как дела?"])
        #expect(pieces(["First thing\nSecond", " thing\n"]) == ["First thing", "Second thing"])
    }

    @Test func whitespaceAloneIsNothingToSay() {
        #expect(pieces(["  \n", " "]).isEmpty)
    }
}
