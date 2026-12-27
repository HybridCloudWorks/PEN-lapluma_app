# Changelog

All notable changes to this repository are documented in this file.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); the release line is `foliocliq-app-<version>` per ADR-020. Ready-to-copy entries for each recommended fix from the 2026-08-06 review are staged in [`CODE_REVIEW.md`](docs/project/CODE_REVIEW.md) § "Ready-to-copy CHANGELOG entries" — move them here as the fixes land.

## [Unreleased]

### Security
- Enterprise sign-in finishes for the first time, and never puts the session token in a URL (INT-22). The app opens `/auth/saml/login` in `ASWebAuthenticationSession` with a PKCE S256 challenge, `redirect_uri=lapluma://auth/callback`, and a fresh `state`; the backend answers with a one-time code, which the app redeems with the verifier at `POST /auth/token`. A callback whose state the app did not send is refused, and the token is held in memory only. Needs PEN-lapluma_infra's INT-22 backend.
- Sessions survive past the one-hour token without a refresh token: when the token is about to expire or a request returns `401`, the app runs SSO again in a non-ephemeral browser session, reusing the identity provider's sign-in cookie, and retries the request once. Concurrent requests share one renewal, a declined prompt waits two minutes before asking again, and nothing is renewed in the background or for accounts that did not use SSO.
- The headless mock token (`lp_saml_mock_token_…`), which the backend now rejects, is gone. UI tests use `UITestingAuthStub`, compiled only into DEBUG builds and activated by `--ui-testing-auth-stub`; `tools/validate-ios-release.sh` fails a Release archive that contains it.

### Changed
- The app carries a health module as a hidden preview: patient intake, medicine list and records release, each question with its source. No screen shows it and no case can use it until the requirements in ADR-021 exist.
- Relationships, document types and the scanner now read form modules too, so none of them is written for immigration in code (ADR-021). The document-type list offers the same choices in a slightly different order, and recognised documents are named in Spanish when the app is in Spanish. A document type the app does not know is kept and never read.
- Starter questions and roles now come from a form module, a data file with a source for every blank (ADR-021). Immigration is the first module. Interviews for N-400, I-765 and I-131 cases ask that form's questions; they used to ask the I-130's and never finished.
- New app icon and welcome-screen mark: one bent wire that is both a page with a cut corner and a paperclip, in black on yellow. It replaces the purple feather.
- The product is now **Foliocliq** on every screen, in both languages, in the App Store text, the package PDF and exported files, the docs, the Swift helpers (`FoliocliqString`, `FoliocliqFormat`), and the macOS target (`FoliocliqWorkforce`). Live identifiers keep the old name: bundle ID, `lapluma://` sign-in callback, domains, contract problem types, and cloud resources. ADR-020 lists each one and what changing it would cause.
- Live names are **Foliocliq** too: the `foliocliq://auth/callback` sign-in address, `urn:foliocliq:problem:` types, the `foliocliq-app-0.2` contract version, `FOLIOCLIQ_*` variables, and the review activity. There are no users, so nothing accepts the old values; the matching PEN-lapluma_infra change must merge at the same time. ADR-020 lists what still has the old name.
- The bundle ID is `com.foliocliq.app`, so Apple sees a new app: installed test builds don't update to it. The Apple steps are in ADR-020.
- Every backend address and the product domain are set in one place, `BackendHosts.swift`, by `tools/set-backend-hosts.py`; CI fails if a copy differs. Until the new staging environment exists the addresses are stand-ins, and the TestFlight workflow refuses to upload a build that has one.
- App Review and TestFlight access is a real enterprise sign-in: a dedicated Microsoft Entra ID reviewer account assigned to LaPluma Staging, with its password kept only in App Store Connect. `review-account.md`, `reviewer-notes.en-US.txt`, `APP_STORE_SUBMISSION_V1.md`, and the submission checklist no longer describe the removed `lp_test_`, `lp_saml_`, and Google-token sign-ins (REVIEW R-7).
- The solution definition and ADRs moved from `docs/` to `docs/wiki/` and publish as a documentation site (GitHub Pages) built by `.github/workflows/pages.yml`. The GitHub wiki mirror, `publish-wiki.yml`, `tools/build-wiki.py`, `tools/check-wiki-links.py` and their self-tests are removed.
- Internal review and delivery records (`ARCH-HANDOFF.md`, `CODE_REVIEW.md`, `REVIEW.md`, `IOS_CI_WARNINGS.md`, `MOBILE_ALPHA_0.1.md`, `MOBILE_ALPHA_0.2_SPRINT_2.md`, `MOBILE_IMPLEMENTATION_LEDGER.md`) moved from the repository root to `docs/project/`; the architecture-handoff gate checks the new path.
- `tools/live_ios_e2e_simulation.py` no longer carries staging identifiers or a fallback token: live runs read them from environment variables and stop with a clear message when they are missing.
- The repository now has a `LICENSE`: all rights reserved.

