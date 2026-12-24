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
    static func noKey(_ provider: LLMProviderID, variable: String, file: String) -> LLMError {
        let whose = provider == .gemini ? " Gemini" : ""
        return LLMError(kind: .noKey, provider: provider, message: tr(
            "I need a\(whose) key to think. Add \(variable) to \(file).",
            "Чтобы думать, мне нужен ключ\(whose). Добавьте \(variable) в \(file)."))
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
                "I can't reach your local model at \(base). Is Ollama or LM Studio running?",
                "Не могу достучаться до локальной модели по адресу \(base). Ollama или LM Studio запущены?"))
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
                ? error(.keyRejected, tr("Your local model server turned my key down. Check \(variable).",
                                         "Локальный сервер не принял ключ. Проверьте \(variable)."))
                : error(.keyRejected, tr("My \(provider.spoken()) key was rejected. Check \(variable).",
                                         "Ключ \(provider.spoken()) не подошёл. Проверьте \(variable)."))
        case (402, _), (_, "billing_error"):
            return error(.other, tr("\(provider.spoken().capitalizedFirst) says the account is out of credit.",
                                    "\(provider.spoken().capitalizedFirst) сообщает, что на счёте закончились средства."))
        case (404, _), (_, "not_found_error"):
            return provider == .local
                ? error(.modelMissing, tr("Your local model server doesn't have \(model). Run: ollama pull \(model)",
                                          "На локальном сервере нет модели \(model). Выполните: ollama pull \(model)"))
                : error(.modelMissing, tr("\(provider.spoken()) doesn't know the model \(model). Check its name in the settings.",
                                          "Модель \(model) не найдена у \(name). Проверьте её название в настройках."))
        case (413, _), (_, "request_too_large"):
            return error(.tooLong, tr("That is too much for me to take in at once.", "Это слишком много за один раз."))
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
}

extension LLMError {
    /// The error for a response that is not a success. Reads its body (a short JSON message),
    /// notes the status and the start of that message in the log, and picks the sentence.
    static func failing(_ response: WireResponse, provider: LLMProviderID, model: String, variable: String,
                        secret: String?) async -> LLMError {
        let body = (try? await response.data(limit: 64 << 10)) ?? Data()
        Log.error("\(provider.rawValue) said \(response.status): \(detail(of: body, secret: secret))")

        let text = String(decoding: body, as: UTF8.self)
        // Gemini answers a bad key with 400 and this reason code, not with 401.
        if provider == .gemini, response.status == 400, text.contains("API_KEY_INVALID") {
            var rejected = LLMError.response(provider, status: 401, model: model, variable: variable)
            rejected.status = 400
            return rejected
        }
        let error = failure(in: body)
        var type = error?["type"]?.string
        // Two that hide: a prompt that does not fit, as servers after OpenAI and llama.cpp say it (LM Studio hands
        // the latter on inside a text), and Claude's cap on the month's spending, which no minute's wait lifts.
        if error?["code"]?.string == "context_length_exceeded" || text.contains("exceed_context_size_error") { type = "request_too_large" }
        if error?["details"]?["error_code"]?.string == "enforced_spend_limit_reached" { type = "billing_error" }
        return .response(provider, status: response.status, type: type, model: model, variable: variable)
    }

    /// What the log keeps of an error body: the start of the provider's own message, on one
    /// line. Never a prompt (an error body does not carry one) and never a key: `secret` is
    /// blanked wherever the provider echoes it.
    static func detail(of body: Data, secret: String?) -> String {
        var detail = failure(in: body)?["message"]?.string ?? String(decoding: body.prefix(2000), as: UTF8.self)
        if let secret, !secret.isEmpty { detail = detail.replacingOccurrences(of: secret, with: "[key]") }
        return String(detail.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(300))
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
