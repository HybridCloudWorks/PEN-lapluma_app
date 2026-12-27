---
title: "ADR-021 — Shared form tools, with one module per subject"
---

# ADR-021 — Shared form tools, with one module per subject

**Status:** Proposed; accepted when the owner merges it · **Date:** 2026-12-27 · **Decider:** Product owner

Extends [ADR-019](ADR-019-lean-gcp-document-library.md) (Blueprints and Collections). Keeps
[ADR-001](ADR-001-scrivener-boundary.md) (no advice) and [ADR-003](ADR-003-form-fidelity.md)
(official forms are never redrawn).

## Context

Foliocliq is for any form: offices, law firms, clinics, agencies. The Blueprint format already fits
any form. Five other parts still assume an immigration case:

| Part | What assumed immigration |
|---|---|
| Starter questions | Hard-coded for I-130, N-400, I-765 and I-131. The interview asked every case the same three I-130 questions |
| Roles | Petitioner, beneficiary and sponsor were resolved in code |
| Relationships | The same four roles sat beside spouse, parent and child in one fixed list |
| Scanner | Recognized only a passport, a green card, a license and a USCIS notice |
| Document types | "Immigration-issued" and the I-693 exam were in the shared list |

The owner's direction is that the questions, roles and scanner become shared tools, that modules
(immigration, legal, health, finance) hold the specific questions, and that every module is based on
official or standard documentation, so the app knows **what, where and why** for each blank.

The app is in alpha with no users, and demo environments can be rebuilt. This decision therefore
changes shapes directly and carries no compatibility layer for old cases.

## Options considered

1. **A Swift and C# plug-in per subject.** *Rejected.* Every new form would need an app release, and
   ADR-019 already says a definition must be addable without code.
2. **Put everything in the Blueprint.** *Rejected.* A Blueprint is one form. Roles, relationships and
   recognized documents belong to a subject and would be repeated, and drift, across its forms.
3. **A module is one data file that sits above its Blueprints.** *Selected.*

## Decision

### What is shared, and what a module holds

| Shared tools (code, one copy) | A module (data, one file per subject) |
|---|---|
| Asking questions, checking answers, saving a confirmed value | Which questions, in what order, in English and Spanish |
| Working out who holds a role, and asking when two people fit | Which roles exist and which relationship identifies each |
| Family relationships: spouse, parent, child, sibling, guardian | Relationships only its forms use |
| Reading a page, passports, driver licenses, masking SSNs | Documents and numbers only its forms use |
| Keeping a file sealed or unread, and refusing to read a type nobody describes | Which types are sealed or unread, and the notice that explains why |
| Review, evidence, packages, drift, refusals, languages | Which packages it owns and what a new case starts with |

A module file is `immigration.json`, `health.json` and so on. It is never code. It carries no
personal data and no example values.

### What, where and why

Every blank in a module carries three things, and a module without them does not load:

- **What:** the form's own label, plus Spanish.
- **Where:** the place on the form or in the standard, such as "I-130 Part 2, Item 8".
- **Why:** the published document that asks for it, with its address, and its stated reason when it gives
  one. A question with no source is not added.

### How a module plugs in

1. Its file is added to `ApertureDomain/Resources` here and `contracts/modules` in
   PEN-lapluma_infra. The bytes are identical and both repositories pin the SHA-256.
2. The registry checks it: no package claimed twice, every blank has a question, every role and source
   exists. A failure stops the build, not a user.
3. `status` is `ACTIVE` or `PREVIEW`. Preview modules are checked but offered to nobody.

Modules ship inside the app for now. Serving them from the Document Library is a later step and does not
change the format.

### An organization's own form

A clinic's form **extends** a standard one instead of replacing it. Its definition says only what is
different:

| The organization can | The organization cannot |
|---|---|
| Add its own questions, each citing its own document | Change what a standard question means, its type or its source |
| Use its own wording for a label; the standard label is kept beside it | Hide that a label was changed |
| Leave out questions the standard marks optional | Leave out a required one |
| Make an optional question required | Make a required one optional |
| Choose the order | Publish outside its own private namespace |

