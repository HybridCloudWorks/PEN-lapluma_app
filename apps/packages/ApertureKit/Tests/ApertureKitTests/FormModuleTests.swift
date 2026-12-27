import Foundation
import Testing
@testable import ApertureDomain
@testable import ApertureAPI

/// ADR-021: the shared tools read everything subject-specific from a module, and a
/// module that would leave a case half-built is refused before anyone can open one.
@Suite("Form modules")
struct FormModuleTests {

    private func person(_ id: String, _ kinds: [Relationship.Kind] = []) -> Person {
        Person(
            id: PersonID(id), displayLabel: id, isMinor: false, participation: .active,
            holdsOwnCredential: false,
            relationships: kinds.map { Relationship(kind: $0, objectPersonID: PersonID("other")) }
        )
    }

    private func role(_ code: String) throws -> ModuleRole {
        let module = try #require(FormModuleRegistry.bundled.modules.first { $0.moduleId == "immigration" })
        return try #require(module.roles.first { $0.code == code })
    }

    /// A one-field module. `edit` breaks its form in one place, `parts` replaces its lists.
    private func sample(
        status: String = "PREVIEW",
        dataClass: String = "PERSONAL",
        parts: [String: Any] = [:],
        _ edit: (inout [String: Any]) -> Void = { _ in }
    ) throws -> FormModule {
        var starter: [String: Any] = [
            "sourceId": "s1", "requiredRoles": ["MEMBER"], "evidenceFallbackRole": "MEMBER",
            "fields": [[
                "role": "MEMBER", "canonicalPath": "person.name.family",
                "label": ["en": "Last name", "es": "Apellido"], "formReference": "Item 1"
            ]],
            "questions": [[
                "questionId": "q1", "canonicalPath": "person.name.family", "inputKind": "TEXT",
                "prompt": ["en": "What is {person}'s last name?", "es": "¿Cuál es el apellido de {person}?"]
            ]]
        ]
        edit(&starter)
        let module: [String: Any] = [
            "schemaVersion": "1.0.0", "moduleId": "sample", "revision": 1,
            "title": ["en": "Sample", "es": "Ejemplo"], "status": status, "dataClass": dataClass,
            "namespaces": ["sample"],
            "sources": [[
                "sourceId": "s1", "authority": "Sample office", "title": "Sample form",
                "url": "https://example.gov/form", "reuse": "US_GOVERNMENT_WORK"
            ]],
            "roles": [[
                "code": "MEMBER", "label": ["en": "Member", "es": "Miembro"], "whenUnclear": "ASK"
            ]],
            "relationships": [], "documentTypes": [], "identifiers": [], "recognizers": [],
            "packages": [["packageCode": "SAMPLE", "starter": starter]]
        ]
        return try JSONDecoder().decode(
            FormModule.self,
            from: JSONSerialization.data(withJSONObject: module.merging(parts) { _, new in new })
        )
    }

