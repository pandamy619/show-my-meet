import Foundation

/// What the model is asked, and the form of its answers in GBNF. In Russian, as the meetings are; it answers in the
/// language of the meeting. A form allows no names, numbers or fields the app could not read.
enum SummaryPrompt {
    /// The owner in texts that others read as well.
    static let owner = "Владелец"

    private static let source =
        "Расшифровка автоматическая: слова искажены, предложения разорваны, часть слов неверна."

    // The rules come before the transcript here: with a task after it the model finds fewer tasks and invents more.
    static let people = """
        Ты разбираешь расшифровку рабочей встречи. \(source) «\(SummaryText.me)» — владелец записи.

        Для каждого участника по очереди, последним — «\(nobody)»:
        about — одно короткое предложение: о чём он говорил и что собирается делать.
        tasks — работа, которую он сделает после встречи.

        Что считать задачей участника:
        - он говорит, что сделает это, делает сейчас, продолжает или скоро закончит;
        - его просят или ему поручают, и он не отказался;
        - другой ждёт этого от него, чтобы продолжить свою работу.
        «\(nobody)» — работа, которую надо сделать, но кому, не сказали: «надо уточнить», «нам надо выстроить», \
        «предстоит решить».
        Не задача: уже сделанное; «можно было бы»; общие правила и пожелания; приветствия, шутки, игры; то, что \
        происходит прямо на встрече, в том числе рассказ о команде и показ экрана. \
        Если задач нет, список пустой, это обычный ответ.

        task — что сделать: с глагола в начальной форме, понятно без расшифровки, 4–14 слов: что именно и для чего. \
        Не пиши того, чего не говорили.
        due — срок теми же словами, что прозвучали: «сегодня», «к среде», «до конца недели». Срока нет — null.
        lines — номера реплик, где об этом сказано, не больше четырёх.
        Пиши на языке встречи.
        """

    static func peopleForm(_ people: [String]) -> String {
        let sections = people.map { name in
            "\"{\\\"who\\\": \(literal(name)), \" person"
        }
        return """
            root ::= "[" \(sections.joined(separator: " \", \" ")) "]"
            person ::= "\\"about\\": " about ", \\"tasks\\": [" (task (", " task)*)? "]}"
            about ::= "\\"" "«"? word (gap word){0,30} end "\\""
            \(task)
            \(common)
            """
    }

    /// Work that has to be done, but nobody said by whom.
    static let nobody = "Не сказано кто"

    /// The same for all questions after a transcript.
    static let transcript = """
        Ты помощник, который разбирает расшифровки рабочих встреч. Сначала идёт расшифровка: номер реплики, кто \
        говорит, что сказано. После неё задание.
        \(source) «\(owner)» — тот, кто записал встречу; другие зовут его по имени. Пиши на языке встречи и только \
        то, что в ней говорили.
        """

    static let outcome = """
        Задание. Выпиши решения и открытые вопросы встречи.

        decisions — о чём участники договорились или что объявил ведущий, и это меняет дальнейшую работу: дату \
        перенесли, выбрали вариант, ввели правило, задачу отложили.
        Не решение: чья-то задача и всё, что ещё «надо» сделать; рассказ о сделанном и о том, как у них заведено; \
        предложение без согласия; время следующей встречи; прощание.
        questions — рабочие вопросы, на которые на встрече не ответили или которые отложили.
        Не вопрос: если ответ прозвучал дальше; «как дела»; «ты с нами?»; разговор не о работе.

        Каждый пункт запиши один раз. Чаще всего их мало: ноль, одно, два. Пустой список лучше лишнего пункта.
        text — одно короткое предложение, понятное без расшифровки.
        lines — номера реплик, где об этом сказано, не больше четырёх.
        """

    static let outcomeForm = """
        root ::= "{\\"decisions\\": [" points "], \\"questions\\": [" points "]}"
        points ::= (point (", " point){0,4})?
        point ::= "{\\"text\\": " text ", \\"lines\\": [" lines "]}"
        \(common)
        """

