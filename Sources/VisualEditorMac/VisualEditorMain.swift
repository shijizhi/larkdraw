import AppKit

@MainActor
@main
enum VisualEditorMain {
    static func main() {
        applySavedInterfaceLanguage()
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        application.run()
    }

    private static func applySavedInterfaceLanguage() {
        let defaults = UserDefaults.standard
        let savedLanguage = defaults.string(forKey: "larkdraw.interfaceLanguage")
        let initialLanguage: String
        if let savedLanguage, ["en", "zh-Hans"].contains(savedLanguage) {
            initialLanguage = savedLanguage
        } else {
            let preferredLanguage = Bundle.main.preferredLocalizations.first ?? "en"
            initialLanguage = preferredLanguage.hasPrefix("zh") ? "zh-Hans" : "en"
            defaults.set(initialLanguage, forKey: "larkdraw.interfaceLanguage")
        }
        defaults.set([initialLanguage], forKey: "AppleLanguages")
    }
}