    @Test("Immigration is the first module and owns the five USCIS packages")
    func immigrationModuleIsBundled() throws {
        let registry = FormModuleRegistry.bundled
        let module = try #require(registry.module(forPackage: "FAMILY_I130"))
        #expect(module.moduleId == "immigration")
        #expect(module.status == .active)
        #expect(module.packages.map(\.packageCode) == [
            "FAMILY_I130", "NATURALIZATION_N400", "ADJUSTMENT_I485_I864", "EAD_I765", "TRAVEL_I131"
        ])
        #expect(registry.starter(for: "ADJUSTMENT_I485_I864") == nil)
        #expect(registry.module(forPackage: "PASSPORT_DS11") == nil)
    }

    @Test("Role inference takes a clear match and asks when two people fit")
    func roleInference() throws {
        let petitioner = try role("PETITIONER")
        let maria = person("maria", [.petitionerFor]), carlos = person("carlos", [.beneficiaryOf])
        #expect(petitioner.inferredPerson(among: [carlos, maria], excluding: [])?.id == maria.id)
        #expect(petitioner.inferredPerson(among: [maria, carlos], excluding: [maria.id])?.id == carlos.id)
        let rival = person("rival", [.petitionerFor])
        #expect(petitioner.inferredPerson(among: [maria, rival], excluding: []) == nil)
        #expect(petitioner.inferredPerson(among: [], excluding: []) == nil)

        // A single-applicant form still opens on a folder with nobody related.
        let applicant = try role("APPLICANT")
        let first = person("first"), second = person("second")
        #expect(applicant.inferredPerson(among: [first, second], excluding: [])?.id == first.id)
        #expect(applicant.inferredPerson(among: [first, carlos], excluding: [])?.id == carlos.id)
    }

    @Test("A module that would leave a case half-built is refused")
    func brokenModulesAreRefused() throws {
        let good = try sample()
        #expect(throws: Never.self) { _ = try FormModuleRegistry(modules: [good]) }
        #expect(throws: FormModuleRegistry.LoadError.duplicateModule("sample")) {
            _ = try FormModuleRegistry(modules: [good, good])
        }
        let strangerRole = try sample { $0["requiredRoles"] = ["MEMBER", "STRANGER"] }
        #expect(throws: FormModuleRegistry.LoadError.unknownRole(package: "SAMPLE", role: "STRANGER")) {
            _ = try FormModuleRegistry(modules: [strangerRole])
        }
        let unsourced = try sample { $0["sourceId"] = "nowhere" }
        #expect(throws: FormModuleRegistry.LoadError.unknownSource(module: "sample", source: "nowhere")) {
            _ = try FormModuleRegistry(modules: [unsourced])
        }
        let unasked = try sample { $0["questions"] = [[String: Any]]() }
        #expect(throws: FormModuleRegistry.LoadError.fieldWithoutQuestion(
            package: "SAMPLE", path: "person.name.family"
        )) {
            _ = try FormModuleRegistry(modules: [unasked])
        }
    }

    @Test("A code that means two things, or points at nothing, is refused")
    func looseCodesAreRefused() throws {
        typealias LoadError = FormModuleRegistry.LoadError
        let label = ["en": "Label", "es": "Etiqueta"]
        let card: [String: Any] = ["code": "CARD", "label": label, "handling": "READ"]
        let cases: [(String, [[String: Any]], LoadError)] = [
            ("relationships", [["code": "SPOUSE_OF", "label": label]], .duplicateRelationship("SPOUSE_OF")),
            ("relationships", [["code": "PAYS_FOR", "label": label, "inverse": "PAID_BY"]],
             .unpairedRelationship("PAYS_FOR")),
            ("roles", [["code": "MEMBER", "label": label, "whenUnclear": "ASK", "matchesRelationship": "PAID_BY"]],
             .unknownRelationship(role: "MEMBER", relationship: "PAID_BY")),
            ("documentTypes", [["code": "OTHER", "label": label, "handling": "SEALED"]],
             .duplicateDocumentType("OTHER")),
            ("documentTypes", [card, card], .duplicateDocumentType("CARD")),
            ("identifiers", [["code": "SSN", "label": "SSN", "pattern": "x", "ignoresCase": false]],
             .duplicateIdentifier("SSN")),
            ("identifiers", [["code": "MEMBER_ID", "label": "ID", "pattern": "*", "ignoresCase": false]],
             .unreadablePattern("MEMBER_ID")),
            ("recognizers", [["recognizerId": "card", "documentType": "CARD", "title": label, "score": 0.5]],
             .unknownDocumentType(recognizer: "card", documentType: "CARD"))
        ]
        for (list, items, expected) in cases {
            let broken = try sample(parts: [list: items])
            #expect(throws: expected) { _ = try FormModuleRegistry(modules: [broken]) }
        }
    }

    @Test("The choices a person sees are the shared ones and the offered modules', and no preview's")
    func offeredChoices() throws {
        let bundled = FormModuleRegistry.bundled
        #expect(bundled.offeredRelationships == [
            .spouseOf, .parentOf, .childOf, .siblingOf, .petitionerFor, .beneficiaryOf
        ])
        #expect(bundled.offeredDocumentClasses == [
            .identity, .civil, .financial, .employment, .medical, .translation, .correspondence,
            .immigrationIssued, .openedMedicalExam, .sealedMedical, .other
        ])

        let label = ["en": "Card", "es": "Tarjeta"]
        let parts: [String: Any] = ["documentTypes": [["code": "CARD", "label": label, "handling": "READ"]]]
        let card = DocumentClass(rawValue: "CARD")
        let preview = try FormModuleRegistry(modules: [sample(parts: parts)])
        #expect(!preview.offeredDocumentClasses.contains(card))
        #expect(preview.documentType(card)?.handling == .read)
        let active = try FormModuleRegistry(modules: [sample(status: "ACTIVE", parts: parts)])
        #expect(active.offeredDocumentClasses.suffix(2) == [card, .other])
    }

    @Test("A health module loads as a preview, and is refused once marked active")
    func healthStaysAPreview() throws {
        let registry = try FormModuleRegistry(modules: [sample(dataClass: "HEALTH")])
        #expect(registry.modules.count == 1)
        #expect(registry.offered.isEmpty)
        let active = try sample(status: "ACTIVE", dataClass: "HEALTH")
        #expect(throws: FormModuleRegistry.LoadError.healthNotCleared("sample")) {
            _ = try FormModuleRegistry(modules: [active])
        }
    }

    @Test("The bundled health forms are carried, and nobody can start one")
    func bundledHealthIsOutOfSight() async throws {
        let registry = FormModuleRegistry.bundled
        let health = try #require(registry.modules.first { $0.moduleId == "health" })
        #expect(health.dataClass == .health)
        #expect(health.status == .preview)
        #expect(health.packages.map(\.blueprint) == [
            "health/patient-intake", "health/medicine-list", "health/records-release"
        ])
        #expect(!registry.offered.contains(health))
        #expect(!registry.offeredDocumentClasses.contains(DocumentClass(rawValue: "INSURANCE_CARD")))

        let api = StubAPIClient(persistenceURL: nil)
        await api.setDelay(.zero)
        for package in health.packages {
            #expect(registry.module(forPackage: package.packageCode) == nil)
            #expect(registry.starter(for: package.packageCode) == nil)
            await #expect(throws: ProblemDetails.self) {
                try await api.createCase(
                    folderID: FolderID("f_ramirez"), packageCode: package.packageCode, roleAssignments: [:],
                    attestation: SelectionAttestation(attested: true, attestationVersion: "2026.03", text: "I chose these forms."),
                    idempotencyKey: "health-\(package.packageCode)"
                )
            }
        }
    }

    @Test("The interview asks about the case it belongs to, and finishes", arguments: [
        ("NATURALIZATION_N400", 7), ("EAD_I765", 8), ("TRAVEL_I131", 7)
    ])
    func interviewFollowsTheCasesOwnForm(packageCode: String, expected: Int) async throws {
        let api = StubAPIClient(persistenceURL: nil)
        await api.setDelay(.zero)
        let created = try await api.createCase(
            folderID: FolderID("f_ramirez"), packageCode: packageCode, roleAssignments: [:],
            attestation: SelectionAttestation(attested: true, attestationVersion: "2026.03", text: "I chose these forms."),
            idempotencyKey: "module-\(packageCode)"
        )
        let fields = try await api.reviewableFields(caseID: created.id)
        let subject = try #require(fields.first?.subjectPersonID)
        let (_, batches) = try await api.missingItems(caseID: created.id)
        let batch = try #require(batches.first)
        let session = try await api.startInterview(
            caseID: created.id, personID: subject, batchID: batch.id, modality: .form,
            consent: nil, accessibilityProfileEnabled: false, idempotencyKey: "module-start-\(packageCode)"
        )

        var asked: [CanonicalPath] = []
        var answer = "Begin structured questions"
        // Bounded: a question that never confirms would otherwise loop forever.
        for turn in 0...expected {
            let turns = try await api.sendInterviewMessage(
                sessionID: session.id, text: answer, idempotencyKey: "module-\(packageCode)-\(turn)"
            )
            let reply = try #require(turns.last)
            guard let question = reply.question else { break }
            asked.append(question.canonicalPath)
            answer = question.inputKind == .date ? "2020-03-04" : "Ramirez"
        }
        #expect(Set(asked) == Set(fields.map(\.canonicalPath)))
        #expect(asked.count == expected)
    }

    @Test("Each person in an I-130 case is asked only their own questions")
    func interviewIsScopedToThePerson() async throws {
        let api = StubAPIClient(persistenceURL: nil)
        await api.setDelay(.zero)
        let created = try await api.createCase(
            folderID: FolderID("f_ramirez"), packageCode: "FAMILY_I130", roleAssignments: [:],
            attestation: SelectionAttestation(attested: true, attestationVersion: "2026.03", text: "I chose these forms."),
            idempotencyKey: "module-scope"
        )
        let (_, batches) = try await api.missingItems(caseID: created.id)
        let batch = try #require(batches.first)
        let session = try await api.startInterview(
            caseID: created.id, personID: PersonID("p_maria"), batchID: batch.id, modality: .form,
            consent: nil, accessibilityProfileEnabled: false, idempotencyKey: "module-scope-start"
        )
        let opening = try await api.sendInterviewMessage(
            sessionID: session.id, text: "Begin structured questions", idempotencyKey: "module-scope-1"
        )
        let reply = try #require(opening.last)
        #expect(reply.question?.canonicalPath == CanonicalPath("person.name.family"))
        #expect(reply.question?.formReference == "I-130 Part 1, Item 4.a")
        let ending = try await api.sendInterviewMessage(
            sessionID: session.id, text: "Ramírez", idempotencyKey: "module-scope-2"
        )
        #expect(ending.last?.question == nil)
    }
}
