# Release Verification

Load for versions, signing, archives, TestFlight, or App Store submissions.

Use the `asc` CLI whenever it supports the required App Store Connect operation. Check its current help/capabilities before falling back to a browser; browser access is a last resort for unsupported operations. This preference does not authorize expiring builds, changing access, or publishing beyond the user's approved scope.

1. Resolve the intended app/team and authorized destination. TestFlight testing does not authorize a public App Store release, new testers, or unrelated account changes.
2. Verify the exact source/dependency revisions and app/widget/watch versions. Use a build number above both processed and in-flight uploads. Keep one coherent marketing/build version across shipping targets.
3. Run focused behavior tests and the relevant broader checks. Inspect result bundles when a formatter hides failures. Separate unchanged fixture/test-runner failures from feature failures using evidence; do not declare the entire suite green or remove assertions to pass a release.
4. Use available official build/signing tooling; optional CLI skills are convenience, not contributor requirements. Prefer existing valid signing identities. Match profiles to the actual certificate and bundle IDs; API filters may return prefix matches, so validate exact identifiers before creating resources.
5. Preserve existing signing assets. Create successor profiles without revoking unrelated resources. Handle any required protected Keychain/authentication step through the user. Keep secrets and artifacts outside the repo.
6. Inspect the exported artifact's bundle/version/profile metadata. Provide specific What to Test instructions for upgrades, repeated launches, backup/import, units/limits, permissions, notification privacy/delivery, and watch behavior as applicable.
7. Upload only to the authorized app/audience. Verify processing state and actual group/review status. Report internal availability and pending external beta review separately. Keep physical-device upgrade/delivery checks explicit before public release.

Use the installed release tooling's current help. Do not embed account credentials, tester contact lists, or machine-specific provisioning paths in repo instructions.

For local AsNeeded exports, prefer the optional `scripts/export-testflight.sh` when its project-specific local signing options are configured. It pins the intended identity/profiles and avoids unrelated temporary signing keychains. `ASNEEDED_EXPORT_OPTIONS` supports other hosts; keep those local files outside Git. See [the verified repair](../docs/archive/1.2.0/testing/2026-10-27-signing-repair.md).

## What to Test for every TestFlight build

