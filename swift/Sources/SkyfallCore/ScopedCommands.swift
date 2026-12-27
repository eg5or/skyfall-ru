import Foundation

/// A scoped request can only open a chosen app or press a button in that app.
/// There is deliberately no coordinate, key-event, shell or clipboard action.
public enum ScopedCommand: Equatable, Sendable {
    case open(AppRef)
    case press(String)
    case cancel
    case unavailable

    static func normalize(_ value: String) -> String {
        value.lowercased().replacingOccurrences(of: "ё", with: "е")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(
                CharacterSet(charactersIn: ".,!?«»“”\"")))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private static let launches = ["открой ", "открыть ", "запусти ", "покажи приложение ", "open "]
    private static let presses = ["нажми на кнопку ", "нажми кнопку ", "нажми на ", "нажми ", "выбери ", "press ", "click "]
    public static let calculator = "com.apple.calculator"

    public static func parse(_ text: String, allowed: [AppRef]) -> Self {
        var request = normalize(text)
        if request.hasPrefix("пожалуйста ") { request.removeFirst("пожалуйста ".count) }
        guard !request.isEmpty else { return .unavailable }
        if Language.hasRussianNegation(request) || Language.isStop(request) || ["стоп", "отмена", "да", "нет", "stop"].contains(request) {
            return .cancel
        }
        for prefix in launches where request.hasPrefix(prefix) {
            var name = normalize(String(request.dropFirst(prefix.count)))
            if name.hasPrefix("приложение ") { name.removeFirst("приложение ".count) }
            guard !name.isEmpty else { return .unavailable }
            let matches = allowed.filter { app in
                let base = normalize(app.name)
                return name == base || (app.bundleId == calculator && ["калькулятор", "calculator"].contains(name))
                    || (Language.nicknames[AppIndex.joined(name)] == AppIndex.joined(base))
            }
            return matches.count == 1 ? .open(matches[0]) : .unavailable
        }
        for prefix in presses where request.hasPrefix(prefix) {
            let button = normalize(String(request.dropFirst(prefix.count)))
            guard !button.isEmpty, button.count <= 100 else { return .unavailable }
            return .press(button)
        }
        return .unavailable
    }

    private static let groups: [[String]] = [
        ["0", "ноль", "нуль", "zero"], ["1", "один", "единица", "единицу", "one"],
        ["2", "два", "двойка", "двойку", "two"], ["3", "три", "тройка", "тройку", "three"],
        ["4", "четыре", "четверка", "четверку", "four"], ["5", "пять", "пятерка", "пятерку", "five"],
        ["6", "шесть", "шестерка", "шестерку", "six"], ["7", "семь", "семерка", "семерку", "seven"],
        ["8", "восемь", "восьмерка", "восьмерку", "eight"], ["9", "девять", "девятка", "девятку", "nine"],
        ["+", "плюс", "сложить", "сложение", "прибавить", "plus", "add"],
        ["−", "-", "минус", "вычесть", "вычитание", "subtract", "minus"],
        ["×", "*", "умножить", "умножение", "multiply", "times"],
        ["÷", "/", "делить", "разделить", "деление", "divide"],
        ["=", "равно", "равняется", "результат", "equals", "equal"],
        ["ac", "очистить все", "сбросить все", "all clear", "clear all"],
        ["c", "очистить", "сбросить", "clear"]
    ]

    public static func canonical(_ text: String, calculator: Bool) -> String {
        let norm = normalize(text)
        guard calculator else { return norm }
        return groups.first { $0.contains(norm) }?.first ?? norm
    }

    public static func exactIndex(_ name: String, labels: [String], calculator: Bool) -> Int? {
        let target = canonical(name, calculator: calculator)
        guard !target.isEmpty else { return nil }
        let matches = labels.indices.filter { canonical(labels[$0], calculator: calculator) == target }
        return matches.count == 1 ? matches.first : nil
    }
}
