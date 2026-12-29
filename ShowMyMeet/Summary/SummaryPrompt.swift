import Foundation

/// What the model is asked, and the form of its answers in GBNF. In Russian, as the meetings are; it answers in the
/// language of the meeting. A form allows no names, numbers or fields the app could not read.
enum SummaryPrompt {
    static let yes = "да"
    /// The owner in texts that others read as well.
    static let owner = "Владелец"

    private static let source =
        "Расшифровка автоматическая: слова искажены, предложения разорваны, часть слов неверна."

    // The rules come before the transcript here: with a task after it the model finds fewer tasks and invents more.
    static let people = """
        Ты разбираешь расшифровку рабочей встречи. \(source) «\(SummaryText.me)» — владелец записи.

        Для каждого участника по очереди:
        about — одно-два предложения: о чём он говорил, что сделал и что собирается делать.
        tasks — работа, которую он сделает после встречи.

        Что считать задачей участника:
        - он говорит, что сделает это, делает сейчас, продолжает или скоро закончит;
        - его просят или ему поручают, и он не отказался;
        - другой ждёт этого от него, чтобы продолжить свою работу.
        Не задача: уже сделанное; «можно было бы»; общие правила и пожелания; приветствия, шутки, игры; то, что \
        происходит прямо на встрече. Если задач нет, список пустой, это обычный ответ.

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
            task ::= "{\\"task\\": " text ", \\"due\\": " (due | "null") ", \\"lines\\": [" lines "]}"
            about ::= "\\"" begin letter{0,300} "\\""
            due ::= "\\"" begin letter{0,40} "\\""
            \(common)
            """
    }

    /// The same for all questions after a transcript.
    static let transcript = """
        Ты помощник, который разбирает расшифровки рабочих встреч. Сначала идёт расшифровка: номер реплики, кто \
        говорит, что сказано. После неё задание.
        \(source) «\(owner)» — тот, кто записал встречу. Пиши на языке встречи и только то, что в ней говорили.
        """

    static let outcome = """
        Задание. Выпиши решения и открытые вопросы встречи.

        decisions — о чём участники договорились или что объявил ведущий, и это меняет дальнейшую работу: дату \
        перенесли, выбрали вариант, ввели правило, задачу отложили.
        Не решение: чья-то задача, рассказ о сделанном, предложение без согласия, прощание.
        questions — рабочие вопросы, на которые на встрече не ответили или которые отложили.
        Не вопрос: если ответ прозвучал дальше; «как дела»; «ты с нами?»; разговор не о работе.

        Чаще всего решений и вопросов мало: ноль, одно, два. Пустой список лучше лишнего пункта.
        text — одно короткое предложение, понятное без расшифровки.
        lines — номера реплик, где об этом сказано, не больше четырёх.
        """

    static let outcomeForm = """
        root ::= "{\\"decisions\\": [" points "], \\"questions\\": [" points "]}"
        points ::= (point (", " point){0,7})?
        point ::= "{\\"text\\": " text ", \\"lines\\": [" lines "]}"
        \(common)
        """

    /// Asked about a few remarks only: over a whole meeting the model agrees too easily.
    static let check = """
        Проверь утверждение по отрывку расшифровки встречи. \(source) «\(SummaryText.me)» — владелец записи.
        """

    static func checkTask(_ task: String, who: String) -> String {
        """
        Задача: \(who) — \(task).
        Ответь «да», если из отрывка видно, что этот человек взялся за эту работу, уже делает её или ему её поручили.
        Ответь «нет», если это уже сделано, это работа другого человека, общее правило для всех или в отрывке об этом \
        не говорят.
        """
    }

    static func checkDecision(_ decision: String) -> String {
        """
        Решение встречи: \(decision).
        Ответь «да», если из отрывка видно, что участники об этом договорились или ведущий так объявил, и дальше все \
        будут работать по-новому.
        Ответь «нет», если это задача одного человека, рассказ о сделанном, мысль вслух или в отрывке об этом \
        не говорят.
        """
    }

    static func checkQuestion(_ question: String) -> String {
        """
        Открытый вопрос встречи: \(question).
        Ответь «да», если это вопрос о работе, его задали в отрывке, и видно, что ответа нет или его отложили.
        Ответь «нет», если дальше на него ответили, вопрос не о работе, риторический или его никто не задавал.
        """
    }

    static let checkForm = #"root ::= "да" | "нет""#

    static let gist = """
        Задание. Напиши суть встречи для того, кто на ней не был: 2–4 предложения обычным текстом.
        Сразу с дела: что готово, что в работе, что мешает, о чём договорились. Называй конкретные работы и людей. \
        Не пиши «обсудили», «встреча касалась», не пересказывай приветствия. Если говорили не о работе, хватит одного \
        предложения.
        """

    static let notes = """
        Ты помощник, который разбирает рабочие встречи. Перед заданием заметки о встрече: кто о чём говорил.
        Пиши на языке заметок и только то, что в них есть.
        """

    static let gistForm = """
        root ::= [A-ZА-ЯЁ0-9«] [^\\x00-\\x1F*#]{10,700}
        """

    private static let common = """
        text ::= "\\"" begin letter{2,160} "\\""
        lines ::= number (", " number){0,3}
        number ::= [1-9] [0-9]{0,4}
        begin ::= [A-Za-zА-Яа-яЁё0-9«]
        letter ::= [^"\\\\\\x00-\\x1F] | "\\\\" ["\\\\/]
        """

    /// A name as JSON within a GBNF literal.
    private static func literal(_ name: String) -> String {
        let bare = name.components(separatedBy: .controlCharacters).joined(separator: " ")
        let json = (try? JSONEncoder().encode(bare)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "\"\""
        return json.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