### Removed
- The activity log and notification-settings screens no longer appear in any installed build. Both were unbacked, and the activity log showed three invented access records — naming people and an organisation that never opened the file — which "Delete everything" could not clear. They remain available to developers behind a launch argument until real endpoints exist (T-67, REVIEW R-6).

### Added
- You can add the people an application is about to a folder, with their relationship to each other, so a folder you create yourself can produce an application. Adding someone records them only — it grants no sign-in and no access to the folder (T-75).
- Newly created I-130 cases initialize from their form package: reviewable fields, missing items, and an interview batch are created atomically with the case, roles resolve from explicit assignments or folder relationships and fail closed when unfillable, and package tests prove a new case travels from selection through generation without the seeded fixture (T-61).
- Finish Together MVP: deterministic 5/10/20-minute Guided Finish sessions, a person-scoped Proof Map with source-region previews and multi-form destinations, and 72-hour Private Relay requests protected by a separately shared six-digit code.
- Production-shaped authenticated and recipient relay client contracts, an OpenAPI 3.1 route set, persistent fixture migrations, ADR-018, English/Spanish copy, and a Debug-only recipient harness for end-to-end simulator testing.
- Form I-131 is restored to the Phase 2 roadmap and appears in the versioned catalog as an honest preview pinned to the official 01/20/25 XFA edition; case creation remains closed until its field map, variable-fee rules, requirements, and round-trip verification exist.
- `CODE_REVIEW.md` (now `docs/project/CODE_REVIEW.md`) — full-repository code review (2026-08-06): 1 Critical, 10 High, 22 Medium findings with file/line evidence, plus README update recommendations.
- `TODO.md` — prioritized issue tracking (T-01…T-32) derived from the review. Since retired: open work is tracked on the private LaPluma project boards.
- `REVIEW.md` (now `docs/project/REVIEW.md`) — blockers requiring user decisions, credentials, or environment access (R-1…R-4; R-5 was resolved and moved to the task list as T-36, now on the private LaPluma project boards).
- `CHANGELOG.md` — this file.
- Serial XCUITest validation in the iOS pull-request workflow, including current LaPluma assertions and 18 applicant journeys.
- Explicit English/Spanish bundle selection shared across the app and ApertureKit, with runtime localization tests.
- Recoverable offline-capture manifest handling and focused tests for corrupt manifests, upload-session correlation, and discrepancy resolution.
- Persisted, endpoint-scoped stub idempotency replay with conflict and atomic batch-confirmation coverage.
- Catalog-package compatibility parity tests covering all six supported form packages.
- Queryable capture dead letters with bounded retry and concurrent-drain tests.
- A versioned iOS CI warning register and failure-only `.xcresult` retention.
- Complete English/Spanish service-label coverage and plural-aware app resources for counts, summaries, and exported package manifests.
- A shared typed load-state model with localized empty and retryable failure surfaces.
- Package-level unit coverage for the Home, Catalog, Review, Package, and Missing-items screen models: severity splits, batch-to-person resolution, stale-versus-failed catalog refreshes, and the package-generation gate including transport-failure retention of the readiness verdict.
- Package-level unit coverage for the Interview, Client-dashboard, and Guided Finish screen models, plus boundary tests pinning the capture transfer threshold, the Guided Finish budget and estimate fallbacks, the relay-status-to-step mapping, and delivery-link liveness limits.
- Self-tests for the CI policy gates: known-bad fixtures prove every static-check rule class still fails, and the wiki builder's unmapped and missing fatal paths still fire, on the Linux runner and in the review container.
- An advisory per-file coverage summary rendered into the validate job's step summary from `swift test --enable-code-coverage`.
- Package tests for the scan-to-PDF encoder's page count, order, point dimensions, and fail-closed inputs, backed by a new CoreGraphics core; the app keeps a thin `UIImage` wrapper with unchanged orientation behavior (completes T-68).

