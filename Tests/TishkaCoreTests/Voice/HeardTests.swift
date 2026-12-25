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

/// One no-word anywhere is a no. There is no yes to test: nothing said lets his hands go on.
@Suite struct VoiceAnswerTests {
    @Test(arguments: [
        "no", "No.", "nope", "nah", "cancel", "stop", "don't", "dont", "don’t do that", "deny", "never mind", "wait", "hold on", "leave it", "that's enough",
        "нет", "Нет.", "не надо", "неа", "отмена", "отмени", "стоп", "стой", "нельзя", "подожди", "ни в коем случае", "хватит", "довольно", "перестань", "я против",
        // However much is said around it.
        "ok, don't", "yes... no", "I'm not sure yet", "да нет", "давай не будем", "Oh no, please don't do that",
        "Do not delete my build folder", "Please do not delete the whole build folder", "I don't think you should do that", "I don't want you to delete that",
        "Actually I would rather you did not do that", "Hey, no, that is the wrong folder", "You must not touch the photos folder",
        "Я не хочу, чтобы ты это делал", "Лучше не удаляй мои фотографии прямо сейчас", "Ты что, не трогай мою папку сборки",
        "Слушай, не надо пока ничего удалять", "Давай ты не будешь этого сейчас делать", "Ой нет, это совсем не та папка",
        "You cannot do that", "These aren't the right files", "Остановите это", "Постойте", "Nein, stopp!", "Non, arrête !", "Ні, зупинись",
        // By mistake: that costs a question, and no more.
        "we could not find the place yesterday", "no problem", "почему бы и нет",
    ])
    func aNoIsHeardWhereverItIs(_ text: String) {
        #expect(VoiceAnswer.isNo(text))
    }

    @Test(arguments: ["", "hmm", "yes", "okay", "go ahead", "да", "ладно", "what's the weather", "I know nothing about it", "какая погода", "[no] (stop)"])
    func theRestIsNotOne(_ text: String) {
        #expect(!VoiceAnswer.isNo(text))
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
