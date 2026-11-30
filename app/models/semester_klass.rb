class SemesterKlass < ApplicationRecord
  belongs_to :campuse
  belongs_to :subject
  belongs_to :teacher
  belongs_to :semester
  belongs_to :created_by, class_name: "User", optional: true
  belongs_to :grade_director, class_name: "User", optional: true
  has_many :courses, dependent: :destroy
  belongs_to :grade
  has_many :klass_students, -> { active }
  has_many :all_klass_students, class_name: "KlassStudent", dependent: :destroy
  has_many :archived_klass_students, -> { archived }, class_name: "KlassStudent"
  has_many :students, through: :klass_students

  # 年级主任可见范围只看 grade_director_id；P1 回填前未归属的旧班级仅管理员可见。
  scope :owned_by_grade_director, ->(user_id) { where(grade_director_id: user_id) }

  # 同一学期、校区、阶段内，年级+科目+班型+序号唯一（序号可修改，但不能与同组班级冲突）
  validates :seq, uniqueness: {
    scope: [ :semester_id, :campuse_id, :grade_id, :subject_id, :genre, :phase ],
    message: "同年级 / 科目 / 班型 / 阶段下已存在该序号，不可重复"
  }
  validates :seq, presence: true, numericality: { only_integer: true }
  validates :times, presence: true, numericality: { only_integer: true, greater_than: 0 }
  validates :genre, inclusion: { in: %w[TG JY XZ XQ CC] }
  validates :phase, inclusion: { in: [ 1, 2 ] }
  validate :campuse_and_semester_match
  validate :subject_matches_teacher
  validate :grade_locked_when_students_exist, on: :update
  validate :phase_locked_when_students_exist, on: :update
  validate :times_not_below_started_courses, on: :update

  GENRE_MAP = {
    "提高班" => "TG",
    "精英班" => "JY",
    "创新班" => "XZ",
    "兴趣班" => "XQ",
    "超常班" => "CC"
  }

  GENRE_MAP_REVERSE = GENRE_MAP.invert

  # 班型等级：索引越大越高级，用于学员「管理人」归属（提高 < 精英 < 创新 < 兴趣 < 超常）
  GENRE_RANK = GENRE_MAP.values.each_with_index.to_h.freeze

  # 学期分两个阶段：同一阶段内班型 + 序号唯一，两个阶段之间允许重复
  PHASE_MAP = { 1 => "第一阶段", 2 => "第二阶段" }.freeze
  PHASE_PREFIX = { 1 => "一期", 2 => "二期" }.freeze

  # 班型徽章配色，保证不同班型在列表里可一眼区分
  GENRE_BADGE = {
    "TG" => "badge-primary",
    "JY" => "badge-secondary",
    "XZ" => "badge-warning",
    "XQ" => "badge-neutral",
    "CC" => "badge-error"
  }.freeze

  after_create :create_courses
  after_update :sync_courses
  after_create :audit_grade_director_assignment, if: :grade_director_id?
  after_update :audit_grade_director_change, if: :saved_change_to_grade_director_id?

  def create_courses
    self.times.times do |i|
      courses.find_or_create_by(seq: i + 1, semester_klass: self)
    end
  end

  # 编辑课次时同步课程：补齐缺少的课次，删除超出课次的未开课课次
  def sync_courses
    return unless saved_change_to_times?

    courses.where("seq > ?", times).where(start_date: nil).destroy_all
    create_courses
  end

  def self.ransackable_attributes(auth_object = nil)
    [ "campuse_id", "created_at", "genre", "grade_id", "id", "phase", "semester_id", "seq", "subject_id", "teacher_id", "times", "updated_at" ]
  end

  # 同一学期、阶段、校区、年级、科目、班型下自动取下一个序号，跳过含 4 的序号
  def self.next_seq(campuse_id:, semester_id:, grade_id:, subject_id:, genre:, phase: 1)
    candidate = where(
      campuse_id: campuse_id,
      semester_id: semester_id,
      grade_id: grade_id,
      subject_id: subject_id,
      genre: genre,
      phase: phase
    ).maximum(:seq).to_i + 1

    candidate += 1 while candidate.to_s.include?("4")
    candidate
  end

  # 结课判断：如果所有课程都有开始时间，则结课
  def ended?
    !courses.exists?(start_date: nil)
  end

  def self.ransackable_associations(auth_object = nil)
    [ "campuse", "courses", "grade", "klass_students", "semester", "students", "subject", "teacher" ]
  end

  def name
    "#{PHASE_PREFIX.fetch(phase, PHASE_PREFIX[1])}#{grade.level}#{subject.name[0]}#{GENRE_MAP_REVERSE[genre][0]}#{seq}"
  end

  def genre_badge_class
    GENRE_BADGE.fetch(genre, "badge-ghost")
  end

  # 列表展示顺序：阶段 → 班型（提高/精英/创新/兴趣/超常）→ 序号
  def display_order_key
    [ phase, GENRE_MAP.values.index(genre) || GENRE_MAP.size, seq ]
  end

  def inactive_students
    students.where(klass_students: { status: "out" })
  end

  def current_active_students
    students.where(klass_students: { status: "in" })
  end

  # 已在下学期同科目班级就读的学员 ids（单条查询，按学员去重）
  def next_semester_placed_student_ids(next_semester: semester.related_next_semester)
    return [] if next_semester.blank?

    KlassStudent.active
      .joins(:semester_klass)
      .where(
        semester_klasses: { semester_id: next_semester.id, subject_id: subject_id, campuse_id: campuse_id },
        status: "in"
      )
      .distinct
      .pluck(:student_id)
  end

  # 保留学生：下学期已登记预留，或已在下学期同科目班级就读的学员
  def reserve_students(next_semester: semester.related_next_semester, placed_student_ids: nil)
    current_students = current_active_students
    return [] if current_students.empty?
    return [] if next_semester.blank?

    reserved_ids = Reservation.where(
      semester_id: next_semester.id, subject_id: subject_id,
      student_id: current_students.select(:id)
    ).pluck(:student_id)

    placed_student_ids ||= next_semester_placed_student_ids(next_semester: next_semester)
    current_students.where(id: reserved_ids | placed_student_ids).to_a
  end

  private
    # 手动开班 / 复制 / 预留生成时记录初始归属；批量分配与清理走 update_all，由 ownership 服务单独记账。
    def audit_grade_director_assignment
      GradeDirectorAuditLog.record_classes!(
        event: "class_assigned", user: grade_director, klass_ids: [ id ], actor: Current.user
      )
    end

    def audit_grade_director_change
      previous_id, current_id = saved_change_to_grade_director_id
      if previous_id.present? && (previous_owner = User.find_by(id: previous_id))
        GradeDirectorAuditLog.record_classes!(
          event: "class_released", user: previous_owner, klass_ids: [ id ], actor: Current.user
        )
      end
      return if current_id.blank?

      GradeDirectorAuditLog.record_classes!(
        event: "class_assigned", user: grade_director, klass_ids: [ id ], actor: Current.user
      )
    end

    def campuse_and_semester_match
      return if campuse.blank? || semester.blank? || campuse_id == semester.campuse_id

      errors.add(:campuse_id, "与学期不属于同一校区")
    end

    def subject_matches_teacher
      return if subject.blank? || teacher.blank? || subject_id == teacher.subject_id

      errors.add(:subject_id, "与教师科目不一致")
    end

    # 班级已有报名记录（含已移出）时不允许改年级，避免在班学员与班级年级不一致
    def grade_locked_when_students_exist
      return unless grade_id_changed? && all_klass_students.exists?

      errors.add(:grade_id, "班级已有学员，不能修改年级")
    end

    # 阶段决定班名与同阶段唯一性，有学员后不允许改，避免身份与报表口径变化
    def phase_locked_when_students_exist
      return unless phase_changed? && all_klass_students.exists?

      errors.add(:phase, "班级已有学员，不能修改阶段")
    end

    # 已开课的课次不能删除，课次只能加不能减到已开课数量以下
    def times_not_below_started_courses
      return unless times_changed? && times.present?

      started = courses.where.not(start_date: nil).count
      errors.add(:times, "已有 #{started} 个课次开课，不能小于该值") if times.to_i < started
    end
end
