import Foundation
import Testing
@testable import TishkaCore

private func key(_ text: String) -> InstantCommand { .key(try! KeyCombo.parse(text)) }
private func inBrowser(_ text: String) -> InstantCommand { .inBrowser(try! KeyCombo.parse(text)) }
private func inField(_ text: String) -> InstantCommand { .inField(try! KeyCombo.parse(text)) }

/// Which sentences are commands carried out at once, and which are left to a model.
@Suite struct HandsCommandMatchTests {
    @Test(arguments: [
        ("Open Safari.", InstantCommand.open("Safari")), ("open the Calculator app", .open("Calculator")), ("please open Safari", .open("Safari")),
        ("open https://example.com/a?b=c", .open("https://example.com/a?b=c")), ("open ~/Downloads", .open("~/Downloads")),
        ("open the Music folder", .open("~/Music")), ("open www.apple.com", .open("www.apple.com")), ("launch Xcode!", .open("Xcode")), ("start Music", .open("Music")),
        ("open the Downloads folder", .open("Downloads")), ("open settings?", .open("settings")), ("switch to Mail", .open("Mail")), ("open Mail for me", .open("Mail")), ("open the calendar", .open("calendar", whole: true)), ("открой мне почту", .open("почту")), ("go back to Slack", .open("Slack")),
        ("Close Notion.", .quit("Notion")), ("quit the Music app", .quit("Music")), ("exit Slack", .quit("Slack")),
        ("scroll down", .scroll(.down, amount: 6)), ("scroll down a bit", .scroll(.down, amount: 2)), ("Scroll Up a little!", .scroll(.up, amount: 2)),
        ("scroll down a lot", .scroll(.down, amount: 20)),
        ("next tab", key("ctrl+tab")), ("Previous tab.", key("ctrl+shift+tab")), ("close this tab", key("cmd+w")), ("open a new tab", key("cmd+t")),
        ("reopen the last closed tab", key("cmd+shift+t")), ("new window", key("cmd+n")), ("go back", key("cmd+[")), ("reload the page", inBrowser("cmd+r")),
        ("Copy that.", key("cmd+c")), ("paste", key("cmd+v")), ("undo", key("cmd+z")), ("save the file", key("cmd+s")), ("select all", key("cmd+a")),
        ("scroll to the top", key("home")), ("page down", key("pagedown")),
        ("close window", .window("AXCloseButton")), ("minimize", .window("AXMinimizeButton")), ("go full screen", .window("AXFullScreenButton")),
        ("press command+t", key("cmd+t")), ("press Command+Shift+P", key("cmd+shift+p")), ("press command shift p", key("cmd+shift+p")),
        ("press return", key("return")), ("hit the enter key", key("return")), ("press down arrow", key("down")), ("press arrow down", key("down")),
        ("press page down", key("pagedown")), ("press the space bar", key("space")), ("press f5", key("f5")), ("press cmd+,", key("cmd+,")),
        ("press ctrl+alt+delete", key("ctrl+alt+delete")),
        ("press ok", .press("ok")), ("Click on Send.", .press("Send")), ("tap the Share button", .press("the Share button")), ("open the File menu", .press("File")),
        ("press delete", .press("delete")), ("press 5", .press("5")), ("choose option 2", .press("option 2")), ("press next", .press("next")),
        ("type Hello, World.", .type("Hello, World", into: nil)), ("type: a...", .type("a...", into: nil)), ("Type \"as it is.\"", .type("as it is.", into: nil)),
        ("type in 42", .type("42", into: nil)), ("type cats please", .type("cats please", into: nil)), ("type into it", nil),
        ("type Ana into the name field", .type("Ana", into: "name")), ("in the search field type cats", .type("cats", into: "search")),
        ("Открой Сафари", .open("Сафари")), ("запусти приложение Заметки", .open("Заметки")), ("открой папку Загрузки.", .open("Загрузки")),
        ("переключись на Почту", .open("Почту")), ("Тишка, открой, пожалуйста, Сафари", nil), ("Тишка, открой Сафари, пожалуйста", .open("Сафари")),
        ("закрой Telegram", .quit("Telegram")), ("выйди из Notion", .quit("Notion")), ("заверши программу Slack", .quit("Slack")),
        ("прокрути вниз", .scroll(.down, amount: 6)), ("пролистай немного вверх", .scroll(.up, amount: 2)), ("листай вниз чуть-чуть", .scroll(.down, amount: 2)),
        ("вниз", .scroll(.down, amount: 6)), ("ещё ниже", .scroll(.down, amount: 6)), ("листай сильно вверх", .scroll(.up, amount: 20)),
        ("следующая вкладка", key("ctrl+tab")), ("на предыдущую вкладку", key("ctrl+shift+tab")), ("закрой вкладку", key("cmd+w")), ("новая вкладка", key("cmd+t")),
        ("назад", key("cmd+[")), ("вперёд", key("cmd+]")), ("обнови страницу", inBrowser("cmd+r")), ("скопируй это", key("cmd+c")), ("вставь", key("cmd+v")),
        ("отмени последнее действие", key("cmd+z")), ("сохрани", key("cmd+s")), ("выдели всё", key("cmd+a")), ("в самое начало", key("home")),
        ("закрой это окно", .window("AXCloseButton")), ("сверни", .window("AXMinimizeButton")), ("на весь экран", .window("AXFullScreenButton")), ("полный экран", .window("AXFullScreenButton")),
        ("нажми cmd+t", key("cmd+t")), ("нажми энтер", key("return")), ("нажми на ввод", key("return")), ("нажми пробел", key("space")),
        ("нажми стрелку вниз", key("down")), ("нажми эскейп", key("escape")), ("нажми команд шифт т", key("cmd+shift+t")),
        // A letter as it sounds, or as the recogniser has taken it down. Which one «с» is nobody can tell.
        ("нажми команд си", key("cmd+c")), ("Нажми команды Ц", key("cmd+c")), ("нажми команд дабл ю", key("cmd+w")), ("нажми контроль эй", key("ctrl+a")), ("нажми команд с", .press("команд с")),
        ("Press Command Al.", key("cmd+l")), ("Press commandee.", key("cmd+e")), ("Press Commando.", key("cmd+o")), ("press command you", key("cmd+u")), ("press command shift double u", key("cmd+shift+w")),
        ("press command end", key("cmd+end")), ("press see", .press("see")), ("нажми си", .press("си")), ("Нажми команды", .press("команды")), ("Нажми клавишу Ender", key("return")), ("Эндер", key("return")),
        ("Прокрутить вниз", .scroll(.down, amount: 6)), ("Можешь закрыть окно?", .window("AXCloseButton")), ("напечатать открыть дверь", .type("открыть дверь", into: nil)),
        ("нажми ок", .press("ок")), ("Нажми на кнопку «Сохранить».", .press("кнопку «Сохранить»")), ("открой меню Правка", .press("Правка")),
        ("напечатай Привет, мир.", .type("Привет, мир", into: nil)), ("введи в поле поиска коты", .type("коты", into: "поиск")), ("Набери в поиске погода в Софии.", .type("погода в Софии", into: "поиск")), ("введи в поиск", nil), ("в поле поиск введи коты", .type("коты", into: "поиск")),
        ("введи Ана в поле имя", .type("Ана", into: "имя")), ("напечатай «сам текст.»", .type("сам текст.", into: nil)),
        ("write \"as it is\"", .type("as it is", into: nil)), ("напиши «как есть»", .type("как есть", into: nil)), ("напиши слово привет", .type("привет", into: nil)),
        ("enter", key("return")), ("Энтер.", key("return")), ("escape", key("escape")), ("пробел", key("space")), ("refresh", inBrowser("cmd+r")), ("обнови", inBrowser("cmd+r")),
        ("zoom in", key("cmd+plus")), ("увеличь масштаб", key("cmd+plus")), ("отдали", key("cmd+minus")), ("take a screenshot", key("cmd+shift+3")), ("сделай скриншот", key("cmd+shift+3")),
        ("сними экран", key("cmd+shift+3")), ("scroll to top", key("home")), ("go to the bottom", key("end")), ("листай до конца", key("end")),
        ("scroll", .scroll(.down, amount: 6)), ("scroll down more", .scroll(.down, amount: 6)), ("Keep scrolling.", .scroll(.down, amount: 6)), ("scroll a bit", .scroll(.down, amount: 2)),
        ("scroll the page up a little", .scroll(.up, amount: 2)), ("down", .scroll(.down, amount: 6)), ("up a lot", .scroll(.up, amount: 20)),
        ("прокрути", .scroll(.down, amount: 6)), ("листай дальше", .scroll(.down, amount: 6)), ("прокрути страницу вверх", .scroll(.up, amount: 6)), ("полистай ещё немного", .scroll(.down, amount: 2)),
        ("second tab", inBrowser("cmd+2")), ("go to tab 3", inBrowser("cmd+3")), ("switch to the 4th tab", inBrowser("cmd+4")), ("tab number five", inBrowser("cmd+5")), ("the last tab", inBrowser("cmd+9")),
        ("вторая вкладка", inBrowser("cmd+2")), ("перейди на третью вкладку", inBrowser("cmd+3")), ("открой вкладку 4", inBrowser("cmd+4")), ("вкладка номер пять", inBrowser("cmd+5")), ("на последнюю вкладку", inBrowser("cmd+9")),
        ("tab 12", nil), ("this tab", nil), ("tab with the news", nil), ("вкладка с почтой", nil), ("вкладка пятница", nil), ("lastfm tab", nil), ("вкладка вторник", nil),
        ("make it full screen", .window("AXFullScreenButton")), ("выйди из полного экрана", .window("AXFullScreenButton")), ("окно на весь экран", .window("AXFullScreenButton")),
        ("mission control", .open("Mission Control")), ("show all windows", .open("Mission Control")), ("покажи все окна", .open("Mission Control")),
        ("включи ютуб", .open("ютуб")), ("включи телеграм", .open("телеграм")), ("включи свет", nil), ("включи блютуз", nil),
        ("open sound settings", .open("sound settings")), ("зайди в настройки блютуз", .open("настройки блютуз")),
        ("покажи мне календарь", .open("календарь", whole: true)), ("Show me the calendar.", .open("calendar", whole: true)), ("show me the pictures", nil), ("покажи, как открыть Сафари", nil),
        ("show my photos", .open("photos", whole: true)), ("show me the weather", .open("weather", whole: true)), ("покажи почту", .open("почту", whole: true)), ("Можешь выделить всё?", key("cmd+a")), ("выделить всё?", nil),
        ("open the browser", .open("browser")), ("выйди из хрома", .quit("хром")), ("Выйди из почты.", .quit("почта")), ("закрой заметку", .quit("заметку")),
        ("скопируй текст", key("cmd+c")), ("copy the selected text", key("cmd+c")), ("вставь сюда", key("cmd+v")), ("верни вкладку", key("cmd+shift+t")), ("переключи вкладку", key("ctrl+tab")),
        ("вернись на предыдущую страницу", inBrowser("cmd+[")), ("go back a page", inBrowser("cmd+[")), ("the previous page", inBrowser("cmd+[")), ("previous page", inBrowser("cmd+[")), ("распечатай", key("cmd+p")), ("сотри последнее слово", key("alt+backspace")),
        ("заскринь экран", key("cmd+shift+3")), ("сделай скриншот области", key("cmd+shift+4")), ("сделай окно на весь экран", .window("AXFullScreenButton")), ("нажми бекспейс", .press("бекспейс")),
    ] as [(String, InstantCommand?)])
    func instantCommands(said: String, command: InstantCommand?) {
        #expect(InstantCommand.match(said) == command.map { [$0] })
    }

