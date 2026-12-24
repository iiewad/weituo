# 重名学员合并：校验合并资格、检测唯一约束冲突、生成预览并在事务内迁移全部关联记录。
# 只处理同校区 + 同年级 + 同名的在册学员；冲突一律阻止合并，不自动删除任何记录。
class StudentMergeService
  GENDER_LABELS = { "male" => "男", "female" => "女" }.freeze

  FILLABLE_FIELDS = {
    phone: "电话",
    birthday: "生日",
    gender: "性别",
    day_school_id: "日校",
    day_school_class_name: "日校班级",
    layer: "分层",
    in_semester_id: "入学学期",
    address: "住址",
    remark: "备注",
    created_by_id: "录入人"
  }.freeze

  GUARDIAN_NOTE = "监护人会全部迁移到保留学员名下，不会自动去重；合并后可在保留学员档案中手动整理。".freeze

  Preview = Struct.new(
    :source, :target,
    :invalid_reasons, :conflicts,
    :fields_to_fill, :field_differences,
    :moves, :referral_actions, :guardian_note,
    keyword_init: true
  ) do
    def valid?
      invalid_reasons.empty?
    end

    def mergeable?
      valid? && conflicts.empty?
    end
  end

  Result = Struct.new(:status, :preview, :merge_record, :message, keyword_init: true) do
    def ok?
      status == :ok
    end
  end

  def self.preview(source:, target:)
    new(source:, target:).preview
  end

  def self.merge!(source:, target:, actor:)
    new(source:, target:).merge!(actor:)
  end

  def self.candidates_for(target, scope:)
    return Student.none if target.blank? || target.deleted? || target.grade_id.blank?

    scope
      .where(campuse_id: target.campuse_id, grade_id: target.grade_id, name: target.name)
      .active
      .where.not(id: target.id)
      .where.not(id: StudentMerge.select(:source_student_id))
      .order(:name_seq, :id)
  end

  def initialize(source:, target:)
    @source = source
    @target = target
  end

  def preview
    issues = eligibility_issues
    if issues.any?
      return Preview.new(
        source: @source, target: @target,
        invalid_reasons: issues, conflicts: [],
        fields_to_fill: [], field_differences: [],
        moves: [], referral_actions: [], guardian_note: GUARDIAN_NOTE
      )
    end

    field_plan = build_field_plan
    Preview.new(
      source: @source, target: @target,
      invalid_reasons: [],
      conflicts: build_conflicts,
      fields_to_fill: field_plan[:fields_to_fill],
      field_differences: field_plan[:field_differences],
      moves: build_moves,
      referral_actions: build_referral_actions,
      guardian_note: GUARDIAN_NOTE
    )
  end

  def merge!(actor:)
    preview_result = nil
    merge_record = nil
    status = :ok
    message = "合并成功"

    student_ids = [ @source&.id, @target&.id ].compact.uniq.sort
    Student.transaction do
      locked = Student.where(id: student_ids).order(:id).lock.index_by(&:id)
      @source = locked[@source&.id] || @source
      @target = locked[@target&.id] || @target

      preview_result = preview
      unless preview_result.valid?
        status = :invalid
        message = preview_result.invalid_reasons.join("；")
        raise ActiveRecord::Rollback
      end

      unless preview_result.mergeable?
        status = :blocked
        message = "存在冲突，未执行合并"
        raise ActiveRecord::Rollback
      end

      fill_attributes = build_field_plan[:fill_attributes]
      migrate_records!
      @target.update!(fill_attributes) if fill_attributes.present?
      @source.update!(deleted_at: Time.current)
      merge_record = create_merge_record!(actor, preview_result)
    end

    Result.new(status:, preview: preview_result, merge_record:, message:)
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::Deadlocked
    Result.new(status: :stale, preview: preview_result, message: "数据刚发生变化，合并未执行，请重新预览")
  rescue ActiveRecord::RecordInvalid => e
    detail = e.record&.errors&.full_messages&.join("；").presence || e.message
    Result.new(status: :invalid, preview: preview_result, message: detail)
  end

  private
    def eligibility_issues
      return [ "请选择保留学员和被合并学员" ] if @source.blank? || @target.blank?
      return [ "学员不存在" ] unless @source.persisted? && @target.persisted?

      issues = []
      issues << "不能合并同一位学员" if @source.id == @target.id
      issues << "被合并学员已删除，不能合并" if @source.deleted?
      issues << "保留学员已删除，不能合并" if @target.deleted?
      issues << "不能跨校区合并学员" if @source.campuse_id != @target.campuse_id

      if @source.campuse_id == @target.campuse_id
        same_grade = @source.grade_id.present? && @source.grade_id == @target.grade_id
        same_name = same_grade && Student.where(
          campuse_id: @target.campuse_id, grade_id: @target.grade_id, name: @target.name
        ).exists?(id: @source.id)
        issues << "只能合并同校区同年级同名的学员" unless same_grade && same_name
      end

      issues << "该学员已合并至其他学员，不能再次合并" if @source.merge_as_source.present?
      issues << "保留学员已合并，不能作为保留方" if @target.merge_as_source.present?
      issues
    end

    def build_field_plan
      fill_attributes = {}
      fields_to_fill = []
      differences = []

      (FILLABLE_FIELDS.keys - [ :day_school_id, :day_school_class_name ]).each do |field|
        target_value = @target.public_send(field)
        source_value = @source.public_send(field)
        if target_value.blank? && source_value.present?
          fill_attributes[field] = source_value
          fields_to_fill << { field:, label: FILLABLE_FIELDS[field], value: display_field_value(@source, field) }
        elsif target_value.present? && source_value.present? && target_value != source_value
          differences << {
            field:, label: FILLABLE_FIELDS[field],
            target: display_field_value(@target, field), source: display_field_value(@source, field)
          }
        end
      end

      if @target.day_school_id.blank? && @source.day_school_id.present?
        fill_attributes[:day_school_id] = @source.day_school_id
        fields_to_fill << {
          field: :day_school_id, label: FILLABLE_FIELDS[:day_school_id],
          value: display_field_value(@source, :day_school_id)
        }
        fill_or_diff_day_school_class(fill_attributes, fields_to_fill, differences)
      elsif @target.day_school_id.present? && @source.day_school_id.present? && @target.day_school_id != @source.day_school_id
        differences << {
          field: :day_school_id, label: FILLABLE_FIELDS[:day_school_id],
          target: display_field_value(@target, :day_school_id), source: display_field_value(@source, :day_school_id)
        }
        diff_day_school_class(differences)
      elsif @target.day_school_id.present? && @target.day_school_id == @source.day_school_id
        fill_or_diff_day_school_class(fill_attributes, fields_to_fill, differences)
      end

      { fill_attributes:, fields_to_fill:, field_differences: differences }
    end

    def fill_or_diff_day_school_class(fill_attributes, fields_to_fill, differences)
      target_class = @target.day_school_class_name
      source_class = @source.day_school_class_name
      if target_class.blank? && source_class.present?
        fill_attributes[:day_school_class_name] = source_class
        fields_to_fill << {
          field: :day_school_class_name, label: FILLABLE_FIELDS[:day_school_class_name], value: source_class
        }
      elsif target_class.present? && source_class.present? && target_class != source_class
        diff_day_school_class(differences)
      end
    end

    def diff_day_school_class(differences)
      target_class = @target.day_school_class_name
      source_class = @source.day_school_class_name
      return unless target_class.present? && source_class.present? && target_class != source_class

      differences << {
        field: :day_school_class_name, label: FILLABLE_FIELDS[:day_school_class_name],
        target: target_class, source: source_class
      }
    end

    def display_field_value(student, field)
      case field
      when :gender
        GENDER_LABELS[student.gender.to_s] || student.gender.presence
      when :day_school_id
        student.day_school&.name
      when :in_semester_id
        student.in_semester&.name
      when :created_by_id
        student.created_by&.name
      when :birthday
        student.birthday&.to_s
      else
        student.public_send(field).presence
      end
    end

    def build_conflicts
      conflicts = []
      add_conflict(conflicts, :klass_students, "班级报名", klass_student_conflict_items)
      add_conflict(conflicts, :exam_records, "考试成绩", exam_record_conflict_items)
      add_conflict(conflicts, :makeup_attendances, "跨班补课", makeup_attendance_conflict_items)
      add_conflict(conflicts, :reservations, "预留", reservation_conflict_items)
      add_conflict(conflicts, :student_intentions, "下学期意向", intention_conflict_items)
      add_conflict(conflicts, :student_exclusions, "特殊学员排除", exclusion_conflict_items)
      add_conflict(conflicts, :student_referrals, "推荐关系", referral_conflict_items)
      conflicts
    end

    def add_conflict(conflicts, key, label, items)
      conflicts << { key:, label:, items: } if items.any?
    end

    def klass_student_conflict_items
      common = KlassStudent.where(student_id: @source.id).pluck(:semester_klass_id) &
        KlassStudent.where(student_id: @target.id).pluck(:semester_klass_id)
      return [] if common.empty?

      SemesterKlass.where(id: common).includes(:semester, :grade, :subject).order(:semester_id, :id)
        .map { |klass| klass_label(klass) }
    end

    def exam_record_conflict_items
      common = ExamRecord.where(student_id: @source.id).pluck(:exam_id) &
        ExamRecord.where(student_id: @target.id).pluck(:exam_id)
      return [] if common.empty?

      Exam.where(id: common).includes(:semester).order(:id).map do |exam|
        [ exam.semester&.name, exam.name ].compact.join(" · ")
      end
    end

    def makeup_attendance_conflict_items
      items = []
      source_records = MakeupAttendance.where(student_id: @source.id)
        .includes(:course, semester_klass: [ :semester, :grade, :subject ])
      target_records = MakeupAttendance.where(student_id: @target.id)
        .includes(:course, semester_klass: [ :semester, :grade, :subject ])

      common_course_ids = source_records.map(&:course_id) & target_records.map(&:course_id)
      unless common_course_ids.empty?
        Course.where(id: common_course_ids).includes(semester_klass: [ :semester, :grade, :subject ]).each do |course|
          items << "同一课次均有补课登记：#{klass_label(course.semester_klass)} 第 #{course.seq} 课"
        end
      end

      target_active_klass_ids = active_in_klass_ids(@target)
      source_records.each do |record|
        next unless target_active_klass_ids.include?(record.semester_klass_id)

        items << "被合并学员的补课班级已是保留学员在班班级：#{klass_label(record.semester_klass)}"
      end

      source_active_klass_ids = active_in_klass_ids(@source)
      target_records.each do |record|
        next unless source_active_klass_ids.include?(record.semester_klass_id)

        items << "保留学员的补课班级是被合并学员在班班级：#{klass_label(record.semester_klass)}"
      end

      items.uniq
    end

    def active_in_klass_ids(student)
      KlassStudent.where(student_id: student.id, status: "in", archived_at: nil).pluck(:semester_klass_id)
    end

    def reservation_conflict_items
      common = Reservation.where(student_id: @source.id).pluck(:semester_id, :subject_id) &
        Reservation.where(student_id: @target.id).pluck(:semester_id, :subject_id)
      return [] if common.empty?

      semesters = Semester.where(id: common.map(&:first).uniq).index_by(&:id)
      subjects = Subject.where(id: common.map(&:last).uniq).index_by(&:id)
      common.sort_by { |semester_id, subject_id| [ semester_id, subject_id ] }.map do |semester_id, subject_id|
        [ semesters[semester_id]&.name, subjects[subject_id]&.name ].compact.join(" · ")
      end
    end

    def intention_conflict_items
      common = StudentIntention.where(student_id: @source.id).pluck(:target_semester_id, :subject_id) &
        StudentIntention.where(student_id: @target.id).pluck(:target_semester_id, :subject_id)
      return [] if common.empty?

      semesters = Semester.where(id: common.map(&:first).uniq).index_by(&:id)
      subjects = Subject.where(id: common.map(&:last).uniq).index_by(&:id)
      common.sort_by { |semester_id, subject_id| [ semester_id, subject_id ] }.map do |semester_id, subject_id|
        [ semesters[semester_id]&.name, subjects[subject_id]&.name ].compact.join(" · ")
      end
    end

    def exclusion_conflict_items
      common = StudentExclusion.where(student_id: @source.id, status: StudentExclusion::ACTIVE_STATUSES).pluck(:semester_id) &
        StudentExclusion.where(student_id: @target.id, status: StudentExclusion::ACTIVE_STATUSES).pluck(:semester_id)
      return [] if common.empty?

      Semester.where(id: common).order(:seq).map { |semester| "#{semester.name}（双方均有待审批或已通过排除）" }
    end

    def referral_conflict_items
      items = []
      source_received = StudentReferral.find_by(referred_id: @source.id)
      target_received = StudentReferral.find_by(referred_id: @target.id)

      items << "双方均已有推荐人，合并后只能保留一条推荐关系" if source_received.present? && target_received.present?
      if source_received.present? && source_received.referrer_id == @target.id
        items << "被合并学员由保留学员推荐，合并后会变成自己推荐自己"
      end
      if target_received.present? && target_received.referrer_id == @source.id
        items << "保留学员由被合并学员推荐，合并后会变成自己推荐自己"
      end
      items
    end

    def build_referral_actions
      actions = []
      source_received = StudentReferral.find_by(referred_id: @source.id)
      target_received = StudentReferral.find_by(referred_id: @target.id)

      if source_received.present? && target_received.blank? && source_received.referrer_id != @target.id
        referrer = Student.find_by(id: source_received.referrer_id)
        actions << "被合并学员的推荐人「#{referrer&.name}」将转为保留学员的推荐人"
      end

      given_count = StudentReferral.where(referrer_id: @source.id).count
      if given_count.positive? && target_received&.referrer_id != @source.id
        actions << "被合并学员推荐的 #{given_count} 名学员将改由保留学员推荐"
      end
      actions
    end

    def build_moves
      source_id = @source.id
      klass_count = KlassStudent.where(student_id: source_id).count
      attendance_count = Attendance.joins(:klass_student).where(klass_students: { student_id: source_id }).count
      exam_count = ExamRecord.where(student_id: source_id).count
      score_count = ExamScore.joins(:exam_record).where(exam_records: { student_id: source_id }).count

      [
        { key: :guardians, label: "监护人", count: Guardian.where(student_id: source_id).count },
        { key: :klass_students, label: "班级报名", count: klass_count,
          note: "含已归档；#{attendance_count} 条考勤随报名迁移" },
        { key: :communication_notes, label: "沟通记录", count: CommunicationNote.where(student_id: source_id).count },
        { key: :exam_records, label: "考试成绩单", count: exam_count,
          note: "#{score_count} 条科目成绩随成绩单迁移" },
        { key: :makeup_attendances, label: "跨班补课", count: MakeupAttendance.where(student_id: source_id).count },
        { key: :reservations, label: "预留", count: Reservation.where(student_id: source_id).count },
        { key: :student_intentions, label: "下学期意向", count: StudentIntention.where(student_id: source_id).count },
        { key: :student_exclusions, label: "特殊学员排除", count: StudentExclusion.where(student_id: source_id).count }
      ]
    end

    def klass_label(klass)
      genre = SemesterKlass::GENRE_MAP_REVERSE[klass.genre] || klass.genre
      [ klass.semester&.name, klass.grade&.name, klass.subject&.name, "#{genre}（#{klass.name}）" ].compact.join(" · ")
    end

    def migrate_records!
      source_id = @source.id
      target_id = @target.id

      KlassStudent.where(student_id: source_id).update_all(student_id: target_id)
      CommunicationNote.where(student_id: source_id).update_all(student_id: target_id)
      Guardian.where(student_id: source_id).update_all(student_id: target_id)
      ExamRecord.where(student_id: source_id).update_all(student_id: target_id)
      MakeupAttendance.where(student_id: source_id).update_all(student_id: target_id)
      Reservation.where(student_id: source_id).update_all(student_id: target_id)
      StudentIntention.where(student_id: source_id).update_all(student_id: target_id)
      StudentExclusion.where(student_id: source_id).update_all(student_id: target_id)
      StudentReferral.where(referred_id: source_id).update_all(referred_id: target_id)
      StudentReferral.where(referrer_id: source_id).update_all(referrer_id: target_id)
    end

    def create_merge_record!(actor, preview_result)
      StudentMerge.create!(
        campuse_id: @target.campuse_id,
        source_student_id: @source.id,
        target_student_id: @target.id,
        actor: actor,
        details: {
          "filled_fields" => preview_result.fields_to_fill.map { |field| field[:label] },
          "moves" => preview_result.moves.map do |move|
            { "key" => move[:key].to_s, "label" => move[:label], "count" => move[:count] }
          end,
          "referral_actions" => preview_result.referral_actions,
          "guardian_note" => preview_result.guardian_note
        }
      )
    end
end