    /// Asked on its own: what the owner is asked to do comes in passing, and what matters most must not be left out.
    static let owned = """
        Задание. Выпиши, что после встречи должен сделать \(owner).

        Сюда входит всё, о чём его попросили другие: «посмотри», «присмотрись», «ознакомься», «тебе надо \
        будет»; и всё, что он пообещал сам: «посмотрю», «проверю», «напишу».
        Не входит: сделанное; то, что происходит прямо на встрече; работа других; прощания; «если будут \
        вопросы»; вопросы, которые он сам задал и на которые ему ответили.

        task — что сделать: с глагола в начальной форме, понятно без расшифровки, 4–14 слов: что именно и для чего.
        due — срок теми же словами, что прозвучали. Срока нет — null.
        lines — номера реплик, где об этом сказано, не больше четырёх.
        Каждую работу запиши один раз. Ничего нет — пустой список.
        """

    static let ownedForm = """
        root ::= "[" (task (", " task){0,6})? "]"
        \(task)
        \(common)
        """

    /// How the model begins when a find is nowhere in the transcript.
    static let unsaid = "не сказано"

    enum TaskKind: String, CaseIterable, Decodable {
        case ahead = "предстоит"
        case done = "сделано"
        case idea = "предложение"
        case story = "рассказ"
        case question = "вопрос"
        case again = "повтор"
    }

    /// The finds are looked at once more, all together and with everything said around them: whether a promise was
    /// kept in the same call is often seen only later.
    /// - Parameter tasks: each with whoever it was found with and where.
    static func checkTasks(_ tasks: [String]) -> String {
        """
        Задание. Проверь записи о задачах, сделанные по этой расшифровке. Часть из них ошибочна.
        \(list(tasks))

        Для каждой записи по порядку:
        said — одной короткой фразой: что об этом сказано и чем кончилось к концу расшифровки. \
        Не говорили — «\(unsaid)».
        kind — одно из:
        «предстоит» — работа останется после встречи: её обещали, поручили, попросили о ней или решили, что её надо \
        сделать. Просьба посмотреть, прочитать или изучить — тоже «предстоит», пока человек не сказал, что уже всё \
        посмотрел: «смотрю», «посмотрю», «проверю», «ок, хорошо» — ещё не сделано;
        «сделано» — её сделали раньше или прямо на этой встрече: рассказали, показали, прислали, перенесли, открыли;
        «предложение» — мысль вслух, совет или возможность, на которую не согласились: «можно обратиться», «если что»;
        «рассказ» — описывают, как всё устроено сейчас, что было и кто чем занимается. Если это только будет сделано \
        («к февралю передаём», «запишем») — «предстоит»;
        «вопрос» — один спросил, другой тут же ответил или рассказал;
        «повтор» — та же работа, что в одной из записей выше.
        who — кто это сделает. Если просят собеседника, то тот, кого просят, а не тот, кто говорит. Если говорят \
        «надо», «нам надо» и никого не назвали — «\(nobody)».
        """
    }

    static func checkTasksForm(_ tasks: [String], _ people: [String]) -> String {
        """
        \(checkForm(tasks, TaskKind.allCases.map(\.rawValue), more: "\", \\\"who\\\": \" who"))
        who ::= \((people + [nobody]).map { "\"\(literal($0))\"" }.joined(separator: " | "))
        """
    }

    enum DecisionKind: String, CaseIterable, Decodable {
        case agreed = "договорились"
        case announced = "объявлено"
        case idea = "предложение"
        case work = "задача"
        case story = "рассказ"
        case again = "повтор"
    }

    static func checkDecisions(_ decisions: [String]) -> String {
        """
        Задание. Проверь записи о решениях, сделанные по этой расшифровке. Часть из них ошибочна.
        \(list(decisions))

        Для каждой записи по порядку:
        said — одной короткой фразой: что об этом сказано и чем кончилось.
        kind — одно из:
        «договорились» — предложили и согласились, дальше будет так;
        «объявлено» — сообщили как решённое, и это меняет дальнейшую работу;
        «предложение» — мысль вслух, вариант, «можно», «возможно», «надо подумать»;
        «задача» — работа, которую надо сделать, или просьба;
        «рассказ» — как всё устроено и заведено до этой встречи, кто чем занимается, что уже было;
        «повтор» — то же, что в одной из записей выше.
        """
    }

    static func checkDecisionsForm(_ decisions: [String]) -> String {
        checkForm(decisions, DecisionKind.allCases.map(\.rawValue))
    }

    enum QuestionKind: String, CaseIterable, Decodable {
        case open = "без ответа"
        case later = "ещё выяснят"
        case answered = "ответили"
        case other = "не вопрос о работе"
        case again = "повтор"
    }

