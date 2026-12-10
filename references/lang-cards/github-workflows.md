# GitHub Workflows Audit Card (`.github/workflows/*.yml`, `*.yaml`)

> High-precision defect checklist only. Ignore YAML formatting, step naming, and cosmetic preferences.

## Expression / Shell Injection in `run:`
- Flag `${{ ... }}` interpolation inside `run:` scripts for any attacker-controlled context: `github.event.pull_request.title`, `pull_request.body`, `head.ref`, `head.label`, `comment.body`, `issue.title`, `issue.body`, `commits[*].message`, `inputs.*` (dispatch), or `steps.*.outputs.*` derived from PR data.
- Require passing untrusted values via step `env:` (`VAR: ${{ ... }}`) and referencing `"$VAR"` safely quoted in shell.

## `pull_request_target` Privilege Escalation
- Flag `on: pull_request_target` workflows that run `actions/checkout` with `ref: ${{ github.event.pull_request.head.sha }}` or `head.ref` and subsequently execute build scripts, package installs (`npm ci`, `pip install`), linters, or tests — grants fork code access to repo secrets and write `GITHUB_TOKEN`.
- Also flag `workflow_run` downloading artifacts from untrusted PR runs and executing scripts or interpolating artifact filenames/contents into shell.

## `GITHUB_TOKEN` Permissions & Secrets
- Flag `permissions: write-all` or omitted `permissions:` block when defaults are not `read-all`/restricted (violates least privilege).
- Flag secrets echoed to stdout/logs, written to uploaded artifacts, or exposed to PR-triggered jobs from forks.

## CI Gate Coverage & Reliability
- Flag misaligned `paths:` / `paths-ignore:` or branch filters that skip CI checks for critical code, migrations, or workflow edits themselves.
- Flag jobs missing `timeout-minutes` (default 360 min hang burns runner quota) or missing `concurrency:` on PR workflows where stale runs race/waste compute.
- Flag third-party `uses:` actions pinned to mutable branches (`@main`, `@master`) instead of a commit SHA or vetted version tag.