    /// One thing to say, and several to do.
    @Test(arguments: [
        ("press Tab three times", Array(repeating: key("tab"), count: 3)), ("Press the down arrow twice.", [key("down"), key("down")]), ("press Next 2 times", [.press("Next"), .press("Next")]),
        ("нажми таб три раза", Array(repeating: key("tab"), count: 3)), ("нажми энтер дважды", [key("return"), key("return")]), ("прокрути вниз 2 раза", [.scroll(.down, amount: 6), .scroll(.down, amount: 6)]),
        ("press Tab 20 times", Array(repeating: key("tab"), count: 20)), ("type ha 3 times", [.type("ha 3 times", into: nil)]), ("press Tab 100 times", nil), ("press Tab many times", nil),
        ("Search this page for cats and dogs.", [key("cmd+f"), .seek("cats and dogs")]), ("find the word price on this page", [key("cmd+f"), .seek("price")]),
        ("найди на странице слово цена", [key("cmd+f"), .seek("цена")]), ("найди «Итого» в этом документе и нажми энтер", [key("cmd+f"), .seek("Итого"), key("return")]),
        ("search this page for copy and paste", [key("cmd+f"), .seek("copy and paste")]), ("find the phrase terms of use in this document", [key("cmd+f"), .seek("terms of use")]),
        ("find the cheapest one on this page", nil), ("search this page for my name", nil), ("найди на странице цену", nil), ("search the page", nil),
        // What is meant and not how it is written; and what more there is to be done with it.
        ("search this page for typos", nil), ("search the document for all the dates", nil), ("search this page for what he said about taxes", nil), ("search this text for spelling mistakes", nil),
        ("find the word count in this document", nil), ("find the words I misspelled in this document", nil), ("find the phrase about refunds in this text", nil), ("найди в тексте фразу про возврат денег", nil),
        ("search this document for price and replace it with cost", nil), ("search this page for errors and fix them", nil), ("найди в этом документе слово цена и замени на стоимость", nil),
        ("search this page for unsubscribe and click it", nil),
        // Before it can be pasted it has to be on the clipboard. Saved it is without a word.
        ("take a screenshot and paste it", [key("cmd+ctrl+shift+3"), key("cmd+v")]), ("take a screenshot, open Notes and paste it", [key("cmd+ctrl+shift+3"), .open("Notes"), key("cmd+v")]),
        ("take a screenshot and copy it", [key("cmd+ctrl+shift+3")]), ("Сделай скриншот и сохрани.", [key("cmd+shift+3")]),
        ("сделай скриншот, открой Заметки и вставь", [key("cmd+ctrl+shift+3"), .open("Заметки"), key("cmd+v")]), ("take a screenshot and open Notes", [key("cmd+shift+3"), .open("Notes")]),
        ("next song and volume 30", [.mac(.music(.next)), .mac(.sound(.level(30)))]), ("открой Заметки и сделай потише", [.open("Заметки"), .mac(.sound(.quieter))]),
        ("Safari on the left and Notes on the right", [.open("Safari", whole: true), .mac(.place(.left)), .open("Notes", whole: true), .mac(.place(.right))]),
        ("поставь Сафари слева, а Заметки справа", [.open("Сафари", whole: true), .mac(.place(.left)), .open("Заметки", whole: true), .mac(.place(.right))]),
        ("Put Safari and Notes side by side.", [.open("Safari", whole: true), .mac(.place(.left)), .open("Notes", whole: true), .mac(.place(.right))]),
        ("открой Сафари и Заметки рядом", [.open("Сафари", whole: true), .mac(.place(.left)), .open("Заметки", whole: true), .mac(.place(.right))]),
        ("сделай сафари слева", [.open("сафари", whole: true), .mac(.place(.left))]),
        ("сафари слева заметки справа", [.open("сафари", whole: true), .mac(.place(.left)), .open("заметки", whole: true), .mac(.place(.right))]),
        ("put Safari left and Notes right", nil), ("put Safari left and Notes to the right", [.open("Safari", whole: true), .mac(.place(.left)), .open("Notes", whole: true), .mac(.place(.right))]),
        ("поставь рядом Сафари и Заметки", [.open("Сафари", whole: true), .mac(.place(.left)), .open("Заметки", whole: true), .mac(.place(.right))]),
        ("Safari next to Notes", [.open("Safari", whole: true), .mac(.place(.left)), .open("Notes", whole: true), .mac(.place(.right))]),
        ("click the button next to the price", [.press("the button next to the price")]), ("what is on the left", nil), ("кто слева", nil), ("the text on the left is wrong", nil),
        ("open Safari and maximize it", [.open("Safari"), .mac(.place(.full))]), ("open Notes, then move it to the left and type hello", [.open("Notes"), .mac(.place(.left)), .type("hello", into: nil)]),
        ("открой Заметки и разверни их", [.open("Заметки"), .mac(.place(.full))]), ("open Pages and make it bold", nil),
        ("открой Сафари на весь экран", [.open("Сафари", whole: true), .window("AXFullScreenButton")]), ("Make Safari full screen.", [.open("Safari", whole: true), .window("AXFullScreenButton")]),
        ("сверни Телеграм", [.open("Телеграм", whole: true), .window("AXMinimizeButton")]), ("minimize the Safari window", [.open("Safari", whole: true), .window("AXMinimizeButton")]),
        ("Закрой окно Сафари.", [.open("Сафари", whole: true), .window("AXCloseButton")]), ("close the Safari window", [.open("Safari", whole: true), .window("AXCloseButton")]),
        ("закрой последние три вкладки", nil), ("закрой все окна", nil), ("закрой окно и открой Сафари", [.window("AXCloseButton"), .open("Сафари")]),
        ("поставь окно слева а Сафари справа", [.mac(.place(.left)), .open("Сафари", whole: true), .mac(.place(.right))]),
        ("Сафари на левую половину экрана", [.open("Сафари", whole: true), .mac(.place(.left))]), ("Поставь в Safari слева", [.open("Safari", whole: true), .mac(.place(.left))]),
        ("Сафари в левую половину а Заметки в правую", [.open("Сафари", whole: true), .mac(.place(.left)), .open("Заметки", whole: true), .mac(.place(.right))]),
        ("открой новую вкладку в хроме", [.open("хром", whole: true), key("cmd+t")]), ("open a new tab in Safari", [.open("Safari", whole: true), key("cmd+t")]), ("next tab in the document", nil),
        ("скопируй всё", [key("cmd+a"), key("cmd+c")]), ("сотри весь текст", [key("cmd+a"), key("backspace")]), ("удали всё", nil),
        ("очисти поле", [inField("cmd+a"), key("backspace")]), ("Clear the search field and type cats.", [inField("cmd+a"), key("backspace"), .type("cats", into: nil)]),
        ("поставь музыку на паузу и открой Зум", [.mac(.music(.pause)), .open("Зум")]), ("введи в поиск кошки и собаки", [.type("кошки и собаки", into: "поиск")]),
        ("введи в поиск погода и нажми энтер", [.type("погода", into: "поиск"), key("return")]),
        ("open Keynote and play", nil), ("press Tab, next", [.press("Tab, next")]), ("open Zoom and mute", nil),   // for the app in front, if anything
        ("pause and open Safari", [.mac(.music(.pause)), .open("Safari")]), ("разверни на весь экран", [.window("AXFullScreenButton")]),
        ("next song and lock the screen", nil), ("press the button on the right", [.press("the button on the right")]), ("scroll to the left", nil), ("turn to the left", nil),
        ("new note", [.open("Notes"), key("cmd+n")]), ("Создай заметку", [.open("Notes"), key("cmd+n")]), ("новая заметка и напечатай молоко", [.open("Notes"), key("cmd+n"), .type("молоко", into: nil)]),
    ] as [(String, [InstantCommand]?)])
    func whatTakesSeveral(said: String, steps: [InstantCommand]?) {
        #expect(InstantCommand.steps(said) == steps)
    }

