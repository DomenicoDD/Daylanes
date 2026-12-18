import Foundation

/// Every currency a ledger can use: the ISO 4217 codes macOS knows, with the most used ones first.
enum Currencies {
    /// Shown at the top of the menu, before the full A–Z list.
    static let common = ["EUR", "USD", "GBP", "CHF", "CAD", "AUD", "JPY", "CNY", "INR", "SEK", "NOK", "DKK", "PLN", "BRL"]

    /// All current ISO 4217 currencies, sorted by code. Includes the ledger's own code if macOS doesn't list it.
    static func all(including current: String? = nil) -> [String] {
        var codes = Set(Locale.commonISOCurrencyCodes.filter { $0.count == 3 && $0.allSatisfy(\.isUppercase) })
        if let current, !current.isEmpty { codes.insert(current) }
        return codes.sorted()
    }

    private static let names = Locale(identifier: "en_US")

    /// "EUR · Euro (€)": the code first, so typing a letter in the open menu jumps to it.
    static func label(_ code: String) -> String {
        let name = names.localizedString(forCurrencyCode: code)
        let symbol = symbol(code)
        var text = code
        if let name, name != code { text += " · \(name)" }
        if symbol != code { text += " (\(symbol))" }
        return text
    }

    /// The local symbol for a code, such as "€" or "CHF".
    static func symbol(_ code: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale.current
        formatter.currencyCode = code
        return formatter.currencySymbol ?? code
    }

    /// Menu groups for `SheetMenu`: the common currencies, then every currency A–Z.
    static func menuGroups(current: String) -> [[(String, String)]] {
        let everything = all(including: current)
        let top = common.filter { everything.contains($0) }
        return [top.map { ($0, label($0)) }, everything.map { ($0, label($0)) }]
    }
}
