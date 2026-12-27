import SwiftUI
import ApertureUI
import ApertureAPI
import ApertureDomain

/// S-06 Form Selection — the most compliance-sensitive screen in the product.
///
/// What this screen does **not** do: no "recommended for you", no "popular", no ranking
/// of any kind, and no request carrying case data. The catalog API accepts none, so
/// personalisation is impossible rather than merely disallowed (ADR-001). Results are
/// ordered deterministically and are identical for every user.
struct CatalogView: View {
    let folderID: FolderID?
    @Environment(AppSession.self) private var session
    @State private var model = CatalogModel()
    @State private var query = ""

    var body: some View {
        List {
            Section {
                Text(aperture: "catalog.cannotChoose")
                    .font(Aperture.Typography.body)
                Link(ApertureString("catalog.findLegalHelp"),
                     destination: URL(string: "https://www.justice.gov/eoir/recognition-accreditation-roster-reports")!)
            }

            switch model.state {
            case .idle, .loading:
                ApertureLoadingView()
            case .failed:
                ApertureMessageView(
                    .failed(messageKey: "error.catalogLoadFailed"),
                    action: (ApertureString("common.retry"), { reload() })
                )
                .accessibilityIdentifier("catalog-load-failed")
            case .empty:
                ApertureMessageView(.empty(messageKey: "catalog.searchEmpty"))
                    .accessibilityIdentifier("catalog-search-empty")
            case .loaded:
                // A failed keystroke keeps the previous results and says so. Blanking
                // the list would read as "no such form exists" — on this screen that
                // is a claim about the applicant's options, not a loading state.
                if model.isStale {
                    ApertureMessageView(
                        .failed(messageKey: "error.catalogLoadFailed"),
                        action: (ApertureString("common.retry"), { reload() })
                    )
                    .accessibilityIdentifier("catalog-load-failed")
                }

                Section {
                    ForEach(model.categoryGroups) { group in
                        NavigationLink {
                            CatalogCategoryView(group: group, folderID: folderID)
                        } label: {
                            VStack(alignment: .leading, spacing: Aperture.Spacing.xs) {
                                Text(group.category.title)
                                    .font(Aperture.Typography.value)
                                Text(ApertureFormat(
                                    "catalog.categorySummary",
                                    group.formCount,
                                    group.subcategoryCount
                                ))
                                    .font(Aperture.Typography.caption)
                                    .foregroundStyle(Aperture.Palette.onSurfaceSecondary)
                            }
                        }
                    }
                } header: {
                    Text(aperture: "catalog.categories")
                } footer: {
                    Text(aperture: "catalog.fixedOrder")
                }
            }
        }
        .navigationTitle(FoliocliqString("Choose forms"))
        .searchable(text: $query, prompt: Text(FoliocliqString("Search by form number or title")))
        .task(id: query) { await model.load(api: session.api, query: query) }
    }

    private func reload() {
        Task { await model.load(api: session.api, query: query) }
    }
}

struct CatalogCategoryView: View {
    let group: CatalogCategoryGroup
    let folderID: FolderID?

    var body: some View {
        List {
            ForEach(group.subcategoryGroups, id: \.subcategory.id) { section in
                Section(section.subcategory.title) {
                    ForEach(section.packages) { package in
                        if package.isBackendPrepared && package.activationState.allowsCaseCreation {
                            NavigationLink {
                                RequirementsView(package: package, folderID: folderID)
                            } label: {
                                PackageRow(package: package)
                            }
                        } else {
                            PackageRow(package: package)
                                .opacity(0.50)
                        }
                    }
                }
            }
        }
        .navigationTitle(group.category.title)
        .apertureReadableContentWidth()
    }
}

struct PackageRow: View {
    let package: FormPackage

