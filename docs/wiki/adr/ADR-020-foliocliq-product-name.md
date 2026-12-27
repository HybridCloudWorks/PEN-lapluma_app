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
- Live identifiers change too, in one step and without compatibility code. The product is in alpha with
  no users, so cloud environments are rebuilt under the new names instead of migrated.

## What changed with the live names

| Was | Now | Where |
|---|---|---|
| `lapluma://auth/callback` | `foliocliq://auth/callback` | App, core API sign-in allow-list |
| `urn:lapluma:problem:*` | `urn:foliocliq:problem:*` | API contracts and both services |
| `lapluma-app-0.2`, `lapluma-infra-0.0` | `foliocliq-app-0.2`, `foliocliq-infra-0.0` | Release lines, contract version |
| `app.lapluma.finish-together.canvas` | `app.foliocliq.finish-together.canvas` | Live review activity |
| `LAPLUMA_*` | `FOLIOCLIQ_*` | Tool and workflow variables |
| `lp-*`, `lapluma-*`, `lapluma_*` | `fc-*`, `foliocliq-*`, `foliocliq_*` | Google Cloud resources, databases, roles |
| Bundle ID `app.aperture.mobile` | `com.foliocliq.app` | App project, signing, store record |
| `LaPluma AppStore Distribution Profile` | `Foliocliq AppStore Distribution Profile` | Apple Developer account |
| `LaPluma Staging` | `Foliocliq Staging` | A new Microsoft Entra enterprise app |
| Gateway addresses written in many files | One value in `BackendHosts.swift` | App |

The app and the backend refuse each other's old values, so both changes merge together. The order for
rebuilding the backend and pointing the app at it is in PEN-lapluma_infra,
`docs/runbooks/wipe-and-redeploy.md`.

Until staging is rebuilt, the app's gateway addresses are stand-ins ending in `.invalid`, and the
TestFlight workflow refuses to upload a build that has one.

## Apple steps, before the next TestFlight upload

Apple treats a new bundle ID as a new app, so these are the owner's, once:

1. In the Apple Developer account, **Identifiers > +**, register the App ID `com.foliocliq.app` with
   *Associated Domains* and *App Attest*.
2. In App Store Connect, **Apps > +**, create **Foliocliq** with that bundle ID and SKU
   `foliocliq-ios-v1`. The LaPluma record can't be renamed to it; remove that one when you no longer
   want its builds.
3. Create a new App Store profile named `Foliocliq AppStore Distribution Profile` for the App ID, and
   replace the `APPLE_PROVISIONING_PROFILE_BASE64` secret in the `internal-testflight` environment.
4. If the `PRODUCT_BUNDLE_IDENTIFIER` variable is set in GitHub, change it to `com.foliocliq.app`.
5. Add testers again. They delete the old app; it doesn't update into the new one.

Simulator builds and the pull request checks need none of this.

## What still has the old name, and why

| Name | Why | When it changes |
|---|---|---|
| `lapluma.ai` (passkeys, privacy, support, production API) | `foliocliq.com` isn't owned yet, and an app must not point at a domain someone else could buy | After the purchase: `python tools/set-backend-hosts.py --domain foliocliq.com` |
| `PEN-lapluma_app`, `PEN-lapluma_infra` | The owner renames the repositories | Step 9 of the same runbook |
| `lp_test_`, `lp_saml_` | Removed sign-in formats, named only where a document or test says they are refused | Never |

## Consequences

Old test installs, sessions, passkeys and database copies stop working. Nobody depends on them.