### Changed
- The Home, Catalog, Review, Package, and Missing-items screen models moved from the app target into `ApertureUI`, so `swift test` exercises their state transitions on every pull request instead of only scheduled simulator journeys; view behavior is unchanged.
- The per-pull-request UI gate is reduced to two journeys (the fail-closed discrepancy gate and the shell smoke, plus Spanish when localization changes) to keep iteration fast; the other journeys run on the weekday schedule and manual dispatch (T-74).
- Guided Finish is always regenerated from current missing items; accepted evidence and confirmed fields reconcile immediately, while active relays remain waiting work and never inflate readiness counters.
- `README.md` — corrected the ADR index range to ADR-001…ADR-018.
- Advanced the guarded internal-TestFlight workflow and release documentation to the Alpha 0.2 line; no deployment was run.
- Completed the user-visible LaPluma rename while preserving internal Aperture module identifiers under ADR-015.
- Expanded pull-request path coverage so contract, static-checker, and workflow changes run their owning validations.
- Replaced the all-journey PR UI gate with Linux path classification, five critical UI journeys for UI-relevant changes, and weekday/manual full regression.
- Routed app-authored dynamic status, error, accessibility, date, byte-count, and export copy through the explicitly selected app locale.
- The Smart Loupe no longer parses OCR text on the main actor: `SmartLoupeVisionEngine.analyze(_:)` is a pure, nonisolated parser run on a detached task, live frames are admitted at most every 100 ms and only when no frame is in flight (the rest are dropped, not queued), and each processed frame publishes one coalesced `analysis` value instead of five `@Published` writes. The scanner's one-shot classification parses on its background task too (APP-17).