Use the [approved 1.4 notes](../docs/maintenance/testflight-1.4-changes.md#what-to-test) as the style example for every release. For Dan’s builds, draft each new or revised bullet with Danvoice (`-c generic --tone friendly`). If unavailable, disclose that and use the plain-language fallback. Contributors and CI do not need Danvoice.

Write for someone who has never built an app. Use short, friendly sentences and the names people see on screen. Explain what changed, what to try and what they should see. Leave out engineering terms and internal details. Keep approved wording within each release cycle and add one bullet per new user-facing change. Check every claim against the build before posting.

## TestFlight 1.4 What to Test

For every 1.4 TestFlight upload, use the [cumulative What to Test notes](../docs/maintenance/testflight-1.4-changes.md#what-to-test). Append one short, high-level bullet per new tester-facing change in the same commit as the change. Preserve the approved introduction, existing bullets and sign-off. Revise or remove bullets for superseded or reverted behavior. Keep detailed test steps in the separate Tester checks section.

Compare the archive revision against `1.3.0` and the previous TestFlight source revision to catch omissions or unshipped features. Run the [notes helper](../scripts/testflight-notes.py) with the exact build number and source revision from the verified artifact and release receipt. It renders the committed wording as plain text without rewriting it. Review the result before posting. Never upload a working-tree draft.

```sh
python3 scripts/testflight-notes.py --build "$BUILD_NUMBER" --ref "$ARCHIVE_REVISION" \
  --output-dir "$PRIVATE_NOTES_DIR"
```

Once the upload is processed, resolve the exact As Needed iOS build ID and create or update its `en-US` What to Test notes via `asc builds test-notes`. Read them back and compare them to the reviewed file before deliberately distributing or notifying testers. Keep the exact transmitted copy, build ID, and source revision with the local release receipt. A TestFlight upload does not authorize App Store changes or new audiences. This helper is local only and is not a contributor or CI dependency.

For the 1.4 label scanner, verify that the main iOS app explains camera access and that the widget and Watch do not request it. Test the camera on supported hardware with a fictional printed label. Verify denial, manual entry, field-by-field review, cancellation, save and relaunch. Simulator recognition of a generated still cannot verify live capture.

## Local release handoff

Start from a fresh checkout of the reviewed commit. Set and commit the intended marketing version and build number for iPhone, widget, and Watch. Confirm the next unused build number in App Store Connect before preparing an artifact intended for upload. The handoff uses the checked-in Swift package lock for both tests and archive.

Use macOS, the project's Xcode and compatible iOS simulator, and Python 3.9 or later. Keep ignored files out of the Xcode source roots. Set only the RevenueCat public SDK key in the ignored `Config/Secrets.xcconfig` and verify it with `./scripts/verify-release-key.sh --local`. Install the valid development signing assets needed to archive, and the existing Apple Distribution identity and App Store profiles for all three exact bundle identifiers. Each profile must allow the capabilities of its signed target. Keep the signing options outside Git. Use the project's existing `ExportOptions.plist` or point `ASNEEDED_EXPORT_OPTIONS` at your own local file. Set the method to `app-store-connect`, use local export (`destination=export` or omit it), and set `manageAppVersionAndBuildNumber=false`. Pin the intended team, distribution certificate, and three profiles when using manual signing. See the [historical signing repair](../docs/archive/1.2.0/testing/2026-10-27-signing-repair.md) for the project-specific setup.

From the repository root, supply the intended version, build, team, and a new output directory outside the checkout. This runs the simulator suite serially with RevenueCat disabled, then archives with the configured public SDK key, exports locally and verifies both products. It uses the existing `asc` export helper when available and Xcode export otherwise. It selects an installed iOS simulator unless you provide a concrete iOS Simulator destination through `TEST_DESTINATION`.

```bash
python3 scripts/release-handoff.py prepare \
  --version "$RELEASE_VERSION" --build "$RELEASE_BUILD" --team-id "$APPLE_TEAM_ID" \
  --output /path/to/new-private-release-directory
```

Review `release-receipt.json` in the private output directory. It records the Git revision, Xcode build, `Package.resolved` digest, checked-out dependency revisions, test counts and result-bundle digest, per-target versions, archive tree digest, and IPA SHA-256. A tree digest covers sorted relative paths, entry modes, file contents, and symlink targets. Keep the `.xcresult` and local logs with the artifacts as private release evidence. A failed step stops the handoff without a receipt. Review the corresponding private log, resolve the first failure, and retry with a new output directory. For codesign trust errors, check the selected team, profile expiry, and access to the configured identity. Complete protected dialogs locally. Preserve existing signing assets.

For already-built artifacts, use the same inspection without running tests or archiving:

```bash
python3 scripts/release-handoff.py audit \
  --archive /path/to/AsNeeded.xcarchive --ipa /path/to/AsNeeded.ipa \
  --version "$RELEASE_VERSION" --build "$RELEASE_BUILD" --team-id "$APPLE_TEAM_ID" \
  --verify-signatures
```

Without `--verify-signatures`, `audit` checks the artifact metadata and reads signed entitlements and embedded profiles. A receipt requires Apple-backed signing for the expected team and targets, Apple Distribution signing for the IPA, and a trusted Apple provisioning profile matching each signing certificate. App Store Connect processing, tester group availability, and physical-device validation are separate release gates.

### TestFlight crash review

Keep the verified archive, IPA, receipt and debug symbols together in private release storage. Before promoting a beta, review its observation window and check the exact processed build:

```bash
python3 scripts/release-handoff.py crash-review \
  --release-directory /path/to/private-release-directory \
  --version "$RELEASE_VERSION" --build "$RELEASE_BUILD"
```

The check verifies the artifact digests from the receipt and matches the debug symbol UUIDs to the iPhone, widget and Watch executables in both the archive and IPA. It queries TestFlight crash submissions and aggregate crash and session counts for the exact build. The output contains counts and omits tester details. Use the receipt from the artifact actually uploaded. Allow for delayed or incomplete reports when interpreting a zero count. Repeat the check before promotion. See [Apple's build metrics guide](https://developer.apple.com/help/app-store-connect/test-a-beta-version/view-build-status-and-metrics).

Crash submissions, recorded crashes and zero reported sessions stop the automated gate for review. Use `asc testflight crashes list --app "$APP_ID" --build-id "$BUILD_ID" --paginate` and `asc testflight crashes log --submission-id "$SUBMISSION_ID"` in a private workspace. Reproduce crashes in launch, logging, import or notification handling, add a regression, and verify the fix in a subsequent beta. Record any maintainer decision about other reports with the release evidence. Keep raw feedback, reports and symbols outside Git.

### Replacing a beta

If an artifact fails local checks, fix the source or signing configuration and rerun the handoff. If a build was already uploaded, check its current processing and group state, select a higher unused build number, and prepare the successor from the reviewed commit. Confirm the successor in the intended TestFlight group after authorized upload and assignment. Keep the existing build available until that confirmation unless the maintainer separately authorizes changing its availability. For an upgrade issue, rehearse the replacement in place with synthetic data and preserve a backup before asking testers to upgrade. Record the affected build, successor receipt, processing and group status, and any pending external beta review separately.
