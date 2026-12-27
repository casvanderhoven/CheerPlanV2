import Foundation

/// The app has two languages. Both texts stand next to each other in the code, so that a change of one shows the other.
public enum Language {
    /// Follows the language of the app, which the user can also change in the Settings app.
    nonisolated(unsafe) public static var isDutch = Bundle.main.preferredLocalizations.first?.hasPrefix("nl") ?? false

    /// The language of the spoken directions.
    public static var voice: String { isDutch ? "nl-NL" : "en-GB" }
}

/// The English or the Dutch text.
public func t(_ english: @autoclosure () -> String, _ dutch: @autoclosure () -> String) -> String {
    Language.isDutch ? dutch() : english()
}