### Fixed
- Text and controls meet WCAG AA in both light and dark appearance again, which the automated accessibility audits had failed on the Clients screen since the Mercury palette landed: the semantic colour tokens (canvas, surfaces, primary and secondary text, status colours, accent) now resolve per appearance instead of always using the dark-only swatches, and the canvas glows are a dark-appearance effect only, so light text sits on a flat canvas (APP-25).
- UI-test switch helper waits for the control's frame to settle before tapping it, closing a flake that recurred on the accessibility toggle (T-55).
- Forms can no longer be made from an application pinned to a form edition the agency has replaced, and a replaced or withdrawn form is now flagged where the application's forms are listed. The warning existed but had never appeared, because nothing detected the condition (T-77).
- Forms can no longer be generated while documents the agency requires are still missing, or from a case whose state forbids it, and generating no longer reports a case as having zero blockers while its own document counts disagree (T-62).
- A refused application now says why it was refused instead of "Try again", which invited an endless retry for a condition retrying cannot change (T-61 follow-up; the underlying missing people-and-roles surface is tracked as T-75).
- The Mode picker offers Workforce on iPhone again: hiding it made the switch one-way once the Clients dashboard became the iPhone workforce home — an applicant-mode user could never return. Mode switching still grants no access (ADR-016).
- ADR-016, ADR-017, and ADR-018 now reach the published wiki: all three were missing from the builder's `PAGE_MAP`, so the next docs publish would have failed — caught by the new gate self-tests on their first run.
- An applicant tapping their own case gets the applicant case screen again (review, forms and export) instead of the workforce case workspace: case rows now route by the authenticated principal's capabilities, so only workforce-only principals see assignments, data entry, and history (T-73).
- The Clients dashboard is now the workforce persona's home tab on iPhone (the applicant persona keeps the personal Home), matching the sign-in and accessibility journeys that expected it, and it offers the plain "Create another folder" flow beside the client wizard (T-73).
- Private Relay persistence stores credential hashes rather than plaintext link tokens, access codes, grants, or upload-session secrets; rejected, revoked, expired, and deleted fixture data is cleaned up at the owning lifecycle boundary.
- Case creation now rejects catalog-preview and unavailable form editions at the API boundary instead of relying on the UI to hide navigation.
- Fully reviewed local cases can now generate and persist a retry-safe demo package; missing review data fails closed and every generated page is marked **NOT FOR FILING**.
- Save to Files and Print now receive a verified, byte-identical PDF artifact instead of a text inventory, while secure delivery retains its separate link contract and scratch filenames cannot escape the protected export directory.
- Confirmation failures now remain visible and retryable instead of dismissing as success.
- Confirmation and interview retries preserve their idempotency identity until success or an applicant changes the submitted value.
- Multi-page scans are encoded and queued as one orientation-preserving PDF rather than dropping every page after the first.
- Stub upload completion now validates the requested session, expiry, and document correlation.
- Blocking discrepancies survive confirmation unless the matching discrepancy is explicitly resolved.
- Chat interview start/send/budget failures retain applicant input and provide retry or questionnaire fallback paths.
- The Missing tab now renders loading, empty, ready, and failed states and refreshes after application creation.
- Local-data deletion resets both persisted and in-memory language/accessibility preferences to avoid mixed UI state.
- Concurrent capture drains no longer duplicate uploads, and permanently invalid captures no longer block later queued work.
- Invalid EXIF orientation values normalize safely; empty decoded form packages fail closed.
- Copied recovery codes remain local to the device and expire from the pasteboard after 60 seconds.
- Static validation now fails when no Swift sources or expected localization resources are found.
- UI tests no longer trigger false Confirm-screen failure triage or print raw delete-key control characters; Debug UI-test builds no longer attempt to strip signed XCTest frameworks.
- Release archives no longer compile unreachable marketing-fixture branches.
- Localization validation now rejects missing applicant-facing keys, locale drift, malformed plural rules, hand-written English plurals, interpolated-copy bypasses, and format keys rendered without arguments.
- Service-backed case, modality, notification, consent, and document states no longer expose raw localization keys; the package fallback no longer renders a raw `%lld` token.
- Review, form requirements, and folder loading no longer turn API failures into endless spinners or misleading empty content; each surface now preserves saved data, explains the failure, and offers Retry.
- Missing-item actions now route through one screen-level destination, preventing sibling row links from activating together; Capture content reuses the existing navigation stack instead of nesting another stack.
- VoiceOver now hears the blocking-items warning, readiness state, and caveat in the progress counters, the official form reference in bilingual field labels, and an immediate announcement when a capture-quality hint appears.
- Consent toggles no longer show a state the backend does not hold: a failed save rolls the switch back with a localized retry message, and stored consent records refresh after each change.
- The structured questionnaire actually works: its single question previously targeted a field the case did not contain, so every save failed. It now walks three scripted questions bound to required fields, saves each answer as a real confirmation, explains guardrail-blocked turns, and ends with a completion state matching the advertised count.
- Extraction anchors with repeated points are treated as degenerate; PDF uploads shed their identity-bearing Info dictionary on device (with an honest flag when a rebuild is unsafe); stub mutations fail loudly when local durability fails; deletion failures surface with retry instead of silently resurrecting data on relaunch.
- Launching in airplane mode can no longer start a capture drain in the pre-first-path window; voice minutes round up instead of showing "0 minutes" mid-session; a failed photo pick can be retried by re-picking the same photo.
- Release tooling: screenshot capture waits for an app-written readiness marker instead of a fixed sleep; the release validator checks the compiled app icon it always claimed to; the wiki build fails on missing mapped sources; ruby is checked before first use; the stale `Aperture.app` product reference is renamed; `.gitignore` blocks Apple key material.
- Previously untested stub endpoints (PDF preparation, verified-extraction branch, guardrail block, interview scripting, export, consent, document-counter math) are covered by `StubEndpointTests`; UI-test toggles flip through identifier-first helpers and the accessibility-audit filter no longer silently ignores everything when the tab bar is absent.
- The offline capture promise is now tested end to end: a journey queues a capture with no connection, relaunches online, and asserts the durable queue drains itself. Marketing-fixture checks are one test per route, so an early route's failure no longer hides the rest.
- **Fixed a regression in the previous release entry:** deferring the capture queue's manifest load deleted every freshly queued payload, because the loader reaps payloads no manifest entry claims and `enqueue` writes its payload before touching the capture list. The manifest is loaded eagerly again; the queue's no-data-loss guarantee is restored. The concurrency test that spun forever on the resulting empty queue — burning a 30-minute CI timeout per run — now fails fast on a bounded deadline.
- Repository verification claims are anchored to what CI actually runs (87 package tests every pull request; five critical journeys per PR with the full 25-journey suite on schedule and manual dispatch) instead of a point-in-time count that drifts with every added test.
- Consumer applicants can sign in again with a passkey on any email address, including gmail.com and outlook.com. Sign-in now separates a Personal path (passkey, any domain, no workspace code; the default) from an Organization path (Google Workspace or Microsoft Entra ID SSO plus workspace code), and only the Organization path still turns consumer domains away, with a one-tap switch to the Personal path. The backend has no passkey endpoints yet, so the passkey ceremony still completes against the local stub (APP-16).

