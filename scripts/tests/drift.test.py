"""Verify Drift freshness behavior and business rule traceability."""
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest


@unittest.skipUnless(shutil.which("drift"), "Drift is optional locally; the dedicated CI job installs it")
class DriftFreshnessTests(unittest.TestCase):
	def test_source_change_requires_document_review_without_refreshing_lock(self):
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			(root / "rules.md").write_text("# Recording rule\n\nUse the recorded timestamp.\n")
			source = root / "DoseRule.swift"
			source.write_text("struct DoseRule { let usesRecordedTime = true }\n")
			subprocess.run(["drift", "link", "rules.md", "DoseRule.swift"], cwd=root, check=True, capture_output=True)
			lock = (root / "drift.lock").read_bytes()
			fresh = subprocess.run(["drift", "check", "--format", "json"], cwd=root, capture_output=True, text=True)
			self.assertEqual(fresh.returncode, 0, fresh.stderr)
			self.assertEqual(json.loads(fresh.stdout)["summary"]["docs_fresh"], 1)
			source.write_text("struct DoseRule { let usesRecordedTime = false }\n")
			stale = subprocess.run(["drift", "check", "--format", "json"], cwd=root, capture_output=True, text=True)
			self.assertEqual(stale.returncode, 1, stale.stderr)
			self.assertEqual(json.loads(stale.stdout)["summary"]["docs_stale"], 1)
			self.assertEqual((root / "drift.lock").read_bytes(), lock)

	def test_every_business_rule_has_bound_implementation_and_regression_evidence(self):
		root = Path(__file__).resolve().parents[2]
		rules_file = "BUSINESS_RULES.md"
		document = (root / rules_file).read_text()
		rule_ids = re.findall(r"^\*\*([A-Z]+-\d+) —", document, re.MULTILINE)
		rows = re.findall(r"^\| \[([A-Z]+-\d+)\]\(#([a-z]+-\d+)\) \| ([^|]+) \| ([^|]+) \|$", document, re.MULTILINE)
		self.assertTrue(rule_ids, "No business rules found")
		self.assertIn("DOSE-008", rule_ids, "Quick Log must remain a protected recording path")
		self.assertCountEqual([rule for rule, *_ in rows], rule_ids)
		self.assertEqual(len(rule_ids), len(set(rule_ids)), "Duplicate business rule ID")

		status = subprocess.run(["drift", "status", "--format", "json"], cwd=root, check=True, capture_output=True, text=True)
		bindings = {entry["doc"]: set(entry["files"]) for entry in json.loads(status.stdout)}
		anchors = bindings.get(rules_file, set())
		for rule, fragment, implementation, evidence in rows:
			with self.subTest(rule=rule):
				self.assertEqual(fragment, rule.lower())
				self.assertIn(f'<a id="{fragment}"></a>', document)
				for column, cell in (("implementation", implementation), ("regression evidence", evidence)):
					paths = {path.removeprefix("<").removesuffix(">") for path in re.findall(r"\]\(([^)#]+)\)", cell)}
					self.assertTrue(paths, f"{rule} has no {column} links")
					unbound = paths - anchors
					self.assertFalse(unbound, f"{rule} {column} missing Drift bindings: {', '.join(sorted(unbound))}")


class LogDoseWarningWiringTests(unittest.TestCase):
	def test_submit_disables_entire_draft_guidance_path_before_persistence(self):
		root = Path(__file__).resolve().parents[2]
		view = (root / "AsNeeded/Features/Medication/LogDoseView.swift").read_text()
		self.assertIn("let doseAssessment = draft.assessmentWhileEditing(assessment)", view)
		self.assertIn("if let doseAssessment, !demoMode.isEnabled", view)
		self.assertRegex(view, r"draft\.isLogging = true[\s\S]*?await onLog")
		self.assertRegex(view, r"if success \{[\s\S]*?dismiss\(\)[\s\S]*?\} else \{[\s\S]*?draft\.isLogging = false")


