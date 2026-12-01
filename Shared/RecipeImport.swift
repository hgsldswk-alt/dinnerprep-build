import Foundation

enum RecipeImport {
    struct Step: Equatable {
        var name: String
        var minutes: Int
    }

    struct Draft: Equatable {
        var name: String
        var steps: [Step]
    }

    static func parse(text: String, fallbackName: String) -> Draft? {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var name: String?
        var steps: [Step] = []
        for line in lines {
            if let minutes = minutes(in: line) {
                steps.append(Step(name: stepName(line), minutes: minutes))
            } else if name == nil, steps.isEmpty {
                name = String(line.prefix(40))
            }
        }
        guard !steps.isEmpty else { return nil }
        return Draft(name: name ?? fallbackName, steps: steps)
    }

    static func parse(html: String, fallbackName: String, prepName: String) -> Draft? {
        for block in jsonLDBlocks(html) {
            guard let data = block.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data),
                  let recipe = findRecipe(json) else { continue }
            let name = (recipe["name"] as? String).map { String(decodeEntities($0).prefix(40)) } ?? fallbackName
            let texts = instructionTexts(recipe["recipeInstructions"])
            var steps = texts.compactMap { text in minutes(in: text).map { Step(name: stepName(text), minutes: $0) } }
            let total = isoMinutes(recipe["totalTime"] as? String)
                ?? sum(isoMinutes(recipe["prepTime"] as? String), isoMinutes(recipe["cookTime"] as? String))
            let timed = steps.reduce(0) { $0 + $1.minutes }
            if let total, total > timed { steps.insert(Step(name: steps.isEmpty ? name : prepName, minutes: total - timed), at: 0) }
            if !steps.isEmpty { return Draft(name: name, steps: steps) }
        }
        return nil
    }

    static func isoMinutes(_ value: String?) -> Int? {
        guard let value, value.uppercased().hasPrefix("P") else { return nil }
        var total = 0.0
        var number = ""
        var inTime = false
        for char in value.uppercased().dropFirst() {
            if char.isNumber || char == "." { number.append(char); continue }
            let amount = Double(number) ?? 0
            number = ""
            switch char {
            case "T": inTime = true
            case "D": total += amount * 1440
            case "H": total += amount * 60
            case "M": total += inTime ? amount : amount * 43200
            case "S": total += amount / 60
            default: break
            }
        }
        return clamp(Int(total.rounded()))
    }

    static func minutes(in line: String) -> Int? {
        let number = #"(\d+(?:\.\d+)?(?:\s*(?:\x{00BD}|\x{00BC}|\x{00BE}|1/2|1/4|3/4))?|\x{00BD})"#
        let pattern = number + #"\s*(?:(?:-|\x{2013}|~|\x{FF5E}|to|\x{5230}|\x{81F3})\s*"# + number + #")?\s*(\x{5C0F}\x{65F6}|\x{5C0F}\x{6642}|\x{6642}\x{9593}|hours?|hrs?|\x{5206}\x{949F}|\x{5206}\x{9418}|\x{5206}|minutes?|mins?)(?![a-z])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        var total = 0.0
        for match in regex.matches(in: line, range: range) {
            func group(_ index: Int) -> String? {
                Range(match.range(at: index), in: line).map { String(line[$0]) }
            }
            let amount = amountValue(group(2) ?? group(1) ?? "")
            let unit = (group(3) ?? "").lowercased()
            let hours = unit.hasPrefix("h") || unit.hasPrefix("\u{5C0F}") || unit.hasPrefix("\u{6642}")
            total += hours ? amount * 60 : amount
        }
        return clamp(Int(total.rounded()))
    }

    private static func amountValue(_ text: String) -> Double {
        let fractions: [(String, Double)] = [("\u{00BD}", 0.5), ("\u{00BC}", 0.25), ("\u{00BE}", 0.75),
                                             ("1/2", 0.5), ("1/4", 0.25), ("3/4", 0.75)]
        var rest = text.trimmingCharacters(in: .whitespaces)
        var value = 0.0
        for (mark, part) in fractions where rest.hasSuffix(mark) {
            value += part
            rest = String(rest.dropLast(mark.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        return value + (Double(rest) ?? 0)
    }

    private static func clamp(_ minutes: Int) -> Int? {
        minutes > 0 ? min(DinnerMath.maxMinutes, minutes) : nil
    }

    private static func sum(_ a: Int?, _ b: Int?) -> Int? {
        a == nil && b == nil ? nil : clamp((a ?? 0) + (b ?? 0))
    }

    private static func stepName(_ line: String) -> String {
        var text = decodeEntities(line)
        if let range = text.range(of: #"^\s*(?:\d+[\.\)、:]|[•\-\*·])\s*"#, options: .regularExpression) {
            text.removeSubrange(range)
        }
        return String(text.prefix(30))
    }

    private static func jsonLDBlocks(_ html: String) -> [String] {
        let pattern = #"<script[^>]*application/ld\+json[^>]*>(.*?)</script>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        return regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap {
            Range($0.range(at: 1), in: html).map { String(html[$0]) }
        }
    }

    private static func findRecipe(_ json: Any) -> [String: Any]? {
        if let list = json as? [Any] {
            for item in list { if let found = findRecipe(item) { return found } }
        } else if let object = json as? [String: Any] {
            let type = object["@type"]
            if (type as? String) == "Recipe" || (type as? [String])?.contains("Recipe") == true { return object }
            if let graph = object["@graph"] { return findRecipe(graph) }
        }
        return nil
    }

    private static func instructionTexts(_ value: Any?) -> [String] {
        if let text = value as? String {
            return text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }
        if let list = value as? [Any] { return list.flatMap { instructionTexts($0) } }
        if let object = value as? [String: Any] {
            if let items = object["itemListElement"] { return instructionTexts(items) }
            if let text = object["text"] as? String { return [text] }
            if let name = object["name"] as? String { return [name] }
        }
        return []
    }

    private static func decodeEntities(_ text: String) -> String {
        text.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
