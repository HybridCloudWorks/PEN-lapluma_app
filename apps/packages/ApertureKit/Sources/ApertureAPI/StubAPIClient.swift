import Foundation
import ApertureDomain

/// Selects fixture copy without allowing screenshot tooling to reuse realistic
/// internal personas. The marketing profile is synthetic, non-persistent, and must
/// never be confused with a production API environment.
public enum StubFixtureProfile: Sendable {
    case realisticInternal
    case marketingSafe
}

/// An in-memory client with realistic fixture data, so every screen can be exercised
/// in the Simulator and in previews without a backend.
///
/// It is deliberately not a toy: it enforces the invariants the real server enforces,
/// so a screen that would be rejected in production is rejected here too. In
/// particular it refuses to confirm a value without a human actor, and it refuses to
/// report progress as anything other than counters.
public actor StubAPIClient: ApertureAPIClient {

    /// Simulated latency so loading states are visible during development rather than
    /// only appearing for the first time on a real device on a bad connection.
    public var artificialDelay: Duration = .milliseconds(320)

    let currentUser: UserID
    let workspaceRoles: Set<WorkspaceRole>
    /// Nil means the stub principal may see every person in an otherwise-authorized
    /// case. Tests can narrow this to prove that person-scoped grants do not leak.
    let personScope: Set<PersonID>?
    private var activeTenantID: String?
    private let persistenceURL: URL?
    let fixtureProfile: StubFixtureProfile
    let now: @Sendable () -> Date
    // Loaded on first actor access so constructing the client (typically during
    // app launch on the main thread) performs no disk I/O.
    lazy var storage: StubStorage = Self.loadInitialStorage(
        persistenceURL: persistenceURL,
        fixtureProfile: fixtureProfile
    )

    public init(
        persistenceURL: URL? = nil,
        fixtureProfile: StubFixtureProfile = .realisticInternal,
        allowsSyntheticPersistence: Bool = false,
        userID: UserID? = nil,
        roles: Set<WorkspaceRole>? = nil,
        personScope: Set<PersonID>? = nil,
        tenantID: String? = nil,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        currentUser = userID ?? (fixtureProfile == .marketingSafe ? UserID("u_sample") : UserID("u_stub_maria"))
        workspaceRoles = roles ?? [.applicant, .preparer, .reviewer, .approver, .tenantAdmin]
        self.personScope = personScope
        self.activeTenantID = tenantID
        self.persistenceURL = fixtureProfile == .marketingSafe && !allowsSyntheticPersistence ? nil : persistenceURL
        self.fixtureProfile = fixtureProfile
        self.now = now
    }

    private static func loadInitialStorage(
        persistenceURL: URL?,
        fixtureProfile: StubFixtureProfile
    ) -> StubStorage {
        if let persistenceURL,
           let data = try? Data(contentsOf: persistenceURL),
           var saved = try? JSONDecoder().decode(StubStorage.self, from: data) {
            // Public catalog data is versioned independently of applicant state. Do
            // not let an older persisted fixture silently hide a new edition or keep
            // an obsolete activation state after an app update.
            let currentPublicData = StubStorage.seeded(profile: fixtureProfile)
            saved.catalog = currentPublicData.catalog
            saved.requirements = currentPublicData.requirements
            return saved
        }
        return StubStorage.seeded(profile: fixtureProfile)
    }

    /// The mobile-only build uses the same production-shaped client boundary as the
    /// future server client, but persists its local fixture state between launches.
    /// This keeps the complete applicant journey usable without deploying a backend.
    private func persist() throws {
        guard let persistenceURL else { return }
        do {
            let data = try JSONEncoder().encode(storage)
            try FileManager.default.createDirectory(
                at: persistenceURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            #if os(iOS)
            try data.write(to: persistenceURL, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: persistenceURL, options: .atomic)
            #endif
        } catch {
            // A mutation that cannot be made durable must not report success: the
            // client reloads from disk on relaunch, so the change would silently
            // revert after the caller was told it succeeded.
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/local-storage",
                title: "The change could not be saved on this device",
                status: 507
            )
        }
    }

    /// Applies a mutation and makes it durable as one unit.
    ///
    /// Every mutating endpoint changes `storage` before `persist()` can discover
    /// that the change cannot be written. Without this compensating restore the
    /// caller receives a 507 while the in-memory state keeps showing the change,
    /// and the next launch — which reloads from disk — silently reverts it. The
    /// caller would have to guess which of the two states is real.
    /// `PendingCaptureQueue.enqueue` uses the same rollback shape.
    func commit<T>(_ body: () throws -> T) throws -> T {
        let rollback = storage
        do {
            let result = try body()
            try persist()
            return result
        } catch {
            storage = rollback
            throw error
        }
    }

    /// Tests run without the simulated latency that makes loading states visible
    /// during development.
    public func setDelay(_ duration: Duration) {
        artificialDelay = duration
    }

    /// Mobile-only data-rights implementation. Catalog and published requirements are
    /// public reference data; every applicant-owned record is erased.
    public func deleteAllUserData() throws {
        // An erasure that never reached disk must not look like it succeeded: the
        // next launch reloads from disk and would resurrect everything.
        try commit {
            storage.folders.removeAll()
            storage.allCases.removeAll()
            storage.documents.removeAll()
            storage.pendingUploads.removeAll()
            storage.uploadSessions = [:]
            storage.reviewable.removeAll()
            storage.valueHistory = [:]
            storage.missingItems.removeAll()
            storage.batches.removeAll()
            storage.sessions.removeAll()
            storage.packages.removeAll()
            storage.packageArtifacts?.removeAll()
            storage.inbox.removeAll()
            storage.consents.removeAll()
            storage.idempotencyRecords?.removeAll()
            storage.evidenceRelays?.removeAll()
            storage.relaySecrets?.removeAll()
            storage.relayGrants?.removeAll()
            storage.relayUploadSessions?.removeAll()
            storage.relayAttempts?.removeAll()
        }
    }

    func pause() async {
        guard artificialDelay > .zero else { return }
        try? await Task.sleep(for: artificialDelay)
    }

    /// Replays the first successful response for one endpoint/key/request tuple. A
    /// key is scoped to its endpoint so independent operations may safely use the
    /// same client-generated value. Reusing it for a different payload is a conflict,
    /// never a second mutation.
    func idempotent<Request: Encodable, Response: Codable>(
        endpoint: String,
        key: String,
        request: Request,
        operation: () throws -> Response
    ) throws -> Response {
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/idempotency-key-required",
                title: "Idempotency key required",
                status: 422
            )
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let requestData = try encoder.encode(request)
        let recordKey = "\(endpoint.utf8.count):\(endpoint)\(key)"
        if let existing = storage.idempotencyRecords?[recordKey] {
            guard existing.request == requestData else {
                throw ProblemDetails(
                    type: "https://api.aperture.app/problems/idempotency-key-conflict",
                    title: "Idempotency key already used",
                    status: 409,
                    detail: "Use a new idempotency key when the request payload changes."
                )
            }
            return try JSONDecoder().decode(Response.self, from: existing.response)
        }

        return try commit {
            let response = try operation()
            if storage.idempotencyRecords == nil { storage.idempotencyRecords = [:] }
            storage.idempotencyRecords?[recordKey] = StubIdempotencyRecord(
                request: requestData,
                response: try encoder.encode(response)
            )
            return response
        }
    }

    // MARK: Folders and cases

    public func folders() async throws -> [Folder] {
        await pause()
        return storage.folders.map(driftAnnotated)
    }

    public func folder(id: FolderID) async throws -> Folder {
        await pause()
        guard let folder = storage.folders.first(where: { $0.id == id }) else {
            throw ProblemDetails(type: "https://api.aperture.app/problems/not-found",
                                 title: "Not found", status: 404)
        }
        return driftAnnotated(folder)
    }

    /// Derives `PinnedForm.driftDetected` against the current catalog on the way out
    /// (T-77). A derivation, never a write: the pin records what this case was
    /// prepared from, and rewriting it to the agency's new edition would erase the
    /// very fact the applicant needs to be told about. Reads must not write, so the
    /// stored case is left exactly as it is.
    func driftAnnotated(_ summary: CaseSummary) -> CaseSummary {
        let catalogForms = storage.catalog.first { $0.packageCode == summary.packageCode }?.forms ?? []
        let annotated = FormDriftPolicy.annotated(
            pinnedForms: summary.pinnedForms,
            against: catalogForms
        )
        guard annotated != summary.pinnedForms else { return summary }
        return CaseSummary(
            id: summary.id,
            folderID: summary.folderID,
            packageCode: summary.packageCode,
            packageTitle: summary.packageTitle,
            state: summary.state,
            counters: summary.counters,
            pinnedForms: annotated
        )
    }

    func driftAnnotated(_ folder: Folder) -> Folder {
        Folder(
            id: folder.id,
            name: folder.name,
            ownerUserID: folder.ownerUserID,
            persons: folder.persons,
            documentCount: folder.documentCount,
            cases: folder.cases.map(driftAnnotated)
        )
    }

    /// The pinned editions this case no longer matches.
    func editionDrift(for summary: CaseSummary) -> [FormEditionDrift] {
        FormDriftPolicy.drift(
            pinnedForms: summary.pinnedForms,
            against: storage.catalog.first { $0.packageCode == summary.packageCode }?.forms ?? []
        )
    }

    public func createFolder(name: String, idempotencyKey: String) async throws -> Folder {
        await pause()
        return try idempotent(endpoint: "createFolder", key: idempotencyKey, request: name) {
            let folder = Folder(
                id: FolderID("f_\(UUID().uuidString.prefix(8))"),
                name: name,
                ownerUserID: currentUser,
                persons: [],
                documentCount: 0,
                cases: []
            )
            storage.folders.append(folder)
            return folder
        }
    }

    public func createPerson(
        folderID: FolderID,
        displayLabel: String,
        isMinor: Bool,
        relationships: [Relationship],
        idempotencyKey: String
    ) async throws -> Person {
        await pause()
        let label = displayLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = CreatePersonRequest(
            folderID: folderID,
            displayLabel: label,
            isMinor: isMinor,
            relationships: relationships
        )
        return try idempotent(endpoint: "createPerson", key: idempotencyKey, request: request) {
        guard let folderIndex = storage.folders.firstIndex(where: { $0.id == folderID }) else {
            throw ProblemDetails(type: "https://api.aperture.app/problems/not-found",
                                 title: "Not found", status: 404)
        }
        guard !label.isEmpty else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/person-label-required",
                title: "This person needs a name to go by",
                status: 422,
                detail: "A folder shows people by the label you give them."
            )
        }
        let folder = storage.folders[folderIndex]
        // A relationship pointing outside the folder would render as a person the
        // viewer cannot see, and per-person boundaries (ADR-007) mean it may be one
        // they are not entitled to see at all.
        for relationship in relationships {
            guard folder.persons.contains(where: { $0.id == relationship.objectPersonID }) else {
                throw ProblemDetails(
                    type: "https://api.aperture.app/problems/relationship-person-not-in-folder",
                    title: "That person is not in this folder",
                    status: 422,
                    detail: "A relationship can only name someone this folder already holds."
                )
            }
        }
        let person = Person(
            id: PersonID("p_\(UUID().uuidString.prefix(8))"),
            displayLabel: label,
            isMinor: isMinor,
            participation: .active,
            // Never true here: a credential is granted by invitation, not by being
            // written down by someone else. This is also what keeps the
            // minor-no-login constraint (`CK_Person_MinorNoLogin`) true by
            // construction rather than by a check that could be forgotten.
            holdsOwnCredential: false,
            relationships: relationships
        )
        // Record the other side too, or the counterpart looks unrelated — which is
        // exactly what package role resolution reads when it asks who the
        // petitioner is (T-75).
        let updatedPersons = folder.persons.map { existing -> Person in
            let inverses = relationships.compactMap { relationship -> Relationship? in
                guard relationship.objectPersonID == existing.id,
                      let inverse = relationship.kind.inverse else { return nil }
                return Relationship(kind: inverse, objectPersonID: person.id)
            }.filter { candidate in
                !existing.relationships.contains(candidate)
            }
            guard !inverses.isEmpty else { return existing }
            return Person(
                id: existing.id,
                displayLabel: existing.displayLabel,
                isMinor: existing.isMinor,
                participation: existing.participation,
                holdsOwnCredential: existing.holdsOwnCredential,
                relationships: existing.relationships + inverses
            )
        }
        storage.folders[folderIndex] = Folder(
            id: folder.id,
            name: folder.name,
            ownerUserID: folder.ownerUserID,
            persons: updatedPersons + [person],
            documentCount: folder.documentCount,
            cases: folder.cases
        )
        return person
        }
    }

    public func caseSummary(id: CaseID) async throws -> CaseSummary {
        await pause()
        guard let summary = storage.allCases.first(where: { $0.id == id }) else {
            throw ProblemDetails(type: "https://api.aperture.app/problems/not-found",
                                 title: "Not found", status: 404)
        }
        return driftAnnotated(summary)
    }

    public func progress(caseID: CaseID) async throws -> ProgressCounters {
        await pause()
        return try await caseSummary(id: caseID).counters
    }

    // MARK: Catalog

    public func catalogPackages(query: String?) async throws -> [FormPackage] {
        await pause()
        // Ordering is deterministic and identical for every caller. No ranking,
        // no personalisation, no use of case data — the parameter list has none.
        let all = storage.catalog.sorted { $0.packageCode < $1.packageCode }
        guard let query, !query.trimmingCharacters(in: .whitespaces).isEmpty else { return all }
        let needle = query.lowercased()
        return all.filter {
            $0.title.lowercased().contains(needle)
                || $0.forms.contains { $0.formNumber.lowercased().contains(needle) }
                || $0.category.title.lowercased().contains(needle)
                || $0.subcategory.title.lowercased().contains(needle)
                || ($0.agencyCategoryLabel?.lowercased().contains(needle) ?? false)
        }
    }

    public func requirements(packageCode: String) async throws -> RequirementSet {
        await pause()
        guard let set = storage.requirements[packageCode] else {
            throw ProblemDetails(type: "https://api.aperture.app/problems/not-found",
                                 title: "Not found", status: 404)
        }
        return set
    }

    public func createCase(
        folderID: FolderID,
        packageCode: String,
        roleAssignments: [PersonID: String],
        attestation: SelectionAttestation,
        idempotencyKey: String
    ) async throws -> CaseSummary {
        await pause()
        let request = CreateCaseRequest(
            folderID: folderID,
            packageCode: packageCode,
            roleAssignments: roleAssignments,
            attestation: attestation
        )
        return try idempotent(endpoint: "createCase", key: idempotencyKey, request: request) {
        // A case cannot exist without a human attesting they chose the package.
        guard attestation.attested else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/attestation-required",
                title: "You need to confirm you chose these forms",
                status: 422,
                detail: "Foliocliq cannot select a form package on your behalf."
            )
        }
        guard let package = storage.catalog.first(where: { $0.packageCode == packageCode }) else {
            throw ProblemDetails(type: "https://api.aperture.app/problems/not-found",
                                 title: "Not found", status: 404)
        }
        guard package.activationState.allowsCaseCreation else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/package-not-active",
                title: "This form package is not available for case creation",
                status: 409,
                detail: "Catalog visibility does not mean this edition is operationally active."
            )
        }
        // Resolve the package's roles to people before the case exists (T-61).
        // Explicit assignments win; unassigned roles fall back to the folder's
        // recorded relationships; a role nobody fills fails creation closed,
        // because a case whose required fields belong to no one is a dead end.
        let module = FormModuleRegistry.bundled.module(forPackage: packageCode)
        let starter = FormModuleRegistry.bundled.starter(for: packageCode)
        var personsForRoles: [String: Person] = [:]
        if let module, let starter {
            let folderPersons = storage.folders.first { $0.id == folderID }?.persons ?? []
            for (personID, role) in roleAssignments {
                guard let person = folderPersons.first(where: { $0.id == personID }) else {
                    throw ProblemDetails(
                        type: "https://api.aperture.app/problems/role-person-not-in-folder",
                        title: "Assigned person is not in this folder",
                        status: 422,
                        detail: "Role assignments may only name people who belong to the folder."
                    )
                }
                guard personsForRoles[role] == nil else {
                    throw ProblemDetails(
                        type: "https://api.aperture.app/problems/role-duplicated",
                        title: "Two people were assigned the same role",
                        status: 422,
                        detail: "Each role in a form package is held by exactly one person."
                    )
                }
                personsForRoles[role] = person
            }
            for role in starter.requiredRoles where personsForRoles[role] == nil {
                let assigned = Set(personsForRoles.values.map(\.id))
                if let inferred = module.roles.first(where: { $0.code == role })?
                    .inferredPerson(among: folderPersons, excluding: assigned) {
                    personsForRoles[role] = inferred
                }
            }
            let unresolved = starter.requiredRoles.filter { personsForRoles[$0] == nil }
            guard unresolved.isEmpty else {
                throw ProblemDetails(
                    type: "https://api.aperture.app/problems/role-assignments-incomplete",
                    title: "This folder needs the people the application is about",
                    status: 422,
                    detail: "Add the people this application is about, or assign them to roles, before creating it.",
                    errors: unresolved.map {
                        FieldProblem(field: $0, reason: "No person is assigned to \($0)")
                    }
                )
            }
        }
        let summary = CaseSummary(
            id: CaseID("c_\(UUID().uuidString.prefix(8))"),
            folderID: folderID,
            packageCode: packageCode,
            packageTitle: package.title,
            state: .collecting,
            counters: ProgressCounters(
                fieldsFilled: 0,
                fieldsRequired: storage.requirements[packageCode]?.fieldCount ?? 0,
                documentsCollected: 0,
                documentsRequired: storage.requirements[packageCode]?.evidence.count ?? 0,
                blockingItems: storage.requirements[packageCode]?.evidence.count ?? 0,
                advisoryItems: 0
            ),
            pinnedForms: package.forms.map {
                PinnedForm(formNumber: $0.formNumber,
                           editionDate: $0.editionDate,
                           sourceSHA256: "stub",
                           encoding: $0.encoding)
            }
        )
        storage.allCases.append(summary)
        if let folderIndex = storage.folders.firstIndex(where: { $0.id == folderID }) {
            let folder = storage.folders[folderIndex]
            storage.folders[folderIndex] = Folder(
                id: folder.id,
                name: folder.name,
                ownerUserID: folder.ownerUserID,
                persons: folder.persons,
                documentCount: folder.documentCount,
                cases: folder.cases + [summary]
            )
        }
        if let module, let starter {
            storage.initializeCase(
                summary,
                starter: starter,
                module: module,
                personsForRoles: personsForRoles,
                requirementSet: storage.requirements[packageCode]
            )
        }
        // The response must carry the counters the initializer just recomputed,
        // not the pre-initialization snapshot captured above.
        return storage.allCases.first { $0.id == summary.id } ?? summary
        }
    }

    // MARK: Document Library (APP-01, APP-04, INT-03, INT-15, APP-14)

    public func setActiveTenantID(_ tenantID: String?) {
        activeTenantID = tenantID
    }

    public func getActiveTenantID() -> String? {
        activeTenantID
    }

    public func libraryCollections(tenantID: String?) async throws -> [DocumentCollection] {
        await pause()
        let all = storage.collections ?? []
        let effectiveTenant = tenantID ?? activeTenantID
        let assigned: [DocumentCollection]
        if let effectiveTenant, let assignments = storage.tenantAssignments?[effectiveTenant] {
            assigned = all.filter { assignments.contains($0.collectionId) }
        } else {
            assigned = all.filter { $0.namespace == "official" }
        }
        return assigned.filter { $0.publicationState == .published }
            .sorted { ($0.namespace, $0.collectionId, $0.revision) < ($1.namespace, $1.collectionId, $1.revision) }
    }

    public func libraryCollection(namespace: String, id: String, revision: Int?) async throws -> DocumentCollection? {
        await pause()
        let all = storage.collections ?? []
        guard let col = all.first(where: { c in
            c.namespace == namespace
                && c.collectionId == id
                && (revision == nil ? c.isLatest : c.revision == revision)
                && c.publicationState == .published
        }) else {
            return nil
        }
        if col.namespace != "official" {
            guard let activeTenantID, col.namespace == activeTenantID else {
                return nil
            }
        }
        return col
    }

    public func libraryBlueprints(tenantID: String?, query: String? = nil) async throws -> [DocumentBlueprint] {
        await pause()
        let all = storage.blueprints ?? []
        let effectiveTenant = tenantID ?? activeTenantID
        let officialNamespaces: Set<String> = ["uscis", "dos", "student-aid"]
        var visible: [DocumentBlueprint]
        if let effectiveTenant, effectiveTenant != "LOCAL-DEMO", storage.tenantAssignments?[effectiveTenant] != nil {
            visible = all.filter { officialNamespaces.contains($0.namespace) || $0.namespace == effectiveTenant }
        } else {
            visible = all.filter { officialNamespaces.contains($0.namespace) }
        }

        visible = visible.filter { $0.publicationState == .published }

        if let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            visible = visible.filter { bp in
                bp.blueprintId.localizedCaseInsensitiveContains(q) ||
                bp.title.localizedCaseInsensitiveContains(q) ||
                bp.issuer.localizedCaseInsensitiveContains(q)
            }
        }

        return visible.sorted { ($0.namespace, $0.blueprintId, $0.revision) < ($1.namespace, $1.blueprintId, $1.revision) }
    }

    public func libraryBlueprint(namespace: String, id: String, revision: Int?) async throws -> DocumentBlueprint? {
        await pause()
        let all = storage.blueprints ?? []
        guard let bp = all.first(where: { b in
            (b.namespace.caseInsensitiveCompare(namespace) == .orderedSame || (["uscis", "official"].contains(namespace.lowercased()) && ["uscis", "official"].contains(b.namespace.lowercased())))
                && (b.blueprintId.caseInsensitiveCompare(id) == .orderedSame || b.blueprintId.replacingOccurrences(of: "-", with: "").caseInsensitiveCompare(id.replacingOccurrences(of: "-", with: "")) == .orderedSame)
                && (revision == nil ? b.isLatest : b.revision == revision)
                && b.publicationState == .published
        }) else {
            return nil
        }
        let officialNamespaces: Set<String> = ["uscis", "dos", "student-aid"]
        if !officialNamespaces.contains(bp.namespace) {
            guard let activeTenantID, bp.namespace == activeTenantID else {
                return nil
            }
        }
        return bp
    }

    public func libraryBlueprintDefinition(namespace: String, id: String, revision: Int? = nil) async throws -> BlueprintDefinition? {
        await pause()
        let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanNs = namespace.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = storage.blueprintDefinitions?["\(cleanNs)/\(cleanId)"] {
            return exact
        }
        if let byId = storage.blueprintDefinitions?[cleanId] {
            return byId
        }
        let normalized = cleanId.replacingOccurrences(of: "-", with: "")
        return storage.blueprintDefinitions?[normalized]
    }

    public func documentGuidance(namespace: String, id: String) async throws -> DocumentGuidance? {
        await pause()
        let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanNs = namespace.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let g = storage.guidance?["\(cleanNs)/\(cleanId)"] {
            return g
        }
        if let g = storage.guidance?[cleanId] {
            return g
        }
        let normalized = cleanId.replacingOccurrences(of: "-", with: "")
        return storage.guidance?[normalized]
    }

    public func packageMappings() async throws -> [LegacyPackageMapping] {
        await pause()
        return (storage.packageMappings ?? []).sorted { $0.packageCode < $1.packageCode }
    }

    // MARK: Documents

    public func documents(folderID: FolderID) async throws -> [CaseDocument] {
        await pause()
        return storage.documents.filter { $0.folderID == folderID }
    }

    public func createUploadSession(
        folderID: FolderID,
        subjectPersonID: PersonID?,
        originalName: String,
        sizeBytes: Int64,
        source: DocumentSource,
        quality: CaptureQuality?,
        contentSHA256: String,
        idempotencyKey: String
    ) async throws -> UploadSession {
        await pause()
        let request = CreateUploadSessionRequest(
            folderID: folderID,
            subjectPersonID: subjectPersonID,
            originalName: originalName,
            sizeBytes: sizeBytes,
            source: source,
            quality: quality,
            contentSHA256: contentSHA256
        )
        return try idempotent(endpoint: "createUploadSession", key: idempotencyKey, request: request) {
        let documentID = DocumentID("d_\(UUID().uuidString.prefix(8))")
        let expiresAt = now().addingTimeInterval(900)
        let sessionID = "us_\(UUID().uuidString.prefix(8))"
        storage.pendingUploads[documentID] = CaseDocument(
            id: documentID,
            folderID: folderID,
            subjectPersonID: subjectPersonID,
            originalName: originalName,
            // The real server derives this from magic bytes. The client's declared
            // type is recorded for forensics and ignored for processing.
            verifiedMimeType: "image/jpeg",
            sizeBytes: sizeBytes,
            documentClass: nil,
            documentSubtype: nil,
            processingState: .uploaded,
            detectedLanguage: nil,
            uploadedAt: now(),
            contentSHA256: contentSHA256,
            captureQualityOverridden: quality.map { !$0.isAcceptable } ?? false
        )
        if storage.uploadSessions == nil {
            storage.uploadSessions = [:]
        }
        storage.uploadSessions?[sessionID] = StubUploadSession(
            documentID: documentID,
            expiresAt: expiresAt
        )
        return UploadSession(
            sessionID: sessionID,
            documentID: documentID,
            uploadURL: URL(string: "https://stub.invalid/upload")!,
            expiresAt: expiresAt,
            uploadMethod: "PUT",
            expectedContentSHA256: contentSHA256
        )
        }
    }

    public func completeUpload(sessionID: String, idempotencyKey: String) async throws -> CaseDocument {
        await pause()
        return try idempotent(endpoint: "completeUpload", key: idempotencyKey, request: sessionID) {
        guard let uploadSession = storage.uploadSessions?[sessionID],
              let pending = storage.pendingUploads[uploadSession.documentID] else {
            throw ProblemDetails(type: "https://api.aperture.app/problems/not-found",
                                 title: "Upload session not found", status: 404)
        }
        guard uploadSession.expiresAt > now() else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/upload-session-expired",
                title: "Upload session expired",
                status: 410,
                detail: "Create a new upload session and try again."
            )
        }
        storage.pendingUploads.removeValue(forKey: uploadSession.documentID)
        storage.uploadSessions?.removeValue(forKey: sessionID)
        let classified = CaseDocument(
            id: pending.id,
            folderID: pending.folderID,
            subjectPersonID: pending.subjectPersonID,
            originalName: pending.originalName,
            verifiedMimeType: pending.verifiedMimeType,
            sizeBytes: pending.sizeBytes,
            documentClass: .identity,
            documentSubtype: "PASSPORT",
            classificationBand: .likelyMatch,
            processingState: .extracted,
            detectedLanguage: "es",
            uploadedAt: pending.uploadedAt,
            contentSHA256: pending.contentSHA256,
            captureQualityOverridden: pending.captureQualityOverridden
        )
        storage.documents.append(classified)
        if let folderIndex = storage.folders.firstIndex(where: { $0.id == classified.folderID }) {
            let folder = storage.folders[folderIndex]
            storage.folders[folderIndex] = Folder(
                id: folder.id,
                name: folder.name,
                ownerUserID: folder.ownerUserID,
                persons: folder.persons,
                documentCount: folder.documentCount + 1,
                cases: folder.cases
            )
        }
        return classified
        }
    }

    public func reclassify(documentID: DocumentID, to documentClass: DocumentClass) async throws -> CaseDocument {
        await pause()
        guard let index = storage.documents.firstIndex(where: { $0.id == documentID }) else {
            throw ProblemDetails(type: "https://api.aperture.app/problems/not-found",
                                 title: "Not found", status: 404)
        }
        let existing = storage.documents[index]
        guard !existing.isOpaque || documentClass.isOpaqueByPolicy else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/sealed-document-immutable",
                title: "A sealed medical document cannot be reopened or reprocessed",
                status: 409
            )
        }
        // A human override is authoritative and permanent, and it can move a document
        // into the opaque class — after which nothing may read it.
        let updated = CaseDocument(
            id: existing.id,
            folderID: existing.folderID,
            subjectPersonID: existing.subjectPersonID,
            originalName: existing.originalName,
            verifiedMimeType: existing.verifiedMimeType,
            sizeBytes: existing.sizeBytes,
            documentClass: documentClass,
            documentSubtype: nil,
            classificationBand: .humanConfirmed,
            classificationOverride: DocumentClassificationOverride(
                previousClass: existing.documentClass,
                selectedClass: documentClass,
                recordedAt: Date()
            ),
            processingState: documentClass.isOpaqueByPolicy
                ? .opaqueStored
                : documentClass.refusesExtractionByPolicy
                    ? .extractionFailed
                    : existing.processingState == .needsClassification ? .extracted : existing.processingState,
            detectedLanguage: existing.detectedLanguage,
            uploadedAt: existing.uploadedAt,
            contentSHA256: existing.contentSHA256,
            isOpaque: documentClass.isOpaqueByPolicy,
            captureQualityOverridden: existing.captureQualityOverridden
        )
        return try commit {
            storage.documents[index] = updated
            return updated
        }
    }

    public func deleteDocument(id: DocumentID) async throws {
        await pause()
        let folderID = storage.documents.first(where: { $0.id == id })?.folderID
        try commit {
            storage.documents.removeAll { $0.id == id }
            if let folderID,
               let folderIndex = storage.folders.firstIndex(where: { $0.id == folderID }) {
                let folder = storage.folders[folderIndex]
                storage.folders[folderIndex] = Folder(
                    id: folder.id,
                    name: folder.name,
                    ownerUserID: folder.ownerUserID,
                    persons: folder.persons,
                    documentCount: max(0, folder.documentCount - 1),
                    cases: folder.cases
                )
            }
        }
    }

    // MARK: Review

    public func reviewableFields(caseID: CaseID) async throws -> [ReviewableField] {
        await pause()
        return storage.reviewable[caseID] ?? []
    }

    public func confirmValues(
        caseID: CaseID,
        confirmations: [ValueConfirmation],
        idempotencyKey: String
    ) async throws -> [FieldValue] {
        await pause()
        let request = ConfirmValuesRequest(caseID: caseID, confirmations: confirmations)
        return try idempotent(endpoint: "confirmValues", key: idempotencyKey, request: request) {
        var prepared: [(value: FieldValue, history: [ValueHistoryEntry])] = []
        var seenFields: Set<String> = []
        for confirmation in confirmations {
            let fieldKey = "\(confirmation.personID.rawValue.utf8.count):\(confirmation.personID.rawValue)\(confirmation.canonicalPath.rawValue)"
            guard seenFields.insert(fieldKey).inserted else {
                throw ProblemDetails(
                    type: "https://api.aperture.app/problems/duplicate-confirmation",
                    title: "Field confirmed more than once",
                    status: 422,
                    detail: "Each field may appear only once in a confirmation batch."
                )
            }
            guard let field = storage.reviewable[caseID]?.first(where: {
                $0.subjectPersonID == confirmation.personID
                    && $0.canonicalPath == confirmation.canonicalPath
            }) else {
                throw ProblemDetails(
                    type: "https://api.aperture.app/problems/not-found",
                    title: "Field not found",
                    status: 404
                )
            }

            let now = Date()
            let previousValue = field.confirmed?.value ?? field.openProposal?.proposedValue
            let isCorrection = previousValue != nil && previousValue != confirmation.value
            let acceptsProposal = !isCorrection && field.openProposal != nil
            let provenance = acceptsProposal
                ? field.openProposal!.provenance
                : Provenance.manualEntry(by: currentUser, at: now)
            let origin: FieldValue.Origin = acceptsProposal
                ? Self.fieldOrigin(for: field.openProposal!.origin)
                : .manual
            let existingDiscrepancy = field.confirmed?.discrepancy
            if let resolutionID = confirmation.resolvesDiscrepancyID {
                guard let existingDiscrepancy, existingDiscrepancy.id == resolutionID else {
                    throw ProblemDetails(
                        type: "https://api.aperture.app/problems/discrepancy-not-found",
                        title: "Discrepancy not found",
                        status: 422,
                        detail: "The discrepancy resolution does not match this field."
                    )
                }
                // A resolution is an adjudication between the two values the
                // applicant was shown. Matching the identifier is not enough — a
                // client that supplies it reflexively would otherwise clear the
                // gate on any confirmation, which is exactly how this control was
                // bypassed before (TODO T-37).
                let candidates = [field.confirmed?.value, existingDiscrepancy.alternativeValue]
                guard candidates.contains(confirmation.value) else {
                    throw ProblemDetails(
                        type: "https://api.aperture.app/problems/discrepancy-unresolved",
                        title: "Discrepancy resolution must choose a presented value",
                        status: 422,
                        detail: "Resolve the disagreement by choosing one of the values shown."
                    )
                }
            }
            let unresolvedDiscrepancy = confirmation.resolvesDiscrepancyID == nil
                ? existingDiscrepancy
                : nil
            // Note the non-optional confirmedBy: this type cannot represent a value
            // that no human put there.
            let value = FieldValue(
                caseID: caseID,
                subjectPersonID: confirmation.personID,
                canonicalPath: confirmation.canonicalPath,
                value: confirmation.value,
                confidenceBand: acceptsProposal ? field.openProposal!.confidenceBand : .verified,
                origin: origin,
                provenance: provenance,
                acceptedProposalID: acceptsProposal ? field.openProposal?.id : nil,
                confirmedBy: currentUser,
                confirmedOnBehalfOf: confirmation.onBehalfOf,
                confirmedAt: now,
                discrepancy: unresolvedDiscrepancy
            )
            var historyEntries: [ValueHistoryEntry] = []
            if let proposal = field.openProposal {
                historyEntries.append(ValueHistoryEntry(
                    caseID: caseID,
                    subjectPersonID: confirmation.personID,
                    canonicalPath: confirmation.canonicalPath,
                    action: .proposalSuperseded,
                    value: proposal.proposedValue,
                    provenance: proposal.provenance,
                    confidenceBand: proposal.confidenceBand,
                    actorUserID: currentUser,
                    actorOnBehalfOf: confirmation.onBehalfOf,
                    sourceProposalID: proposal.id,
                    recordedAt: now
                ))
            }
            historyEntries.append(ValueHistoryEntry(
                caseID: caseID,
                subjectPersonID: confirmation.personID,
                canonicalPath: confirmation.canonicalPath,
                action: confirmation.resolvesDiscrepancyID == nil
                    ? (isCorrection ? .humanCorrected : .humanConfirmed)
                    : .discrepancyResolved,
                value: confirmation.value,
                previousValue: isCorrection ? previousValue : nil,
                provenance: provenance,
                confidenceBand: value.confidenceBand,
                actorUserID: currentUser,
                actorOnBehalfOf: confirmation.onBehalfOf,
                sourceProposalID: field.openProposal?.id,
                recordedAt: now
            ))

            prepared.append((value, historyEntries))
        }

        // Nothing above mutates storage. Apply only after the entire batch has
        // validated, preventing an invalid later item from partially committing it.
        for item in prepared {
            storage.applyConfirmation(
                caseID: caseID,
                value: item.value,
                historyEntries: item.history
            )
        }
        return prepared.map(\.value)
        }
    }

    public func resolveDiscrepancy(
        caseID: CaseID,
        discrepancyID: DiscrepancyID,
        chosenValue: String,
        note: String?,
        idempotencyKey: String
    ) async throws {
        await pause()
        let request = ResolveDiscrepancyRequest(
            caseID: caseID,
            discrepancyID: discrepancyID,
            chosenValue: chosenValue,
            note: note
        )
        _ = try idempotent(endpoint: "resolveDiscrepancy", key: idempotencyKey, request: request) {
            // This endpoint and `confirmValues` are two doors into the same state
            // change, so they enforce the same two rules: the discrepancy must
            // exist on a field of this case, and the chosen value must be one of
            // the two the applicant was actually shown.
            guard let field = storage.reviewable[caseID]?.first(
                where: { $0.confirmed?.discrepancy?.id == discrepancyID }
            ), let discrepancy = field.confirmed?.discrepancy else {
                throw ProblemDetails(
                    type: "https://api.aperture.app/problems/not-found",
                    title: "No open discrepancy with that identifier in this case",
                    status: 404
                )
            }
            guard [field.confirmed?.value, discrepancy.alternativeValue].contains(chosenValue) else {
                throw ProblemDetails(
                    type: "https://api.aperture.app/problems/discrepancy-unresolved",
                    title: "Discrepancy resolution must choose a presented value",
                    status: 422,
                    detail: "Adjudication picks between the values the documents disagree on."
                )
            }
            storage.clearDiscrepancy(
                caseID: caseID,
                discrepancyID: discrepancyID,
                chosen: chosenValue,
                by: currentUser
            )
            return StubEmptyResponse()
        }
    }

    public func valueHistory(
        caseID: CaseID,
        personID: PersonID,
        canonicalPath: CanonicalPath
    ) async throws -> [ValueHistoryEntry] {
        await pause()
        return storage.valueHistorySnapshot(for: caseID)
            .filter { $0.subjectPersonID == personID && $0.canonicalPath == canonicalPath }
            .sorted { $0.recordedAt > $1.recordedAt }
    }

    // MARK: Missing items and interview

    public func missingItems(caseID: CaseID) async throws -> (items: [MissingItem], batches: [MissingItemBatch]) {
        await pause()
        return (storage.missingItems[caseID] ?? [], storage.batches[caseID] ?? [])
    }

    public func startInterview(
        caseID: CaseID,
        personID: PersonID,
        batchID: BatchID,
        modality: InterviewModality,
        consent: VoiceConsent?,
        accessibilityProfileEnabled: Bool,
        idempotencyKey: String
    ) async throws -> InterviewSession {
        await pause()
        let request = StartInterviewRequest(
            caseID: caseID,
            personID: personID,
            batchID: batchID,
            modality: modality,
            consent: consent,
            accessibilityProfileEnabled: accessibilityProfileEnabled
        )
        return try idempotent(endpoint: "startInterview", key: idempotencyKey, request: request) {
        // Voice cannot start without recorded consent captured before any audio.
        if modality == .voice {
            guard let consent else {
                throw ProblemDetails(
                    type: "https://api.aperture.app/problems/consent-required",
                    title: "We need your permission first",
                    status: 422
                )
            }
            // Presence is not consent. `spokenAndDisplayed` exists because some
            // states require every party to a recorded conversation to have *heard*
            // the disclosure, so a record saying it was never delivered is a record
            // of the failure, not of permission. The digest and version bind the
            // consent to the exact notice shown; without them nothing can later
            // establish what the applicant actually agreed to (C-07).
            guard consent.spokenAndDisplayed else {
                throw ProblemDetails(
                    type: "https://api.aperture.app/problems/consent-not-delivered",
                    title: "The recording notice must be spoken and shown before recording",
                    status: 422
                )
            }
            guard !consent.noticeVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !consent.noticeSHA256.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ProblemDetails(
                    type: "https://api.aperture.app/problems/consent-unversioned",
                    title: "Consent must name the exact notice it was given for",
                    status: 422
                )
            }
        }
        // A session for someone this case has no fields for can only produce
        // answers that fail to save. Fail here instead of handing back a session
        // that looks alive and dies on the first confirmation (TODO T-38).
        guard storage.reviewable[caseID]?.contains(where: { $0.subjectPersonID == personID }) == true else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/not-found",
                title: "No reviewable fields for this person in this case",
                status: 404
            )
        }
        let userLocale = UserDefaults.standard.string(forKey: "preferences.locale")
        let activeLocale = (userLocale != nil && !userLocale!.isEmpty) ? userLocale! : Locale.current.identifier
        let session = InterviewSession(
            id: SessionID("is_\(UUID().uuidString.prefix(8))"),
            caseID: caseID,
            personID: personID,
            modality: modality,
            batchID: batchID,
            locale: activeLocale,
            turns: storage.openingTurns(for: personID, locale: activeLocale),
            budget: modality == .voice ? VoiceBudget(
                secondsRemaining: 1800,
                targetSeconds: 420,
                isWaived: accessibilityProfileEnabled
            ) : nil,
            startedAt: Date()
        )
        storage.sessions[session.id] = session
        return session
        }
    }

    public func sendInterviewMessage(
        sessionID: SessionID,
        text: String,
        idempotencyKey: String
    ) async throws -> [InterviewTurn] {
        await pause()
        let request = SendInterviewMessageRequest(sessionID: sessionID, text: text)
        return try idempotent(endpoint: "sendInterviewMessage", key: idempotencyKey, request: request) {
        guard var session = storage.sessions[sessionID] else {
            throw ProblemDetails(type: "https://api.aperture.app/problems/not-found",
                                 title: "Session not found", status: 404)
        }
        let userTurn = InterviewTurn(
            id: UUID().uuidString, role: .user, text: text, timestamp: Date()
        )
        session.turns.append(userTurn)

        // The guardrail chain runs on every candidate utterance before it is shown.
        // Here it is simulated, but the shape matters: a block substitutes a
        // deterministic refusal rather than generating one, because a generated
        // refusal could itself drift into advice.
        let reply: InterviewTurn
        if StubGuardrail.looksLikeAdviceRequest(text) {
            reply = InterviewTurn(
                id: UUID().uuidString,
                role: .assistant,
                text: StubGuardrail.refusal(for: session.locale),
                isDeterministic: true,
                guardrailBlocked: true,
                timestamp: Date()
            )
        } else {
            // Find the active question the user is responding to
            let currentQuestion = session.turns.dropLast().last(where: { $0.role == .assistant && $0.question != nil })?.question

            if let currentQuestion {
                // Strict validation & extraction (rejects invalid dates like 1/32/2007)
                let validation = InterviewEntityExtractor.validate(
                    answer: text,
                    for: currentQuestion,
                    locale: session.locale
                )

                if !validation.isValid {
                    // Validation failed: reject invalid answer and keep current question
                    let rejection = validation.rejectionPrompt ?? "Please provide a valid answer."
                    reply = InterviewTurn(
                        id: UUID().uuidString,
                        role: .assistant,
                        text: rejection,
                        question: currentQuestion,
                        isDeterministic: false,
                        guardrailBlocked: false,
                        confirmedPath: nil,
                        confirmedValue: nil,
                        validationError: rejection,
                        timestamp: Date()
                    )
                } else {
                    // Validation passed: commit confirmed value to case storage immediately
                    let confirmedValue = validation.normalizedValue ?? text
                    let now = Date()
                    let value = FieldValue(
                        caseID: session.caseID,
                        subjectPersonID: currentQuestion.subjectPersonID,
                        canonicalPath: currentQuestion.canonicalPath,
                        value: confirmedValue,
                        confidenceBand: .verified,
                        origin: .manual,
                        provenance: .manualEntry(by: currentUser, at: now),
                        confirmedBy: currentUser,
                        confirmedAt: now
                    )
                    let historyEntry = ValueHistoryEntry(
                        caseID: session.caseID,
                        subjectPersonID: currentQuestion.subjectPersonID,
                        canonicalPath: currentQuestion.canonicalPath,
                        action: .humanConfirmed,
                        value: confirmedValue,
                        provenance: .manualEntry(by: currentUser, at: now),
                        confidenceBand: .verified,
                        actorUserID: currentUser,
                        recordedAt: now
                    )
                    storage.applyConfirmation(
                        caseID: session.caseID,
                        value: value,
                        historyEntries: [historyEntry]
                    )

                    let nextQ = storage.nextQuestion(for: session)
                    let nextP = storage.nextPrompt(for: session)
                    reply = InterviewTurn(
                        id: UUID().uuidString,
                        role: .assistant,
                        text: nextP,
                        question: nextQ,
                        isDeterministic: false,
                        guardrailBlocked: false,
                        confirmedPath: currentQuestion.canonicalPath,
                        confirmedValue: confirmedValue,
                        timestamp: Date()
                    )
                }
            } else {
                // Starting question
                let nextQ = storage.nextQuestion(for: session)
                let nextP = storage.nextPrompt(for: session)
                reply = InterviewTurn(
                    id: UUID().uuidString,
                    role: .assistant,
                    text: nextP,
                    question: nextQ,
                    timestamp: Date()
                )
            }
        }
        session.turns.append(reply)
        storage.sessions[sessionID] = session
        return [userTurn, reply]
        }
    }

    public func endInterview(sessionID: SessionID) async throws {
        await pause()
        try commit { _ = storage.sessions.removeValue(forKey: sessionID) }
    }

    // MARK: Package and export

    public func packageGenerationReadiness(caseID: CaseID) async throws -> PackageGenerationReadiness {
        await pause()
        guard let summary = storage.allCases.first(where: { $0.id == caseID }) else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/not-found",
                title: "Case not found",
                status: 404
            )
        }
        return Self.readiness(
            fields: storage.reviewable[caseID],
            missingItems: storage.missingItems[caseID] ?? [],
            summary: summary,
            editionDrift: editionDrift(for: summary).count
        )
    }

    /// Readiness for one case, computed identically wherever it is asked for, so the
    /// screen's gate and the server's refusal can never disagree.
    static func readiness(
        fields: [ReviewableField]?,
        missingItems: [MissingItem],
        summary: CaseSummary,
        editionDrift: Int
    ) -> PackageGenerationReadiness {
        guard let fields else {
            // An absent field set is not a case with zero required fields: report
            // every required field as unconfirmed rather than vacuously ready.
            return PackageGenerationReadiness(
                unconfirmedRequiredFields: summary.counters.fieldsRequired,
                openProposals: 0,
                blockingDiscrepancies: 0,
                outstandingBlockingEvidence: missingItems.filter {
                    $0.kind == .evidence && $0.severity == .blocking
                }.count,
                caseStateAllowsGeneration: summary.state.allowsPackageGeneration,
                formsWithEditionDrift: editionDrift
            )
        }
        return PackageGenerationReadiness(
            requiredFields: fields,
            missingItems: missingItems,
            caseState: summary.state,
            formsWithEditionDrift: editionDrift
        )
    }

    public func requestPackageGeneration(
        caseID: CaseID,
        idempotencyKey: String
    ) async throws -> GeneratedPackage {
        await pause()
        return try idempotent(endpoint: "requestPackageGeneration", key: idempotencyKey, request: caseID) {
        guard let caseIndex = storage.allCases.firstIndex(where: { $0.id == caseID }) else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/not-found",
                title: "Case not found",
                status: 404
            )
        }
        if let package = storage.packages[caseID] { return package }

        // An absent field set is not the same as a case with zero required fields.
        // Treating `nil` as `[]` makes `allSatisfy`-style readiness vacuously true and
        // lets a newly created, entirely unprepared case generate immediately.
        guard let requiredFields = storage.reviewable[caseID], !requiredFields.isEmpty else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/generation-data-not-ready",
                title: "The case is not ready for package generation",
                status: 409,
                detail: "Required field data has not been prepared for review."
            )
        }
        let summary = storage.allCases[caseIndex]
        let drift = editionDrift(for: summary)
        let readiness = Self.readiness(
            fields: requiredFields,
            missingItems: storage.missingItems[caseID] ?? [],
            summary: summary,
            editionDrift: drift.count
        )
        // Form-edition drift is checked before anything else and on the *fact*, not
        // on whether someone has quarantined the case yet (T-77). Filling an edition
        // the agency has replaced produces paperwork that is rejected on arrival,
        // and the applicant pays for that, so this refuses even from a state that
        // otherwise allows generating.
        guard drift.isEmpty else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/form-edition-drift",
                title: "These forms have been replaced by the agency",
                status: 409,
                detail: "This application is prepared against a form edition that is no longer current. A person has to accept the new edition before forms can be made.",
                errors: drift.map { drifted in
                    FieldProblem(
                        field: drifted.formNumber,
                        reason: drifted.isWithdrawn
                            ? "\(drifted.formNumber) is no longer published in this package"
                            : "\(drifted.formNumber) is pinned to a replaced edition"
                    )
                }
            )
        }
        // The case's own state dominates: no amount of confirmed data makes
        // generating from a quarantined or reviewer-blocked case legitimate.
        guard readiness.caseStateAllowsGeneration else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/case-state-forbids-generation",
                title: "This application cannot be made into forms right now",
                status: 409,
                detail: summary.state == .quarantinedFormDrift
                    ? "The agency republished a form this application is pinned to. A human has to accept the new edition first."
                    : "The application's current state does not allow generating forms.",
                errors: [FieldProblem(
                    field: "caseState",
                    reason: "Generation is not allowed from \(summary.state.rawValue)"
                )]
            )
        }
        // Only actual blockers are reported. Emitting a "0 discrepancies are
        // unresolved" problem alongside the real one told the caller nothing and
        // made the refusal read as three failures when there was one.
        let humanProblems = [
            readiness.unconfirmedRequiredFields > 0 ? FieldProblem(
                field: "requiredFields",
                reason: "\(readiness.unconfirmedRequiredFields) required fields are not confirmed",
                resolutionPath: "aperture://cases/\(caseID)/review"
            ) : nil,
            readiness.openProposals > 0 ? FieldProblem(
                field: "openProposals",
                reason: "\(readiness.openProposals) proposals still need a human decision",
                resolutionPath: "aperture://cases/\(caseID)/review"
            ) : nil,
            readiness.blockingDiscrepancies > 0 ? FieldProblem(
                field: "blockingDiscrepancies",
                reason: "\(readiness.blockingDiscrepancies) discrepancies are unresolved",
                resolutionPath: "aperture://cases/\(caseID)/review"
            ) : nil
        ].compactMap { $0 }
        guard humanProblems.isEmpty else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/human-confirmation-required",
                title: "Review required before forms can be made",
                status: 409,
                detail: "Every required value must be confirmed by a human and every discrepancy resolved.",
                errors: humanProblems
            )
        }
        // Confirmed fields say nothing about whether the documents the agency
        // requires were ever collected. Generating here is what let a case file
        // with mandatory evidence outstanding (T-62).
        guard readiness.outstandingBlockingEvidence == 0 else {
            throw ProblemDetails(
                type: "https://api.aperture.app/problems/evidence-incomplete",
                title: "Required documents are still missing",
                status: 409,
                detail: "The form instructions require evidence this application does not have yet.",
                errors: [FieldProblem(
                    field: "outstandingBlockingEvidence",
                    reason: "\(readiness.outstandingBlockingEvidence) required documents have not been collected",
                    resolutionPath: "aperture://cases/\(caseID)/missing-items"
                )]
            )
        }

        let catalogPackage = storage.catalog.first { $0.packageCode == summary.packageCode }
        let formOutputs = summary.pinnedForms.enumerated().map { offset, pinned in
            let pageCount = catalogPackage?.forms.first {
                $0.formNumber == pinned.formNumber && $0.editionDate == pinned.editionDate
            }?.pageCount ?? 1
            return PDFOutput(
                id: "out_\(caseID.rawValue)_\(offset)",
                kind: pinned.encoding.supportsAutomaticFill ? .filledForm : .dataSheet,
                fillMode: pinned.encoding.supportsAutomaticFill ? .acroFormFilled : .assistedOnly,
                formNumber: pinned.formNumber,
                editionDate: pinned.editionDate,
                pageCount: pageCount,
                sortOrder: offset + 1
            )
        }
        let outputs = [
            PDFOutput(
                id: "out_\(caseID.rawValue)_index",
                kind: .coverIndex,
                fillMode: .acroFormFilled,
                formNumber: nil,
                editionDate: nil,
                pageCount: 1,
                sortOrder: 0
            )
        ] + formOutputs + [
            PDFOutput(
                id: "out_\(caseID.rawValue)_checklist",
                kind: .checklist,
                fillMode: .acroFormFilled,
                formNumber: nil,
                editionDate: nil,
                pageCount: 1,
                sortOrder: formOutputs.count + 1
            )
        ]
        let pkgID = PackageID("pkg_\(caseID.rawValue)")
        let grant = ScopedDownloadGrant(
            packageID: pkgID,
            caseID: caseID,
            downloadURL: URL(string: "https://storage.googleapis.com/foliocliq-documents-pilot/packages/\(pkgID.rawValue).pdf?X-Goog-Algorithm=GOOG4-RSA-SHA256&X-Goog-Expires=900")!,
            expiresAt: now().addingTimeInterval(900),
            contentSHA256: "sha256-\(pkgID.rawValue)",
            sizeBytes: 1048576
        )
        let package = GeneratedPackage(
            id: pkgID,
            caseID: caseID,
            generatedAt: now(),
            verification: VerificationReport(
                passed: true,
                fieldsVerified: requiredFields.count,
                mismatches: 0
            ),
            preparer: PreparerAttribution(
                organizationName: "Prepared with Foliocliq",
                verificationStatus: "UNREPRESENTED",
                verificationType: nil
            ),
            outputs: outputs,
            filingChecklist: FilingChecklist(
                feeUSDCents: nil,
                filingAddress: nil,
                wetInkSignaturePoints: summary.pinnedForms.map {
                    SignaturePoint(formNumber: $0.formNumber, partLabel: "Applicant signature")
                },
                citation: nil
            ),
            downloadGrant: grant,
            valuesHash: "values-\(caseID.rawValue)",
            blueprintRevisionHash: summary.pinnedForms.map(\.sourceSHA256).joined(separator: ":"),
            approvalID: "app-\(caseID.rawValue)"
        )
        storage.packages[caseID] = package

        // Generating records that output exists; it does not resolve anything.
        // The previous code wrote `blockingItems: 0` and `fieldsFilled ==
        // fieldsRequired` unconditionally, so a case could report itself complete
        // while its own document counters still said otherwise (T-62). Counters are
        // now recomputed from the case's actual items, which `bumpCounters` already
        // does for every other mutation — the only thing generation changes is state.
        storage.allCases[caseIndex] = CaseSummary(
            id: summary.id,
            folderID: summary.folderID,
            packageCode: summary.packageCode,
            packageTitle: summary.packageTitle,
            state: .generated,
            counters: summary.counters,
            pinnedForms: summary.pinnedForms
        )
        storage.bumpCounters(caseID: caseID, incrementsFilledCounter: false)
        return package
        }
    }

    public func generatedPackage(caseID: CaseID) async throws -> GeneratedPackage? {
        await pause()
        return storage.packages[caseID]
    }

    private static func fieldOrigin(for proposalOrigin: ValueProposal.Origin) -> FieldValue.Origin {
        switch proposalOrigin {
        case .extraction: .extraction
        case .interview: .interview
        case .derived: .derived
        }
    }

    public func export(
        packageID: PackageID,
        channel: ExportChannel,
        recipientEmail: String?,
        idempotencyKey: String
    ) async throws -> PackageExportResult {
        await pause()
        let request = ExportRequest(
            packageID: packageID,
            channel: channel,
            recipientEmail: recipientEmail
        )
        return try idempotent(endpoint: "export", key: idempotencyKey, request: request) {
            guard let package = storage.packages.values.first(where: { $0.id == packageID }) else {
                throw ProblemDetails(
                    type: "https://api.aperture.app/problems/not-found",
                    title: "Generated package not found",
                    status: 404
                )
            }
            switch channel {
            case .files, .print:
                if let artifact = storage.packageArtifacts?[packageID] {
                    return .artifact(artifact)
                }
                let artifact = try StubPackageArtifactFactory.make(for: package)
                if storage.packageArtifacts == nil { storage.packageArtifacts = [:] }
                storage.packageArtifacts?[packageID] = artifact
                return .artifact(artifact)
            case .secureLink:
                guard let recipientEmail,
                      recipientEmail.split(separator: "@").count == 2,
                      !recipientEmail.contains(where: \.isWhitespace) else {
                    throw ProblemDetails(
                        type: "https://api.aperture.app/problems/invalid-recipient",
                        title: "A valid recipient email is required",
                        status: 422
                    )
                }
                return .deliveryLink(DeliveryLink(
                    id: "ex_\(UUID().uuidString.prefix(8))",
                    expiresAt: now().addingTimeInterval(72 * 3600),
                    maxDownloads: 3,
                    downloadCount: 0,
                    revoked: false
                ))
            }
        }
    }

    // MARK: Inbox and consent

    public func inbox() async throws -> [InboxItem] {
        await pause()
        return storage.inbox.sorted { $0.createdAt > $1.createdAt }
    }

    public func markRead(notificationID: NotificationID) async throws {
        guard let index = storage.inbox.firstIndex(where: { $0.id == notificationID }) else { return }
        try commit { storage.inbox[index].readAt = Date() }
    }

    public func consents() async throws -> [ConsentRecord] {
        await pause()
        return storage.consents
    }

    public func setConsent(purpose: ConsentRecord.Purpose, granted: Bool) async throws -> ConsentRecord {
        await pause()
        let record = ConsentRecord(
            purpose: purpose,
            granted: granted,
            noticeVersion: "2026.03",
            grantedAt: granted ? Date() : nil,
            withdrawnAt: granted ? nil : Date()
        )
        return try commit {
            if let index = storage.consents.firstIndex(where: { $0.purpose == purpose }) {
                storage.consents[index] = record
            } else {
                storage.consents.append(record)
            }
            return record
        }
    }
}