class DosePickerWiringTests(unittest.TestCase):
	def test_scrollable_picker_uses_nonexclusive_dose_press(self):
		root = Path(__file__).resolve().parents[2]
		picker = (root / "AsNeeded/Views/Components/LogDosePickerSheet.swift").read_text()
		self.assertIn("ScrollView {", picker)
		self.assertIn(".demoMedicationSearch(query: $query)", picker)
		self.assertIn(".presentationContentInteraction(.scrolls)", picker)
		self.assertIn(".modifier(QuickLogActions(", picker)
		self.assertNotIn("DragGesture(minimumDistance: 0)", picker)
		actions = (root / "AsNeeded/Views/Components/QuickLogActions.swift").read_text()
		self.assertIn(".gesture(QuickLogHoldGesture", actions)
		self.assertIn("Recognizer: UILongPressGestureRecognizer", actions)
		self.assertIn("recognizer.allowableMovement = 10", actions)
		self.assertNotIn("DragGesture(minimumDistance: 0)", actions)

	def test_dose_buttons_use_the_tested_default_step_directions(self):
		root = Path(__file__).resolve().parents[2]
		source = (root / "AsNeeded/Features/Medication/LogDoseView.swift").read_text()
		self.assertIn('label: "Decrease dose amount", direction: .decrease)', source)
		self.assertIn('label: "Increase dose amount", direction: .increase)', source)
		self.assertEqual(source.count("draft.steppedAmount(in: direction,"), 2)

	def test_legacy_dose_steps_seed_before_ui_and_editor_is_reachable(self):
		root = Path(__file__).resolve().parents[2]
		coordinator = (root / "AsNeeded/Services/MigrationCoordinator.swift").read_text()
		startup = coordinator.split("try await MedicationDoseLimitMigration()", 1)[1].split("isComplete = true", 1)[0]
		self.assertIn("DoseStepPreferences.seedLegacySteps", startup)
		log = (root / "AsNeeded/Features/Medication/LogDoseView.swift").read_text()
		self.assertIn("doseStepControls", log)
		self.assertIn(".sheet(isPresented: $showingDoseStepEditor)", log)
		edit = (root / "AsNeeded/Features/Medication/MedicationEditView.swift").read_text()
		self.assertIn(".sheet(isPresented: $showingDoseStepEditor)", edit)
		self.assertLess(edit.index("guard await onSave(updated, viewModel.label) else { return false }"), edit.index("doseSteps.setOverride"))

	def test_floating_dose_picker_keeps_the_shared_app_accent(self):
		root = Path(__file__).resolve().parents[2]
		button = (root / "AsNeeded/Views/Components/FloatingLogDoseButton.swift").read_text()
		self.assertIn("Color.accent.filledButtonColors(for: colorScheme, contrast: contrast)", button)
		self.assertIn(".background(palette.background, in: Capsule())", button)
		features = root / "AsNeeded/Features/Medication"
		history = (features / "MedicationHistoryView.swift").read_text()
		wiring = history.split("private var primaryLogDoseButton:", 1)[1].split("private var historyMedicationMenu:", 1)[0]
		self.assertIn("FloatingLogDoseButton(", wiring)
		self.assertIn("showLogDosePicker = true", wiring)
		self.assertNotIn("tint:", wiring)
		self.assertNotIn("displayColor", wiring)
		self.assertNotIn("FloatingLogDoseButton(", (features / "MedicationTrendsView.swift").read_text())

	def test_floating_log_dose_only_opens_picker_on_medication_and_history(self):
		app = Path(__file__).resolve().parents[2] / "AsNeeded"
		button = (app / "Views/Components/FloatingLogDoseButton.swift").read_text()
		self.assertIn("Button(action: choose)", button)
		self.assertIn("onChoose()", button)
		self.assertIn('accessibilityHint("Choose a medication to record a dose")', button)
		for forbidden in ("gesture(", "LongPress", "doseLogPressGesture", "doseLogHoldRing",
			"QuickLog", "quickLog", "accessibilityAction", "ANMedicationConcept"):
			self.assertNotIn(forbidden, button)
		for filename in ("MedicationListView.swift", "MedicationHistoryView.swift"):
			with self.subTest(surface=filename):
				source = (app / "Features/Medication" / filename).read_text()
				self.assertIn("FloatingLogDoseButton(scrollState: floatingLogDoseScroll", source)
				self.assertIn("onChoose: openLogDosePicker", source)
				open_picker = source.split("private func openLogDosePicker() {", 1)[1].split("\n\t}", 1)[0]
				self.assertIn("showLogDosePicker = true", open_picker)
				self.assertNotIn("quickLog", open_picker)
				self.assertNotIn("floatingQuickLogMedication", source)
		tip = (app / "Services/AppTips.swift").read_text().split("struct HistoryFilterTip", 1)[0]
		self.assertNotIn("Hold to log", tip)

	def test_medication_tab_keeps_its_floating_dose_picker(self):
		features = Path(__file__).resolve().parents[2] / "AsNeeded/Features/Medication"
		medication = (features / "MedicationListView.swift").read_text()
		self.assertRegex(medication, r"\.overlay\(alignment: \.bottomTrailing\)\s*\{\s*if showsFloatingLogDose\s*\{\s*primaryLogDoseButton")
		self.assertRegex(medication, r"\.safeAreaInset\(edge: \.bottom, spacing: 0\)\s*\{\s*if showsFloatingLogDose")
		self.assertIn("!viewModel.isLoading && viewModel.editMode == .inactive && !loggableMedications.isEmpty", medication)
		self.assertIn(".collapsesFloatingLogDose(floatingLogDoseScroll)", medication)
		self.assertIn("LogDosePickerSheet(medications: loggableMedications", medication)

	def test_card_tap_reviews_and_hold_uses_its_own_saved_dose(self):
		root = Path(__file__).resolve().parents[2]
		row = (root / "AsNeeded/Views/Components/MedicationRowComponent.swift").read_text()
		self.assertIn("Button(action: onLogTapped)", row)
		self.assertNotIn("doseLogPressGesture", row)
		self.assertIn(".modifier(QuickLogActions(", row)
		self.assertIn("onSelect: onLogTapped, onQuickLog: onQuickLog", row)
		source = (root / "AsNeeded/Features/Medication/MedicationListView.swift").read_text()
		action = source.split("onLogTapped:", 1)[1].split("onOpen:", 1)[0]
		self.assertIn("viewModel.logMedication = med", action)
		self.assertNotIn("showLogDosePicker", action)
		self.assertNotIn("quickLog(", action)
		card = source.split("MedicationRowComponent(", 1)[1].split("onAppearanceChanged:", 1)[0]
		self.assertIn("onQuickLog: viewModel.quickLogAction(forCard: med)", card)
		self.assertIn("quickLogError = true", card)

	def test_quick_log_hold_and_accessibility_both_dispatch(self):
		components = Path(__file__).resolve().parents[2] / "AsNeeded/Views/Components"
		actions = (components / "QuickLogActions.swift").read_text()
		self.assertIn("onHold: quickLog", actions)
		self.assertIn("recognizer.minimumPressDuration = DoseLogPressState.holdDuration", actions)
		self.assertIn("handleUIGestureRecognizerAction", actions)
		self.assertIn("if recognizer.state == .began { recognizer.completeHold() }", actions)
		self.assertLess(actions.index("pendingHold = nil"), actions.index("action?()"))
		self.assertIn("pendingHold = onHold", actions)
		self.assertIn("try await clock.sleep(until: deadline)", actions)
		self.assertIn("override func touchesCancelled", actions)
		self.assertIn('Button("Quick log default dose", action: quickLog)', actions)
		self.assertIn("await onQuickLog()", actions)

	def test_quick_log_feedback_is_tied_to_success_not_touch(self):
		app = Path(__file__).resolve().parents[2] / "AsNeeded"
		model = (app / "Features/Medication/ViewModels/MedicationListViewModel.swift").read_text()
		quick_log = model.split("func quickLog(medication displayedMedication:", 1)[1].split("func undoLastQuickLog", 1)[0]
		success = quick_log.split("if updateSuccess, eventSuccess {", 1)[1].split("} else {", 1)[0]
		self.assertIn("onQuickLogSaved()", success)
		for component in ("QuickLogActions.swift", "DoseLogPressGestureModifier.swift"):
			gesture = (app / "Views/Components" / component).read_text()
			self.assertNotIn("heavyImpact()", gesture)

	def test_history_picker_keeps_quick_log_on_medication_rows(self):
		app = Path(__file__).resolve().parents[2] / "AsNeeded"
		history = (app / "Features/Medication/MedicationHistoryView.swift").read_text()
		picker = (app / "Views/Components/LogDosePickerSheet.swift").read_text()
		self.assertIn("onQuickLog: quickLogAction(for: medication)", picker)
		self.assertIn("await onQuickLog(medication)", picker)
		self.assertIn("await quickLogCoordinator.quickLog(medication: medication)", history)


