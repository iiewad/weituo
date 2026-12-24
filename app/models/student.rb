class Student < ApplicationRecord
  paginates_per 30
  validates :name, presence: true
  validates :name_seq, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  # 编辑时手动填写的重名序号不能与同校区同年级同名的其他学员重复；姓名尾部数字带出的序号仍由 assign_name_seq 自动顺延
  validate :name_seq_available, if: -> { will_save_change_to_name_seq? && !name_seq_from_trailing_digits? }
  validate :cannot_restore_merged, if: :will_save_change_to_deleted_at?

  def self.human_attribute_name(attribute, options = {})
    attribute == :name_seq ? "重名序号" : super
  end

  scope :active, -> { where(deleted_at: nil) }
  scope :deleted, -> { where.not(deleted_at: nil) }

  # 同校区内同年级在册学员中出现 2 次及以上的 [grade_id, name]，用于「重名学员」筛选；
  # 按年级分别判断重名，不含已删除学员。
  def self.duplicate_name_keys_in(campuse_id)
    active.where(campuse_id: campuse_id).group(:grade_id, :name).having("COUNT(*) > 1").pluck(:grade_id, :name)
  end

  # 把列表 scope 收窄到同年级同名的重名学员；是否保留已删除学员由传入 scope 决定。
  def self.filter_by_duplicate_names(scope, campuse_id)
    keys = duplicate_name_keys_in(campuse_id)
    return scope.where("1 = 0") if keys.empty?

    keys.map { |grade_id, name| scope.where(grade_id: grade_id, name: name) }
      .reduce { |combined, branch| combined.or(branch) }
  end

  belongs_to :day_school, optional: true
  belongs_to :campuse
  # 录入人：新增 / 快速建档 / 导入 / 手机端新增时记录，未入班的学员归属到录入人名下
  belongs_to :created_by, class_name: "User", optional: true
  belongs_to :grade, optional: true
  belongs_to :in_semester, class_name: "Semester", optional: true
  has_many :communication_notes, dependent: :destroy
  has_many :guardians, dependent: :destroy
  has_many :klass_students, -> { active }
  has_many :all_klass_students, class_name: "KlassStudent", dependent: :destroy
  has_one :received_referral, class_name: "StudentReferral", foreign_key: :referred_id, dependent: :destroy, inverse_of: :referred
  has_one :referrer, through: :received_referral
  has_many :given_referrals, class_name: "StudentReferral", foreign_key: :referrer_id, dependent: :destroy, inverse_of: :referrer
  has_many :referred_students, through: :given_referrals, source: :referred
  has_many :reservations, dependent: :destroy
  has_many :student_exclusions, dependent: :destroy
  has_many :exam_records, dependent: :destroy
  has_one :merge_as_source, class_name: "StudentMerge", foreign_key: :source_student_id
  has_many :merges_as_target, class_name: "StudentMerge", foreign_key: :target_student_id
  accepts_nested_attributes_for :guardians, reject_if: :all_blank, allow_destroy: true

  # 学员表单（新增 / 编辑）要求至少填写一位监护人，且每位监护人手机号码必填；
  # 开班快速建档、批量导入等只建档案的入口不设置该标记，仍可先建档后补监护人。
  attr_accessor :require_guardian
  validate :guardian_requirements, if: :require_guardian

  attr_writer :referrer_id
  after_save :sync_referrer, unless: -> { @referrer_id.nil? }
  before_save :strip_name_seq_digits, if: :will_save_change_to_name?
  before_save :assign_name_seq, if: :name_seq_needs_assignment?

  def self.ransackable_attributes(auth_object = nil)
    [ "name", "grade_id" ]
  end

  def self.ransackable_associations(auth_object = nil)
    []
  end

  # 同名学员的辅助区分信息：同校区同年级同名按建档顺序累加序号，仅重名时展示。
  def identity_suffix
    "序号 #{name_seq}" if name_seq.to_i > 1
  end

  def identity_detail
    [ grade&.name, identity_suffix ].compact.join(" · ")
  end

  def identity_label
    suffix = identity_suffix
    suffix.present? ? "#{name}（#{suffix}）" : name
  end

  # mark_previous_absent: 入班课次之前的课次是否补记缺课；转出到目标班时传 false
  # reinstate: 已有报名处于退课/转出时是否恢复在班；从转入班反向转回原班时传 true
  # transfer_from: 转入来源班；非空时记录来源班与入班课次，供转入班展示转入信息
  def join_klass(sk, course_seq: 1, mark_previous_absent: true, reinstate: false, transfer_from: nil)
    # 学员年级与班级年级一致才可进班；预留分班须先把学员升级到目标年级
    return if sk.grade_id != grade_id
    return if sk.campuse_id != campuse_id
    # 同学期同科目允许同时就读多个班（现实中存在极少数情况），由界面在入班后提示确认

    course = sk.courses.find_by(seq: course_seq)
    return if course.blank?

    ks = KlassStudent.unscoped.find_or_initialize_by(semester_klass_id: sk.id, student_id: id)
    if ks.new_record?
      ks.save!
    elsif ks.archived_at.present?
      ks.restore!
    elsif reinstate && ks.status.in?([ "out", "transfer" ])
      ks.update!(status: :in)
    end
    ks.update!(transfer_source_klass_id: transfer_from.id, transfer_in_seq: course_seq) if transfer_from

    if mark_previous_absent
      sk.courses.where("seq < ?", course_seq).each do |course|
        attendance = course.attendances.find_or_create_by(klass_student_id: ks.id)
        attendance.update!(status: "absent")
      end
    end
    sk.courses.where("seq >= ? AND start_date IS NOT NULL", course_seq).each do |course|
      attendance = course.attendances.find_or_create_by(klass_student_id: ks.id)
    end
    sync_pending_reservation(sk) if ks.status == "in"
    true
  end

  # 同学期是否已在同科目的其他班就读（在班且未归档）；用于入班时提醒同科目重复就读
  def enrolled_in_same_subject?(sk)
    klass_students.where(status: :in)
      .joins(:semester_klass)
      .where(semester_klasses: { semester_id: sk.semester_id, subject_id: sk.subject_id })
      .where.not(semester_klass_id: sk.id)
      .exists?
  end

  # 转入时对齐目标班课次：入班课次之前的已开课次标记为「转入」（表示这些课次学员尚未
  # 转入本班、未在本班就读）；入班课次及之后保留真实考勤。两类都会恢复此前转出覆盖的真实考勤
  # （status_before_transfer 快照），所以反向转回原班时原班真实考勤不会因为曾被标「转出」而丢失。
  def mark_transferred_in_attendances(to_klass, before_seq:)
    to_ks = to_klass.klass_students.find_by(student_id: id)
    return if to_ks.blank?

    to_klass.courses.find_each do |course|
      next unless course.started?

      row = course.attendances.find_or_initialize_by(klass_student_id: to_ks.id)
      previous = row.persisted? ? row.status_before_transfer : nil
      restorable = previous.present? && Attendance::RESTORABLE_BEFORE_TRANSFER.include?(previous)

      if course.seq < before_seq
        next if row.persisted? && !row.transfer? && !row.quit?

        if restorable
          row.update!(status: previous, status_before_transfer: nil)
        else
          row.update!(status: "transfer_in")
        end
      elsif restorable && row.transfer?
        # 入班课次及之后的转出点（原班真实上过的课次）按快照恢复
        row.update!(status: previous, status_before_transfer: nil)
      end
    end
  end

  def deleted?
    deleted_at.present?
  end

  def merged?
    merge_as_source.present?
  end

  def soft_delete!
    update!(deleted_at: Time.current)
  end

  def restore!
    update!(deleted_at: nil)
  end

  def update_grade
    target_grade = campuse.grades.find_by(level: grade.level.to_i + 1)
    update!(grade_id: target_grade.id) if target_grade.present?
  end

  # 表单里通过 student[referrer_id] 提交推荐人；留空表示清除推荐关系。
  def referrer_id
    return @referrer_id if defined?(@referrer_id)

    received_referral&.referrer_id
  end

  IMPORT_HEADERS = [ "姓名", "name", "学生姓名", "学员姓名" ].freeze

  # 按行导入学员：前 9 列为学员信息（姓名,性别,生日,年级level,层级,入学学期,日校,日校班级,家庭住址），
  # 之后每 4 列一位监护人（姓名,电话,关系,职业），可写多名；返回 [新增人数, 更新人数, 跳过行数, 未导入明细]，
  # 明细为「第 N 行 姓名：原因」，按原文件行号计。
  IMPORT_STUDENT_COLUMNS = 9
  IMPORT_GUARDIAN_COLUMNS = 4

  # 读取 xlsx 首张工作表导入，列顺序见上，首行表头可有可无。
  def self.add_by_xlsx(campuse_id, file, grade_ids: nil, created_by: nil)
    spreadsheet = Roo::Spreadsheet.open(file.path, extension: :xlsx)
    rows = spreadsheet.sheet(0).to_a.map { |row| normalize_import_row(row) }
    import_rows(campuse_id, rows, grade_ids:, created_by:)
  end

  def self.import_rows(campuse_id, rows, grade_ids: nil, created_by: nil)
    campuse = Campuse.find(campuse_id)
    created = 0
    updated = 0
    skipped = 0
    failures = []

    transaction do
      rows.each_with_index do |row, index|
        next if row.all? { |value| value.to_s.strip.blank? }
        next if IMPORT_HEADERS.include?(row.first.to_s.strip)

        name, gender, birthday, grade_level, layer, in_semester_name, day_school_name, day_school_class_name, address =
          row.first(IMPORT_STUDENT_COLUMNS).map { |value| value.to_s.strip }
        guardian_rows = row.drop(IMPORT_STUDENT_COLUMNS).each_slice(IMPORT_GUARDIAN_COLUMNS).map do |group|
          group.map { |value| value.to_s.strip }
        end
        grade = campuse.grades.find_by(level: grade_level)
        # 日校选填：留空不填日校，填了则必须命中本校区日校字典
        day_school = campuse.day_schools.find_by(name: day_school_name) if day_school_name.present?
        # 入学学期按名称匹配本校区的学期；留空或匹配不到时不填，不影响建档
        in_semester = campuse.semesters.find_by(name: in_semester_name) if in_semester_name.present?

        # 年级必须匹配本校区字典且在授权范围内；日校选填，填写时须匹配本校区字典。不满足的行跳过并记录原因
        reason = case
        when name.blank?
          "未填姓名"
        when grade_level.blank?
          "未填年级"
        when grade.blank?
          "年级 #{grade_level} 在本校区不存在"
        when day_school_name.present? && day_school.blank?
          "日校「#{day_school_name}」在本校区不存在"
        when grade_ids && !grade_ids.include?(grade.id)
          "年级 #{grade_level} 不在当前账号授权范围内"
        end

        if reason
          skipped += 1
          failures << import_failure(index, name, reason)
          next
        end

        gender = {
          "男" => "male", "女" => "female",
          "male" => "male", "female" => "female"
        }[gender]

        attributes = {
          name: name,
          gender: gender,
          birthday: birthday,
          grade_id: grade.id,
          layer: layer,
          in_semester_id: in_semester&.id,
          day_school_id: day_school&.id,
          day_school_class_name: day_school_class_name.presence,
          address: address.presence
        }
        student = import_student(campuse_id, attributes.merge(created_by_id: created_by&.id))

        # 已删除的学员不静默改写，先恢复再导入
        if student.persisted? && student.deleted_at.present?
          skipped += 1
          failures << import_failure(index, name, "学员已删除，请先在「已删除」中恢复")
          next
        end

        if student.new_record?
          unless student.save
            skipped += 1
            failures << import_failure(index, name, student.errors.full_messages.join("；"))
            next
          end
          created += 1
        else
          # 匹配到的老学员按表格内容更新字段；空白单元格视为不修改，姓名是匹配键不参与更新
          unless student.update(import_updates(attributes))
            skipped += 1
            failures << import_failure(index, name, student.errors.full_messages.join("；"))
            next
          end
          updated += 1
        end

        # 每位监护人 4 列，姓名选填、电话必填；有电话就建档，可导入多名监护人
        guardian_rows.each do |guardian_name, guardian_phone, guardian_relationship, guardian_occupation|
          next if guardian_phone.blank?

          student.guardians.find_or_create_by(name: guardian_name.presence, phone: guardian_phone) do |guardian|
            guardian.relationship = guardian_relationship.presence
            guardian.occupation = guardian_occupation.presence
          end
        end
      end
    end

    [ created, updated, skipped, failures ]
  end

  # 导入更新只覆盖表格里有值的列；空白单元格保留原值，姓名 / 录入人不参与更新
  def self.import_updates(attributes)
    attributes.except(:name).compact_blank
  end
  private_class_method :import_updates

  def self.import_failure(index, name, reason)
    "第 #{index + 1} 行#{name.present? ? " #{name}" : ""}：#{reason}"
  end
  private_class_method :import_failure

  # 姓名尾部数字视为重名序号：「张三2」拆为姓名「张三」与序号 2；无尾部数字时序号为 nil。
  # 全数字姓名不拆分，避免把名字整个吞掉。
  def self.split_trailing_digits(raw_name)
    stripped = raw_name.to_s.strip
    match = stripped.match(/\A(.*?)(\d+)\z/)
    return [ stripped, nil ] if match.nil? || match[1].blank?

    [ match[1], match[2].to_i ]
  end

  # 导入去重键：校区 + 姓名 + 生日；生日缺失时退回 校区 + 姓名 + 年级。
  # 年级、日校、入学学期等会变化的属性不参与比对，避免同一学员重复建档。
  def self.import_student(campuse_id, attributes)
    name, = split_trailing_digits(attributes[:name])
    scope = where(campuse_id: campuse_id, name: name)
    scope = if attributes[:birthday].present?
      scope.where(birthday: attributes[:birthday])
    else
      scope.where(birthday: nil, grade_id: attributes[:grade_id])
    end

    scope.order(:id).first || new(attributes.merge(campuse_id: campuse_id))
  end
  private_class_method :import_student

  # xlsx 里生日可能是 Date 或未格式化的 Excel 序列号。
  def self.normalize_import_row(row)
    row.each_with_index.map do |value, index|
      index == 2 ? normalize_import_date(value) : normalize_import_value(value)
    end
  end

  def self.normalize_import_date(value)
    case value
    when Date then value.strftime("%Y-%m-%d")
    when Time then value.to_date.strftime("%Y-%m-%d")
    when Numeric then (Date.new(1899, 12, 30) + value.to_i).strftime("%Y-%m-%d")
    else value.to_s.strip
    end
  end

  def self.normalize_import_value(value)
    case value
    when Float then value == value.to_i ? value.to_i.to_s : value.to_s
    else value.to_s.strip
    end
  end

  # 学员的「管理人」：当前学期在班班级里最高班型对应的管理人；当前学期退掉全部班级时
  # 保留该学期退课前的管理人，当前学期没有报名时回退到最近一个有报名记录的学期；
  # 从未入班的新录入学员归到录入人（须仍持有该年级管理人授权）。
  def grade_director(semester: nil)
    semester ||= Semester.effective_current(campuse_id)
    GradeDirectorAssignment.for_students([ id ], campuse: campuse, semester: semester)[id]
  end

  private
    # 手动入班（开班 / 编辑班级加学员、粘贴名单、转班等）同样回填待分班预留：
    # 目标学期与科目一致时指向实际进入的班级与该班教师，与预留渠道进班口径一致。
    def sync_pending_reservation(sk)
      reservation = Reservation.find_by(
        student_id: id, semester_id: sk.semester_id, subject_id: sk.subject_id, semester_klass_id: nil
      )
      return if reservation.blank?

      reservation.update!(semester_klass_id: sk.id, teacher_id: sk.teacher_id)
    end

    def guardian_requirements
      remaining = guardians.reject(&:marked_for_destruction?)
      if remaining.empty?
        errors.add(:base, "请至少填写一位监护人")
      elsif remaining.any? { |guardian| guardian.phone.blank? }
        errors.add(:base, "监护人手机号码不能为空")
      end
    end

    # 序号是否来自本次提交的姓名尾部数字（「张三2」→ 2）
    def name_seq_from_trailing_digits?
      will_save_change_to_name? && self.class.split_trailing_digits(name)[1] == name_seq
    end

    def name_seq_available
      return if name_seq.blank?

      taken = self.class.where(campuse_id: campuse_id, grade_id: grade_id, name: name)
        .where.not(id: id).exists?(name_seq: name_seq)
      errors.add(:name_seq, "#{name_seq} 已被同名的其他学员使用") if taken
    end

    def cannot_restore_merged
      return unless deleted_at.nil? && merged?

      errors.add(:base, "该学员已合并至其他学员，不能恢复")
    end

    def name_seq_needs_assignment?
      new_record? || will_save_change_to_name? || will_save_change_to_campuse_id? ||
        will_save_change_to_grade_id? || will_save_change_to_name_seq?
    end

    # 新增/编辑/导入时姓名尾部数字表示重名学员：「张三2」存为姓名「张三」、name_seq 2
    def strip_name_seq_digits
      stripped, seq = self.class.split_trailing_digits(name)
      return if seq.nil?

      self.name = stripped
      self.name_seq = seq
    end

    # 同年级同名序号在同一校区内唯一。锁住校区行再比对，避免并发建档拿到相同序号。
    # 改名 / 转校区 / 转年级时只要原序号没被占用就保留，保证「序号 N」这个身份标识稳定。
    def assign_name_seq
      campuse.with_lock do
        siblings = self.class.where(campuse_id: campuse_id, grade_id: grade_id, name: name)
          .where.not(id: id).lock.to_a

        next if name_seq.present? && siblings.none? { |sibling| sibling.name_seq == name_seq }

        self.name_seq = siblings.map(&:name_seq).max.to_i + 1
      end
    end

    def sync_referrer
      if @referrer_id.blank?
        received_referral&.destroy
        return
      end

      referrer = self.class.find_by(id: @referrer_id, campuse_id: campuse_id)
      return if referrer.nil? || referrer.id == id

      StudentReferral.find_or_initialize_by(referred_id: id).update!(referrer_id: referrer.id)
    end
end
