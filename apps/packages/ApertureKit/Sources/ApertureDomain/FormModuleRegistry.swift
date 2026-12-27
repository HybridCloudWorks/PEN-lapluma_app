import Foundation

/// The modules this build carries, and the one place the shared tools look them up.
public struct FormModuleRegistry: Sendable {
    public enum LoadError: Error, Equatable {
        case missingFile(String)
        case duplicateModule(String)
        case healthNotCleared(String)
        case duplicatePackage(String)
        case duplicateRole(String)
        case duplicateSource(String)
        case unknownSource(module: String, source: String)
        case unknownRole(package: String, role: String)
        case unknownFallbackRole(package: String, role: String)
        case questionWithoutField(package: String, question: String)
        case fieldWithoutQuestion(package: String, path: String)
        case duplicateRelationship(String)
        case unpairedRelationship(String)
        case unknownRelationship(role: String, relationship: String)
        case duplicateDocumentType(String)
        case duplicateIdentifier(String)
        case unreadablePattern(String)
        case unknownDocumentType(recognizer: String, documentType: String)
        case unknownIdentifier(recognizer: String, identifier: String)
    }

    /// Module files shipped inside ApertureDomain. Adding a module means adding its file
    /// and its name here.
    static let bundledModuleIDs = ["immigration", "health"]

    /// The files are part of the build and every pull request decodes them, so a failure
    /// here is a broken build rather than something a user can recover from.
    public static let bundled: FormModuleRegistry = {
        do {
            return try FormModuleRegistry(
                modules: FormModuleRegistry.bundledModuleIDs.map(FormModuleRegistry.loadBundled)
            )
        } catch {
            fatalError("The bundled form modules could not be loaded: \(error)")
        }
    }()

    public let modules: [FormModule]

    /// Refuses modules that would leave a case half-built: two modules claiming one
    /// package or code, a blank nobody asks about, a question with no blank to fill, or
    /// anything that points at a role, source or type which does not exist.
    public init(modules: [FormModule]) throws {
        var moduleIDs: Set<String> = []
        var packageCodes: Set<String> = []
        // A code means one thing on a person or a document, whichever module added it.
        var relationshipCodes = Set(Relationship.Kind.shared.map(\.rawValue))
        var documentTypeCodes = Set((DocumentClass.shared + [.other]).map(\.rawValue))
        for module in modules {
            guard moduleIDs.insert(module.moduleId).inserted else {
                throw LoadError.duplicateModule(module.moduleId)
            }
            // ADR-021 lists what must exist before real patient information is used.
            // Marking the file ACTIVE is not enough to get past that.
            guard module.dataClass != .health || module.status == .preview else {
                throw LoadError.healthNotCleared(module.moduleId)
            }
            var roles: Set<String> = []
            for role in module.roles where !roles.insert(role.code).inserted {
                throw LoadError.duplicateRole(role.code)
            }
            var sources: Set<String> = []
            for source in module.sources where !sources.insert(source.sourceId).inserted {
                throw LoadError.duplicateSource(source.sourceId)
            }
            for relationship in module.relationships
            where !relationshipCodes.insert(relationship.code).inserted {
                throw LoadError.duplicateRelationship(relationship.code)
            }
            for documentType in module.documentTypes
            where !documentTypeCodes.insert(documentType.code).inserted {
                throw LoadError.duplicateDocumentType(documentType.code)
            }
            try Self.checkRelationships(in: module)
            try Self.checkScanner(in: module)
            for package in module.packages {
                guard packageCodes.insert(package.packageCode).inserted else {
                    throw LoadError.duplicatePackage(package.packageCode)
                }
                guard let starter = package.starter else { continue }
                try Self.check(starter, in: package, roles: roles, sources: sources, moduleID: module.moduleId)
            }
        }
        self.modules = modules
    }

    private static func checkRelationships(in module: FormModule) throws {
        for relationship in module.relationships {
            guard let inverse = relationship.inverse else { continue }
            let other = module.relationships.first { $0.code == inverse }
            guard other?.inverse == relationship.code else {
                throw LoadError.unpairedRelationship(relationship.code)
            }
        }
        let known = Set(Relationship.Kind.shared.map(\.rawValue) + module.relationships.map(\.code))
        for role in module.roles {
            guard let match = role.matchesRelationship, !known.contains(match) else { continue }
            throw LoadError.unknownRelationship(role: role.code, relationship: match)
        }
    }

