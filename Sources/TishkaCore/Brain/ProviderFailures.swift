import Foundation

// What Tishka says when a model cannot be asked. One place for both wire formats, so the same
// trouble reads the same whichever provider it came from. Every sentence is his own voice, in
// the first person, and none ever carries a key.

extension LLMProviderID {
    /// The name as he says it. `of`: the form after "of" ("on Claude's side", «на стороне локальной модели»).
    func spoken(of: Bool = false) -> String {
        switch self {
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        case .local: return tr("your local model", of ? "локальной модели" : "локальная модель")
        case .apple: return tr("the on-device model", of ? "встроенной модели" : "встроенная модель")
        }
    }
}

extension LLMError {
    /// Where the names of the models and the local server's address are changed: they have no switch in the menu.
    private static var settings: String { Paths.shown(Paths.settings.path) }

    /// It names the row in his menu that makes the file for the keys and opens it.
    static func noKey(_ provider: LLMProviderID) -> LLMError {
        let whose = provider == .gemini ? " Gemini" : ""
        return LLMError(kind: .noKey, provider: provider, message: tr(
            "I need a\(whose) key to think. Add it in my menu: Brain › Add an API key…",
            "Чтобы думать, мне нужен ключ\(whose). В моём меню: Мозг › Добавить ключ API…"))
    }

    /// The request got no response at all.
    static func transport(_ failure: WireFailure, provider: LLMProviderID, base: String? = nil) -> LLMError {
        let name = provider.spoken(of: true)
        switch failure {
        case .timedOut:
            return LLMError(kind: .timedOut, provider: provider, message: tr(
                "I waited too long for \(provider.spoken()) to answer.", "Слишком долго жду ответа от \(name)."))
        case .needsHTTPS:
            return LLMError(kind: .unreachable, provider: provider, message: tr(
                "macOS will not let me use plain http for \(base ?? name). Use an https address, or one on this Mac or your own network.",
                "macOS не разрешает обычный http для \(base ?? name). Нужен адрес с https или адрес на этом Mac либо в вашей сети."))
        case .connectionLost, .unreachable:
            guard provider == .local, let base else {
                return LLMError(kind: .unreachable, provider: provider, message: tr(
                    "I can't reach \(provider.spoken()) right now.", "Не могу достучаться до \(name)."))
            }
            return LLMError(kind: .unreachable, provider: provider, message: tr(
                "Nothing answers at \(base). Start your model server, or quit me, set localURL in \(settings) (LM Studio: http://localhost:1234/v1/) and open me again.",
                "По адресу \(base) никто не отвечает. Запустите сервер модели или закройте меня, укажите localURL в \(settings) (LM Studio: http://localhost:1234/v1/) и откройте снова."))
        }
    }

    /// The provider answered with an error: an HTTP status, or (for an error that arrives in the
    /// middle of a stream) only its `type`. Decided by status and type, never by the message text.
    static func response(_ provider: LLMProviderID, status: Int?, type: String? = nil, model: String, variable: String) -> LLMError {
        let name = provider.spoken(of: true)
        func error(_ kind: Kind, _ message: String) -> LLMError { LLMError(kind: kind, provider: provider, status: status, message: message) }
        switch (status, type) {
        case (401, _), (403, _), (_, "authentication_error"), (_, "permission_error"):
            return provider == .local
                ? error(.keyRejected, tr("Your local model server turned my key down. Check \(variable) in my menu: Brain › Add an API key…",
                                         "Локальный сервер не принял ключ. Проверьте \(variable) в моём меню: Мозг › Добавить ключ API…"))
                : error(.keyRejected, tr("My \(provider.spoken()) key was rejected. Check \(variable) in my menu: Brain › Add an API key…",
                                         "Ключ \(provider.spoken()) не подошёл. Проверьте \(variable) в моём меню: Мозг › Добавить ключ API…"))
        case (402, _), (_, "billing_error"):
            // The likeliest first answer to a new key: the account it belongs to is not the plan the user pays for.
            if provider == .claude {
                return error(.other, tr("Claude says the account is out of credit. Add some at platform.claude.com, under Billing. A Max, Ultra or Team plan includes some: claim them on claude.ai, under Settings › Billing.",
                                        "Claude сообщает, что на счёте нет средств. Пополните его на platform.claude.com, в разделе Billing. В планы Max, Ultra и Team кредиты уже входят: их забирают на claude.ai, в Settings › Billing."))
            }
            return error(.other, tr("\(provider.spoken().capitalizedFirst) says the account is out of credit.",
                                    "\(provider.spoken().capitalizedFirst) сообщает, что на счёте закончились средства."))
        case (404, _), (_, "not_found_error"):
            return provider == .local
                ? error(.modelMissing, tr("Run `ollama pull \(model)`: your local model server doesn't have it. Or name one it has in localFast, in \(settings).",
                                          "Выполните `ollama pull \(model)`: на локальном сервере нет этой модели. Или укажите в localFast (\(settings)) ту, что есть."))
                : error(.modelMissing, tr("\(provider.spoken()) doesn't know the model \(model). Check its name in \(settings).",
                                          "Модель \(model) не найдена у \(name). Проверьте её название в \(settings)."))
        case (413, _), (_, "request_too_large"):
            return error(.tooLong, provider == .local
                ? tr("That is longer than your local model's context. If its server lets you set that, 16,000 tokens are enough.",
                     "Это длиннее контекста локальной модели. Если его можно задать на сервере, хватит 16 000 токенов.")
                : tr("That is too much for me to take in at once.", "Это слишком много за один раз."))
        case (429, _), (_, "rate_limit_error"):
            return error(.rateLimited, tr("I've hit the rate limit. Try me again in a minute.",
                                          "Упёрся в лимит запросов. Попробуйте через минуту."))
        case (503, _), (529, _), (_, "overloaded_error"):
            return error(.overloaded, tr("\(provider.spoken().capitalizedFirst) is overloaded right now. Try me again in a moment.",
                                         "У \(name) сейчас перегрузка. Попробуйте чуть позже."))
        case (408, _), (504, _), (_, "timeout_error"):
            return error(.timedOut, tr("I waited too long for \(provider.spoken()) to answer.", "Слишком долго жду ответа от \(name)."))
        default:
            let detail = status.map(String.init) ?? type ?? "?"
            return error(.other, tr("Something broke on \(provider.spoken())'s side (\(detail)).",
                                    "Что-то сломалось на стороне \(name) (\(detail))."))
        }
    }