The two are combined once, when the form is published, into an ordinary Blueprint. Nothing that fills,
reviews or exports a form needs to know an extension was involved. The result pins the standard's
revision: a new edition of the standard never changes a clinic's form by itself. Someone re-runs it,
sees what moved, and publishes a new revision.

Because the shared questions keep the standard's meaning, an answer given for one clinic's form is the
same answer on the next. The visual **editor** for this is later work. It will write this same extension
file, so nothing built now is thrown away.

### Order

1. Shared questions and roles, with immigration as the first module.
2. Relationships, document types and the scanner read from modules.
3. The health module, as a preview.
4. An organization's own form, with one made-up clinic worked through.

Legal, finance, education and others follow the same path. Named so far, not designed: retainer and
intake forms (legal), W-9 and account opening (finance), FAFSA (education), DS-11 (identity). The
existing "clinic intake" template belongs to a **legal** clinic and moves to the legal module.

## Health needs more than a module

The project has recorded that HIPAA does not apply because no health information arrives from a covered
entity ([C-06](../00-design-authority-record.md),
[06 §6.13](../06-security-architecture.md)). **Serving a clinic ends that.** A company that stores or
handles patient information for a clinic is a business associate, even if it is encrypted and the company
cannot read it
([HHS cloud guidance](https://www.hhs.gov/hipaa/for-professionals/special-topics/cloud-computing)).

Before a real patient's information is entered through a clinic, all of these must exist:

- a signed business associate agreement with each clinic, and with every vendor that touches the data:
  cloud, document reading, AI, speech;
- a written HIPAA risk analysis, and breach notice procedures to the clinic;
- access logs a clinic can review, retention and deletion terms, and named staff access;
- a decision on which AI and speech features are off for health data;
- review by a lawyer or compliance professional. This ADR is an engineering record, not that review.

A person using the app on their own, with no clinic, is outside HIPAA but likely inside the FTC's
[Health Breach Notification Rule](https://www.ftc.gov/business-guidance/blog/2024/04/updated-ftc-health-breach-notification-rule-puts-new-provisions-place-protect-users-health-apps).

Until then `dataClass: HEALTH` modules stay `PREVIEW`, use made-up data only, and no screen may say the
app is ready for patient information.

### The first three health forms

| Form | Built from | Why |
|---|---|---|
| Patient intake | USCDI Version 7, July 2026 (HHS) | We found no official US intake form. This is the federal list of data that health systems exchange |
| Medicine list | Form FDA 3664, "My Medicine Record" | Official, public domain and written for patients |
| Records release | 45 CFR 164.508(c) | The rule lists what a valid permission must contain |

CMS-1500 and UB-04 are left out because they are copyrighted. Sources, reuse rights and what still needs
a professional's review are in `blueprints/standard/README.md` in PEN-lapluma_infra.

Module questions collect; they never interpret. No health question scores, screens, warns about a
combination, or says what an answer means. That is the medical form of the ADR-001 boundary.

## Consequences

**Positive.** A new subject is a reviewed data file. Every blank can show its source. A clinic's form is
short to define, and its shared answers carry over.

**Negative.** Two repositories must merge module changes together. A module cannot add behavior, so a
form that needs new behavior still needs a change to the shared tools. Each module needs someone who
knows the subject to review it.

**Neutral.** An immigration user sees the same screens. One difference is deliberate: the interview for
N-400, I-765 and I-131 cases now asks that form's questions. It used to ask the I-130's and could not
finish.

## Compliance and enforcement

- `FormModuleTests` and `tests/tools/test_form_modules.py` run on every pull request.
- PEN-lapluma_infra validates the same files against a schema and refuses an extension that breaks a rule
  above.
- The registry refuses to load a `HEALTH` module marked `ACTIVE`. Lifting that needs a new ADR.

## Revisit triggers

- The first clinic that wants to use the app with real patients.
- The first module that cannot be expressed as data.
- Starting work on the editor.
