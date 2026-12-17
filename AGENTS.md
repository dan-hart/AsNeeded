# Repository Guidelines

## Purpose

AsNeeded is an iOS and watchOS SwiftUI app for tracking as-needed medications. Keep repository guidance portable and high-signal so any coding agent can follow it without relying on provider-specific tooling.

## AI Guidance Model

Always load:

- `AGENTS.md`
- `ai-rules/general.md`
- `ai-rules/rule-loading.md`

Then load only the additional guidance triggered by the current task. For UI work, start with [DESIGN.md](DESIGN.md) and follow the [rule-loading index](ai-rules/rule-loading.md).

Current source ownership and behavior are indexed in [docs/README.md](docs/README.md). The canonical business rules and stable IDs live in [BUSINESS_RULES.md](BUSINESS_RULES.md). Past release evidence lives in [the archive](docs/archive/README.md). Keep temporary prompts, plans, and draft specs in the ignored `docs/superpowers/` directory or outside the checkout. Record durable decisions in the relevant maintained docs.

Optional local enhancements such as Codex superpowers are allowed for maintainers, but they are never required for contributors and must never be a dependency for hooks, CI, builds, or tests. Keep machine-local config out of git. Optional reviewed skills live in `skills/`; see `docs/ai/skills.md` for task routing and local adaptations. See `docs/ai/README.md` for the contributor boundary.

## Release Scope

Active development is on 1.3.0. Prioritize maintenance, regression coverage, safety, security, and developer tooling. Preserve the 1.2 workflows and use the [regression baseline](docs/maintenance/release-regression.md) to account for approved beta changes. New features, redesigns, and migrations need explicit maintainer direction.

Effective October 27, 2026, 1.2.0 is in stabilization. No new features, experimental capabilities, broad redesigns, or speculative refactors. Work on reproducible bug fixes, regression coverage, accessibility, clear language, and continuity with the live 1.1.2 experience. Build 309 is the frozen feature baseline. Historical plans do not expand this scope; only an explicit maintainer decision can reopen it. Follow [the stabilization checklist](docs/archive/1.2.0/testing/1.2.0-stabilization.md).

## Synthetic Demo Data

Use the [synthetic demo JSON](docs/maintenance/demo-data/asneeded-synthetic-demo-data.json) to test History, Trends, saved dose warnings, and inventory from a fictional user's perspective. Follow the [import and scenario guide](docs/maintenance/demo-data/README.md) for date ranges and expected results. Import replaces medications and History, so use a disposable simulator or dedicated test installation.

## Build And Verification

- Prefer the optimized scripts:
  - `./scripts/dev-build.sh`
  - `./scripts/test-parallel.sh`
  - `./scripts/prod-build.sh`
- Run the smallest relevant verification before claiming a change works.
- Never leave the repo in a broken state.
- Optional external review tools are fine when available, but they must never be required for contributors or CI.

## High-Signal Project Conventions

- Use tabs, not spaces.
- Use `// MARK:` comments with no blank line after the marker.
- Swift 6 and SwiftUI-first. Prefer `struct` for views and models; mark classes `final` when appropriate.
- Never use force unwraps in app code or tests.
- Use `Image(systemSymbol:)` from SFSafeSymbols except in watchOS targets.
- Use `.accent` for interactive color treatment.
- Use `.customFont()` for app text and add `@Environment(\.fontFamily)` in views that render text.
- Use `.customNavigationTitle(...)` for navigation titles.
- Use `.noTruncate()` for critical medication names.
- Check `AsNeeded/Views/Components/` before creating new reusable UI patterns.
- Use strongly typed keys from `UserDefaultsKeys.swift` for `@AppStorage` and `UserDefaults`.

## Safety Rules

- Never commit secrets, tokens, private keys, or personal data.
- Treat `AsNeeded/Services/Persistence/`, `UserDefaultsKeys.swift`, and `Info.plist` as high-scrutiny areas.
- Read `ai-rules/storage-safety.md` before touching storage paths, persistence, migrations, or settings keys.
- Do not use destructive git commands like `git reset --hard` or `git checkout --` unless explicitly requested.
- Do not assume AI tooling is available on another contributor's machine unless the repo explicitly provides it as optional documentation.
