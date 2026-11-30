class GradeSubject < ApplicationRecord
  belongs_to :campuse
  belongs_to :semester
  belongs_to :grade
  belongs_to :subject

  validates :times, numericality: { only_integer: true, greater_than: 0 }
  validates :grade_id, uniqueness: { scope: [ :campuse_id, :semester_id, :subject_id ] }
  validate :associations_share_campuse

  def name
    "#{grade.name} #{subject.name}"
  end

  # 按勾选组合同步某学期的年级科目配置，并更新所选组合的课次。
  # 已有班级的组合不会被取消，仅返回给调用方提示。
  def self.sync_selection!(campuse:, semester:, combinations:, times:)
    grade_ids = campuse.grades.pluck(:id)
    subject_ids = campuse.subjects.pluck(:id)

    selected = Array(combinations).filter_map do |value|
      grade_id, subject_id = value.to_s.split("-").map(&:to_i)
      [ grade_id, subject_id ] if grade_ids.include?(grade_id) && subject_ids.include?(subject_id)
    end.uniq

    scope = campuse.grade_subjects.where(semester_id: semester.id)
    current = scope.pluck(:grade_id, :subject_id)
    used = SemesterKlass.where(semester_id: semester.id).group(:grade_id, :subject_id).count.keys

    to_add = selected - current
    unused = (current - selected) - used
    blocked = (current - selected) & used

    submitted = ->(grade_id, subject_id) do
      value = times&.dig("#{grade_id}-#{subject_id}").to_s.strip
      next nil if value.blank?

      number = value.to_i
      number.positive? ? number : nil
    end

    transaction do
      to_add.each do |grade_id, subject_id|
        campuse.grade_subjects.create!(
          semester_id: semester.id, grade_id: grade_id, subject_id: subject_id,
          times: submitted.call(grade_id, subject_id) || 16
        )
      end

      (selected & current).each do |grade_id, subject_id|
        number = submitted.call(grade_id, subject_id)
        next unless number

        scope.find_by(grade_id: grade_id, subject_id: subject_id).update!(times: number)
      end

      unused.each do |grade_id, subject_id|
        scope.where(grade_id: grade_id, subject_id: subject_id).delete_all
      end
    end

    { added: to_add.size, removed: unused.size, blocked: blocked }
  end

  private
    def associations_share_campuse
      return if campuse.blank?

      if semester.present? && semester.campuse_id != campuse_id
        errors.add(:semester_id, "与校区不一致")
      end
      if grade.present? && grade.campuse_id != campuse_id
        errors.add(:grade_id, "与校区不一致")
      end
      if subject.present? && subject.campuse_id != campuse_id
        errors.add(:subject_id, "与校区不一致")
      end
    end
end