class HistoryReflectionWiringTests(unittest.TestCase):
	def test_reflection_is_a_discoverable_leading_swipe_and_not_a_setting_change(self):
		root = Path(__file__).resolve().parents[2]
		features = root / "AsNeeded/Features/Medication"
		source = (features / "MedicationHistoryView.swift").read_text()
		row = source.split("private func historyRow(", 1)[1].split("private func reflectionBadge(", 1)[0]
		self.assertRegex(row, r'if reflectionsEnabled \{\s*Label\("Swipe to reflect"')
		self.assertRegex(row, r"\.swipeActions\(edge: \.leading, allowsFullSwipe: true\) \{\s*if reflectionsEnabled \{\s*Button")
		swipe = row.split(".swipeActions(edge: .leading,", 1)[1].split(".swipeActions(edge: .trailing)", 1)[0]
		self.assertIn("requestReflection(for: event)", swipe)
		self.assertNotIn("await ", swipe)
		# SwiftUI exposes the native swipe action to accessibility. Do not add it twice.
		self.assertIn("Label(reflectionAction, systemSymbol: .heartTextSquare)", swipe)
		self.assertNotIn("Button(reflectionAction)", row)
		self.assertNotIn("Turn off", row)
		self.assertNotIn("reflectionPreferences.setEnabled", source)
		self.assertIn('Toggle("Dose reflections"', (features / "MedicationDetailView.swift").read_text())
		strings = json.loads((root / "AsNeeded/Localizable.xcstrings").read_text())["strings"]
		self.assertEqual(set(strings["Swipe to reflect"]["localizations"]), set(strings["Reflect"]["localizations"]))