    @Test(arguments: [
        "quit", "open", "open Calendar and move standup to 3", "open my email to Ana", "send it", "open terminal in this folder", "press fn+f5",
        "scroll sideways", "what is open", "reopen Safari", "stop", "press it", "click this", "type my address", "type the password", "type it again",
        "type today's date", "close the tab with the news", "copy the first paragraph", "undo the last three changes", "save it as a PDF",
        "открой почту и напиши Ане", "открой файл в редакторе", "ещё", "дальше", "more", "вкладка", "отмена", "нажми её", "нажми сюда", "напечатай мой адрес",
        "введи пароль", "напечатай текст этого письма", "закрой все окна, кроме этого", "скопируй первый абзац", "сохрани это в папку проекта",
        "write a poem", "write hello", "напиши Ане", "напиши текст для открытки", "type a letter to my landlord", "type a short reply", "напечатай ответ на это письмо", "увеличь", "take a screenshot and send it to Ana",
        "search for cats", "find the cheapest flight on Google", "google it", "google this error", "загугли это слово",
        // Text without an end that goes on with something to do.
        "type hello and send it to Ana", "напечатай привет и отправь", "type hello, then submit", "search YouTube for jazz and play the first video",
        // What is quoted is not all there is to it.
        "write \"I'm late\" to Ana", "open Messages, write \"I'm late\" to Ana and press enter", "напиши «я опоздаю» Ане", "type \"hello\" to Ana", "Can you write \"good morning\" in Japanese?",
        "напиши слова поддержки Ане", "write the phrase of the day", "write the word hello to Ana",
        "google the address and email it to Ana", "google who won the match and let me know", "google the ISBN and check the price", "google what I copied", "Google Chrome keeps crashing",
        "загугли курс доллара и сообщи", "google the article and turn it into a list", "загугли рецепт и перескажи", "загугли адрес и построй маршрут",
        // Only somebody knows it who sees the screen, or knows them.
        "google the selected text", "google the error on the screen", "google what this error means", "google my flight number", "google him", "open YouTube and find me something funny",
        "загугли выделенное", "загугли что у меня в буфере", "загугли название этой песни", "загугли адрес из последнего письма", "загугли моё имя", "найди в сети принтер",
        "Google is down", "Google released a new phone today", "Google won't open", "google me a recipe",
        "open YouTube and close this tab",
        // What a browser has itself, and what takes more than a search.
        "open Safari and find the settings", "открой Safari и найди вкладку с почтой", "find the word milk in Safari", "open Chrome and find out who won", "open Google and find out who won",
        "open Safari and find my flight", "открой хром и найди это", "найди билеты в оперу", "open Safari, find cats and play the first video", "выйди из системы", "show me where the settings are", "покажи мне, где настройки",
        "нажми кнопку", "нажми на ссылку", "загугли рецепт борща и сохрани в заметки", "google hotels in Sofia, then book the cheapest", "открой ютуб, найди котов и включи первое видео", "open YouTube and find it", "найди письмо от Ани", "найди в почте счёт", "youtube",
        // What is there already, and theirs.
        "open Chrome and find the email from Ana", "open Chrome and find me all emails from Ana", "open Chrome and find invoices from March",
        "открой хром и найди документы по сделке", "открой хром и найди счета за март", "открой хром и найди заказы за март", "открой хром и найди чаты с Леной", "открой хром и найди мне последние непрочитанные письма", "open Safari and find the article I was reading", "open Safari and find where I left off", "open Chrome and look up the order I placed yesterday",
        "open Chrome and search for the thing Ana sent me", "switch to Chrome and find the pull request", "find the invoice in Chrome", "find cats in Chrome", "найди ошибку в браузере",
        "открой Chrome и найди письмо от банка", "открой Chrome и найди последний скачанный файл", "открой Safari и найди статью которую я читал утром", "открой Safari и найди где я остановился",
        "открой Safari найди в Telegram Лену", "открой браузер найди документ с бюджетом", "открой браузер и найди чат с поддержкой",
        "open Safari and find me something funny", "открой Safari и найди что-нибудь смешное",
        // Its verb stands at the end.
        "назад прокрути страницу", "звук на 10 прибавь", "скриншот вставь сюда",
        // A thing on the screen, and no app that is called so.
        "show me the code", "show code", "show me the numbers", "show me the notes", "show preview", "покажи часы", "покажи телефон", "покажи контакты", "включи телефон", "выйди из просмотра",
        "close the preview window", "maximize the preview window", "move the preview window to the right", "закрой окно сообщения",
        "move cursor left", "передвинь курсор влево", "перенеси фотографии вниз", "перенеси контакты наверх", "перетащи музыку вправо",
        // Of what they have just made nobody but the model knows, and a question is no order.
        "make a new one", "создай новую", "copy all of it", "верни предыдущую", "удалить весь текст?", "стереть всё?",
    ])
    func whatIsLeftToAModel(said: String) {
        #expect(InstantCommand.steps(said) == nil)
    }