### Fixed
- Confirming a value no longer clears a blocking document disagreement by itself. The disagreement panel now offers both values as explicit choices, the resolution identifier is sent only when one is chosen, and the stub honours a resolution only for a value that was actually presented — so package generation stays closed until a human adjudicates.
- Interview answers are attributed to the person the missing item is assigned to instead of a hard-coded fixture person, and an interview cannot start for someone the case has no fields for.
- The wiki now publishes ADR-013, ADR-014 and ADR-015, which were being rewritten to external links and silently omitted; the build fails when any documentation page is missing from the page map.
- The static gate now sees `ContentUnavailableView` and `.searchable(prompt:)` literals; the two applicant-facing strings it had been missing are localized in English and Spanish.

### Added
- An advisory Claude code review on pull requests that touch code, driven by the repository's own Code Review SOP. It cannot block a merge — an automated reviewer has already been confidently wrong here — and stays silent until an API key is supplied rather than showing a red check.
- A pull-request UI journey that confirms a value carrying a document disagreement **without** adjudicating it, then re-opens the field to prove the disagreement is still standing. The control that keeps package generation closed here lives in the client, so no package test can cover it; this journey is the only thing that would catch its removal.

### Fixed
- A voice interview no longer starts on a consent record that says the recording notice was never spoken or shown, or that names no notice version. Some states require every party to a recorded conversation to have heard the disclosure, and the check previously only asked whether a consent object existed.
- Dates shown inside Spanish sentences are now formatted in Spanish. Eight places formatted a date against the device's language while the sentence around it used the applicant's choice, so a single label could read "Edición Oct 24, 2025" or "Verificado 2 hours ago".
- A value the applicant typed or spoke no longer displays a confidence band. The band measures how far a document extraction can be trusted, and its highest level tells the applicant that two of their documents agree — which was false for a value they entered from memory, on the screen whose whole purpose is careful checking.
- The secure-delivery sheet no longer empties itself when a queued capture finishes uploading in the background, which discarded the recipient address the applicant had already typed.
- Resolving a document disagreement now refuses an identifier the case does not carry (404) and a value the applicant was never shown (422), instead of reporting success for a gate that never moved. The dedicated adjudication endpoint and the confirmation path now enforce the same two rules.
- The Forms screen no longer reports a failed request as "your forms are not ready". A transport failure now says so and offers Retry, so a compliance verdict is never rendered from a request that did not arrive.
- The form catalog keeps its results when a search request fails mid-typing and offers Retry, and a genuinely empty search now says so — a blank list on that screen reads as a claim about which forms exist.
- Stub mutations that cannot be written to disk are rolled back in memory, so a failed change is no longer left on screen until the next launch silently reverts it. This includes "delete everything": an erasure that never reached disk no longer reports success.

