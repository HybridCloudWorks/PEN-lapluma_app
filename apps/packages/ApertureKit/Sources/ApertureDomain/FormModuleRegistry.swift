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
    }

    /// Module files shipped inside ApertureDomain. Adding a module means adding its file
    /// and its name here.
    static let bundledModuleIDs = ["immigration"]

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
    /// package, a blank nobody asks about, a question with no blank to fill, or a field
    /// whose role or source does not exist.
    public init(modules: [FormModule]) throws {
        var moduleIDs: Set<String> = []
        var packageCodes: Set<String> = []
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

    public func module(forPackage packageCode: String) -> FormModule? {
        modules.first { module in module.packages.contains { $0.packageCode == packageCode } }
    }

    public func starter(for packageCode: String) -> ModuleStarter? {
        modules.lazy.flatMap(\.packages).first { $0.packageCode == packageCode }?.starter
    }

    static func loadBundled(_ moduleID: String) throws -> FormModule {
        guard let url = Bundle.module.url(forResource: moduleID, withExtension: "json") else {
            throw LoadError.missingFile(moduleID)
        }
        return try JSONDecoder().decode(FormModule.self, from: Data(contentsOf: url))
    }
}