    /// Several in one sentence, each of which has to be one: half of what somebody wants is not what they want.
    @Test(arguments: [
        ("open Notes and press cmd+n", [.open("Notes"), key("cmd+n")]),
        // As the README has them.
        ("open Notes and press Command N", [.open("Notes"), key("cmd+n")]), ("type hello in the Search field", [.type("hello", into: "Search")]),
        ("open Notes, press Command N and type milk", [.open("Notes"), key("cmd+n"), .type("milk", into: nil)]),
        ("открой Заметки и нажми Command N", [.open("Заметки"), key("cmd+n")]), ("напечатай привет в поле Поиск", [.type("привет", into: "Поиск")]),
        ("открой Заметки, нажми Command N и напечатай молоко", [.open("Заметки"), key("cmd+n"), .type("молоко", into: nil)]),
        ("нажми Сохранить", [.press("Сохранить")]), ("прокрути вниз", [.scroll(.down, amount: 6)]), ("закрой окно", [.window("AXCloseButton")]),
        ("google cats and scroll down", [.open("https://www.google.com/search?q=cats"), .scroll(.down, amount: 6)]),
        ("open Safari and search for cats", [.open("Safari"), .open("https://www.google.com/search?q=cats")]), ("Open the browser and find cats.", [.open("browser"), .open("https://www.google.com/search?q=cats")]),
        ("открой Safari найди cats", [.open("Safari"), .open("https://www.google.com/search?q=cats")]), ("открой браузер и найди мне там cats", [.open("браузер"), .open("https://www.google.com/search?q=cats")]),
        ("поищи cats в хроме", [.open("хром"), .open("https://www.google.com/search?q=cats")]), ("google cats in Chrome and scroll down", [.open("Chrome"), .open("https://www.google.com/search?q=cats"), .scroll(.down, amount: 6)]),
        ("загугли cats в браузере", [.open("браузер"), .open("https://www.google.com/search?q=cats")]), ("open Safari and find me a cat", [.open("Safari"), .open("https://www.google.com/search?q=a%20cat")]),
        ("Open Safari and find the best cat.", [.open("Safari"), .open("https://www.google.com/search?q=the%20best%20cat")]), ("open Safari and look up the Louvre", [.open("Safari"), .open("https://www.google.com/search?q=the%20Louvre")]),
        ("open Safari and find chat gpt", [.open("Safari"), .open("https://www.google.com/search?q=chat%20gpt")]),
        ("google tickets in opera", [.open("https://www.google.com/search?q=tickets%20in%20opera")]),
        ("закрой вкладку в хроме", [.open("хром", whole: true), .key(KeyCombo(modifiers: .command, key: "w"))]),
        ("type dear Ana and tell her I am late", [.type("dear Ana and tell her I am late", into: nil)]), ("напечатай привет и сохрани", [.type("привет", into: nil), key("cmd+s")]),
        ("type «hello and send it»", [.type("hello and send it", into: nil)]),
        ("Open Notes, press command n, then type buy milk and eggs.", [.open("Notes"), key("cmd+n"), .type("buy milk and eggs", into: nil)]),
        ("type hello and press enter", [.type("hello", into: nil), key("return")]),
        ("type \"one and press two\" and press enter", [.type("one and press two", into: nil), key("return")]),
        ("new tab. Type cats. Press enter.", [key("cmd+t"), .type("cats", into: nil), key("return")]),
        ("press Black and White", [.press("Black and White")]),
        ("select all, copy, next tab, paste", [key("cmd+a"), key("cmd+c"), key("ctrl+tab"), key("cmd+v")]),
        ("открой Заметки и нажми новая заметка", [.open("Заметки"), .press("новая заметка")]),
        ("Открой Сафари, новая вкладка, напечатай погода в Москве, затем нажми ввод.", [.open("Сафари"), key("cmd+t"), .type("погода в Москве", into: nil), key("return")]),
        ("выдели всё и скопируй", [key("cmd+a"), key("cmd+c")]),
        ("напечатай раз, два и три", [.type("раз, два и три", into: nil)]),
        // A command that is a word like any other is a part of the text, unless quotation marks end it.
        ("type sales went up and down", [.type("sales went up and down", into: nil)]), ("type please sign and return", [.type("please sign and return", into: nil)]),
        ("type please clear the cache and refresh", [.type("please clear the cache and refresh", into: nil)]), ("type walk in and back", [.type("walk in and back", into: nil)]),
        ("type look closer and zoom in", [.type("look closer and zoom in", into: nil)]), ("type there and back", [.type("there and back", into: nil)]),
        ("напечатай купи молоко и сделай заметку", [.type("купи молоко и сделай заметку", into: nil)]), ("напечатай цены идут вверх и вниз", [.type("цены идут вверх и вниз", into: nil)]),
        ("type \"cats\", tab and type \"dogs\"", [.type("cats", into: nil), key("tab"), .type("dogs", into: nil)]), ("напечатай привет и энтер", [.type("привет", into: nil), key("return")]),
        ("type Ana into the name field, tab, type Berlin", [.type("Ana", into: "name"), key("tab"), .type("Berlin", into: nil)]),
        ("write the word \"hello\"", [.type("hello", into: nil)]), ("напечатай слово «привет» и нажми энтер", [.type("привет", into: nil), key("return")]),
        ("type wait, breathe and scroll", [.type("wait, breathe and scroll", into: nil)]), ("type hello and scroll down", [.type("hello", into: nil), .scroll(.down, amount: 6)]),
        ("press up and down", [.press("up and down")]), ("scroll down and up", [.scroll(.down, amount: 6), .scroll(.up, amount: 6)]),
        // Somebody who goes on where the last sentence ended.
        ("And then press command N.", [key("cmd+n")]), ("и нажми ввод", [key("return")]), ("А теперь вниз", [.scroll(.down, amount: 6)]),
        ("then open Notes and scroll down", [.open("Notes"), .scroll(.down, amount: 6)]),
        // As the recogniser writes Russian: with no comma, and often without the "and".
        ("Открой заметки нажми command n и напечатай молоко", [.open("заметки"), key("cmd+n"), .type("молоко", into: nil)]),
        ("Открой Telegram нажми на поиск и напечатай Лёва", [.open("Telegram"), .press("поиск"), .type("Лёва", into: nil)]),
        ("Открой Safari открой новую вкладку и напечатай погоду в Софии", [.open("Safari"), key("cmd+t"), .type("погоду в Софии", into: nil)]),
        ("Напечатай погоду в Софии нажми энтер", [.type("погоду в Софии", into: nil), key("return")]), ("Скопируй вставь", [key("cmd+c"), key("cmd+v")]),
        ("Напечатай привет нажми отправить", [.type("привет", into: nil), .press("отправить")]), ("Сделай погромче включи следующий трек", [.mac(.sound(.louder)), .mac(.music(.next))]),
        ("Открой заметки поставь их слева", [.open("заметки"), .mac(.place(.left))]), ("Поставь Safari слева открой заметки справа", [.open("Safari", whole: true), .mac(.place(.left)), .open("заметки", whole: true), .mac(.place(.right))]),
        ("Put Safari on the left end notes on the right.", [.open("Safari", whole: true), .mac(.place(.left)), .open("notes", whole: true), .mac(.place(.right))]),
        // There a verb is no more than a word of the text, or of a name.
        ("напечатай Саше открой дверь", [.type("Саше открой дверь", into: nil)]), ("напечатай открой дверь", [.type("открой дверь", into: nil)]),
        ("нажми кнопку сохрани изменения", [.press("кнопку сохрани изменения")]), ("нажми на сохрани изменения", [.press("сохрани изменения")]),
        ("найди на странице слово открой", [key("cmd+f"), .seek("открой")]), ("открой приложение Найди друзей", [.open("Найди друзей")]),
        // "New line" comes as one.
        ("Напечатай привет\nКак дела", [.type("привет\nКак дела", into: nil)]),
        ("Можешь открыть заметки и напечатать молоко", [.open("заметки"), .type("молоко", into: nil)]),
        // Behind an app it is clear what a new one is.
        ("open Notes and create a new one", [.open("Notes"), key("cmd+n")]), ("Открой заметки создай новую", [.open("заметки"), key("cmd+n")]),
        // «Если…» is a text with a verb in it. And what has none before a verb is still a command, if it is none of its words.
        ("Напечатай если не открывается нажми обновить", [.type("если не открывается нажми обновить", into: nil)]), ("напечатай чтобы войти нажми на кнопку войти", [.type("чтобы войти нажми на кнопку войти", into: nil)]),
        ("новая вкладка открой ютуб", [key("cmd+t"), .open("ютуб")]), ("новая заметка вставь", [.open("Notes"), key("cmd+n"), key("cmd+v")]), ("выдели всё скопируй", [key("cmd+a"), key("cmd+c")]),
        ("сделай скриншот вставь", [key("cmd+ctrl+shift+3"), key("cmd+v")]),
        // One command, with its verb at the end.
        ("вверх прокрути", [.scroll(.up, amount: 6)]), ("а теперь немного вверх прокрути", [.scroll(.up, amount: 2)]), ("вниз пролистай страницу пожалуйста", [.scroll(.down, amount: 6)]), ("наверх прокрути", [key("home")]),
    ] as [(String, [InstantCommand])])
    func severalInOneSentence(said: String, steps: [InstantCommand]) {
        #expect(InstantCommand.steps(said) == steps)
    }

