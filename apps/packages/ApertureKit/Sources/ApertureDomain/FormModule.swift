import Foundation

/// Text a module supplies in both languages the app ships.
public struct ModuleText: Codable, Sendable, Hashable {
    public let en: String
    public let es: String

    public init(en: String, es: String) {
        self.en = en
        self.es = es
    }

    /// `locale` is an identifier such as `es-MX`. Anything that is not Spanish reads
    /// English, which is also the language of the forms.
    public func text(for locale: String) -> String {
        locale.lowercased().hasPrefix("es") ? es : en
    }
}

/// One subject area of forms, described as data (ADR-021).
///
/// The app's tools — starter questions, roles, relationships, document recognition —
/// are shared and know nothing about immigration, health or any other subject. A
/// module supplies the subject: which roles its forms have, what they ask, where on
/// the form each answer goes, and the published document that says so. A module is
/// never code, so adding one cannot change how the shared tools behave.
public struct FormModule: Identifiable, Codable, Sendable, Hashable {
    public enum Status: String, Codable, Sendable {
        case active = "ACTIVE"
        /// Present and validated, but offered to nobody.
        case preview = "PREVIEW"
    }

    /// What kind of information the module's forms collect. `health` is held behind the
    /// requirements in ADR-021 before it may be used with a real person's data.
    public enum DataClass: String, Codable, Sendable {
        case personal = "PERSONAL"
        case health = "HEALTH"
    }

    public var id: String { moduleId }

    public let schemaVersion: String
    public let moduleId: String
    public let revision: Int
    public let title: ModuleText
    public let status: Status
    public let dataClass: DataClass
    /// Blueprint namespaces this module owns, for example `uscis`.
    public let namespaces: [String]
    public let sources: [ModuleSource]
    public let roles: [ModuleRole]
    public let relationships: [ModuleRelationship]
    public let documentTypes: [ModuleDocumentType]
    public let identifiers: [ModuleIdentifier]
    public let recognizers: [ModuleRecognizer]
    public let packages: [ModulePackage]
}

/// The published document a module's questions come from.
public struct ModuleSource: Identifiable, Codable, Sendable, Hashable {
    public enum Reuse: String, Codable, Sendable {
        /// A work of the United States Government (17 U.S.C. § 105).
        case usGovernmentWork = "US_GOVERNMENT_WORK"
        /// Written by Foliocliq from a cited law or standard.
        case authoredFromStandard = "AUTHORED_FROM_STANDARD"
    }

    public var id: String { sourceId }

    public let sourceId: String
    public let authority: String
    public let title: String
    public let url: URL
    public let edition: String?
    public let reuse: Reuse
}

/// A part a person plays in a form: petitioner, patient, account holder.
public struct ModuleRole: Identifiable, Codable, Sendable, Hashable {
    /// What to do when the folder does not say who holds the role.
    public enum WhenUnclear: String, Codable, Sendable {
        /// Leave it open, so a person is asked. The safe default.
        case ask = "ASK"
        /// Use the first person in the folder. Only for single-person forms.
        case firstPerson = "FIRST_PERSON"
    }

    public var id: String { code }

    public let code: String
    public let label: ModuleText
    /// The recorded relationship that identifies this person, if there is one.
    public let matchesRelationship: String?
    public let whenUnclear: WhenUnclear

    /// Resolves the role from the folder's recorded relationships, for roles nobody
    /// assigned explicitly. Two people who could hold the role is a question for the
    /// user, never a guess, unless the module says the first person will do.
    public func inferredPerson(among persons: [Person], excluding assigned: Set<PersonID>) -> Person? {
        let unassigned = persons.filter { !assigned.contains($0.id) }
        let matches = unassigned.filter { person in
            person.relationships.contains { $0.kind.rawValue == matchesRelationship }
        }
        if matches.count == 1 { return matches.first }
        if unassigned.count == 1 { return unassigned.first }
        switch whenUnclear {
        case .ask: return nil
        case .firstPerson: return matches.first ?? unassigned.first
        }
    }
}

public struct ModuleRelationship: Identifiable, Codable, Sendable, Hashable {
    public var id: String { code }