    var body: some View {
        VStack(alignment: .leading, spacing: Aperture.Spacing.xs) {
            Text(package.forms.map(\.formNumber).joined(separator: " + "))
                .font(Aperture.Typography.value)
            Text(package.title).font(Aperture.Typography.body)

            HStack(spacing: Aperture.Spacing.s) {
                Text(package.agency)
                if let edition = package.forms.first?.editionDate {
                    Text(ApertureFormat(
                        "catalog.editionDate",
                        edition.formatted(
                            Date.FormatStyle(date: .abbreviated, time: .omitted)
                                .locale(AperturePreferredLocale())
                        )
                    ))
                }
                if let fee = package.feeUSDCents {
                    Text(Decimal(fee) / 100, format: .currency(code: "USD"))
                }
            }
            .font(Aperture.Typography.caption)
            .foregroundStyle(Aperture.Palette.onSurfaceSecondary)

            // An XFA or flat form cannot be filled programmatically. Say so here rather
            // than letting the user discover it at generation time (ADR-003).
            if !package.supportsAutomaticFill {
                Label(ApertureString("catalog.assistedFillOnly"), systemImage: "exclamationmark.triangle")
                    .font(Aperture.Typography.caption)
                    .foregroundStyle(Aperture.Palette.actionYellow)
            }

            let isAvailable = package.isBackendPrepared && package.activationState.allowsCaseCreation
            Label(
                isAvailable ? ApertureString("catalog.available") : ApertureString("catalog.notAvailable"),
                systemImage: isAvailable ? "checkmark.seal.fill" : "nosign"
            )
            .font(Aperture.Typography.caption.weight(.semibold))
            .foregroundStyle(isAvailable ? Aperture.Palette.actionGreen : Aperture.Palette.onSurfaceSecondary)
            .padding(.horizontal, Aperture.Spacing.s)
            .padding(.vertical, Aperture.Spacing.xs)
            .background(
                isAvailable ? Aperture.Palette.pastelGreen : Aperture.Palette.surfaceSecondary,
                in: RoundedRectangle(cornerRadius: Aperture.Radius.chip)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Aperture.Radius.chip)
                    .strokeBorder(
                        (isAvailable ? Aperture.Palette.actionGreen : Aperture.Palette.onSurfaceSecondary).opacity(0.18),
                        lineWidth: 1
                    )
            }

            if !isAvailable {
                Label(ApertureString("catalog.unsupportedCollection"), systemImage: "info.circle")
                    .font(Aperture.Typography.caption)
                    .foregroundStyle(Aperture.Palette.onSurfaceSecondary)
            }

            if package.forms.contains(where: { $0.artifactKind == .externalWorkflow }) {
                Label(ApertureString("catalog.externalWorkflow"), systemImage: "safari")
                    .font(Aperture.Typography.caption)
                    .foregroundStyle(Aperture.Palette.information)
            }

            Text(ApertureFormat(
                "catalog.lastVerified",
                package.lastVerified.formatted(
                    .relative(presentation: .named).locale(AperturePreferredLocale())
                )
            ))
                .font(Aperture.Typography.caption)
                .foregroundStyle(Aperture.Palette.onSurfaceSecondary)
        }
        .padding(.vertical, Aperture.Spacing.xs)
        .accessibilityElement(children: .combine)
    }
}

private extension FormActivationState {
    var title: String {
        switch self {
        case .pilot: ApertureString("catalog.pilotAvailable")
        case .assisted: ApertureString("catalog.assistedPreparation")
        case .catalogOnly: ApertureString("catalog.catalogPreview")
        case .unavailable: ApertureString("catalog.notAvailable")
        }
    }

    var systemImage: String {
        switch self {
        case .pilot: "checkmark.seal.fill"
        case .assisted: "person.crop.circle.badge.questionmark"
        case .catalogOnly: "clock.badge"
        case .unavailable: "nosign"
        }
    }

    var foreground: Color {
        switch self {
        case .pilot: Aperture.Palette.actionGreen
        case .assisted: Aperture.Palette.actionYellow
        case .catalogOnly: Aperture.Palette.actionBlue
        case .unavailable: Aperture.Palette.actionRed
        }
    }

    var background: Color {
        switch self {
        case .pilot: Aperture.Palette.pastelGreen
        case .assisted: Aperture.Palette.pastelYellow
        case .catalogOnly: Aperture.Palette.pastelBlue
        case .unavailable: Aperture.Palette.pastelRed
        }
    }
}

/// The cited requirement list. Conditional requirements show the agency's own wording
/// verbatim — we do not resolve the condition for the user and we do not paraphrase it.
struct RequirementsView: View {
    let package: FormPackage
    let folderID: FolderID?
    @Environment(AppSession.self) private var session
    @State private var loadState: ApertureLoadState<RequirementSet> = .idle
    @State private var showsAttestation = false