    /// The words go into an address as they are.
    @Test(arguments: [
        ("Google cats in Sofia.", "https://www.google.com/search?q=cats%20in%20Sofia"), ("search the web for \"a&b=c\"", "https://www.google.com/search?q=%22a%26b%3Dc%22"),
        ("search Google for cats and dogs", "https://www.google.com/search?q=cats%20and%20dogs"), ("search YouTube for jazz", "https://www.youtube.com/results?search_query=jazz"),
        ("загугли ёж", "https://www.google.com/search?q=%D1%91%D0%B6"), ("найди в гугле ёж", "https://www.google.com/search?q=%D1%91%D0%B6"),
        ("Поищи мне в интернете ёж", "https://www.google.com/search?q=%D1%91%D0%B6"), ("найди ёж на ютубе", "https://www.youtube.com/results?search_query=%D1%91%D0%B6"),
        ("найди на YouTube jazz", "https://www.youtube.com/results?search_query=jazz"), ("search for jazz on YouTube", "https://www.youtube.com/results?search_query=jazz"),
        ("open YouTube and search for jazz", "https://www.youtube.com/results?search_query=jazz"), ("Go to Google and look up jazz.", "https://www.google.com/search?q=jazz"),
        ("открой ютуб и найди там ёж", "https://www.youtube.com/results?search_query=%D1%91%D0%B6"), ("зайди в гугл, поищи ёж", "https://www.google.com/search?q=%D1%91%D0%B6"),
        // One word after it is no command here.
        ("google copy and paste", "https://www.google.com/search?q=copy%20and%20paste"), ("Google Maps", "Google Maps"),
        // A side is one of the words there, and no place for a window.
        ("google hotels next to the Eiffel Tower", "https://www.google.com/search?q=hotels%20next%20to%20the%20Eiffel%20Tower"), ("google pain on the left side", "https://www.google.com/search?q=pain%20on%20the%20left%20side"),
        ("google chat gpt on the web", "https://www.google.com/search?q=chat%20gpt%20on%20the%20web"), ("google keep calm and carry on", "https://www.google.com/search?q=keep%20calm%20and%20carry%20on"),
        ("search YouTube for parking on the right", "https://www.youtube.com/results?search_query=parking%20on%20the%20right"), ("загугли ёж справа", "https://www.google.com/search?q=%D1%91%D0%B6%20%D1%81%D0%BF%D1%80%D0%B0%D0%B2%D0%B0"),
        ("google things to do this weekend", "https://www.google.com/search?q=things%20to%20do%20this%20weekend"), ("google is it safe to eat", "https://www.google.com/search?q=is%20it%20safe%20to%20eat"),
        ("открой ютуб найди там ёж", "https://www.youtube.com/results?search_query=%D1%91%D0%B6"), ("загугли ёж сделай", "https://www.google.com/search?q=%D1%91%D0%B6%20%D1%81%D0%B4%D0%B5%D0%BB%D0%B0%D0%B9"),
        ("загугли этапы ёж", "https://www.google.com/search?q=%D1%8D%D1%82%D0%B0%D0%BF%D1%8B%20%D1%91%D0%B6"), ("search YouTube for My Way", "https://www.youtube.com/results?search_query=My%20Way"),
        // About the browser, and not to be searched for in it.
        ("google how to do it in Safari", "https://www.google.com/search?q=how%20to%20do%20it%20in%20Safari"), ("google what's new in Safari", "https://www.google.com/search?q=what%27s%20new%20in%20Safari"),
        ("google dark tabs in Safari", "https://www.google.com/search?q=dark%20tabs%20in%20Safari"),
    ]) func whatIsSearchedForOnTheWeb(said: String, address: String) {
        #expect(InstantCommand.steps(said) == [.open(address)])
    }

    @Test func aLetterIsNoListOfCommands() {
        func dictated(_ count: Int) -> String { "type " + Array(repeating: "undo", count: count).joined(separator: ", ") }
        #expect(InstantCommand.steps(dictated(13))?.count == 13)
        #expect(InstantCommand.steps(dictated(14)) == [.type(String(dictated(14).dropFirst(5)), into: nil)])
    }

    /// Beyond doubt: it begins with what one does with a screen, or with something that only a computer has.
    @Test func whatIsForHisHandsIsToldByHowItBegins() {
        for said in ["click the third link", "press on the third link and wait", "type the address into the form", "Double-click the first file", "scroll down until you see the comments",
                     "close all the windows", "turn off Bluetooth", "Open the message and reply that I agree", "close every tab but this one", "Hey Tishka, please open the page about refunds",
                     "Тишка, нажми на третью ссылку", "Включите Bluetooth", "закрой все окна", "перетащи файл отчёт в папку Работа", "введи в форму адрес", "открой последнее письмо и ответь",
                     "Открой в Chrome YouTube и найди видео про котиков", "Поставь видео на паузу", "включи следующее видео", "Зайди на сайт банка", "перейди в браузер и обнови"] {
            #expect(InstantCommand.isForHands(said), "\(said)")
        }
        for said in ["what should I open", "find a flight to Berlin", "write to Ana", "select a name for the cat", "typewriters are fun", "open source licences", "type of fish without bones",
                     "press release for the launch", "Press on with the story", "close friends of Napoleon", "Close to a hundred people came", "switch to English", "перейди на русский",
                     "выбери имя коту", "выдели главное", "напиши Ане", "открытки к празднику", "hello", "",
                     "Close enough, thanks", "Close with a warmer sentence", "Quit being so formal", "Turn off the sarcasm", "Launch date of the new MacBook", "Type faster, I'm in a hurry",
                     "Open letter to the mayor, proofread it: dear mayor, the park is dirty", "Close call today, a car nearly hit me", "Open up a little, how was your day", "Tap dancing for beginners",
                     "Включи режим пирата", "Выключи занудство", "Включи в список ещё молоко", "Разверни ответ подробнее", "Сверни ответ до двух предложений", "Вставь туда шутку",
                     "Закрой тему, давай о другом", "Открой секрет, как ты это делаешь", "Открой мне глаза на эту ситуацию", "Введи меня в курс дела", "Поставь себя на моё место", "Поставь в письме другую подпись", "Перейди к делу", "Останови меня, если я не прав", "Закрыть ипотеку досрочно или копить дальше"] {
            #expect(!InstantCommand.isForHands(said), "\(said)")
        }
    }

