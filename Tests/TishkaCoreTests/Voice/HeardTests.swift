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

@Suite struct VoiceAnswerTests {
    @Test(arguments: [
        "yes", "Yes.", "yeah", "Yep!", "yup", "sure", "OK", "Okay.", "okay then", "allow", "allow it", "go ahead", "do it",
        "confirm", "approved", "yes please", "Yes, go ahead.", "sure thing", "ok do it now", "I approve", "yes, Tishka",
        "да", "Да.", "да, давай", "ага", "конечно", "давай", "разрешаю", "можно", "ок", "окей", "хорошо", "ладно, делай",
        "ну давай", "да, пожалуйста", "Да-да", "да делай уже", "подтверждаю",
    ])
    func aClearYesAllows(_ text: String) {
        #expect(VoiceAnswer.parse(text) == true)
    }

    @Test(arguments: [
        "no", "No.", "nope", "nah", "cancel", "stop", "don't", "dont", "don’t do that", "deny", "never mind", "nevermind",
        "not now", "no thanks", "wait", "no no no",
        "нет", "Нет.", "не надо", "не нужно", "неа", "отмена", "отмени", "стоп", "стой", "нельзя", "не сейчас", "нет, спасибо", "подожди",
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
        "what's the weather", "open Safari", "I'm thinking", "it", "please",
        "да что это такое", "хорошо бы узнать", "а что там", "какая погода",
    ])
    func anythingElseIsNotAnAnswer(_ text: String) {
        #expect(VoiceAnswer.parse(text) == nil)
    }

    @Test func moreThanFiveWordsIsNeverAnAnswer() {
        #expect(VoiceAnswer.parse("yes yes yes yes yes") == true)
        #expect(VoiceAnswer.parse("yes yes yes yes yes yes") == nil)
        #expect(VoiceAnswer.parse("no I really do not want that") == nil)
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