    var body: some View {
        List {
            switch loadState {
            case .idle, .loading:
                ApertureLoadingView()
            case .empty:
                ApertureMessageView(.attention(messageKey: "catalog.requirementsEmpty"))
                    .accessibilityIdentifier("requirements-empty")
            case .failed:
                ApertureMessageView(
                    .failed(messageKey: "error.requirementsLoadFailed"),
                    action: (ApertureString("common.retry"), {
                        Task { await load() }
                    })
                )
                .accessibilityIdentifier("requirements-load-failed")
            case .loaded(let requirements):
                Section(FoliocliqString("What you'll need")) {
                    Text(FoliocliqFormat(
                        "catalog.requirementsSummary",
                        requirements.fieldCount,
                        requirements.evidence.count
                    ))
                        .font(Aperture.Typography.body)
                }

                ForEach(requirements.evidence) { requirement in
                    Section {
                        Text(requirement.requirementDescription)
                            .font(Aperture.Typography.body)
                        if requirement.isConditional, let condition = requirement.conditionText {
                            Text("“\(condition)”")
                                .font(Aperture.Typography.caption.italic())
                                .foregroundStyle(Aperture.Palette.onSurfaceSecondary)
                        }
                        DisclosureGroup(ApertureString("missing.why")) {
                            CitationView(requirement.citation)
                        }
                    }
                }
            }

            Section {
                Button {
                    showsAttestation = true
                } label: {
                    Text(FoliocliqString("Use these forms"))
                        .apertureMinimumTouchTarget(expandHorizontally: true)
                }
                .buttonStyle(.borderedProminent)
                .disabled(loadState.value == nil || !package.isBackendPrepared || !package.activationState.allowsCaseCreation)
            }
        }
        .navigationTitle(package.title)
        .task { await load() }
        .sheet(isPresented: $showsAttestation) {
            SelectionAttestationView(package: package, folderID: folderID)
        }
    }

    @MainActor
    private func load() async {
        loadState = .loading
        do {
            let requirements = try await session.api.requirements(packageCode: package.packageCode)
            loadState = requirements.fieldCount == 0 && requirements.evidence.isEmpty
                ? .empty
                : .loaded(requirements)
        } catch is CancellationError {
            return
        } catch {
            loadState = .failed
        }
    }
}

/// A case cannot be created without this. The attestation records that a *human* chose
/// the package — it is the user-facing half of the scrivener boundary.
struct SelectionAttestationView: View {
    let package: FormPackage
    let folderID: FolderID?
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var attested = false
    @State private var isCreating = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Aperture.Spacing.l) {
                Text(aperture: "attestation.title")
                    .font(Aperture.Typography.sectionTitle)
                Text(aperture: "attestation.body")
                    .font(Aperture.Typography.body)

                Toggle(isOn: $attested) {
                    Text(aperture: "attestation.confirm")
                        .font(Aperture.Typography.body)
                }
                .accessibilityIdentifier("attestation-toggle")

                if let errorMessage {
                    Text(errorMessage).foregroundStyle(Aperture.Palette.critical)
                }

                Spacer()

                Button {
                    Task {
                        await createCase()
                    }
                } label: {
                    Text(aperture: "common.continue")
                        .apertureMinimumTouchTarget(expandHorizontally: true)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!attested || isCreating)

                DisclosureFooter()
            }
            .padding(Aperture.Spacing.l)
            .navigationTitle(FoliocliqString("Confirm"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @MainActor private func createCase() async {
        isCreating = true
        defer { isCreating = false }
        do {
            let targetFolderID: FolderID
            if let folderID {
                targetFolderID = folderID
            } else if let first = try await session.api.folders().first?.id {
                targetFolderID = first
            } else {
                errorMessage = FoliocliqString("Create a folder before choosing forms.")
                return
            }
            _ = try await session.api.createCase(
                folderID: targetFolderID,
                packageCode: package.packageCode,
                roleAssignments: [:],
                attestation: SelectionAttestation(
                    attested: attested,
                    attestationVersion: "2026.03",
                    text: ApertureString("attestation.confirm")
                ),
                idempotencyKey: IdempotencyKey.make()
            )
            session.dataDidChange()
            dismiss()
        } catch let problem as ProblemDetails {
            // A refusal states its own reason. "Try again" invites a retry loop
            // for a condition retrying cannot change — a folder with nobody to
            // fill the package's roles is the case creation now fails closed on.
            errorMessage = problem.title
        } catch {
            errorMessage = FoliocliqString("The application could not be created. Try again.")
        }
    }
}
