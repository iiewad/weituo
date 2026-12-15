class ReserveRateRule < ApplicationRecord
  belongs_to :campuse
  belongs_to :semester
  belongs_to :grade, optional: true
  belongs_to :subject, optional: true

  validates :threshold, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }
  validates :genre, inclusion: { in: SemesterKlass::GENRE_MAP.values }, allow_nil: true
  # grade / subject / genre 留空 = 通配；MySQL 唯一索引对 NULL 维度不生效，组合唯一放模型层
  # （同组合内 grade_id 值唯一，uniqueness 按全 scope 比较，nil 走 IS NULL，能挡住重复组合）
  validates :grade_id, uniqueness: { scope: [ :campuse_id, :semester_id, :subject_id, :genre ] }
  validate :associations_share_campuse

  # 按「最具体匹配」给班级解析阈值：非空维度数越多优先级越高；无命中不填，调用方回落校区默认
  def self.threshold_map(campuse:, semester:, klasses:)
    return {} if campuse.blank? || semester.blank? || Array(klasses).empty?

    rules = where(campuse_id: campuse.id, semester_id: semester.id).to_a
    return {} if rules.empty?

    Array(klasses).filter_map do |klass|
      best = rules.filter_map { |rule| [ rule.specificity, rule ] if rule.matches?(klass) }
        .max_by { |specificity, rule| [ specificity, -rule.id ] }
      [ klass.id, best.last.threshold ] if best
    end.to_h
  end

  def matches?(klass)
    (grade_id.nil? || grade_id == klass.grade_id) &&
      (subject_id.nil? || subject_id == klass.subject_id) &&
      (genre.nil? || genre == klass.genre)
  end

  def specificity
    [ grade_id, subject_id, genre ].count(&:presence)
  end

  def dimension_labels
    [ grade&.name, subject&.name, genre && SemesterKlass::GENRE_MAP_REVERSE[genre] ].compact_blank.presence || [ "全部" ]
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
