import Foundation
import TishkaCore

/// Named snapshots covering every state the island can be in, in English and Russian. They stand
/// in for the live model: `tishka snapshot` draws these, and the layout is tested on them.
public enum IslandFixtures {
    public struct Fixture: Sendable {
        public var name: String
        public var snapshot: IslandSnapshot
        /// The microphone's loudness to draw with, 0…1.
        public var level = 0.0
        /// A tile to draw as if the pointer were on it.
        public var hoveredTile: String?
    }

    /// The moment the fixtures are drawn at: their moods and deadlines are relative to it.
    public static let now = Date(timeIntervalSinceReferenceDate: 820_000_000)

    public static func named(_ name: String, _ language: Language = L10n.language) -> Fixture? {
        all(language).first { $0.name == name }
    }

    /// Every fixture, the bar's states first, then each kind of card, then the tiles.
    public static func all(_ language: Language = L10n.language) -> [Fixture] {
        func t(_ en: String, _ ru: String) -> String { language == .ru ? ru : en }
        func make(_ name: String, mood: Mood = .idle, level: Double = 0, hover: String? = nil, _ build: (inout IslandSnapshot) -> Void) -> Fixture {
            var snapshot = IslandSnapshot()
            snapshot.mood = mood
            snapshot.moodSince = now.addingTimeInterval(-2)
            build(&snapshot)
            return Fixture(name: name, snapshot: snapshot, level: level, hoveredTile: hover)
        }
        func session(_ project: String, _ kind: Tile.Kind, tint: Tint = .neutral, icon: TileIcon? = nil, title: String, status: String,
                     activity: String? = nil, emphasized: Bool = false, dismissible: Bool = true) -> Tile {
            Tile(id: project, kind: kind, mark: icon.map { .icon($0) } ?? .dot(hue: Island.Text.hue(project)), tint: tint, title: title,
                 subtitle: title == project ? nil : project, status: status, activity: activity, emphasized: emphasized, dismissible: dismissible)
        }

        // The tiles, one of every kind.
        let approval = Tile(id: SessionID.hands, kind: .approval, mark: .icon(.shield), tint: .attention, title: t("On your Mac", "На вашем Mac"),
                            status: t("Allow / Cancel", "Разрешить / Отмена"), activity: t("Send the message to Jev?", "Отправить сообщение Жене?"),
                            emphasized: true, dismissible: false)
        let waiting = session("api", .waiting, tint: .attention, icon: .question, title: t("Rate-limit /chat", "Ограничить частоту /chat"),
                              status: t("Needs you", "Ждёт вас"), activity: t("needs your OK: running swift test", "нужно ваше OK: запуск swift test"),
                              emphasized: true, dismissible: false)
        let task = Tile(id: "task", kind: .task, mark: .icon(.cursor), tint: .accent, title: t("Messages", "Сообщения"),
                        status: t("Done", "Готово"), activity: t("Message sent to Jev", "Сообщение Жене отправлено"))
        let pr = session("site", .pr, tint: .done, icon: .pullRequest, title: t("Island polish", "Полировка острова"),
                         status: t("PR #42 ready", "PR #42 готов"))
        let tests = session("cli", .testsFailed, tint: .failed, icon: .failed, title: t("Bump to 0.1.1", "Обновить до 0.1.1"),
                            status: t("Tests failed", "Тесты упали"), activity: t("running swift test", "запуск swift test"), emphasized: true)
        let build = session("docs", .buildFailed, tint: .failed, icon: .hammer, title: t("Write the release notes", "Написать заметки к релизу"),
                            status: t("Build failed", "Сборка упала"), emphasized: true)
        let working = session("tishka", .working, title: t("Fix the dictation test", "Починить тест диктовки"),
                              status: t("Working · 3m", "Работает · 3 мин"), activity: t("editing Island.swift", "правит Island.swift"))
        let codex = session("web", .working, title: "Codex", status: t("Working", "Работает"))
        let idle = session("blog", .idle, title: t("Draft the changelog", "Набросать список изменений"), status: t("Idle", "Простаивает"))
        let done = session("site", .done, tint: .done, title: t("Fix the FAQ icon", "Исправить значок FAQ"), status: t("Done · not seen", "Готово · не просмотрено"))
        let stopped = session("infra", .stopped, tint: .failed, title: t("Rotate the staging keys", "Сменить ключи стейджинга"),
                              status: t("Stopped · not seen", "Остановлено · не просмотрено"), activity: t("hit an error", "ошибка"))
        let meeting = Tile(id: "meeting", kind: .meeting, mark: .icon(.calendar), tint: .meeting, title: t("Design review", "Обзор дизайна"),
                           status: t("In 5 min", "Через 5 мин"))
        let focus = Tile(id: "focus", kind: .focus, mark: .icon(.moon), tint: .focus, title: t("Focus", "Фокус"),
                         status: t("12m left", "Осталось 12 мин"), activity: t("2 held back", "2 придержано"))
        let held = Tile(id: "held", kind: .heldBack, mark: .icon(.moon), tint: .focus, title: t("Held back", "Придержано"),
                        status: t("2 while focusing", "2 за время фокуса"), activity: t("Water break · Midnight City", "Перерыв на воду · Midnight City"))
        let music = Tile(id: "music", kind: .music, mark: .icon(.play), tint: .music, title: "Midnight City",
                         status: t("Playing", "Играет"), activity: "M83")
        let paused = Tile(id: "music", kind: .music, mark: .icon(.pause), tint: .neutral, title: "Midnight City",
                          status: t("Paused", "Пауза"), activity: "M83")

        func others(_ title: String, unfolded: Bool = false) -> Tile {
            Tile(id: SessionID.others, kind: .others, mark: .icon(unfolded ? .unfolded : .folded), tint: .neutral, title: title,
                 status: unfolded ? t("Hide", "Скрыть") : t("Show", "Показать"), dismissible: false)
        }

        let confirmText = t("Send “On my way, see you at 6!” to Jev in Messages?", "Отправить «Уже еду, буду к шести!» Жене в Сообщениях?")
        let reply = t("Your next meeting is the design review at 3. Want me to start a focus block until then?",
                      "Следующая встреча: обзор дизайна в 15:00. Включить фокус до неё?")

        return [
            make("rest") { _ in },
            make("rest-working", mood: .working) { _ in },
            make("message", mood: .done) { $0.line = StatusLine(kind: .message, icon: .check, tint: .done, text: t("api · Done", "api · Готово")) },
            make("message-meta", mood: .done) {
                $0.line = StatusLine(kind: .message, icon: .check, tint: .done, text: t("Done · Message sent", "Готово · Сообщение отправлено"), meta: t("6 steps", "6 шагов"))
            },
            make("nudge") { $0.line = StatusLine(kind: .message, icon: .glass, tint: .accent, text: t("Water break", "Пора попить воды")) },
            make("asleep", mood: .sleep) { $0.line = StatusLine(kind: .asleep, icon: .moon, tint: .neutral, text: "zzz") },
            make("meeting", mood: .working) {
                $0.line = StatusLine(kind: .lasting, icon: .clock, tint: .meeting, text: t("Standup", "Стендап"), meta: t("in 5m", "через 5 мин"))
            },
            make("focus") { $0.line = StatusLine(kind: .lasting, icon: .timer, tint: .focus, text: t("Focus", "Фокус"), meta: t("12m left", "ещё 12 мин")) },
            make("song") { $0.line = StatusLine(kind: .lasting, icon: .note, tint: .music, text: "Midnight City · M83") },
            make("long-line") {
                $0.line = StatusLine(kind: .lasting, icon: .note, tint: .music,
                                     text: "The Less I Know the Better (Extended Live Session) · Tame Impala", meta: "3:41")
            },
            make("dictating", mood: .listening, level: 0.7) {
                $0.line = StatusLine(kind: .dictating, icon: .mic, tint: .listening, text: t("Dictating", "Диктовка"), meta: "0:07")
                $0.mic = true
            },
            make("dictating-words", mood: .listening, level: 0.7) {
                $0.line = StatusLine(kind: .dictating, icon: .mic, tint: .listening, text: t("Dictating", "Диктовка"), meta: "0:04")
                $0.mic = true
                $0.dictation = DictationSnapshot(text: t("Hi, I looked at the draft", "Привет, посмотрел черновик"), stays: false)
            },
            make("dictating-tapped", mood: .listening, level: 0.2) {
                $0.line = StatusLine(kind: .dictating, icon: .mic, tint: .listening, text: t("Dictating", "Диктовка"), meta: "0:00")
                $0.mic = true
                $0.dictation = DictationSnapshot(text: "", stays: true)
            },
            make("dictating-long", mood: .listening, level: 0.7) {
                $0.line = StatusLine(kind: .dictating, icon: .mic, tint: .listening, text: t("Dictating", "Диктовка"), meta: "2:41")
                $0.mic = true
                $0.dictation = DictationSnapshot(text: t(
                    "Hi, I looked at the draft and I like where it is going, but the second part repeats the first one almost word for word, so let us cut it down to a paragraph, move the numbers into a table and send it to everyone on Friday",
                    "Привет, посмотрел черновик, и мне нравится, куда он движется, но вторая часть почти слово в слово повторяет первую, поэтому давай сократим её до абзаца, перенесём цифры в таблицу и в пятницу разошлём всем"),
                    stays: true)
            },
            make("hands-free", mood: .listening, level: 0.4) { $0.mic = true; $0.handsFree = true },
            make("question-folded", mood: .needsYou) {
                $0.line = StatusLine(kind: .lasting, icon: .exclamation, tint: .attention, text: t("Needs you · api", "Ждёт вас · api"))
                $0.waitingCount = 1
            },

            make("question", mood: .needsYou) {
                $0.question = Question(session: "api", title: "api", text: t("Needs your OK: running swift test", "Нужно ваше OK: запуск swift test"), kind: .open)
                $0.waitingCount = 1
            },
            make("question-long", mood: .needsYou) {
                $0.question = Question(session: "api", title: "api", text: t(
                    "Needs your OK: running a migration that drops the legacy sessions table and rewrites every index on the events table, which may take a while and cannot be undone once it has started",
                    "Нужно ваше OK: запуск миграции, которая удаляет старую таблицу сессий и перестраивает все индексы таблицы событий; это может занять время, и отменить её после запуска нельзя"), kind: .open)
                $0.waitingCount = 3
            },
            make("confirm", mood: .needsYou) {
                $0.question = Question(session: SessionID.hands, title: t("On your Mac", "На вашем Mac"), text: confirmText,
                                       kind: .confirm(asked: now.addingTimeInterval(-36), deadline: now.addingTimeInterval(84), answered: false))
                $0.waitingCount = 1
            },
            make("confirm-long", mood: .needsYou) {
                $0.question = Question(session: SessionID.hands, title: t("On your Mac", "На вашем Mac"), text: t(
                    "In Mail, behind the front window: press “Send”? The message “Hi Anna, the March invoice is attached. Please check the bank details and pay it by Friday” goes to Anna Berg, Tom Reed and everyone at accounting@example.com",
                    "В окне «Почта», позади переднего: нажать «Отправить»? Письмо «Анна, добрый день! Счёт за март во вложении. Проверьте, пожалуйста, реквизиты и оплатите до пятницы» уйдёт Анне Берг, Тому Риду и всем в accounting@example.com"),
                                       kind: .confirm(asked: now.addingTimeInterval(-10), deadline: now.addingTimeInterval(110), answered: false))
                $0.waitingCount = 2
            },
            make("confirm-answered", mood: .working) {
                $0.question = Question(session: SessionID.hands, title: t("On your Mac", "На вашем Mac"), text: confirmText,
                                       kind: .confirm(asked: now.addingTimeInterval(-36), deadline: now.addingTimeInterval(84), answered: true))
                $0.waitingCount = 1
            },
            make("setup", mood: .needsYou) {
                $0.question = Question(session: SessionID.hands, title: t("On your Mac", "На вашем Mac"),
                                       text: t("I need two permissions to use your Mac", "Мне нужны два разрешения, чтобы управлять вашим Mac"),
                                       kind: .setup(SetupState(accessibility: true, screen: false)))
                $0.waitingCount = 1
            },
            make("setup-whole-mac", mood: .needsYou) {
                $0.question = Question(session: SessionID.hands, title: t("On your Mac", "На вашем Mac"),
                                       text: t("I need two permissions to use your Mac", "Мне нужны два разрешения, чтобы управлять вашим Mac"),
                                       kind: .setup(SetupState(accessibility: false, screen: false, wholeMac: "Override System Protections")))
                $0.waitingCount = 1
            },
            make("notice", mood: .needsYou) {
                $0.question = Question(session: SessionID.hands, title: t("On your Mac", "На вашем Mac"),
                                       text: t("Touch ID is asking: answer it on the keyboard", "Touch ID ждёт ответа: приложите палец"), kind: .notice)
                $0.waitingCount = 1
            },
            make("work", mood: .working) {
                $0.work = WorkStatus(doing: t("Pressing “Search” in Contacts", "Нажимаю «Поиск» в Контактах"),
                                     task: t("text Jev that I’m on my way", "написать Жене, что я уже еду"), step: 3)
            },
            make("work-start", mood: .working) {
                $0.work = WorkStatus(doing: t("Getting ready", "Готовлюсь"), task: t("find the invoice from March and forward it to accounting",
                                                                                   "найти мартовский счёт и переслать его в бухгалтерию"), step: 0)
            },

            make("work-chat", mood: .working) {
                $0.work = WorkStatus(doing: t("Opening Ana’s letter", "Открываю письмо от Анны"), task: t("find the letter from Ana", "найти письмо от Анны"), step: 2)
                var chat = ChatSnapshot()
                chat.heard = t("no, not that one, the one from Monday", "нет, не это, а то, что в понедельник")
                chat.replying = true
                chat.typing = true
                $0.chat = chat
            },
            make("chat-typing") { $0.chat = { var chat = ChatSnapshot(); chat.typing = true; return chat }() },
            make("chat-resting", mood: .needsYou) {
                $0.chat = { var chat = ChatSnapshot(); chat.typing = true; return chat }()
                $0.line = StatusLine(kind: .lasting, icon: .exclamation, tint: .attention, text: t("Needs you · api", "Ждёт вас · api"))
            },
            make("chat-listening", mood: .listening, level: 0.6) { $0.chat = { var chat = ChatSnapshot(); chat.listening = true; return chat }() },
            make("chat-replying", mood: .working) {
                var chat = ChatSnapshot()
                chat.heard = t("what’s my next meeting?", "какая у меня следующая встреча?")
                chat.reply = reply
                chat.replying = true
                $0.chat = chat
            },
            make("chat-thinking", mood: .working) {
                var chat = ChatSnapshot()
                chat.heard = t("what’s my next meeting?", "какая у меня следующая встреча?")
                chat.replying = true
                chat.typing = true
                $0.chat = chat
            },
            make("chat-long") {
                var chat = ChatSnapshot()
                chat.heard = t("how do the hooks reach you?", "как до тебя доходят хуки?")
                chat.reply = Array(repeating: reply, count: 5).joined(separator: " ")
                chat.typing = true
                $0.chat = chat
            },
            make("chat-notice") { $0.chat = { var chat = ChatSnapshot(); chat.notice = t("I didn’t catch that.", "Я не расслышал."); return chat }() },

            make("tiles-empty") { $0.revealed = true; $0.summary = t("All quiet", "Всё тихо") },
            make("tiles-1", mood: .working) {
                $0.revealed = true; $0.tiles = [working]; $0.summary = t("1 working", "1 работает")
            },
            make("tiles-4", mood: .needsYou, hover: "tishka") {
                $0.revealed = true; $0.tiles = [waiting, tests, working, meeting]
                $0.summary = t("2 working · 1 needs you", "2 работают · 1 ждёт вас")
                $0.line = StatusLine(kind: .lasting, icon: .exclamation, tint: .attention, text: t("Needs you · api", "Ждёт вас · api"))
                $0.waitingCount = 1
            },
            make("tiles-8", mood: .needsYou) {
                $0.revealed = true; $0.tiles = [approval, waiting, tests, build, pr, stopped, others(t("2 working", "2 работают")), meeting]
                $0.summary = t("2 need you · 1 finished", "2 ждут вас · 1 завершена")
                $0.waitingCount = 2
            },
            make("tiles-folded", mood: .needsYou) {
                $0.revealed = true; $0.tiles = [waiting, others(t("2 working · 1 finished", "2 работают · 1 завершена"))]
                $0.summary = t("1 needs you", "1 ждёт вас")
                $0.waitingCount = 1
            },
            make("tiles-unfolded", mood: .needsYou, hover: SessionID.others) {
                $0.revealed = true
                $0.tiles = [waiting, others(t("2 working · 1 finished", "2 работают · 1 завершена"), unfolded: true), working, codex, done]
                $0.summary = t("1 needs you", "1 ждёт вас")
                $0.waitingCount = 1
            },
            make("tiles-most", mood: .needsYou) {
                var second = waiting, more = [working, codex, idle, done, working, done]
                second.id = "second"
                for index in more.indices { more[index].id = "more\(index)" }
                $0.revealed = true
                $0.tiles = [waiting, second, others(t("3 working · 2 finished · 1 at rest", "3 работают · 2 завершены · 1 в покое"), unfolded: true)] + more
                $0.summary = t("2 need you", "2 ждут вас")
                $0.waitingCount = 2
            },
            make("tiles-only-others", mood: .working) {
                $0.revealed = true; $0.tiles = [others(t("2 working", "2 работают"))]
            },
            make("tiles-cards", hover: "music") {
                $0.revealed = true; $0.tiles = [meeting, task, music, focus]; $0.handsFree = true; $0.mic = true
                $0.summary = t("All quiet", "Всё тихо")
                $0.line = StatusLine(kind: .lasting, icon: .clock, tint: .meeting, text: t("Design review", "Обзор дизайна"), meta: t("in 5m", "через 5 мин"))
            },
            make("tiles-after-focus") {
                $0.revealed = true; $0.tiles = [idle, held, paused]; $0.summary = t("All quiet", "Всё тихо")
            },
            make("question-tiles", mood: .needsYou) {
                $0.question = Question(session: "api", title: "api", text: t("Needs your OK: running swift test", "Нужно ваше OK: запуск swift test"), kind: .open)
                $0.waitingCount = 1
                $0.revealed = true; $0.tiles = [working]; $0.summary = t("1 working", "1 работает")
            },
            make("mirror") { $0.mirror = true },
        ]
    }
}