    static func checkQuestions(_ questions: [String]) -> String {
        """
        Задание. Проверь записи об открытых вопросах, сделанные по этой расшифровке. Часть из них ошибочна.
        \(list(questions))

        Для каждой записи по порядку:
        said — одной короткой фразой: что на это ответили.
        kind — одно из:
        «без ответа» — участники этого не знают, и это ещё надо выяснить;
        «ещё выяснят» — сказали, что это надо обсудить, проверить или решить потом;
        «ответили» — прозвучал сам ответ, и выяснять больше нечего;
        «не вопрос о работе» — разговор о другом, шутка или такого не спрашивали;
        «повтор» — то же, что в одной из записей выше.
        """
    }

    static func checkQuestionsForm(_ questions: [String]) -> String {
        checkForm(questions, QuestionKind.allCases.map(\.rawValue))
    }

    private static func list(_ items: [String]) -> String {
        items.map { "- \($0)" }.joined(separator: "\n")
    }

    /// One answer for every item of a list, in its order. The items are in the form, as by mere numbers the model takes
    /// them for the remarks of the transcript.
    private static func checkForm(_ items: [String], _ kinds: [String], more: String = "") -> String {
        let items = items.map { "\"{\\\"text\\\": \(literal($0)), \" check" }
        return """
            root ::= "[" \(items.joined(separator: " \", \" ")) "]"
            check ::= "\\"said\\": " text ", \\"kind\\": \\"" kind "\\"" \(more) "}"
            kind ::= \(kinds.map { "\"\($0)\"" }.joined(separator: " | "))
            \(common)
            """
    }

    static let yes = "да"
    static let yesOrNo = #"root ::= "да" | "нет""#

    static func same(_ one: String, _ two: String) -> String {
        """
        Две записи из списка задач одной встречи:
        1. \(one)
        2. \(two)
        Ответь «да», если это одна и та же работа другими словами или одна — часть другой. Иначе «нет». \
        Сделать что-то и ознакомиться с тем же — разная работа.
        """
    }

    /// Told to a colleague: asked for "the gist of a meeting", the model writes about the meeting, not the work.
    private static let gistRules = """
        Скажи, что решили, кто что делает и к какому сроку, что мешает. Без вступления: первое же предложение — самое \
        важное дело. Готовым называй только то, о чём прямо сказали, что оно готово. Имена в расшифровке бывают \
        искажены: называй только тех, кто что-то делает или решает.
        """

    static let gist = """
        Задание. Коллега пропустил этот разговор и просит в двух-четырёх предложениях сказать главное. Напиши ответ ему.
        \(gistRules) Если говорили не о работе, хватит одного предложения.
        """

    /// About one part of a long meeting.
    static let partGist = """
        Задание. Это часть длинного разговора. Коллега его пропустил и просит в двух-трёх предложениях сказать главное \
        из этой части. Напиши ответ ему.
        \(gistRules)
        """

    static let notes = """
        Ты помощник, который разбирает рабочие встречи. Перед заданием заметки о частях одной встречи по порядку, её \
        решения и задачи. Пиши на языке заметок и только то, что в них есть.
        """

    /// Of a long meeting, out of the notes about its parts.
    static let wholeGist = """
        Задание. Коллега пропустил эту встречу и просит в трёх-пяти предложениях сказать главное из всех её частей. \
        Напиши ответ ему.
        \(gistRules)
        """

    static let gistForm = """
        root ::= [A-ZА-ЯЁ0-9«] [^\\x00-\\x1F*#]{10,700}
        """

    private static let task = """
        task ::= "{\\"task\\": " text ", \\"due\\": " (due | "null") ", \\"lines\\": [" lines "]}"
        due ::= "\\"" word (gap word){0,5} "\\""
        """

    /// A word is of one alphabet: recognition mixes them up, and the model would go on with it.
    private static let common = """
        text ::= "\\"" "«"? word (gap word){0,24} end "\\""
        lines ::= number (", " number){0,3}
        number ::= [1-9] [0-9]{0,4}
        word ::= [А-Яа-яЁё0-9]{1,30} | [A-Za-z0-9]{1,30}
        gap ::= sign{1,3}
        end ::= sign{0,2}
        sign ::= [^A-Za-zА-Яа-яЁё0-9"\\\\\\x00-\\x1F] | "\\\\" ["\\\\/]
        """

    /// A name as JSON within a GBNF literal.
    private static func literal(_ name: String) -> String {
        let bare = name.components(separatedBy: .controlCharacters).joined(separator: " ")
        let json = (try? JSONEncoder().encode(bare)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "\"\""
        return json.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