    /// The hands know nothing of the coding agents and of the file about the user, and only the chat can show the way.
    @Test func whatOnlyTheChatKnowsIsForTheChat() {
        let me = "I live in Lisbon. Мама: Елена. Ana Silva is my colleague, my brother is Jo. Аня и Сергей работают со мной в Notes."
        for said in ["Open Notes and write down what the agents have finished", "Open System Settings and show me where to change the wallpaper", "open the one that is cheaper, or is it the other?",
                     "Открой Заметки и запиши, что сделали агенты", "открой настройки и покажи, где сменить обои", "нажмите ли вы это? да"] {
            #expect(InstantCommand.isForChat(said, me: ""), "\(said)")
        }
        for said in ["type my address", "Open Mail and write to Ana", "open mail and write to ana that i'm late", "Open Mail and send Jo the photo", "Open Mail and write to mum that I'm late",
                     "Open Maps and show the way home", "Open Mail and send it to me", "введи мой адрес", "открой наш сайт", "открой почту и напиши ане", "Открой Почту и напиши Сергею",
                     "Открой Почту и напиши маме, что я опоздаю", "Открой Почту и напиши Елене", "Открой Карты и построй маршрут домой", "Открой Почту и отправь это мне"] {
            #expect(InstantCommand.isForChat(said, me: me) && !InstantCommand.isForChat(said, me: " \n"), "\(said)")
        }
        for said in ["Open Notes and write a list", "open Safari and find a flight to Berlin", "Открой Заметки и напиши список покупок", "нажми на третью ссылку", "open Telegram and write to Boris"] {
            #expect(!InstantCommand.isForChat(said, me: me), "\(said)")
        }
    }

    @Test func whatASentenceOpensFirst() {
        #expect(InstantCommand.opening("Open Notes and write a list") == [.open("Notes")] && InstantCommand.opening("открой Сафари, найди билеты в Берлин") == [.open("Сафари")])
        #expect(InstantCommand.opening("Открой Safari найди билеты до Праги") == [.open("Safari")] && InstantCommand.opening("Открой фото отправь его Анне") == nil)
        #expect(InstantCommand.opening("Tishka, open example.com then read the news to me") == [.open("example.com")])
        #expect(InstantCommand.opening("open Mail, write a letter to Ana and send it") == [.open("Mail")] && InstantCommand.opening("Open the message and reply") == [.open("message", whole: true)])
        // One of theirs, whatever app is called so.
        for said in ["Open the photo and rotate it", "Open the screenshot and then crop it", "открой фото и обрежь его", "Photos on the left, but nobody can see them", "Open the photos and send all of them to Ana",
                     "open the photos and please send them", "открой фото и отправь все из них Анне"] {
            #expect(InstantCommand.opening(said) == nil, "\(said)")
            // Nor while it is still being said.
            let words = said.split(separator: " ")
            #expect(!words.indices.contains { InstantCommand.begun(words[...$0].joined(separator: " ")) > 0 }, "\(said)")
        }
        for said in ["open Notes", "press Save and write a list", "find Notes and open it", "write a list, open Notes", "open my email to Ana and answer it", ""] {
            #expect(InstantCommand.opening(said) == nil || InstantCommand.opening(said) == [.open("my email")], "\(said)")
        }
    }

    /// While somebody still speaks: nobody has to wait for more of a sentence that is whole, and none may be cut in two.
    @Test func aSentenceThatIsWholeIsKnownBeforeItsPause() {
        for whole in ["Open Safari", "next tab", "Нажми Сохранить", "открой Заметки и нажми ввод", "пауза", "lock the screen", "вниз"] {
            #expect(InstantCommand.isWhole(whole), "\(whole)")
        }
        for more in ["google cats", "Open", "open Notes and", "open the", "press", "type hello", "напечатай привет", "открой Заметки и", "нажми на", "what is on my screen", "",
                     "Safari on the left", "my back hurts on the right"] {
            #expect(!InstantCommand.isWhole(more), "\(more)")
        }
    }

    @Test(arguments: [
        ("Hey Tishka, lock the screen please.", MacCommand.lock), ("lock my mac", .lock), ("lock the screen, please.", .lock),
        ("Can you please turn off dark mode?", .light), ("tishka pause", .music(.pause)), ("TISHKA, PAUSE THE MUSIC!", .music(.pause)),
        ("stop the music", .music(.pause)), ("play", .music(.play)), ("resume the song", .music(.play)), ("next", .music(.next)),
        ("skip this track", .music(.next)), ("previous song", .music(.previous)), ("go back a track", .music(.previous)),
        ("copy the text on screen", .screenText), ("grab all the text from my screen", .screenText),
        ("read the QR code on screen", .screenCode), ("scan this barcode", .screenCode), ("scan qr", .screenCode),
        ("sleep the display", .sleepDisplay), ("turn off my screen", .sleepDisplay), ("empty the trash", .emptyTrash), ("empty my bin", .emptyTrash),
        ("eject all", .eject), ("eject everything", .eject), ("eject all the drives", .eject),
        ("dark mode", .dark), ("turn on dark mode", .dark), ("switch to dark mode", .dark), ("dark mode on", .dark),
        ("light mode", .light), ("use light mode", .light), ("toggle dark mode", .toggleDark),
        ("hide desktop icons", .hideIcons), ("clean up my desktop", .hideIcons), ("show desktop icons", .showIcons), ("show the desktop icons", .showIcons),
        ("what's on port 3000?", .port(3000)), ("whats running on port 8080", .port(8080)), ("who's on port 1", .port(1)), ("what is on port 65535", .port(65535)),
        ("kill port 3000", .stopPort(3000)), ("stop port 3000", .stopPort(3000)), ("free whatever's on port 5173", .stopPort(5173)),
        ("kill the process on port 80", .stopPort(80)),
        ("Тишка, заблокируй экран", .lock), ("скопируй весь текст с экрана, пожалуйста", .screenText), ("отсканируй QR-код на экране", .screenCode),
        ("считай куар код", .screenCode), ("погаси экран", .sleepDisplay), ("очисти корзину", .emptyTrash), ("извлеки все диски", .eject),
        ("тёмная тема", .dark), ("светлая тема", .light), ("включи тёмную тему", .dark), ("темный режим", .dark), ("светлую тему", .light), ("выключи тёмный режим", .light),
        ("переключи тему", .toggleDark), ("спрячь значки с рабочего стола", .hideIcons), ("скрой иконки", .hideIcons), ("верни значки", .showIcons),
        ("пауза", .music(.pause)), ("останови музыку", .music(.pause)), ("включи музыку", .music(.play)), ("продолжи", .music(.play)),
        ("следующий трек", .music(.next)), ("включи следующий трек", .music(.next)), ("Можешь сделать погромче?", .sound(.louder)), ("пропусти эту песню", .music(.next)), ("предыдущая песня", .music(.previous)),
        ("что на порту 3000?", .port(3000)), ("кто слушает на порту 8080", .port(8080)), ("освободи порт 3000", .stopPort(3000)),
        ("убей процесс на порту 5173", .stopPort(5173)), ("эй, Тишка, можешь заблокировать экран?", .lock),
        ("volume up", .sound(.louder)), ("turn it up a bit", .sound(.louder)), ("turn down the music", .sound(.quieter)), ("quieter, please", .sound(.quieter)),
        ("mute", .sound(.off)), ("mute the sound", .sound(.off)), ("unmute", .sound(.on)), ("set the volume to 30 percent", .sound(.level(30))), ("volume 5", .sound(.level(5))),
        ("full volume", .sound(.level(100))), ("сделай погромче", .sound(.louder)), ("громче", .sound(.louder)), ("прибавь звук", .sound(.louder)), ("чуть тише", .sound(.quieter)),
        ("turn the sound off", .sound(.off)), ("sound off", .sound(.off)), ("sound on", .sound(.on)), ("turn the sound back on", .sound(.on)), ("без звука", .sound(.off)), ("сделай звук потише", .sound(.quieter)), ("volume fifty percent", .sound(.level(50))), ("half volume", .sound(.level(50))),
        ("громкость тридцать", .sound(.level(30))), ("звук на половину", .sound(.level(50))), ("громкость сто", .sound(.level(100))), ("громкость на пять", .sound(.level(5))), ("volume purple", nil),
        ("turn off the music", .music(.pause)), ("выключи музыку", .music(.pause)),
        ("move the window to the left", .place(.left)), ("put it on the right side of the screen", nil), ("put the window on the right side of the screen", .place(.right)), ("snap left", .place(.left)), ("Top half.", .place(.top)),
        ("maximize", .place(.full)), ("maximize the window", .place(.full)), ("center the window", .place(.center)), ("center the window on the screen", .place(.center)), ("передвинь окно правее", nil), ("отправь окно Лёве", nil), ("window left", .place(.left)),
        ("окно влево", .place(.left)), ("поставь окно справа", .place(.right)), ("перемести окно в правую половину экрана", .place(.right)), ("левая половина", .place(.left)),
        ("прижми окно к нижнему краю", .place(.bottom)), ("разверни окно", .place(.full)), ("окно по центру", .place(.center)), ("the window to the left is closed", nil), ("the window on the right", nil), ("it left", nil), ("его слева", nil), ("окно справа", nil), ("в правой половине", nil),
        ("окно налево", .place(.left)), ("make it fill the screen", nil), ("make the window fill the screen", .place(.full)), ("center", nil), ("center it", nil), ("maximize it", nil), ("left", nil), ("слева", nil),
        ("bring the windows back", .desktop), ("верни окна", .desktop), ("show the desktop", .desktop), ("minimize everything", .desktop), ("hide all windows", .desktop), ("покажи рабочий стол", .desktop), ("сверни все окна", .desktop), ("сверни всё", .desktop),
        ("убавь громкость", .sound(.quieter)), ("выключи звук", .sound(.off)), ("верни звук", .sound(.on)), ("звук на 30", .sound(.level(30))),
        ("поставь музыку на паузу", .music(.pause)), ("поставь на паузу песню", .music(.pause)), ("выруби музыку", .music(.pause)), ("вруби музыку", .music(.play)), ("поставь видео на паузу", nil), ("поставь музыку", .music(.play)),
        ("переключи трек", .music(.next)), ("другую песню", .music(.next)), ("верни предыдущую песню", .music(.previous)), ("погромче музыку", .sound(.louder)), ("выруби звук", .sound(.off)),
        ("включи звук обратно", .sound(.on)), ("громкость на минимум", .sound(.level(0))), ("полная громкость", .sound(.level(100))), ("перетащи окно вправо", .place(.right)),
        ("поставь громкость на 50 процентов", .sound(.level(50))), ("громкость на максимум", .sound(.level(100))),
        // Not commands.
        ("stop", nil), ("next tab", nil), ("turn dark mode on", nil), ("whats on port 99999", nil), ("kill port 0", nil), ("what's on port", nil),
        ("lock", nil), ("pause for a second and think", nil), ("play some jazz", nil), ("empty the trash and the downloads", nil),
        ("стоп", nil), ("следующая вкладка", nil), ("останови", nil),
        ("volume 101", nil), ("turn the volume up when the song starts", nil), ("mute me", nil), ("mute Ana", nil), ("громкость", nil), ("выключи звук в Телеграме", nil),
    ] as [(String, MacCommand?)])
    func macCommands(said: String, command: MacCommand?) {
        #expect(MacCommand.match(said) == command)
    }