### Fixed
- A captured document now shows where it will be filed, and offers a picker once more than one folder exists, instead of silently landing in whichever folder the API returned first.
- An over-sized file is refused from its own metadata before it is read, and the applicant is told it is larger than 100 MB rather than that it "could not be opened".
- The published wiki says LaPluma on every page — the sidebar, the disclaimer footer, and the three source pages (including the wiki Home page) that still carried the old name in the legal disclaimer.
- The store-asset gate now requires every `MARKETING_VERSION` in the project to agree before comparing it to the release manifest; it previously read only the first, so a Release-only drift would have passed.
- The wiki builder reports a missing repository or wiki checkout instead of raising an unhandled traceback, and its usage text names the right default repository.
- The marketing-fixture privacy check inspects every element type, not only static text, so a persona rendered as a button can no longer pass it.

### Changed
- The implementation ledger's configuration table now records each value's purpose, the milestone it blocks, and whether anything actually validates it. The last of those is the point: 53 of 73 names are agreed spelling that nothing verifies, and only two are asserted on every pull request — which the supply-status column alone did not say.
- `README.md` and the implementation ledger no longer publish test and localization counts that go stale on the next commit; they describe what CI runs on every pull request and name the workflow and gate that enforce it. The ledger's configuration table gained the consuming code path its own rules require, recorded from the repository rather than asserted.

### Security
- Exported copies of applicant data are written to a per-export directory with complete file protection, removed when the sharing screen is done with them, and erased by "delete everything" — which previously left both the data export and the package manifest in `tmp` under fixed filenames, the manifest with no file protection at all.
- Wiki publishing now refuses to run from any branch but `main`, interpolates no expressions into workflow shell scripts, and passes its token as a per-invocation header instead of persisting it in the clone's git config; `publish-wiki.yml` and `swift-static.yml` actions are pinned to commit SHAs.

## [lapluma-app-0.2] — 2026-08-05

Pre-existing work, recorded retroactively for reference (see `docs/project/MOBILE_ALPHA_0.2_SPRINT_2.md` and merge `6251d9a`).

### Added
- Expanded form catalog: categories, subcategories, artifact kinds, activation states, immutable edition metadata, extracted-schema manifests (ADR-013).
- Category-to-form selection UI without recommendations or ranking.
- Cross-repository catalog/package compatibility contract (`contracts/catalog-package-compatibility.json`).
- Delivery-anchored retention proposal (ADR-014) and LaPluma naming/repository boundary (ADR-015).

## [lapluma-app-0.1] — 2026-08-02

### Added
- Mobile Alpha 0.1 end-to-end local vertical slice: ApertureKit (domain/API/UI) with invariant tests; iOS applicant app screens S-01…S-15; offline capture queue with complete file protection; extraction-safety client mirror; en/es core-journey localization; XCUITest journey suite; App Store metadata, release validation, and internal-TestFlight workflow.
