import Foundation

struct MedicationSafetyProfile: Codable, Equatable, Sendable {
	static let defaultDuplicateDoseWindowMinutes = 30
	static let defaultRefillLeadDays = 5
	static let empty = MedicationSafetyProfile()

	var minimumHoursBetweenDoses: Double?
	// Retained for old backups and rollback. It is not a label direction or an active warning.
	var cautionHoursBetweenDoses: Double?
	// Optional upper end transcribed from the label; never drives eligibility or notifications.
	var labelIntervalUpperHours: Double?
	var maxDailyAmount: Double?
	var duplicateDoseWindowMinutes: Int
	var lowStockThreshold: Double?
	var refillLeadDays: Int

	init(
		minimumHoursBetweenDoses: Double? = nil,
		cautionHoursBetweenDoses: Double? = nil,
		labelIntervalUpperHours: Double? = nil,
		maxDailyAmount: Double? = nil,
		duplicateDoseWindowMinutes: Int = MedicationSafetyProfile.defaultDuplicateDoseWindowMinutes,
		lowStockThreshold: Double? = nil,
		refillLeadDays: Int = MedicationSafetyProfile.defaultRefillLeadDays
	) {
		self.minimumHoursBetweenDoses = minimumHoursBetweenDoses
		self.cautionHoursBetweenDoses = cautionHoursBetweenDoses
		self.labelIntervalUpperHours = labelIntervalUpperHours
		self.maxDailyAmount = maxDailyAmount
		self.duplicateDoseWindowMinutes = duplicateDoseWindowMinutes
		self.lowStockThreshold = lowStockThreshold
		self.refillLeadDays = refillLeadDays
	}

	var isEmpty: Bool {
		minimumHoursBetweenDoses == nil &&
			cautionHoursBetweenDoses == nil &&
			labelIntervalUpperHours == nil &&
			maxDailyAmount == nil &&
			lowStockThreshold == nil &&
			duplicateDoseWindowMinutes == Self.defaultDuplicateDoseWindowMinutes &&
			refillLeadDays == Self.defaultRefillLeadDays
	}
}
