import ApertureDomain
import Foundation

/// What the scanner looks for beyond passports and driver licenses: the numbers and
/// documents the form modules describe, compiled once (ADR-021).
public struct SmartLoupeVocabulary: Sendable {
    public static let bundled = SmartLoupeVocabulary(modules: FormModuleRegistry.bundled.offered)

    let identifiers: [Identifier]
    let recognizers: [ModuleRecognizer]

    public init(modules: [FormModule]) {
        // The registry has already refused any pattern that does not compile.
        identifiers = ([ModuleIdentifier.socialSecurityNumber] + modules.flatMap(\.identifiers))
            .compactMap(Identifier.init)
        recognizers = modules.flatMap(\.recognizers)
    }

    func recognizer(forMRZDocumentType documentType: String) -> ModuleRecognizer? {
        recognizers.first { recognizer in
            (recognizer.mrzDocumentCodes ?? []).contains { documentType.hasPrefix($0) }
        }
    }

    /// The first recogniser with any matching signal, and the number that identified the
    /// document if one was read. `found` maps an identifier code to its first match.
    func firstRecognizer(
        in texts: [String],
        found: [String: String]
    ) -> (recognizer: ModuleRecognizer, identifier: String?)? {
        for recognizer in recognizers {
            let identifier = (recognizer.anyIdentifier ?? []).lazy.compactMap { found[$0] }.first
            let hasWording = (recognizer.anyText ?? []).contains { wording in
                texts.contains { $0.localizedCaseInsensitiveContains(wording) }
            }
            if identifier != nil || hasWording { return (recognizer, identifier) }
        }
        return nil
    }

    struct Identifier: Sendable {
        let code: String
        let label: String
        private let expression: NSRegularExpression
        private let masked: ModuleIdentifier.Masked?

        init?(_ identifier: ModuleIdentifier) {
            guard let expression = try? identifier.expression() else { return nil }
            self.expression = expression
            code = identifier.code
            label = identifier.label
            masked = identifier.masked
        }

        func matches(in text: String) -> [String] {
            ranges(in: text).map { String(text[$0]) }
        }

        /// Nil when the number is not private.
        func redacted(_ raw: String) -> String? {
            masked.map { $0.prefix + String(raw.suffix($0.keepLast)) }
        }

        func redactingMatches(in text: String) -> String {
            var result = ""
            var next = text.startIndex
            for range in ranges(in: text) {
                guard let replacement = redacted(String(text[range])) else { return text }
                result += text[next..<range.lowerBound] + replacement
                next = range.upperBound
            }
            return result + text[next...]
        }

        private func ranges(in text: String) -> [Range<String.Index>] {
            expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
                .compactMap { Range($0.range, in: text) }
        }
    }
}

extension ModuleRecognizer {
    func match(identifier: String?) -> ModuleDocumentMatch {
        ModuleDocumentMatch(
            recognizerID: recognizerId,
            documentClass: DocumentClass(rawValue: documentType),
            title: title,
            identifier: identifier
        )
    }
}