    /// The reply stopped before its end, or came through garbled.
    static func cutOff(_ provider: LLMProviderID) -> LLMError {
        LLMError(kind: .other, provider: provider, message: tr("The reply was cut off. Try me again.", "Ответ оборвался. Попробуйте ещё раз."))
    }

    /// The reply never took the shape its tools ask for.
    static func misshapen(_ provider: LLMProviderID) -> LLMError {
        LLMError(kind: .other, provider: provider, message: tr("The reply came out in the wrong shape. Try me again.", "Ответ пришёл не в том виде. Попробуйте ещё раз."))
    }
}

extension LLMError {
    /// The error for a response that is not a success. Reads its body (a short JSON message),
    /// notes the status and the error's name in the log, and picks the sentence.
    static func failing(_ response: WireResponse, provider: LLMProviderID, model: String, variable: String) async -> LLMError {
        let body = (try? await response.data(limit: 64 << 10)) ?? Data()
        let text = String(decoding: body, as: UTF8.self)
        Log.error("\(provider.rawValue) said \(response.status) \(names(in: body))")
        // Gemini answers a bad key with 400 and not with 401. Its documentation has a reason code for that; the address we ask
        // has only words, and others for the newer keys, which begin with "AQ.".
        if provider == .gemini, response.status == 400, ["API_KEY_INVALID", "valid API key", "Invalid Auth key"].contains(where: text.contains) {
            var rejected = LLMError.response(provider, status: 401, model: model, variable: variable)
            rejected.status = 400
            return rejected
        }
        let error = failure(in: body)
        var type = error?["type"]?.string
        // Three that hide: a prompt that does not fit, as servers after OpenAI and llama.cpp say it (LM Studio hands
        // the latter on inside a text, and Ollama has only words for it), Claude's cap on the month's spending, which no
        // minute's wait lifts, and its empty account, for which it has only words.
        if error?["code"]?.string == "context_length_exceeded"
            || provider == .local && ["exceed_context_size_error", "context length", "context size"].contains(where: text.contains) { type = "request_too_large" }
        if provider == .claude, text.contains("credit balance is too low") { type = "billing_error" }
        if provider == .claude, error?["details"]?["error_code"]?.string == "enforced_spend_limit_reached" {
            return LLMError(kind: .other, provider: provider, status: response.status, message: tr(
                "Claude says the account has reached its spending limit for this month. See Limits at platform.claude.com.",
                "Claude сообщает, что счёт исчерпал лимит расходов на этот месяц. Его видно на platform.claude.com, в разделе Limits."))
        }
        return .response(provider, status: response.status, type: type, model: model, variable: variable)
    }

    /// What the log keeps of an error body: the names the provider has for it ("invalid_request_error"). Not its message:
    /// some servers quote the request in it, and with that what the user wrote, or the key.
    static func names(in body: Data) -> String {
        let error = failure(in: body)
        return ["type", "code", "status", "param"].compactMap { error?[$0]?.string }
            .filter { $0.count <= 60 && !$0.contains(where: \.isWhitespace) }.joined(separator: " ")
    }

    /// Anthropic sends {"error": {...}}; Gemini's OpenAI endpoint wraps the same object in an array.
    private static func failure(in body: Data) -> JSONValue? {
        let parsed = try? JSONValue.parse(body)
        return parsed?["error"] ?? parsed?[0]?["error"]
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