class TrendsPortfolioWiringTests(unittest.TestCase):
	def test_all_medications_defaults_to_insights_and_shares_date_range_with_chart(self):
		root = Path(__file__).resolve().parents[2]
		trends = (root / "AsNeeded/Features/Medication/MedicationTrendsView.swift").read_text()
		self.assertRegex(trends, r"@State private var portfolioScope: UUID\?\s*@State private var portfolioDisplay: PortfolioTrendsView.Display = \.insights")
		self.assertIn('Button("All medications") { portfolioScope = nil }', trends)
		self.assertIn('Text("Insights").tag(PortfolioTrendsView.Display.insights)', trends)
		self.assertIn('Text("Chart").tag(PortfolioTrendsView.Display.chart)', trends)
		self.assertIn('viewModel.portfolio(in: selectedRange, scope: scopedMedication?.id)', trends)
		self.assertIn('range: selectedRange, display: portfolioDisplay', trends)
		self.assertIn('MedicationDateRangeSheet(initialRange: selectedRange', trends)
		self.assertNotIn('FloatingLogDoseButton', trends)

	def test_sparse_trends_keep_chart_without_claiming_a_pattern(self):
		root = Path(__file__).resolve().parents[2]
		trends = (root / "AsNeeded/Features/Medication/PortfolioTrendsView.swift").read_text()
		self.assertRegex(trends, r"if display == \.chart \|\| comparable\.isEmpty \{\s*chart\s*\}")
		self.assertIn('No clear frequency trends yet', trends)
		self.assertIn('Based on what you logged. Unlogged doses aren’t counted.', trends)
		self.assertIn('guard input.display == .insights, !input.demo else { return }', trends)
		self.assertIn('PortfolioHighlightPicker.choose(from: input.candidates)', trends)
		self.assertIn('guard !Task.isCancelled else { return }', trends)

	def test_usage_widget_handles_no_logs_and_does_not_use_model(self):
		root = Path(__file__).resolve().parents[2]
		widget = (root / "AsNeededWidget/WidgetExperienceViews.swift").read_text()
		self.assertRegex(widget, r'if usage\.count == 0 \{\s*Text\("No doses logged"\)')
		self.assertIn('usage.loggedDays', widget)
		self.assertIn('usage.days.count', widget)
		self.assertIn('if family != .systemSmall, !typeSize.isAccessibilitySize', widget)
		self.assertNotIn('import FoundationModels', widget)


