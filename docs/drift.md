# Documentation freshness with Drift

Drift flags changes to source/test files linked from a maintained document. It prompts review; it does not execute a Markdown business rule or prove that code satisfies prose. Keep behavioral tests as the semantic check. See [the business-rule map](../BUSINESS_RULES.md) and [architecture](architecture.md).

## Required human review

A stale Drift binding or a proposed change to a business rule, its bindings, or the checks that enforce them requires an explicit, recorded decision from a human maintainer before it lands on the target branch. A pull request is one way to record that decision, not a requirement of the Drift policy. A green check after refreshing or removing a binding does not count as approval.

1. Share the current diff or identify its exact scope for review. List the affected rule IDs or documents, explain what changed and whether it is intentional, and include regression evidence.
2. A human maintainer reviews that scope and records **Approve** or **Request changes** in the PR, or in a task or chat tied to the reviewed change. For a direct push, the record must explicitly authorize landing that scope on the named target branch. Approval can cover a refreshed binding for unchanged behavior or an intentional rule change with updated documentation and regression evidence.
3. Run the same applicable Drift and regression checks for either path. Keep the change out of the target branch while approval is pending or changes are requested. Request fresh approval if relevant code, rules, tests, or the lock change outside the approved scope. Automated reviews, CI results, and unrecorded decisions do not substitute for human approval.

Do not bypass branch protection or required checks. Where GitHub requires a PR, follow that requirement and use the base branch’s [CODEOWNERS](../.github/CODEOWNERS) and applicable required review and Drift checks. GitHub does not let PR authors approve their own PRs.

## Local workflow

The repository uses Drift **v0.10.1**. Local installation is optional; CI runs the pinned checker without depending on an agent runtime. To install on macOS, use the official Homebrew package (`brew install fiberplane/tap/drift`) and check `drift --version`. If it installs a different version, consult that version's documentation before rewriting the lock format.

```bash
drift status
drift check
drift refs AsNeeded/Services/MedicationDoseGuidanceService.swift
```

When an anchored file changes, review the affected rule and its tests. Update the document if behavior changed. If the document remains accurate, explicitly review the change before refreshing that document's signatures:

```bash
drift link BUSINESS_RULES.md --doc-is-still-accurate
```

Review `drift.lock` before committing. Never auto-refresh it in hooks/CI or merely to silence a stale warning. When adding or changing a business rule, list its implementation and regression evidence in the traceability table. Add a binding for each file in that row:

```bash
drift link BUSINESS_RULES.md AsNeeded/Services/MedicationDoseGuidanceService.swift
```

## Quick Log regression checks

[DOSE-008](../BUSINESS_RULES.md#dose-008) protects medication-specific Quick Log and keeps the shared floating control picker-only. Run `./scripts/test-parallel.sh QAQuickLogRegressionTests` to exercise the card action, confirmation, stock and Undo. The [wiring checks](../scripts/tests/drift.test.py) also verify that only medication-specific controls use the gesture and that both floating buttons open the picker without a save action. Test a tap, a hold past the threshold without lifting, and a swipe on the [simulator](maintenance/release-regression.md) when changing gesture handling.

The [Build](../.github/workflows/build.yml) and [Drift](../.github/workflows/drift.yml) workflows run on pushes and pull requests to `task/1.4.0`. Review changes to their branch filters alongside the rule and its tests.

## Trends and widget regression checks

[DATE-001](../BUSINESS_RULES.md#date-001) covers default All medications Insights, shared dates with Chart, and the sparse-data chart fallback. Behavioral tests check equal complete-day windows, clustered logs, and time-of-day bins. [WIDGET-002](../BUSINESS_RULES.md#widget-002) protects logged-day counts, a clear empty state, and widget scope and privacy. The source guards verify wiring; the unit tests and simulator cover the actual behavior.

## Scope and verification

The maintained anchors cover business rules, architecture, the checker workflow, and the read-only doctor documentation. Business rule anchors include code, regression tests, upgrade fixtures, and supported localization catalogs. Use `drift status` to see the current bindings. The main strings catalog exceeds the pinned version’s file size limit and compiled resource tests verify representative strings and locale bundles. Use whole-file anchors for Swift. A formatting-only change may still trigger review.

The CI workflow pins the setup action and binary version. The action verifies the release archive checksum. [The Drift tests](../scripts/tests/drift.test.py) check that every rule has a table row and that the implementation and regression references in each row have bindings. The same check scans the iOS, widget, and watch Swift sources for common decimal-formatting bypasses of DISPLAY-001. It is a source guard, not a substitute for runtime formatter tests. The Log Dose picker guard checks that medication rows use the movement-limited hold recognizer in a scrolling sheet; verify gesture interaction on a simulator or device. A separate guard checks that Medication and History keep the adaptive app-accent floating picker, Trends omits it, and Medication cards still open review on tap and use their own saved dose on hold. The tests also verify that editing a linked Swift fixture makes its document stale without refreshing the lock. Run it directly when Drift is available:

```bash
python3 scripts/tests/drift.test.py
```

Missing local Drift skips this optional tool-specific regression; the CI Drift job installs the pinned tool and runs the regression plus `drift check`. Unit tests still run separately in the Build workflow. The [History reflection rule](../BUSINESS_RULES.md#history-001) binds the shared editor and regression tests for reflection-only saves, atomic edits, and conflicts. The [Medication tab warning rule](../BUSINESS_RULES.md#guidance-003) binds the list and review views, the dose guidance and summary, and the unit tests for the reasons shown and when they clear.

Official source: [Fiberplane Drift](https://github.com/fiberplane/drift). This repo uses its verified v0.10.1 behavior rather than assuming the latest upstream lock syntax.
