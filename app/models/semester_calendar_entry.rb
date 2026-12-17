class SemesterCalendarEntry < ApplicationRecord
  belongs_to :semester

  DAY_TYPES = %w[saturday sunday phase1 phase2].freeze
  DAY_TYPE_LABELS = { "saturday" => "周六班", "sunday" => "周日班", "phase1" => "一期", "phase2" => "二期" }.freeze

  validates :seq, presence: true, numericality: { only_integer: true, greater_than: 0 }
  validates :day_type, inclusion: { in: DAY_TYPES }
  validates :date, presence: true
  validates :seq, uniqueness: { scope: [ :semester_id, :day_type ], message: "该次的日期已存在" }
  validate :day_type_matches_semester_calendar_type

  private
    def day_type_matches_semester_calendar_type
      return if semester.blank? || day_type.blank?

      allowed = semester.daily? ? %w[phase1 phase2] : %w[saturday sunday]
      return if allowed.include?(day_type)

      errors.add(:day_type, semester.daily? ? "按天学期只能保存一期 / 二期日期" : "周末学期只能保存周六班 / 周日班日期")
    end
end
