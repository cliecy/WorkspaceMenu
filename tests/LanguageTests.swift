import AppKit

// Tests for the interface language setting (Settings → General): what tr() picks, the default and storage.

private func checkLanguage(_ ok: Bool, _ message: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/LanguageTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor
func testLanguage() {
    let saved = AppLanguage.current
    defer { AppLanguage.current = saved }

    // Follow system uses the first preferred language; the fixed choices ignore it.
    checkLanguage(AppLanguage.system.isChinese(preferred: ["zh-Hans-CN", "en-US"]), "Follow system: Chinese system")
    checkLanguage(!AppLanguage.system.isChinese(preferred: ["en-US", "zh-Hans-CN"]), "Follow system: English system")
    checkLanguage(!AppLanguage.system.isChinese(preferred: []), "Follow system: no languages means English")
    checkLanguage(!AppLanguage.english.isChinese(preferred: ["zh-Hans-CN"]), "English on a Chinese system")
    checkLanguage(AppLanguage.chinese.isChinese(preferred: ["en-US"]), "简体中文 on an English system")

    // tr() follows the setting.
    AppLanguage.current = .english
    checkLanguage(tr("Hello", "你好") == "Hello", "tr with English")
    AppLanguage.current = .chinese
    checkLanguage(tr("Hello", "你好") == "你好", "tr with 简体中文")
    AppLanguage.current = .system
    let system = Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "你好" : "Hello"
    checkLanguage(tr("Hello", "你好") == system, "tr with Follow system uses the system language")

    // The option names stay in their own language whatever the interface language is.
    for language in [AppLanguage.english, .chinese] {
        AppLanguage.current = language
        checkLanguage(AppLanguage.english.title == "English" && AppLanguage.chinese.title == "简体中文",
                      "Language names don't change with the interface")
        checkLanguage(L.languagePicker.contains("Language") && L.languagePicker.contains("语言"),
                      "The picker label carries both languages")
    }
    AppLanguage.current = .english
    checkLanguage(AppLanguage.system.title == "Follow system", "Follow system in English")
    AppLanguage.current = .chinese
    checkLanguage(AppLanguage.system.title == "跟随系统", "Follow system in Chinese")

    // Storage: its own key, missing or unknown means Follow system, Follow system removes the key.
    let suite = "LanguageTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    checkLanguage(AppLanguage.load(defaults) == .system, "Default is Follow system")
    defaults.set("klingon", forKey: AppLanguage.key)
    checkLanguage(AppLanguage.load(defaults) == .system, "An unknown value is Follow system")
    AppLanguage.chinese.save(defaults)
    checkLanguage(defaults.string(forKey: AppLanguage.key) == "zh-Hans" && AppLanguage.load(defaults) == .chinese,
                  "简体中文 is saved and read back")
    AppLanguage.english.save(defaults)
    checkLanguage(AppLanguage.load(defaults) == .english, "English is saved and read back")
    AppLanguage.system.save(defaults)
    checkLanguage(defaults.object(forKey: AppLanguage.key) == nil, "Follow system removes the key")

    // The model reads the stored choice at launch, switches at once, tells AppKit text, and undoes.
    AppLanguage.english.save(defaults)
    let feedback = FeedbackCenter()
    feedback.hud = { _, _, _ in }
    feedback.hudEnabled = { false }
    feedback.surface = { .panel }
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: feedback, defaults: defaults)
    checkLanguage(model.language == .english && AppLanguage.current == .english, "The model starts with the stored language")
    var notified = 0
    let token = NotificationCenter.default.addObserver(forName: AppModel.languageChanged, object: model, queue: nil) { _ in
        notified += 1
    }
    defer { NotificationCenter.default.removeObserver(token) }
    model.setLanguage(.chinese)
    checkLanguage(model.language == .chinese && AppLanguage.current == .chinese && tr("Hello", "你好") == "你好",
                  "Switching takes effect at once")
    checkLanguage(defaults.string(forKey: AppLanguage.key) == "zh-Hans", "Switching saves the choice")
    checkLanguage(notified == 1, "Switching posts languageChanged once: \(notified)")
    checkLanguage(feedback.current?.text == "语言：简体中文", "The confirmation is in the new language: \(feedback.current?.text ?? "nil")")
    model.setLanguage(.chinese)
    checkLanguage(notified == 1, "Choosing the same language does nothing")
    checkLanguage(feedback.performUndo() && model.language == .english && AppLanguage.current == .english
                  && AppLanguage.load(defaults) == .english && notified == 2, "Undo restores the previous language")
}