    public let code: String
    public let label: ModuleText
    /// The same relationship read from the other person's side, where one exists.
    public let inverse: String?
}

public struct ModuleDocumentType: Identifiable, Codable, Sendable, Hashable {
    public enum Handling: String, Codable, Sendable {
        case read = "READ"
        /// Kept, but never put through text recognition or extraction.
        case doNotRead = "DO_NOT_READ"
        /// Kept as an opaque file: no preview, no text recognition, no extraction.
        case sealed = "SEALED"
    }

    public var id: String { code }

    public let code: String
    public let label: ModuleText
    public let handling: Handling
    /// Shown with the document when it is not read, to say why and what to do.
    public let notice: ModuleText?
}

/// A number the scanner looks for on the device.
public struct ModuleIdentifier: Identifiable, Codable, Sendable, Hashable {
    public struct Masked: Codable, Sendable, Hashable {
        public let prefix: String
        public let keepLast: Int
    }

    public var id: String { code }

    public let code: String
    public let label: String
    public let pattern: String
    public let ignoresCase: Bool
    /// Present when the number is private and must be masked on screen.
    public let masked: Masked?

    /// A private number on any kind of form, so it does not belong to a module.
    public static let socialSecurityNumber = ModuleIdentifier(
        code: "SSN",
        label: "SSN",
        pattern: #"\b(\d{3})[- ]?(\d{2})[- ]?(\d{4})\b"#,
        ignoresCase: false,
        masked: Masked(prefix: "•••-••-", keepLast: 4)
    )

    public func expression() throws -> NSRegularExpression {
        try NSRegularExpression(pattern: pattern, options: ignoresCase ? .caseInsensitive : [])
    }
}

/// How the scanner recognises one document. Every signal is optional; any one matching
/// is enough, and recognisers are tried in order.
public struct ModuleRecognizer: Identifiable, Codable, Sendable, Hashable {
    public var id: String { recognizerId }

    public let recognizerId: String
    public let documentType: String
    public let title: ModuleText
    public let anyText: [String]?
    public let anyIdentifier: [String]?
    /// First letters of the machine-readable zone's document code (ICAO Doc 9303).
    public let mrzDocumentCodes: [String]?
    public let score: Double
}

/// A form package the module owns.
public struct ModulePackage: Identifiable, Codable, Sendable, Hashable {
    public var id: String { packageCode }

    public let packageCode: String
    /// The Blueprint this package fills, as `namespace/blueprintId`, when it has its own.
    public let blueprint: String?
    /// Nil means a new case opens empty: the package is listed, but its questions have
    /// not been written yet.
    public let starter: ModuleStarter?
}

/// What a new case for a package begins with. Structure only: never a value.
public struct ModuleStarter: Codable, Sendable, Hashable {
    /// The document the questions come from unless a field names its own.
    public let sourceId: String
    public let requiredRoles: [String]
    /// Who gets an evidence item whose role nobody in this case holds, such as "BOTH".
    public let evidenceFallbackRole: String
    public let fields: [ModuleField]
    /// In the order the interview asks them.
    public let questions: [ModuleQuestion]
}

/// One blank on the form: what it is, where it is, and why it is asked.
public struct ModuleField: Codable, Sendable, Hashable {
    public let role: String
    public let canonicalPath: CanonicalPath
    /// `en` is the form's own label.
    public let label: ModuleText
    /// Where the answer goes, for example "I-130 Part 2, Item 8".
    public let formReference: String
    public let sourceId: String?
    /// The source's reason, when it states one beyond asking for the value.
    public let reason: ModuleText?
}

public struct ModuleQuestion: Identifiable, Codable, Sendable, Hashable {
    public var id: String { questionId }

    public let questionId: String
    public let canonicalPath: CanonicalPath
    public let inputKind: InterviewQuestion.InputKind
    public let maxLength: Int?
    public let choices: [String]?
    /// `{person}` is replaced with the name of the person the answer is about.
    public let prompt: ModuleText

    public func text(about person: String, locale: String) -> String {
        prompt.text(for: locale).replacingOccurrences(of: "{person}", with: person)
    }
}
