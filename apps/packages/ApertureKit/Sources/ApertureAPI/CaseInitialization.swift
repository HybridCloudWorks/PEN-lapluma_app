import Foundation
import ApertureDomain

// Package-driven initial state for a newly created case (TODO T-61, ADR-021).
//
// `createCase` used to persist only a summary and pinned forms, so every per-case
// endpoint — reviewable fields, missing items, interview batches — returned empty
// collections and a new case was a dead-end shell only the hand-seeded fixture could
// escape. A module's starter describes what a package requires *structurally*: which
// roles must be filled by people, which canonical fields the review screen must
// collect, and how those gaps are presented as missing items. Values are never part of
// a starter — a new case starts with nothing confirmed and no proposals, because no
// document has been read and no human has answered anything.
//
// A package whose module has no starter for it opens as the previous empty shell.

extension StubStorage {

    /// Materialises a module's starter for a case that already exists in `allCases`
    /// and its folder: reviewable fields, field- and evidence-kind missing
    /// items, one interview batch covering the field items, the value-history
    /// baseline, and recomputed counters. Callers run this inside the same
    /// `commit` that records the case, so the case and its initial state are
    /// durable — or absent — as one unit.
    mutating func initializeCase(
        _ summary: CaseSummary,
        starter: ModuleStarter,
        module: FormModule,
        personsForRoles: [String: Person],
        requirementSet: RequirementSet?
    ) {
        let caseID = summary.id

        reviewable[caseID] = starter.fields.compactMap { spec in
            guard let person = personsForRoles[spec.role] else { return nil }
            return ReviewableField(
                subjectPersonID: person.id,
                canonicalPath: spec.canonicalPath,
                localizedLabel: spec.label.es,
                englishFormLabel: spec.label.en,
                formReference: spec.formReference,
                confirmed: nil,
                openProposal: nil
            )
        }

        // AP-5: an item without a citation is dropped, not shown. The registry has
        // already checked that every field's source exists.
        let citations = Dictionary(uniqueKeysWithValues: module.sources.map {
            ($0.sourceId, Citation(sourceURL: $0.url, documentTitle: $0.title))
        })
        let batchID = BatchID("mib_\(caseID.rawValue)")
        var items: [MissingItem] = []
        for (offset, spec) in starter.fields.enumerated() {
            guard let person = personsForRoles[spec.role],
                  let citation = citations[spec.sourceId ?? starter.sourceId] else { continue }
            items.append(MissingItem(
                id: MissingItemID("mi_\(caseID.rawValue)_f\(offset)"),
                kind: .field,
                severity: .blocking,
                assignedPersonID: person.id,
                assignedPersonLabel: person.displayLabel,
                title: "\(spec.label.en) — \(person.displayLabel)",
                whyRequired: spec.reason?.en ?? "The form asks for this at \(spec.formReference).",
                citation: citation,
                resolutionPaths: [
                    ResolutionPath(kind: .answer, label: "Answer this question", estimatedMinutes: 2),
                    ResolutionPath(kind: .type, label: "Type it in", estimatedMinutes: 2)
                ],
                batchID: batchID,
                ageDays: 0,
                canonicalPath: spec.canonicalPath,
                minimumEstimatedMinutes: 2
            ))
        }
        let fieldItemCount = items.count

        for requirement in requirementSet?.evidence ?? [] {
            guard let person = personsForRoles[requirement.personRole]
                ?? personsForRoles[starter.evidenceFallbackRole] else { continue }
            items.append(MissingItem(
                id: MissingItemID("mi_\(caseID.rawValue)_\(requirement.code.lowercased())"),
                kind: .evidence,
                // The agency's own conditional language stays conditional: the
                // platform cannot resolve "if you were previously married" for
                // the user, so a conditional requirement is advisory until a
                // human says it applies.
                severity: requirement.isConditional ? .advisory : .blocking,
                assignedPersonID: person.id,
                assignedPersonLabel: person.displayLabel,
                title: requirement.requirementDescription,
                whyRequired: requirement.conditionText
                    ?? "The form instructions require this evidence.",
                citation: requirement.citation,
                resolutionPaths: [
                    ResolutionPath(kind: .scan, label: "Take a photo", estimatedMinutes: 4),
                    ResolutionPath(kind: .importFile, label: "Choose a file you already have", estimatedMinutes: 3),
                    ResolutionPath(kind: .privateRelay, label: "Ask someone to send it", estimatedMinutes: 2),
                    ResolutionPath(kind: .cannotObtain, label: "I can't get this", estimatedMinutes: 5)
                ],
                batchID: nil,
                ageDays: 0,
                requirementCode: requirement.code,
                minimumEstimatedMinutes: 2
            ))
        }

        missingItems[caseID] = items
        // itemCount is a promise the questionnaire has to keep: it counts only
        // the field items the batch actually contains, never the evidence items.
        batches[caseID] = [MissingItemBatch(
            id: batchID,
            itemCount: fieldItemCount,
            estimatedMinutes: fieldItemCount * 2,
            supportedModalities: [.chat, .voice, .form]
        )]
        ensureValueHistory(caseID: caseID)
        bumpCounters(caseID: caseID, incrementsFilledCounter: false)
    }
}