class DisplayPrecisionPolicyTests(unittest.TestCase):
	"""Catch new ad hoc floating-point formats on every app surface.

	This is a source guard, not Swift type checking. Unit tests verify rounding,
	locales, plural phrases, and preservation of exact editable inputs.
	"""

	float_format = re.compile(r'%\.[2-9]\d*[fge]|%\.1\d+[fge]|%[fge]')
	fraction_length = re.compile(r'\.fractionLength\(\s*(?:(?:\d+)\s*\.\.\.\s*)?(\d+)')
	unbounded_number = re.compile(r'(?:\.formatted\(\s*|format:\s*)\.(?:number|percent)\s*[,)]')
	significant_digits = re.compile(r'\.significantDigits\(')

	# Diagnostic-only outputs, and the exact number input round-trip.
	diagnostic_files = {
		"AsNeeded/Services/Persistence/DataStore.swift",
		"AsNeeded/Extensions/DHLogger+Privacy.swift",
	}
	plural_renderers = {
		"AsNeeded/Services/FriendlyDoseConversionService.swift",
		"AsNeeded/Extensions/ANUnitConcept+Localization.swift",
		"WristAsNeeded Watch App/WatchMedication.swift",
	}
	exact_input = "AsNeeded/Features/Medication/DoseAmountInput.swift"

	def violations(self, relative, content):
		for match in self.fraction_length.finditer(content):
			if int(match.group(1)) > 1:
				yield match.start(), "fractionLength greater than one"
		for match in self.unbounded_number.finditer(content):
			# Both values are integers in the common-fraction label.
			line = content[content.rfind("\n", 0, match.start()) + 1:content.find("\n", match.start())]
			if relative in self.plural_renderers and re.search(r'(?:numerator|denominator|whole)\.formatted', line):
				continue
			yield match.start(), "unbounded explicit number format"
		for match in self.significant_digits.finditer(content):
			if relative != self.exact_input:
				yield match.start(), "significant-digits display format"
		for match in self.float_format.finditer(content):
			if relative in self.diagnostic_files or (relative in self.plural_renderers and match.group() == "%.15g"):
				continue
			yield match.start(), "unbounded or multi-decimal floating-point format"

	def test_all_app_targets_use_the_shared_display_precision(self):
		root = Path(__file__).resolve().parents[2]
		failures = []
		for target in ("AsNeeded", "AsNeededWidget", "WristAsNeeded Watch App"):
			for path in sorted((root / target).rglob("*.swift")):
				relative = path.relative_to(root).as_posix()
				content = path.read_text()
				for offset, reason in self.violations(relative, content):
					failures.append(f"{relative}:{content.count(chr(10), 0, offset) + 1}: {reason}")
		self.assertEqual(failures, [], "Use formattedAmount or the locale-aware unit formatter for display")

	def test_source_guard_rejects_known_bypasses_and_allows_editing(self):
		source = (
			"value.formatted(.number)\n"
			"value.formatted(.number.precision(\n.fractionLength(0...3)))\n"
			'String(format: "%.17g", value)\n'
			"value.formatted(.number.precision(.significantDigits(1...6)))"
		)
		self.assertEqual(len(list(self.violations("AsNeededWidget/Example.swift", source))), 4)
		self.assertEqual(list(self.violations("AsNeeded/Example.swift", "amount.formattedAmount")), [])
		self.assertEqual(list(self.violations(self.exact_input, ".precision(.significantDigits(1...17))")), [])


if __name__ == "__main__":
	unittest.main()