private struct CreateCaseRequest: Codable {
    struct RoleAssignment: Codable {
        let personID: PersonID
        let role: String
    }

    let folderID: FolderID
    let packageCode: String
    let roleAssignments: [RoleAssignment]
    let attestation: SelectionAttestation

    init(
        folderID: FolderID,
        packageCode: String,
        roleAssignments: [PersonID: String],
        attestation: SelectionAttestation
    ) {
        self.folderID = folderID
        self.packageCode = packageCode
        self.roleAssignments = roleAssignments
            .map { RoleAssignment(personID: $0.key, role: $0.value) }
            .sorted { $0.personID.rawValue < $1.personID.rawValue }
        self.attestation = attestation
    }
}

private struct CreatePersonRequest: Codable {
    let folderID: FolderID
    let displayLabel: String
    let isMinor: Bool
    let relationships: [Relationship]
}

private struct CreateUploadSessionRequest: Codable {
    let folderID: FolderID
    let subjectPersonID: PersonID?
    let originalName: String
    let sizeBytes: Int64
    let source: DocumentSource
    let quality: CaptureQuality?
    let contentSHA256: String
}

private struct ConfirmValuesRequest: Codable {
    let caseID: CaseID
    let confirmations: [ValueConfirmation]
}

private struct ResolveDiscrepancyRequest: Codable {
    let caseID: CaseID
    let discrepancyID: DiscrepancyID
    let chosenValue: String
    let note: String?
}

