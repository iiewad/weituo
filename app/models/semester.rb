class Semester < ApplicationRecord
  belongs_to :campuse
  # 阶段4：临时解锁的操作人（超管），解锁撤销后置空
  belongs_to :unlock_actor, class_name: "User", optional: true

  # 学期类型决定校历口径：春秋学期按周末（周六班/周日班），暑寒学期分一期 / 二期各自录入日期
  CALENDAR_TYPES = %w[weekend daily].freeze
  CALENDAR_TYPE_LABELS = {
    "weekend" => "春秋学期（周末班）",
    "daily" => "暑寒学期（一期 / 二期）"
  }.freeze

  validates :name, :seq, presence: true
  validates :seq, numericality: { only_integer: true, greater_than: 0 }, allow_blank: true
  validates :seq, uniqueness: { scope: :campuse_id }
  validates :calendar_type, inclusion: { in: CALENDAR_TYPES }
  validate :calendar_type_change_without_entries, if: :calendar_type_changed?

  # 当前学期由 semesters.current 标记决定（每个校区唯一），不再根据日期推断
  UNLOCK_TTL = 2.hours
  UNLOCK_REASON_PRESETS = %w[考勤 成绩 名单 排除 其他].freeze

  def self.current(campuse_id)
    where(campuse_id: campuse_id, current: true).first
  end

  # 请求上下文等读取场景的兜底：没有 current 标记时取序号最小的学期，与回调口径一致
  def self.effective_current(campuse_id)
    current(campuse_id) || where(campuse_id: campuse_id).order(:seq).first
  end

  def self.history(campuse_id)
    current_semester = current(campuse_id)
    return none if current_semester.nil?

    where(campuse_id: campuse_id).where(seq: ...current_semester.seq).order(seq: :desc)
  end

  # 删除守卫声明在所有 dependent: :destroy 关联之前，先拦截再谈级联（回调按声明顺序执行）
  before_destroy :ensure_destroyable
  has_many :semester_klasses, dependent: :destroy
  # 学期删除时其校历条目一并删除，否则外键会拦住学期管理页的学期删除
  has_many :semester_calendar_entries, dependent: :destroy
  # 学期删除时其年级科目配置一并删除，否则外键会拦住学期管理页的学期删除
  has_many :grade_subjects, dependent: :destroy
  # 考试成绩按考试归属学期，删学期时一并删除，否则外键会拦住学期删除
  has_many :exams, dependent: :destroy
  # 学期删除后预留记录失去目标，一并删除，否则外键会拦住学期管理页的学期删除
  has_many :reservations, dependent: :destroy
  # 特殊学员排除按学期生效；学期删除时一并删除，否则外键会拦住学期删除
  has_many :student_exclusions, dependent: :destroy
  # 沟通台账按学期归属；学期删除时一并删除，否则外键会拦住学期删除
  has_many :communication_notes, dependent: :destroy
  # 学员的入学学期；学期删除时置空，不删学员
  has_many :students, class_name: "Student", foreign_key: :in_semester_id, dependent: :nullify, inverse_of: :in_semester

  before_save :clear_other_current_semesters, if: :marking_current?
  after_save :ensure_current_semester, unless: :current?
  after_destroy :ensure_current_semester

  def semester_status
    SemesterWritePolicy.status_for(self)
  end

  def historical?
    semester_status == :historical
  end
  alias locked? historical?

  def preparing?
    semester_status == :preparing
  end

  def future?
    semester_status == :future
  end

  def operational?
    semester_status == :current
  end

  def preparable?
    operational? || preparing?
  end

  # 阶段4：超管临时解锁更正。有效性按 unlocked_at + TTL 实时判定，
  # 项目没有队列后端，过期解锁在首次读取时惰性落定（写自动重锁审计并清空字段）。
  def correction_unlocked?
    return false unless historical? && unlocked_at.present?
    return true if unlocked_at > UNLOCK_TTL.ago

    settle_expired_unlock!
    false
  end

  def unlock_expires_at
    unlocked_at + UNLOCK_TTL if unlocked_at.present?
  end

  # 同学期同时仅一个有效解锁；返回 [ :ok | :rejected, message ]
  def unlock_for_correction!(actor, reason)
    return [ :rejected, "仅超级管理员可以临时解锁历史学期。" ] unless historical?
    return [ :rejected, "请填写解锁更正的原因。" ] if reason.blank?
    return [ :rejected, "该学期已处于临时解锁状态，请先重新锁定。" ] if correction_unlocked?

    transaction do
      update!(unlocked_at: Time.current, unlock_reason: reason, unlock_actor: actor)
      SemesterAuditLog.create!(
        campuse: campuse, actor: actor, event: "unlock", to_semester: self, reason: reason,
        details: { expires_at: unlock_expires_at.iso8601, ttl_minutes: (UNLOCK_TTL / 1.minute).to_i }
      )
    end
    [ :ok, "已临时解锁「#{name}」用于更正，#{(UNLOCK_TTL / 1.hour).round} 小时后自动重新锁定。" ]
  end

  # 手动「重新锁定」与到期自动落定共用；auto 时操作人取解锁人
  def relock!(actor: nil, auto: false)
    return [ :rejected, "该学期当前未处于临时解锁状态。" ] if unlocked_at.blank?

    actor ||= unlock_actor
    reason = auto ? "临时解锁到期，自动重新锁定" : "手动重新锁定"
    expires_at = unlock_expires_at
    transaction do
      update!(unlocked_at: nil, unlock_reason: nil, unlock_actor_id: nil)
      # 解锁人无记录时（历史数据）只清字段，不补写审计
      if actor
        SemesterAuditLog.create!(
          campuse: campuse, actor: actor, event: "relock", to_semester: self,
          reason: reason,
          details: { auto: auto, expires_at: expires_at&.iso8601, settled_at: Time.current.iso8601 }
        )
      end
    end
    [ :ok, auto ? "「#{name}」临时解锁已到期，自动重新锁定。" : "「#{name}」已重新锁定。" ]
  end

  def settle_expired_unlock!
    return false if unlocked_at.blank? || unlocked_at > UNLOCK_TTL.ago

    relock!(auto: true)
    true
  end

  def business_data?
    semester_klasses.exists? || semester_calendar_entries.exists? || grade_subjects.exists? ||
      exams.exists? || reservations.exists? || student_exclusions.exists? ||
      communication_notes.exists? || students.exists?
  end

  def self.ransackable_attributes(auth_object = nil)
    [ "id", "name", "seq" ]
  end

  # 学期顺序统一以 seq 为准
  def related_next_semester
    campuse.semesters.where("seq > ?", seq).order(seq: :asc).first
  end

  def related_previous_semester
    campuse.semesters.where("seq < ?", seq).order(seq: :desc).first
  end

  def related_history_semesters
    campuse.semesters.where("seq < ?", seq).order(seq: :desc)
  end

  def weekend?
    calendar_type == "weekend"
  end

  def daily?
    calendar_type == "daily"
  end

  # 单次课日期：周末学期按周六/周日取，周日未单独录入时默认取周六次日；
  # 按天学期按班级期段取 phase1 / phase2 行，二期不做日期回退。
  def calendar_date_for(seq, day_type)
    return if day_type.blank?

    date = semester_calendar_entries.find_by(seq: seq, day_type: day_type)&.date
    return date unless day_type == "sunday"

    date || semester_calendar_entries.find_by(seq: seq, day_type: "saturday")&.date&.next_day
  end

  # 整学期日期表 { 课次序号 => 日期 }；周日默认次日在这里统一回退
  def calendar_dates_for(day_type)
    return {} if day_type.blank?

    case day_type
    when "saturday"
      semester_calendar_entries.where(day_type: "saturday").pluck(:seq, :date).sort.to_h
    when "sunday"
      saturdays = semester_calendar_entries.where(day_type: "saturday").pluck(:seq, :date).to_h
      sundays = semester_calendar_entries.where(day_type: "sunday").pluck(:seq, :date).to_h
      saturdays.transform_values(&:next_day).merge(sundays).sort.to_h
    else
      semester_calendar_entries.where(day_type: day_type).pluck(:seq, :date).sort.to_h
    end
  end

  private
    def ensure_destroyable
      if current? || operational?
        errors.add(:base, "当前学期不能删除")
        throw :abort
      end
      if historical?
        errors.add(:base, "历史学期已锁定，不能删除。")
        throw :abort
      end
      if business_data?
        errors.add(:base, "该学期下仍有班级、考试、预留等业务数据，不能删除")
        throw :abort
      end
    end

    # 校历按学期类型存不同 day_type，切换类型前要求先清空，避免残留不可见条目
    def calendar_type_change_without_entries
      return unless persisted? && semester_calendar_entries.exists?

      errors.add(:calendar_type, "该学期已有校历记录，请先清空校历再切换学期类型")
    end
    # 每个校区恰好一个当前学期：标记 current 前先取消同级其它学期（先清后设，满足唯一索引）
    def marking_current?
      current? && (new_record? || will_save_change_to_current?)
    end

    def clear_other_current_semesters
      campuse.with_lock do
        scope = campuse.semesters
        scope = scope.where.not(id: id) if persisted?
        scope.update_all(current: false)
      end
    end

    def ensure_current_semester
      return if campuse.semesters.where(current: true).exists?

      campuse.with_lock do
        next if campuse.semesters.where(current: true).exists?

        campuse.semesters.order(:seq).first&.update_column(:current, true)
      end
    end
end