    private static func checkScanner(in module: FormModule) throws {
        var identifiers: Set<String> = [ModuleIdentifier.socialSecurityNumber.code]
        for identifier in module.identifiers {
            guard identifiers.insert(identifier.code).inserted else {
                throw LoadError.duplicateIdentifier(identifier.code)
            }
            guard (try? identifier.expression()) != nil else {
                throw LoadError.unreadablePattern(identifier.code)
            }
        }
        let documentTypes = Set(module.documentTypes.map(\.code))
        for recognizer in module.recognizers {
            guard documentTypes.contains(recognizer.documentType) else {
                throw LoadError.unknownDocumentType(
                    recognizer: recognizer.recognizerId, documentType: recognizer.documentType
                )
            }
            for identifier in recognizer.anyIdentifier ?? [] where !identifiers.contains(identifier) {
                throw LoadError.unknownIdentifier(
                    recognizer: recognizer.recognizerId, identifier: identifier
                )
            }
        }
    }

    private static func check(
        _ starter: ModuleStarter,
        in package: ModulePackage,
        roles: Set<String>,
        sources: Set<String>,
        moduleID: String
    ) throws {
        for role in starter.requiredRoles + starter.fields.map(\.role) where !roles.contains(role) {
            throw LoadError.unknownRole(package: package.packageCode, role: role)
        }
        // The fallback receives evidence, so it has to be someone the case always has.
        guard starter.requiredRoles.contains(starter.evidenceFallbackRole) else {
            throw LoadError.unknownFallbackRole(
                package: package.packageCode, role: starter.evidenceFallbackRole
            )
        }
        for source in [starter.sourceId] + starter.fields.compactMap(\.sourceId) where !sources.contains(source) {
            throw LoadError.unknownSource(module: moduleID, source: source)
        }
        let paths = Set(starter.fields.map(\.canonicalPath))
        for question in starter.questions where !paths.contains(question.canonicalPath) {
            throw LoadError.questionWithoutField(package: package.packageCode, question: question.questionId)
        }
        // The batch advertises one question per blank, and the interview has to keep
        // that promise.
        let asked = Set(starter.questions.map(\.canonicalPath))
        for path in paths.sorted(by: { $0.rawValue < $1.rawValue }) where !asked.contains(path) {
            throw LoadError.fieldWithoutQuestion(package: package.packageCode, path: path.rawValue)
        }
    }

    /// Modules a person can be offered. Preview modules are checked, and stay out of sight.
    public var offered: [FormModule] { modules.filter { $0.status == .active } }

    /// The relationships a person can pick when adding someone: only those whose other side
    /// can also be recorded, so a folder never reads correctly from one direction only.
    public var offeredRelationships: [Relationship.Kind] {
        let paired = offered.flatMap(\.relationships).filter { $0.inverse != nil }
        return Relationship.Kind.shared.filter { $0.inverse != nil }
            + paired.map { Relationship.Kind(rawValue: $0.code) }
    }

    /// The document types a person can pick, with "other" last.
    public var offeredDocumentClasses: [DocumentClass] {
        DocumentClass.shared
            + offered.flatMap(\.documentTypes).map { DocumentClass(rawValue: $0.code) }
            + [.other]
    }

    public func relationship(_ kind: Relationship.Kind) -> ModuleRelationship? {
        modules.lazy.flatMap(\.relationships).first { $0.code == kind.rawValue }
    }

    public func documentType(_ documentClass: DocumentClass) -> ModuleDocumentType? {
        modules.lazy.flatMap(\.documentTypes).first { $0.code == documentClass.rawValue }
    }

    /// Nil for a preview module's package, so no case can be started from one.
    public func module(forPackage packageCode: String) -> FormModule? {
        offered.first { module in module.packages.contains { $0.packageCode == packageCode } }
    }

    public func starter(for packageCode: String) -> ModuleStarter? {
        offered.lazy.flatMap(\.packages).first { $0.packageCode == packageCode }?.starter
    }

    static func loadBundled(_ moduleID: String) throws -> FormModule {
        guard let url = Bundle.module.url(forResource: moduleID, withExtension: "json") else {
            throw LoadError.missingFile(moduleID)
        }
        return try JSONDecoder().decode(FormModule.self, from: Data(contentsOf: url))
    }
}