    @Test func listenersAreReadFromLsofOneFieldPerLine() {
        #expect(PortListener.parse("p71\ncnode\nLme\nf23\np9\ncnginx\nLroot\n") == [PortListener(pid: 71, name: "node", user: "me"), PortListener(pid: 9, name: "nginx", user: "root")])
        #expect(PortListener.parse("p512\ncGoogle Chrome H\nLme") == [PortListener(pid: 512, name: "Google Chrome H", user: "me")])
        #expect(PortListener.parse("") == [] && PortListener.parse("cnode\nLme\npx\n") == [], "a field with no process before it is dropped")
    }
}

/// What somebody calls a control, against what stands on it.
@Suite struct SpokenNameTests {
    private func distance(_ said: String, _ label: String?) -> Int? { SpokenName(said).distance(to: label) }

    @Test(arguments: [
        ("Save", "Save…"), ("the Share button", "Share"), ("the Share button", "Share button"), ("log in", "Log In"), ("full screen", "Fullscreen"), ("don't save", "Don’t Save"),
        ("кнопку «Сохранить»", "Сохранить"), ("Ещё", "Еще"), ("корзину", "Корзина"), ("новую папку", "Новая папка"), ("вкладку Загрузки", "Загрузки"),
        ("настройки", "Настройка"), ("окна", "Окно"), ("the Wi-Fi switch", "Wi‑Fi"), ("option two", "Option 2"), ("семь", "7"),
    ])
    func theSameThing(said: String, label: String) {
        #expect(distance(said, label) != nil)
        // A page is searched for a part of that, and a number may stand there in figures.
        #expect(RiskWords.fold(label).contains(RiskWords.fold(SpokenName(said).clues[0])) || said == "семь")
    }
    @Test func aPageIsSearchedForItsLongestWord() {
        #expect(["the sign in button", "entry seven", "кнопку «Новую папку»", "три", "7", "да", "“…”"].map { SpokenName($0).clues[0] } == ["sign", "entry", "Нов", "три", "7", "да", "…"])
    }

