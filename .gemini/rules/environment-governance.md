# Rule: Environment Power & Cost Governance Protocol

## Context
Foliocliq Staging Environment runs in GCP (`<gcp-project-id>`) under strict cost governance (ADR-019, <$100/mo).
Cloud SQL PostgreSQL (`<cloud-sql-instance>`) can be paused when idle to reduce the run rate to ~$0.05/day.
Take the real values from the environment (`FOLIOCLIQ_GCP_PROJECT`, `FOLIOCLIQ_CLOUD_SQL_INSTANCE`); never write them into the repository.

## Agent Protocol

### 1. Pre-Execution Gate (Before E2E / Live Cloud Testing):
* **ALWAYS** check the environment status before running tests against live GCP staging:
  ```powershell
  ..\PEN-lapluma_infra\infra\scripts\manage-environment.ps1 -Action status
  ```
* If Cloud SQL state is `STOPPED`:
  * Automatically resume the database:
    ```powershell
    ..\PEN-lapluma_infra\infra\scripts\manage-environment.ps1 -Action resume
    ```
  * Verify readiness before sending API traffic.

### 2. Post-Execution Gate (After E2E / Testing Sessions Conclude):
* When active testing or task phase is complete, **ALWAYS** prompt or pause the environment:
  ```powershell
  ..\PEN-lapluma_infra\infra\scripts\manage-environment.ps1 -Action pause
  ```
* Verify state returns to `STOPPED` and confirm cost savings to the user.

### 3. Tooling Reference:
* Management Script: `PEN-lapluma_infra/infra/scripts/manage-environment.ps1` (`-Action status|pause|resume`)
* GitHub Actions: `PEN-lapluma_infra/.github/workflows/staging-power.yml`
* Runbook: `PEN-lapluma_infra/docs/runbooks/environment-power-and-cost-management.md`
