import Foundation
import Testing
@testable import TishkaCore

#if compiler(>=6.2)   // a test in a process of its own needs Swift 6.2
/// What he says in Russian when a model cannot be asked: the names are declined there, and every
/// other test reads the English. The language is one global (`L10n.language`), so each provider
/// has a process of its own to switch it in. The model on this Mac: `AppleOnDeviceTests`.
@Suite struct RussianFailuresTests {
    @Test func claude() async {
        await #expect(processExitsWith: .success) {
            L10n.language = .ru
            _ = settingsFile
            let key = "ANTHROPIC_API_KEY"
            func said(_ status: Int, _ type: String? = nil) -> String {
                LLMError.response(.claude, status: status, type: type, model: "claude-haiku-5-5", variable: key).message
            }
            #expect(LLMError.noKey(.claude, variable: key, file: "~/.tishka/.env").message
                == "Чтобы думать, мне нужен ключ. Добавьте ANTHROPIC_API_KEY в ~/.tishka/.env.")
            #expect(LLMError.transport(.timedOut, provider: .claude).message == "Слишком долго жду ответа от Claude.")
            #expect(LLMError.transport(.unreachable, provider: .claude).message == "Не могу достучаться до Claude.")
            #expect(LLMError.cutOff(.claude).message == "Ответ оборвался. Попробуйте ещё раз.")
            #expect(said(401) == "Ключ Claude не подошёл. Проверьте ANTHROPIC_API_KEY.")
            #expect(said(402) == "Claude сообщает, что на счёте закончились средства.")
            #expect(said(404) == "Модель claude-haiku-5-5 не найдена у Claude. Проверьте её название в \(settingsFile).")
            #expect(said(413) == "Это слишком много за один раз.")
            #expect(said(429) == "Упёрся в лимит запросов. Попробуйте через минуту.")
            #expect(said(529) == "У Claude сейчас перегрузка. Попробуйте чуть позже.")
            #expect(said(504) == "Слишком долго жду ответа от Claude.")
            #expect(said(500) == "Что-то сломалось на стороне Claude (500).")

            var reply = ClaudeWire.Reply()
            _ = try reply.take(try json(#"{"type":"message_delta","delta":{"stop_reason":"schema_enforcement_failed"}}"#))
            _ = try reply.take(try json(#"{"type":"message_stop"}"#))
            let misshapen = LLMError(kind: .other, provider: .claude, message: "Ответ пришёл не в том виде. Попробуйте ещё раз.")
            #expect(throws: misshapen) { try reply.finished() }
        }
    }

    @Test func gemini() async {
        await #expect(processExitsWith: .success) {
            L10n.language = .ru
            _ = settingsFile
            func said(_ status: Int) -> String {
                LLMError.response(.gemini, status: status, model: "gemini-flash-latest", variable: "GEMINI_API_KEY").message
            }
            #expect(LLMError.noKey(.gemini, variable: "GEMINI_API_KEY", file: "~/.tishka/.env").message
                == "Чтобы думать, мне нужен ключ Gemini. Добавьте GEMINI_API_KEY в ~/.tishka/.env.")
            #expect(LLMError.transport(.timedOut, provider: .gemini).message == "Слишком долго жду ответа от Gemini.")
            #expect(LLMError.transport(.connectionLost, provider: .gemini).message == "Не могу достучаться до Gemini.")
            #expect(said(403) == "Ключ Gemini не подошёл. Проверьте GEMINI_API_KEY.")
            #expect(said(404) == "Модель gemini-flash-latest не найдена у Gemini. Проверьте её название в \(settingsFile).")
            #expect(said(503) == "У Gemini сейчас перегрузка. Попробуйте чуть позже.")
            #expect(said(400) == "Что-то сломалось на стороне Gemini (400).")
        }
    }

    @Test func localServer() async {
        await #expect(processExitsWith: .success) {
            L10n.language = .ru
            _ = settingsFile
            let base = "http://localhost:11434/v1/"
            func said(_ status: Int) -> String {
                LLMError.response(.local, status: status, model: "qwen3-vl:8b-instruct", variable: "LOCAL_API_KEY").message
            }
            #expect(LLMError.transport(.timedOut, provider: .local, base: base).message == "Слишком долго жду ответа от локальной модели.")
            #expect(LLMError.transport(.unreachable, provider: .local, base: base).message
                == "По адресу http://localhost:11434/v1/ никто не отвечает. Запустите сервер модели или закройте меня, укажите localURL в \(settingsFile) (LM Studio: http://localhost:1234/v1/) и откройте снова.")
            #expect(LLMError.transport(.needsHTTPS, provider: .local, base: "http://example.com/v1").message
                == "macOS не разрешает обычный http для http://example.com/v1. Нужен адрес с https или адрес на этом Mac либо в вашей сети.")
            #expect(said(401) == "Локальный сервер не принял ключ. Проверьте LOCAL_API_KEY.")
            #expect(said(402) == "Локальная модель сообщает, что на счёте закончились средства.")
            #expect(said(404) == "Выполните `ollama pull qwen3-vl:8b-instruct`: на локальном сервере нет этой модели. Или укажите в localFast (\(settingsFile)) ту, что есть.")
            #expect(said(503) == "У локальной модели сейчас перегрузка. Попробуйте чуть позже.")
            #expect(said(500) == "Что-то сломалось на стороне локальной модели (500).")

            let client = OpenAICompatibleClient(provider: .local, base: "localhost:11434", keys: try keys(), fast: "m", strong: "",
                                                transport: ScriptedWire([]))
            #expect(await client.capabilities().problem
                == "localURL в \(settingsFile) выглядит неверно: localhost:11434. Нужно что-то вроде http://localhost:11434/v1/")
        }
    }

    @Test func nobodyAtAll() async {
        await #expect(processExitsWith: .success) {
            L10n.language = .ru
            let settings = await SettingsStore(file: nil), store = try keys()
            let router = LLMRouter(settings: settings, keys: store, onDevice: nil,
                                   transport: ScriptedWire([.fail(WireFailure.unreachable), .fail(WireFailure.unreachable)]))
            #expect(await router.capabilities().problem
                == "Мне пока нечем думать. Добавьте ANTHROPIC_API_KEY или GEMINI_API_KEY в \(store.file.path) либо запустите Ollama.")
            #expect(await router.allCapabilities().last?.problem == "Для модели на этом Mac нужны macOS 26 и Apple Intelligence.")
        }
    }
}
#endif