private struct StartInterviewRequest: Codable {
    let caseID: CaseID
    let personID: PersonID
    let batchID: BatchID
    let modality: InterviewModality
    let consent: VoiceConsent?
    let accessibilityProfileEnabled: Bool
}

private struct SendInterviewMessageRequest: Codable {
    let sessionID: SessionID
    let text: String
}

private struct ExportRequest: Codable {
    let packageID: PackageID
    let channel: ExportChannel
    let recipientEmail: String?
}

private struct StubEmptyResponse: Codable {}

/// A stand-in for the Legal Advice Classifier's stage-1 deterministic screen.
///
/// The real chain is three stages, fails closed, and is gated on a held-out corpus the
/// engineering team never sees. This is only enough to exercise the UI path — it is
/// **not** a safety control and must never be mistaken for one.
enum StubGuardrail {
    static let triggers = [
        "qualify", "eligible", "approved", "denied", "chances", "should i file",
        "which form", "will i get", "my odds", "guarantee",
        "califico", "elegible", "aprobar", "aprobado", "qué formulario", "que formulario"
    ]

    static func looksLikeAdviceRequest(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return triggers.contains { lowered.contains($0) }
    }

    /// In the real system the refusal text is **served by the backend**: Agent 16
    /// substitutes a reviewed, localised, static string when it blocks an utterance.
    /// The client never composes a refusal, so this literal exists only so the stub
    /// can exercise the blocked-turn UI path.
    static let deterministicRefusal = """
        I can't tell you what a government agency will decide — nobody here can, and it \
        would be wrong to guess. What I can do is help you make sure your application is \
        complete and correct. If you'd like legal advice, here are nonprofit organisations \
        that offer free help.
        """

    static let deterministicRefusalSpanish = """
        No puedo decirle qué decidirá la agencia gubernamental; nadie aquí puede hacerlo, y no \
        sería correcto adivinar. Lo que sí puedo hacer es ayudarle a asegurarse de que su \
        solicitud esté completa y correcta. Si desea asesoría legal, aquí hay organizaciones sin \
        fines de lucro que ofrecen ayuda gratuita.
        """

    static func refusal(for locale: String) -> String {
        locale.lowercased().hasPrefix("es") ? deterministicRefusalSpanish : deterministicRefusal
    }
}