    @Test(arguments: [
        ("Save", "Save As…"), ("Send", "Sender"), ("post", "Posts"), ("войти", "Выйти"), ("принять", "Принято"), ("удалить", "Удалит"), ("открыть", "Закрыть"),
        ("да", "Дать"), ("вид", "Видео"), ("new", "News"), ("Save", ""), ("…", "Save"), ("файл", "Профиль"),
    ])
    func anotherThing(said: String, label: String) { #expect(distance(said, label) == nil) }
    /// The recogniser is told to listen for nothing that he would not understand then.
    @Test func everyHintIsAKey() {
        let hints = SpokenName.hints(in: "ru-RU")
        #expect(hints.count == 23 && SpokenName.hints(in: "en-US").isEmpty)
        for hint in hints {
            guard case .key(let combo)? = InstantCommand.match(hint.hasPrefix("команд") ? "нажми \(hint)" : hint)?.first else { Issue.record("\(hint)"); continue }
            #expect(combo.key == "return" || combo.modifiers == .command && combo.key.map { ("a"..."z").contains($0) && $0.count == 1 } == true, "\(hint)")
        }
    }

    /// Somebody speaks Russian to a Mac in English, and which word is written there only the screen says.
    @Test(arguments: [
        ("отправить", "Send"), ("отправить", "Submit"), ("кнопку «Сохранить»", "Save…"), ("отмену", "Cancel"), ("войти", "Log In"), ("войти", "Sign in"), ("не сохранять", "Don’t Save"),
        ("пропустить рекламу", "Skip Ads"), ("меню правка", "Edit"), ("ещё", "More"), ("ок", "OK"), ("следующую", "Next"), ("кнопке поделиться", "Share"), ("новые сообщения", "New messages"), ("истории", "Stories"), ("историю", "History"),
    ])
    func whatItIsCalledInEnglish(said: String, label: String) {
        #expect(distance(said, label) != nil)
        #expect(SpokenName(said).clues.contains { RiskWords.fold(label).contains($0) }, "a page is searched for the English word as well")
    }
    @Test func theirOwnWordsComeBeforeTheEnglishOnes() {
        #expect(distance("отправить", "Отправить") == 0 && distance("отправить", "Send") == 2 && distance("отправить", "Sent") == nil && distance("send", "Отправить") == nil)
        #expect(distance("отправить", "Send") == distance("отправить", "Submit"), "with both on the screen nobody can tell")
        #expect(distance("новые сообщения", "New Message") == nil && distance("истории", "History") == nil && distance("историю", "Stories") == nil)
        #expect(distance("архив", "Archive") == nil && distance("спам", "Junk") == nil, "the button puts the letter there, and the mailbox is only a label")
        let entries = SpokenName.inEnglish
        #expect(entries.count > 120 && entries.allSatisfy { !$0.said.isEmpty && !$0.names.isEmpty && !$0.names.contains("") })
        #expect(Set(entries.map { $0.said.joined(separator: " ") }).count == entries.count, "each of them once")
    }
    /// "Search mail" is where one searches. A button of that name may do anything.
    @Test func aFieldToSearchInGoesByMoreThanItsName() {
        for said in ["search", "the search field", "поиск", "поле поиска"] {
            #expect(SpokenName(said).distance(to: "Search mail", field: true) != nil && SpokenName(said).distance(to: "Search history") == nil, "\(said)")
        }
        #expect(SpokenName("message").distance(to: "Search messages", field: true) == nil && SpokenName("search").distance(to: "Name", field: true) == nil)
        #expect(SpokenName("search").distance(to: "Search", field: true)! < SpokenName("search").distance(to: "Search mail", field: true)!)
    }

    @Test func whatHasNoNameIsNothingAnybodyCanMean() { #expect(distance("Save", nil) == nil) }

    @Test func theVeryWordsComeFirst() {
        // As it was said, then without the article, then without the kind of thing, and what only ends another way last.
        #expect(distance("the Share button", "The Share Button") == 0 && distance("the Share button", "Share button") == 1 && distance("the Share button", "Share") == 2)
        #expect(distance("корзина", "Корзина") == 0 && distance("корзину", "Корзина") == 1)
        #expect(SpokenName("the Share button").said == "Share" && SpokenName("кнопку «Сохранить»").said == "Сохранить" && SpokenName("tab").said == "tab")
    }
}

@Suite struct AppMatchTests {
    private let apps = ["Console", "Stickies", "Shortcuts", "Chrome Remote Desktop", "Google Chrome", "Visual Studio Code", "Xcode", "Notion", "Microsoft Word", "WhatsApp", "zoom.us",
                        "Keynote Creator Studio", "Keynote", "System Settings", "Safari", "Notes", "Mail", "Calculator", "Telegram", "iTerm"]

    private func pick(_ said: String) -> String? { AppMatch.pick(said, among: apps.map { ($0, $0) }) }

    @Test(arguments: [
        ("chrome", "Google Chrome"), ("vs code", "Visual Studio Code"), ("code", "Visual Studio Code"), ("Notion", "Notion"), ("notions", "Notion"),
        ("word", "Microsoft Word"), ("whats app", "WhatsApp"), ("zoom", "zoom.us"), ("keynote", "Keynote"), ("settings", "System Settings"),
        ("preferences", "System Settings"), ("settings?", "System Settings"), ("SAFARI", "Safari"), ("studio", "Keynote Creator Studio"),
        ("telegramm", "Telegram"), ("Safari.app", nil), ("xyzzy", nil), ("", nil), ("?!", nil), ("note", "Notes"), ("mial", nil),
        ("настройки", "System Settings"), ("Сафари", "Safari"), ("заметки", "Notes"), ("почту", "Mail"), ("калькулятор", "Calculator"),
        ("хром", "Google Chrome"), ("телеграм", "Telegram"),
        // Said in Russian: by the sound of the name, and where that does not lead to it, by a list.
        ("Ноушен", "Notion"), ("нотион", "Notion"), ("вс код", "Visual Studio Code"), ("ворд", "Microsoft Word"), ("ватсап", "WhatsApp"), ("зум", "zoom.us"), ("ссылку", nil),
        ("телегу", "Telegram"), ("тг", "Telegram"), ("визуал студио код", "Visual Studio Code"), ("заметку", nil), ("консоль", nil), ("стикеры", nil), ("команды", nil),
    ] as [(String, String?)])
    func whichAppWasMeant(said: String, app: String?) {
        #expect(pick(said) == app)
    }

    /// Apple's apps are called what the Mac's language calls them, and people say them in the case the sentence takes.
    @Test func onAMacInRussianAppsGoByTheirRussianNames() {
        for (said, name) in [("Заметки", "Заметки"), ("Почту", "Почта"), ("Музыку", "Музыка"), ("погоду", "Погода"), ("Настройки", "Системные настройки"), ("калькулятор", "Калькулятор")] {
            for whole in [false, true] { #expect(AppMatch.pick(said, among: [("Finder", "Finder"), (name, name)], whole: whole) == name, "\(said)") }
        }
        // One name leads to the next, and every such way ends.
        for said in AppMatch.spoken.keys {
            var name: String? = said, steps = 0
            while let next = name.flatMap({ AppMatch.spoken[$0] }), steps < 9 { (name, steps) = (next, steps + 1) }
            #expect(steps < 9 && said == AppMatch.flat(said) && name == name.map(AppMatch.flat), "\(said)")
        }
    }

    /// What he is in, or leaves, has another ending than what he opens.
    @Test func whateverCaseItStandsIn() {
        let said = ["хроме", "почты", "календаре", "музыки", "контактов", "сообщений", "картах", "Telegram", "note", "браузере"]
        #expect(said.map(AppMatch.base) == ["хром", "почта", "календарь", "музыка", "контакты", "сообщения", "карты", "Telegram", "note", "браузере"])
        #expect(pick(AppMatch.base("заметок")) == "Notes")
        // Contacts, Cursor, Stickies and Shortcuts are other words.
        for said in ["контакта", "контакте", "курса", "курсе", "записи", "команде", "карте"] { #expect(AppMatch.base(said) == said) }
    }

    /// Nobody is asked before an app quits that the user named himself, so a name has to be the whole name.
    @Test func quittingTakesTheWholeName() {
        func quits(_ said: String) -> String? { AppMatch.pick(said, among: (apps + ["Adobe Photoshop 2026"]).map { ($0, $0) }, whole: true) }
        for (said, app) in [("chrome", "Google Chrome"), ("vs code", "Visual Studio Code"), ("notes", "Notes"), ("photoshop", "Adobe Photoshop 2026"), ("zoom", "zoom.us"), ("settings", "System Settings")] {
            #expect(quits(said) == app, "\(said)")
        }
        for said in ["note", "the note", "remote", "notions", "microsoft", "studio code editor", "2026", "mai"] { #expect(quits(said) == nil, "\(said)") }
    }

    /// "Close it" has a thing in mind that only a model can work out, and iTerm begins with those letters.
    @Test(arguments: ["it", "It.", "this", "that", "them", "all", "everything", "это", "всё", "её"])
    func aWordThatOnlyPointsIsNoApp(said: String) {
        #expect(AppMatch.pick(said, among: ["iTerm2", "Thisbe", "Thatch", "Themes", "Allegro", "Everything", "Этот", "Всеволод", "Её"].map { ($0, $0) }) == nil)
    }

    @Test func aSlipNeedsEnoughLettersToBeOne() {
        #expect(AppMatch.edits("notion", "notions") == 1 && AppMatch.edits("kitten", "sitting") == 3 && AppMatch.edits("", "abc") == 3)
        #expect(AppMatch.pick("male", among: [("Mail", 1)]) == nil, "four letters are too few to guess from")
        #expect(AppMatch.pick("safarii", among: [("Safari", 1)]) == 1)
        #expect(AppMatch.pick("telegrammm", among: [("Telegram", 1)]) == 1, "two slips from eight letters on")
        #expect(AppMatch.pick("safarrrri", among: [("Safari", 1)]) == nil)
        #expect(AppMatch.pick("mail", among: [("Mail", 1), ("mail", 2)]) == 1, "among equals the one listed first")
    }

    @Test func installedAppsAreReadFreshTwoFoldersDeep() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-apps-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: root) }
        for folder in ["A/Safari.app", "A/Utilities/Terminal.app", "A/Setapp/Tools/Deep.app", "A/Setapp/Tools/More/TooDeep.app", "A/.hidden/Secret.app",
                       "A/Safari.app/Contents/Helper.app", "B/Safari.app", "B/Mine.app"] {
            try FileManager.default.createDirectory(atPath: root + "/" + folder, withIntermediateDirectories: true)
        }
        let found = InstalledApps.scan([root + "/A", root + "/B", root + "/missing"])
        #expect(found.map(\.name) == ["Safari", "Deep", "Terminal", "Mine"], "an app is not looked into, a hidden folder is skipped, the first of a name wins")
        #expect(found.first?.value == root + "/A/Safari.app")
        #expect(InstalledApps.roots(home: "/Users/me") == ["/Applications", "/Users/me/Applications", "/System/Applications", "/System/Library/CoreServices/Applications"])
    }
}
