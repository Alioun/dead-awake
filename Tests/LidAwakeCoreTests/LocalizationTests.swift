import Foundation
import XCTest

final class LocalizationTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    private static let languages = ["en", "de", "ru", "zh-Hans", "ja", "fr", "es", "pt-BR", "ko", "it"]

    private func table(_ language: String) throws -> [String: String] {
        let url = Self.root.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(plist as? [String: String], "\(language) is not a strings table")
    }

    /// Format specifiers in order, `%%` included, so a lost percent sign counts as a mismatch.
    private func placeholders(_ text: String) throws -> [String] {
        let regex = try NSRegularExpression(pattern: "%(?:\\d+\\$)?[-+ #0]*\\d*(?:\\.\\d+)?(?:hh|h|ll|l|q|L|z|t|j)?[@dDiuUxXoOfFeEgGcCsSpaA%]")
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map {
            String(text[Range($0.range, in: text)!])
        }
    }

    func testEnglishValuesAreTheirKeys() throws {
        for (key, value) in try table("en") {
            XCTAssertEqual(value, key)
        }
    }

    func testEveryLanguageHasTheSameKeys() throws {
        let english = Set(try table("en").keys)
        XCTAssertFalse(english.isEmpty)
        for language in Self.languages {
            XCTAssertEqual(Set(try table(language).keys), english, language)
        }
    }

    func testNoValueIsEmpty() throws {
        for language in Self.languages {
            for (key, value) in try table(language) {
                XCTAssertFalse(value.trimmingCharacters(in: .whitespaces).isEmpty, "\(language): \(key)")
            }
        }
    }

    func testTranslationsKeepThePlaceholders() throws {
        for language in Self.languages {
            for (key, value) in try table(language) {
                XCTAssertEqual(try placeholders(value), try placeholders(key), "\(language): \(key)")
            }
        }
    }

    /// The plural forms of `key` in `language`, resolved the way the app resolves them.
    private func plural(_ key: String, _ language: String, _ count: Int) throws -> String {
        let folder = Self.root.appendingPathComponent("Resources/\(language).lproj")
        let bundle = try XCTUnwrap(Bundle(url: folder), language)
        let format = bundle.localizedString(forKey: key, value: "", table: nil)
        return String(format: format, locale: Locale(identifier: language), count)
    }

    private func pluralTable(_ language: String) throws -> [String: [String: Any]] {
        let url = Self.root.appendingPathComponent("Resources/\(language).lproj/Localizable.stringsdict")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        return try XCTUnwrap(plist as? [String: [String: Any]], "\(language) is not a plural table")
    }

    func testEveryLanguageHasThePluralsOfTheStringsTable() throws {
        let english = try pluralTable("en")
        XCTAssertFalse(english.isEmpty)
        for language in Self.languages {
            let plurals = try pluralTable(language)
            XCTAssertEqual(Set(plurals.keys), Set(english.keys), language)
            let strings = try table(language)
            for (key, entry) in plurals {
                XCTAssertNotNil(strings[key], "\(language): \(key) has no fallback in the strings table")
                let format = try XCTUnwrap(entry["NSStringLocalizedFormatKey"] as? String, "\(language): \(key)")
                let variable = String(format.dropFirst(3).dropLast())
                XCTAssertTrue(format.hasPrefix("%#@") && format.hasSuffix("@"), "\(language): \(key)")
                let rule = try XCTUnwrap(entry[variable] as? [String: String], "\(language): \(key)")
                XCTAssertNotNil(rule["other"], "\(language): \(key)")
                for (category, value) in rule where !category.hasPrefix("NSString") {
                    XCTAssertEqual(try placeholders(value), try placeholders(key), "\(language): \(key) \(category)")
                }
            }
        }
    }

    func testEarlierUpdatesLine() throws {
        let key = "and %lld earlier updates"
        let expected: [String: [Int: String]] = [
            "en": [1: "and 1 earlier update", 2: "and 2 earlier updates", 5: "and 5 earlier updates"],
            "de": [1: "und 1 früheres Update", 2: "und 2 frühere Updates", 5: "und 5 frühere Updates"],
            "ru": [1: "и ещё 1 обновление", 2: "и ещё 2 обновления", 5: "и ещё 5 обновлений", 21: "и ещё 21 обновление"],
            "zh-Hans": [1: "以及另外 1 次更新", 2: "以及另外 2 次更新", 5: "以及另外 5 次更新"],
            "ja": [1: "ほか以前のアップデート1件", 2: "ほか以前のアップデート2件"],
            "fr": [1: "et 1 mise à jour précédente", 2: "et 2 mises à jour précédentes"],
            "es": [1: "y 1 actualización anterior", 2: "y 2 actualizaciones anteriores"],
            "pt-BR": [1: "e 1 atualização anterior", 2: "e 2 atualizações anteriores"],
            "ko": [1: "이전 업데이트 1개 더", 2: "이전 업데이트 2개 더"],
            "it": [1: "e 1 aggiornamento precedente", 2: "e 2 aggiornamenti precedenti"],
        ]
        XCTAssertEqual(Set(expected.keys), Set(Self.languages))
        for (language, forms) in expected {
            for (count, text) in forms {
                XCTAssertEqual(try plural(key, language, count), text, "\(language): \(count)")
            }
        }
    }

    func testSessionCount() throws {
        let key = "%lld sessions"
        let expected: [String: [Int: String]] = [
            "en": [1: "1 session", 3: "3 sessions"],
            "de": [1: "1 Sitzung", 3: "3 Sitzungen"],
            "ru": [1: "1 сеанс", 3: "3 сеанса", 5: "5 сеансов", 21: "21 сеанс"],
            "zh-Hans": [1: "1 个会话", 3: "3 个会话"],
            "ja": [3: "3セッション"],
            "fr": [1: "1 session", 3: "3 sessions"],
            "es": [1: "1 sesión", 3: "3 sesiones"],
            "pt-BR": [1: "1 sessão", 3: "3 sessões"],
            "ko": [3: "세션 3개"],
            "it": [1: "1 sessione", 3: "3 sessioni"],
        ]
        XCTAssertEqual(Set(expected.keys), Set(Self.languages))
        for (language, forms) in expected {
            for (count, text) in forms {
                XCTAssertEqual(try plural(key, language, count), text, "\(language): \(count)")
            }
        }
    }

    func testMenuBarWindowCounts() throws {
        let expected: [String: [String: [Int: String]]] = [
            "%lld agents working": [
                "en": [1: "1 agent working", 2: "2 agents working"],
                "de": [1: "1 Agent arbeitet", 2: "2 Agenten arbeiten"],
                "ru": [1: "Работает 1 агент", 3: "Работают 3 агента", 5: "Работают 5 агентов", 21: "Работает 21 агент"],
                "fr": [1: "1 agent au travail", 2: "2 agents au travail"],
            ],
            "%lld jobs running": [
                "en": [1: "1 job running", 2: "2 jobs running"],
                "de": [1: "1 Aufgabe läuft", 2: "2 Aufgaben laufen"],
                "ru": [1: "Выполняется 1 задача", 3: "Выполняются 3 задачи", 5: "Выполняется 5 задач"],
            ],
            "+%lld more": [
                "en": [1: "+1 more", 3: "+3 more"],
                "de": [1: "+1 weiterer", 3: "+3 weitere"],
                "ja": [3: "ほか 3 件"],
            ],
        ]
        for (key, languages) in expected {
            for (language, forms) in languages {
                for (count, text) in forms {
                    XCTAssertEqual(try plural(key, language, count), text, "\(language): \(key) \(count)")
                }
            }
        }
        for language in Self.languages {
            XCTAssertNil(try table(language)["1 agent working"], language)
        }
    }

    func testRunReportStrings() throws {
        let expected: [String: [String: String]] = [
            "Run Report": ["de": "Laufbericht", "ru": "Отчёт о запусках", "zh-Hans": "运行报告"],
            "Work done": ["de": "Arbeit erledigt", "ru": "Работа завершена", "zh-Hans": "工作完成"],
            "Battery used": ["de": "Akku verbraucht", "ru": "Расход батареи", "zh-Hans": "电量消耗"],
            "Stopped: battery at %@": ["de": "Gestoppt: Akku bei %@", "ru": "Остановлено: батарея %@", "zh-Hans": "已停止：电池 %@"],
            "after Sleep now": ["de": "nach „Jetzt schlafen“", "ru": "по команде «Спать сейчас»", "zh-Hans": "立即睡眠"],
        ]
        for (key, values) in expected {
            for (language, value) in values {
                XCTAssertEqual(try table(language)[key], value, "\(language): \(key)")
            }
        }
        // French puts a no-break space before a colon.
        XCTAssertEqual(try table("fr")["Stopped: timer cap"], "Arrêté\u{00A0}: limite du minuteur")
    }

    func testFormattedValuesUseANoBreakSpaceBeforePercentAndUnits() throws {
        XCTAssertEqual(String(format: try table("en")["%lld%%"]!, 82), "82%")
        XCTAssertEqual(String(format: try table("de")["%lld%%"]!, 20), "20\u{00A0}%")
        XCTAssertEqual(String(format: try table("ru")["%lld%%"]!, 20), "20\u{00A0}%")
        XCTAssertEqual(String(format: try table("de")["%lld h %lld min"]!, 1, 20), "1\u{00A0}Std. 20\u{00A0}Min.")
        XCTAssertEqual(String(format: try table("ru")["%lld h %lld min"]!, 1, 20), "1\u{00A0}ч 20\u{00A0}мин")
    }

    func testBatteryRefusalTakesThePercentAndTheLimit() throws {
        let key = "The battery is at %lld%%, at or below the %lld%% limit."
        XCTAssertEqual(String(format: try table("en")[key]!, 18, 30), "The battery is at 18%, at or below the 30% limit.")
        XCTAssertEqual(
            String(format: try table("de")[key]!, 18, 30),
            "Der Akkustand liegt bei 18\u{00A0}% und damit an oder unter der Grenze von 30\u{00A0}%."
        )
        XCTAssertEqual(String(format: try table("ru")[key]!, 18, 30), "Заряд 18\u{00A0}% — на пороге 30\u{00A0}% или ниже.")
        XCTAssertEqual(String(format: try table("zh-Hans")[key]!, 18, 30), "电量为 18%，已达到或低于 30% 的下限。")
    }

    func testAutoLogoutTextTakesTheDuration() throws {
        let key = "Automatic logout after %@ of inactivity is on. The mode ends when macOS logs you out."
        XCTAssertEqual(
            String(format: try table("de")[key]!, "1\u{00A0}Std."),
            "Die automatische Abmeldung nach 1\u{00A0}Std. Inaktivität ist aktiviert. Der Modus endet, sobald macOS dich abmeldet."
        )
        XCTAssertEqual(
            String(format: try table("ru")[key]!, "1\u{00A0}ч"),
            "Включён автоматический выход через 1\u{00A0}ч бездействия. Когда macOS выйдет из учётной записи, режим закончится."
        )
    }

    func testNumbersAreNotSplitFromPercentOrUnits() throws {
        // Italian and Brazilian Portuguese write the percent sign without a space.
        let units = [
            "de": "%|Min\\.|Std\\.|Stunden?",
            "ru": "%|мин|ч|час|часа|часов",
            "fr": "%|min|h|heures?|minutes?",
            "es": "%|min|h|horas?|minutos?",
            "it": "min|h|ore|ora|minuti",
            "pt-BR": "min|h|horas?|minutos?",
        ]
        for (language, unit) in units {
            let ordinarySpace = try NSRegularExpression(pattern: "(%lld|\\d) (\(unit))(?!\\p{L})")
            for (key, value) in try table(language) {
                let range = NSRange(value.startIndex..., in: value)
                XCTAssertNil(ordinarySpace.firstMatch(in: value, range: range), "\(language): \(key)")
            }
        }
        XCTAssertEqual(String(format: try table("fr")["%lld%%"]!, 82), "82\u{00A0}%")
        XCTAssertEqual(String(format: try table("es")["%lld%%"]!, 82), "82\u{00A0}%")
        XCTAssertEqual(String(format: try table("it")["%lld%%"]!, 82), "82%")
        XCTAssertEqual(String(format: try table("pt-BR")["%lld%%"]!, 82), "82%")
        XCTAssertEqual(String(format: try table("ja")["%lld h %lld min"]!, 1, 20), "1時間20分")
        XCTAssertEqual(String(format: try table("ko")["%lld h %lld min"]!, 1, 20), "1시간 20분")
    }

    func testFrenchSpacesBeforeHighPunctuationAndInsideQuotes() throws {
        let ordinarySpace = try NSRegularExpression(pattern: "( [:;!?»])|(« )")
        let missingSpace = try NSRegularExpression(pattern: "([^\\u00A0][:;!?»])|(«[^\\u00A0])")
        for (key, value) in try table("fr") {
            let range = NSRange(value.startIndex..., in: value)
            XCTAssertNil(ordinarySpace.firstMatch(in: value, range: range), "fr: \(key)")
            XCTAssertNil(missingSpace.firstMatch(in: value, range: range), "fr: \(key)")
        }
    }

    func testEachLanguageUsesItsOwnQuotes() throws {
        let foreign: [String: String] = [
            "fr": "[\"“”„]", "es": "[\"“”„]", "it": "[\"“”„]",
            "pt-BR": "[\"«»„]", "ja": "[\"“”«»]", "ko": "[\"«»„「」]",
        ]
        for (language, pattern) in foreign {
            let regex = try NSRegularExpression(pattern: pattern)
            for (key, value) in try table(language) {
                let range = NSRange(value.startIndex..., in: value)
                XCTAssertNil(regex.firstMatch(in: value, range: range), "\(language): \(key)")
                XCTAssertFalse(value.contains("'"), "\(language): \(key)")
            }
        }
    }

    func testJapaneseUsesFullWidthPunctuation() throws {
        let halfWidth = try NSRegularExpression(pattern: "[,.:;!?()]|[^ -~] >|> [^ -~]")
        for (key, value) in try table("ja") {
            let range = NSRange(value.startIndex..., in: value)
            XCTAssertNil(halfWidth.firstMatch(in: value, range: range), "ja: \(key)")
        }
    }

    func testGlossaryTerms() throws {
        let glossary: [(String, String, String)] = [
            ("Off", "Aus", "Выкл."),
            ("Automatic", "Automatisch", "Авто"),
            ("On", "An", "Вкл."),
            ("Stop when the Mac gets hot", "Bei Überhitzung beenden", "Стоп при перегреве"),
            ("Ends the session under thermal pressure", "Wenn der Mac zu heiß wird", "Если Mac перегрелся"),
            ("Stop on low battery", "Bei schwachem Akku beenden", "Стоп при низком заряде"),
            ("When the charge drops below the limit", "Unter der eingestellten Grenze", "Когда заряд ниже порога"),
            ("Pauses on battery, resumes on power", "Pause im Akkubetrieb, weiter am Netzteil", "Пауза на батарее, работа от сети"),
            ("Counts from the start of each run", "Ab dem Start jedes Laufs", "Отсчёт с начала каждого запуска"),
            ("Stop when the battery gets hot", "Bei heißem Akku beenden", "Стоп при нагреве батареи"),
            ("Sleep after the work ends", "Schlafen nach Arbeitsende", "Сон после окончания работы"),
            ("Only while charging", "Nur am Netzteil", "Только от зарядки"),
            ("Turn off after", "Ausschalten nach", "Выключить через"),
            ("Lock screen when the lid closes", "Beim Zuklappen sperren", "Блокировать при закрытии крышки"),
            ("Launch at login", "Bei der Anmeldung öffnen", "Запускать при входе"),
            ("Settings…", "Einstellungen …", "Настройки…"),
            ("Protections", "Schutz", "Защита"),
            ("Agents", "Agenten", "Агенты"),
            ("Quit Dead Awake", "Dead Awake beenden", "Завершить Dead Awake"),
            ("Approval needed", "Freigabe erforderlich", "Нужно подтверждение"),
            ("Approve", "Freigeben", "Подтвердить"),
            ("Open System Settings", "Systemeinstellungen öffnen", "Открыть «Системные настройки»"),
            ("Try Again", "Erneut versuchen", "Повторить"),
            ("Dismiss", "Ausblenden", "Скрыть"),
            ("Dead Awake turned off", "Dead Awake wurde ausgeschaltet", "Dead Awake выключился"),
            ("Dead Awake paused", "Dead Awake pausiert", "Dead Awake на паузе"),
            ("30 min", "30\u{00A0}Min.", "30\u{00A0}мин"),
            ("1 hour", "1\u{00A0}Stunde", "1\u{00A0}час"),
            ("2 hours", "2\u{00A0}Stunden", "2\u{00A0}часа"),
            ("4 hours", "4\u{00A0}Stunden", "4\u{00A0}часа"),
            ("8 hours", "8\u{00A0}Stunden", "8\u{00A0}часов"),
        ]
        let german = try table("de")
        let russian = try table("ru")
        for (key, de, ru) in glossary {
            XCTAssertEqual(german[key], de, key)
            XCTAssertEqual(russian[key], ru, key)
        }
    }

    func testKeptAwakeStrings() throws {
        let expected: [String: [String: String]] = [
            "Sleep after the work ends": [
                "de": "Schlafen nach Arbeitsende",
                "ru": "Сон после окончания работы",
                "zh-Hans": "工作结束后睡眠",
            ],
            "No session worked for %lld min, so the Mac may sleep.": [
                "de": "Seit %lld\u{00A0}Min. arbeitet keine Sitzung mehr, daher darf der Mac schlafen.",
                "ru": "%lld\u{00A0}мин ни один сеанс не работал, поэтому Mac может уснуть.",
                "zh-Hans": "已有 %lld 分钟没有会话在工作，因此 Mac 可以进入睡眠。",
            ],
            "Kept awake by %@": [
                "de": "Wach gehalten von %@",
                "ru": "Не даёт уснуть: %@",
                "zh-Hans": "%@ 正在阻止睡眠",
            ],
            "Kept awake by CPU load": [
                "de": "Wach gehalten durch CPU-Last",
                "ru": "Не даёт уснуть: нагрузка процессора",
                "zh-Hans": "CPU 负载正在阻止睡眠",
            ],
            "Kept awake by keyboard or mouse": [
                "de": "Wach gehalten durch Tastatur oder Maus",
                "ru": "Не даёт уснуть: клавиатура или мышь",
                "zh-Hans": "键盘或鼠标操作正在阻止睡眠",
            ],
            "The battery reached %lld °C.": [
                "de": "Der Akku hat %lld\u{00A0}°C erreicht.",
                "ru": "Батарея нагрелась до %lld\u{00A0}°C.",
                "zh-Hans": "电池温度已达 %lld °C。",
            ],
        ]
        let english = try table("en")
        for (key, translations) in expected {
            XCTAssertEqual(english[key], key)
            for (language, value) in translations {
                XCTAssertEqual(try table(language)[key], value, "\(language): \(key)")
            }
        }
    }

    func testWatchedAppStrings() throws {
        let key = "Started programs are working"
        let expected = [
            "en": "Started programs are working",
            "de": "Gestartete Programme arbeiten",
            "ru": "Запущенные программы работают",
            "zh-Hans": "已启动的程序正在运行",
        ]
        for (language, value) in expected {
            XCTAssertEqual(try table(language)[key], value, language)
        }
    }

    func testEventStrings() throws {
        let expected: [String: [String: String]] = [
            "Today": ["de": "Heute", "ru": "Сегодня", "zh-Hans": "今天"],
            "Yesterday": ["de": "Gestern", "ru": "Вчера", "zh-Hans": "昨天"],
            "Kept awake for running work": [
                "de": "Für laufende Arbeit wach gehalten",
                "ru": "Не даёт уснуть: идёт работа",
                "zh-Hans": "运行中的工作正在阻止睡眠",
            ],
            "Kept awake by the switch": [
                "de": "Vom Schalter wach gehalten",
                "ru": "Не даёт уснуть: переключатель",
                "zh-Hans": "开关正在阻止睡眠",
            ],
            "Normal sleep restored": [
                "de": "Normaler Ruhezustand wiederhergestellt",
                "ru": "Обычный сон восстановлен",
                "zh-Hans": "已恢复正常睡眠",
            ],
            "Wake at did not keep the Mac awake": [
                "de": "„Aufwachen um“ hat den Mac nicht wach gehalten",
                "ru": "«Проснуться в» не удержало Mac от сна",
                "zh-Hans": "“唤醒时间”未能让 Mac 保持唤醒",
            ],
            "Paused": ["de": "Pausiert", "ru": "Пауза", "zh-Hans": "已暂停"],
            "Resumed": ["de": "Fortgesetzt", "ru": "Режим продолжен", "zh-Hans": "已恢复"],
            "Idle": ["de": "Leerlauf", "ru": "Простой", "zh-Hans": "空闲"],
            "Mac went to sleep": ["de": "Mac im Ruhezustand", "ru": "Mac уснул", "zh-Hans": "Mac 已进入睡眠"],
            "Mac woke up": ["de": "Mac aufgewacht", "ru": "Mac проснулся", "zh-Hans": "Mac 已唤醒"],
            "By you": ["de": "Manuell", "ru": "Вручную", "zh-Hans": "手动"],
            "The timer ended after %@.": [
                "de": "Der Timer ist nach %@ abgelaufen.",
                "ru": "Таймер сработал через %@.",
                "zh-Hans": "定时器在 %@后结束。",
            ],
            "Running on battery": ["de": "Akkubetrieb", "ru": "Mac работает от батареи", "zh-Hans": "使用电池供电"],
            "Power connected": ["de": "Netzteil angeschlossen", "ru": "Питание подключено", "zh-Hans": "已接通电源"],
            "The app asked macOS not to sleep.": [
                "de": "Die App bat macOS, wach zu bleiben.",
                "ru": "Программа попросила macOS не засыпать.",
                "zh-Hans": "该应用请求 macOS 不要进入睡眠。",
            ],
            "Busiest app: %@": ["de": "Aktivste App: %@", "ru": "Больше всего грузит: %@", "zh-Hans": "占用最高：%@"],
            "No work detected, counting %lld minutes": [
                "de": "Keine Arbeit erkannt, es werden %lld\u{00A0}Minuten gezählt",
                "ru": "Работы не видно, отсчёт %lld\u{00A0}мин",
                "zh-Hans": "未检测到任务，开始计时 %lld 分钟",
            ],
            "Dead Awake was restarted.": [
                "de": "Dead Awake wurde neu gestartet.",
                "ru": "Dead Awake перезапустился.",
                "zh-Hans": "Dead Awake 已重新启动。",
            ],
        ]
        XCTAssertEqual(expected.count, 19)
        let english = try table("en")
        for (key, translations) in expected {
            XCTAssertEqual(english[key], key)
            XCTAssertEqual(Set(translations.keys), ["de", "ru", "zh-Hans"], key)
            for (language, value) in translations {
                XCTAssertEqual(try table(language)[key], value, "\(language): \(key)")
            }
        }
    }

    func testSettingNoticeStrings() throws {
        let expected: [String: [String: String]] = [
            "The Mac is on battery, so the wake will not turn the mode on.": [
                "de": "Der Mac läuft mit Akku, daher schaltet das Aufwachen den Modus nicht ein.",
                "ru": "Mac работает от батареи, поэтому пробуждение не включит режим.",
                "zh-Hans": "Mac 正在使用电池，唤醒后不会开启该模式。",
            ],
            "If the Mac is asleep, every day, on power only": [
                "de": "Wenn der Mac schläft, täglich, nur am Netzteil",
                "ru": "Если Mac спит, каждый день, только от сети",
                "zh-Hans": "如果 Mac 处于睡眠，每天，仅在接通电源时",
            ],
            "%@ The timer keeps counting.": [
                "de": "%@ Der Timer läuft weiter.",
                "ru": "%@ Таймер продолжает считать.",
                "zh-Hans": "%@计时器会继续计时。",
            ],
            "This Mac has no battery.": [
                "de": "Dieser Mac hat keinen Akku.",
                "ru": "У этого Mac нет батареи.",
                "zh-Hans": "此 Mac 没有电池。",
            ],
        ]
        let english = try table("en")
        for (key, translations) in expected {
            XCTAssertEqual(english[key], key)
            for (language, value) in translations {
                XCTAssertEqual(try table(language)[key], value, "\(language): \(key)")
            }
        }
        XCTAssertNil(english["Every day, on power only"])
        XCTAssertNil(english["After the work is done"])
        XCTAssertNil(english["Run with Lid Closed"])
        XCTAssertNil(english["Keep Screen On"])
    }

    func testBatteryLimitNoticeWithOnlyWhileCharging() throws {
        let key = "Not used with Only while charging"
        let expected = [
            "en": key,
            "de": "Ohne Wirkung bei „Nur am Netzteil“",
            "ru": "Не действует при «Только от зарядки»",
            "zh-Hans": "开启“仅在接通电源时运行”后不生效",
            "ja": "「電源接続時のみ」がオンのときは無効",
            "fr": "Sans effet avec «\u{00A0}Sur secteur uniquement\u{00A0}»",
            "es": "Sin efecto con «Solo con corriente»",
            "pt-BR": "Sem efeito com “Só na tomada”",
            "ko": "‘전원 연결 시에만’이 켜져 있으면 사용되지 않음",
            "it": "Senza effetto con «Solo con alimentatore»",
        ]
        for language in Self.languages {
            XCTAssertEqual(try table(language)[key], expected[language], language)
        }
    }

    func testIdleStopNoticeInEveryLanguage() throws {
        let withMinutes = [
            "en": "Nothing was working for %lld minutes.",
            "de": "Seit %lld\u{00A0}Minuten lief nichts mehr.",
            "ru": "%lld\u{00A0}мин ничего не работало.",
            "zh-Hans": "已有 %lld 分钟没有任务在运行。",
            "ja": "%lld分間、何も動作していませんでした。",
            "fr": "Rien n’a fonctionné pendant %lld\u{00A0}minutes.",
            "es": "No hubo actividad durante %lld\u{00A0}minutos.",
            "pt-BR": "Nada estava em execução por %lld\u{00A0}minutos.",
            "ko": "%lld분 동안 아무런 작업도 감지되지 않았습니다.",
            "it": "Nessuna attività per %lld\u{00A0}minuti.",
        ]
        let withoutMinutes = [
            "en": "Nothing was working for a while.",
            "de": "Es lief längere Zeit nichts mehr.",
            "ru": "Какое-то время ничего не работало.",
            "zh-Hans": "已有一段时间没有任务在运行。",
            "ja": "しばらく何も動作していませんでした。",
            "fr": "Rien n’a fonctionné depuis un moment.",
            "es": "No hubo actividad durante un rato.",
            "pt-BR": "Nada estava em execução por um tempo.",
            "ko": "한동안 아무런 작업도 감지되지 않았습니다.",
            "it": "Nessuna attività da un po’.",
        ]
        for language in Self.languages {
            let table = try self.table(language)
            XCTAssertEqual(table["Nothing was working for %lld minutes."], withMinutes[language], language)
            XCTAssertEqual(table["Nothing was working for a while."], withoutMinutes[language], language)
        }
    }

    /// Copied from SecurityPrivacyExtension.appex on macOS 26.6.2: InfoPlist.loctable
    /// CFBundleDisplayName, Localizable.loctable "Advanced…" and
    /// "Log out automatically after inactivity", no-break spaces included.
    func testAutoLogoutHintUsesTheSystemLabels() throws {
        let key = "Privacy & Security > Advanced… > Log out automatically after inactivity"
        XCTAssertEqual(try table("en")[key], key)
        XCTAssertEqual(
            try table("de")[key],
            "Datenschutz & Sicherheit > Weitere Optionen\u{00A0}… > Nach Inaktivität automatisch abmelden"
        )
        XCTAssertEqual(
            try table("ru")[key],
            "«Конфиденциальность и безопасность» > «Дополнительно…» > «Автоматически выходить из\u{00A0}системы после бездействия»"
        )
        let hints = [
            "ja": "「プライバシーとセキュリティ」＞「詳細…」＞「操作がなければ自動的にログアウト」",
            "fr": "Confidentialité et sécurité > Avancé… > Fermer automatiquement la session en cas d’inactivité",
            "es": "Privacidad y seguridad > Avanzado… > Cerrar sesión automáticamente tras un tiempo de inactividad",
            "pt-BR": "Privacidade e Segurança > Avançado… > Finalizar sessão automaticamente após inatividade",
            "ko": "개인정보 보호 및 보안 > 고급… > 비활성 상태 후 자동으로 로그아웃",
            "it": "Privacy e sicurezza > Avanzate… > Esegui il logout automaticamente dopo l’inattività",
        ]
        for (language, hint) in hints {
            XCTAssertEqual(try table(language)[key], hint, language)
        }
    }

    /// Switch positions and the main settings in the languages added with 1.2. Login Items, General,
    /// System Settings and Open at Login are the names System Settings uses.
    func testGlossaryTermsInTheNewLanguages() throws {
        let glossary: [String: [String]] = [
            //                       ja, fr, es, pt-BR, ko, it
            "Off": ["オフ", "Désactivé", "Desactivado", "Desativado", "끔", "Disattivato"],
            "Automatic": ["自動", "Automatique", "Automático", "Automático", "자동", "Automatico"],
            "On": ["オン", "Activé", "Activado", "Ativado", "켬", "Attivato"],
            "Protections": ["保護", "Protections", "Protecciones", "Proteções", "보호", "Protezioni"],
            "General": ["一般", "Général", "General", "Geral", "일반", "Generali"],
            "Only while charging": [
                "電源接続時のみ", "Sur secteur uniquement", "Solo con corriente", "Só na tomada", "전원 연결 시에만", "Solo con alimentatore",
            ],
            "Turn off after": ["自動オフ", "Désactiver après", "Desactivar tras", "Desativar após", "자동 끄기", "Disattiva dopo"],
            "Sleep after the work ends": [
                "作業終了後にスリープ", "Suspendre après la fin du travail", "Reposo al terminar el trabajo", "Repousar ao fim do trabalho",
                "작업이 끝나면 잠자기", "Standby a fine lavoro",
            ],
            "Wake at": ["スリープ解除時刻", "Réactiver à", "Activar a las", "Despertar às", "깨우기 시각", "Riattiva alle"],
            "Launch at login": [
                "ログイン時に開く", "Ouvrir avec la session", "Abrir al iniciar sesión", "Abrir no início da sessão",
                "로그인 시 열기", "Apri al login",
            ],
            "Settings…": ["設定…", "Réglages…", "Ajustes…", "Ajustes…", "설정…", "Impostazioni…"],
            "Agents": ["エージェント", "Agents", "Agentes", "Agentes", "에이전트", "Agenti"],
            "Run report…": ["実行レポート…", "Rapport d’exécution…", "Informe de ejecuciones…", "Relatório de execuções…", "실행 보고서…", "Rapporto esecuzioni…"],
            "Quit Dead Awake": ["Dead Awakeを終了", "Quitter Dead Awake", "Salir de Dead Awake", "Encerrar Dead Awake", "Dead Awake 종료", "Esci da Dead Awake"],
        ]
        let languages = ["ja", "fr", "es", "pt-BR", "ko", "it"]
        let tables = try languages.map(table)
        for (key, terms) in glossary {
            XCTAssertEqual(terms.count, languages.count, key)
            for (index, term) in terms.enumerated() {
                XCTAssertEqual(tables[index][key], term, "\(languages[index]): \(key)")
            }
        }
    }

    func testSettingsPathUsesTheSystemNames() throws {
        let english = "System Settings > General > Login Items & Extensions"
        let paths = [
            "de": "Systemeinstellungen > Allgemein > Anmeldeobjekte & Erweiterungen",
            "ru": "«Системные настройки» > «Основные» > «Объекты входа и расширения»",
            "ja": "「システム設定」＞「一般」＞「ログイン項目と機能拡張」",
            "fr": "Réglages Système > Général > Ouverture et extensions",
            "es": "Ajustes del Sistema > General > Ítems de inicio y extensiones",
            "pt-BR": "Ajustes do Sistema > Geral > Itens de Início de Sessão e Extensões",
            "ko": "시스템 설정 > 일반 > 로그인 항목 및 확장 프로그램",
            "it": "Impostazioni di Sistema > Generali > Elementi login ed estensioni",
        ]
        for (language, path) in paths {
            for (key, value) in try table(language) where key.contains(english) {
                XCTAssertTrue(value.contains(path), "\(language): \(key)")
            }
        }
    }

    func testInfoPlistDeclaresTheLanguages() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("Resources/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["CFBundleDevelopmentRegion"] as? String, "en")
        XCTAssertEqual(plist["CFBundleLocalizations"] as? [String], Self.languages)
    }
}
