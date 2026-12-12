class Teacher < ApplicationRecord
  belongs_to :subject
  belongs_to :campuse

  validates :name, presence: true
  validate :subject_offered_by_campuse
  validate :grades_offered_by_campuse
  validate :genre_codes_valid

  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }

  # 表单提交的多选年级会带上空字符串，统一存成整数数组；空数组 = 不限年级
  def grade_ids=(value)
    super(Array(value).reject(&:blank?).map(&:to_i).uniq)
  end

  # 班型存代码（TG / JY / XZ / XQ / CC）；空数组 = 不限班型
  def genre_ids=(value)
    super(Array(value).reject(&:blank?).map(&:to_s).uniq)
  end

  def covers_grade?(grade_id)
    Array(grade_ids).empty? || Array(grade_ids).map(&:to_i).include?(grade_id.to_i)
  end

  def covers_genre?(genre_code)
    Array(genre_ids).empty? || Array(genre_ids).map(&:to_s).include?(genre_code.to_s)
  end

  def covers?(grade_id, genre_code)
    covers_grade?(grade_id) && covers_genre?(genre_code)
  end

  # 该年级 + 班型可选的教师（未配置权限的存量教师视为不限）
  def self.for_grade_genre(grade_id, genre_code)
    active.all.select { |teacher| teacher.covers?(grade_id, genre_code) }
  end

  def self.ransackable_attributes(auth_object = nil)
    [ "name", "phone", "subject_id", "campuse_id" ]
  end

  def self.ransackable_associations(auth_object = nil)
    [ "subject", "campuse" ]
  end

  IMPORT_HEADERS = [ "科目", "subject" ].freeze

  # 按行导入教师：科目,姓名,电话（支持英文/中文逗号与制表符），返回 [新增数, 跳过数]
  def self.add_by_text(campuse_id, str)
    created = 0
    skipped = 0

    str.to_s.split("\n").each do |line|
      next if line.strip.blank?

      parts = line.strip.split(/[,\t，]/).map(&:strip)
      next if IMPORT_HEADERS.include?(parts.first)

      subject_name, name, phone = parts
      subject = Subject.find_by(name: subject_name, campuse_id: campuse_id)
      if subject.blank? || name.blank?
        skipped += 1
        next
      end

      teacher = find_or_initialize_by(name: name, subject_id: subject.id, campuse_id: campuse_id)
      if teacher.persisted?
        skipped += 1
        next
      end

      teacher.phone = phone.presence
      if teacher.save
        created += 1
      else
        skipped += 1
      end
    end

    [ created, skipped ]
  end

  def name_with_subject
    "#{subject.name} #{name}"
  end

  # 入校时长（满月计算），返回 [年, 月]
  def entry_years_and_months
    return if entry_date.blank?

    today = Date.current
    months = (today.year - entry_date.year) * 12 + (today.month - entry_date.month)
    months -= 1 if today.day < entry_date.day
    [ months, 0 ].max.divmod(12)
  end

  def archived?
    archived_at.present?
  end

  def archive!
    update!(archived_at: Time.current)
  end

  def restore!
    update!(archived_at: nil)
  end

  private
    def subject_offered_by_campuse
      return if subject.blank? || campuse.blank?
      return if campuse.subjects.exists?(id: subject_id)

      errors.add(:subject_id, "未在该校区开设")
    end

    def grades_offered_by_campuse
      return if campuse.blank?

      invalid = Array(grade_ids).map(&:to_i) - campuse.grades.pluck(:id)
      errors.add(:grade_ids, "包含不属于本校区的年级") if invalid.any?
    end

    def genre_codes_valid
      invalid = Array(genre_ids) - SemesterKlass::GENRE_MAP.values
      errors.add(:genre_ids, "包含无效班型") if invalid.any?
    end
end
