---
title: "ADR-020 — Foliocliq is the product name"
---

# ADR-020 — Foliocliq is the product name

**Status:** Accepted · **Date:** 2026-12-27 · **Decider:** Product owner

Supersedes the product name in [ADR-015](ADR-015-lapluma-name-and-repository-boundary.md). Its
two-repository boundary still applies.

## Decision

- The user-facing product name is **Foliocliq**. User-visible surfaces never say LaPluma or Aperture.
- Internal Swift modules may keep the Aperture codename.
- Dated records (changelog entries, the change ledger, reviews, earlier ADRs) keep the name they were
  written with.
- Live identifiers keep the old name until each is changed on purpose. The list follows.

## Live identifiers that keep the old name

| Identifier | Where | What changing it causes |
|---|---|---|
| Bundle ID `app.aperture.mobile` | App project | Apple treats it as a different app: new store record, no updates or saved data for existing installs |
| `lapluma://auth/callback` | App, core API sign-in allow-list | Sign-in fails until the app and the API accept the new address at the same time |
| `app.lapluma.finish-together.canvas` | Live review activity | Devices on old and new versions cannot join each other |
| `lapluma.ai` | Passkey domain, privacy, support | Passkeys are tied to the domain, so existing ones stop working |
| `api.lapluma.app`, `workflow.lapluma.app` | API hosts and certificate pins | Every request fails until DNS, certificates, and pins move together |
| `urn:lapluma:problem:*`, `lapluma-app-0.2`, `lapluma-infra-0.0` | API contracts, release lines | Older app versions stop recognizing errors and contract versions |
| `LAPLUMA_*` | Environment and repository variables | Scripts and workflows stop finding their settings until both sides change |
| `LaPluma AppStore Distribution Profile` | Apple Developer account | Signing fails until a profile with the new name exists |
| `LaPluma Staging` | Microsoft Entra enterprise app | Text only, once the owner renames it in Entra |
| `lp-*` and `lapluma-*` projects, buckets, services, databases, roles | Google Cloud | Most cannot be renamed. Terraform would delete and recreate them, with data loss unless migrated |
| `LaPluma` in Terraform display names and descriptions | Google Cloud | Mostly text, but the network description forces the VPC to be replaced |
| Comments in `.sql` migrations | PEN-lapluma_infra | Changes their recorded checksum, so applied migrations look tampered with |

## On the day the repositories are renamed

The new names are `Work-foliocliq_app` and `Work-foliocliq_infra`.

1. **Before renaming the infrastructure repository,** update the Google Cloud deploy identity where it
   is granted by repository name (`github_repository` in Terraform, `-Repository` in
   `setup-deploy-identity.ps1`). Deploys fail otherwise. A grant by `repository_id` keeps working.
2. **Never reuse the old names.** GitHub redirects old repository links and git remotes only while
   the old names stay free.
3. **Update both GitHub Pages addresses.** `hybridcloudworks.github.io/PEN-lapluma_*` does not redirect.
4. **Update the text that names the repositories:** READMEs, `_config.yml`, runbooks, and the checks in
   `tools/verify_design_spec.py` (infrastructure) and `tests/tools/test_mobile_fact_capture_integration.py`
   (app), which look for the old name.

## Consequences

The product and its live names differ until the owner decides each one. Both repositories need this
change together, since they carry the same API contracts.
