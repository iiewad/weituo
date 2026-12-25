# 当前请求上下文的权限对象：控制器、视图和 scope 都从这里读取能力与数据范围。
class AdminAccess
  CAPABILITIES = {
    "admin" => %i[
      manage_system_settings manage_users manage_school manage_semesters
      manage_grade_subjects manage_day_schools manage_classrooms manage_time_slots manage_teachers manage_referrals
      manage_exams view_exam_scores edit_exam_scores
      view_reports export_reports manage_reserve_setting view_reservations
      generate_reservation_classes manage_klasses create_klass copy_klass
      manage_students delete_students import_students search_all_students
      view_student_exclusions request_student_exclusion review_student_exclusion
      view_communication_ledger
    ].freeze,
    "manager" => %i[
      manage_semesters manage_grade_subjects manage_day_schools manage_classrooms manage_time_slots manage_users
      manage_teachers manage_referrals view_exam_scores view_reports export_reports
      manage_reserve_setting view_reservations generate_reservation_classes
      manage_klasses create_klass copy_klass manage_students delete_students
      import_students
      view_student_exclusions request_student_exclusion review_student_exclusion
      view_communication_ledger
    ].freeze,
    "grade_director" => %i[
      view_exam_scores edit_exam_scores view_reservations generate_reservation_classes
      manage_referrals
      manage_klasses create_klass copy_klass manage_students import_students
      view_student_exclusions request_student_exclusion
      view_communication_ledger
    ].freeze
  }.freeze

  # 权限预览用：把能力映射成用户能理解的模块名（顺序与 CAPABILITIES 一致）
  CAPABILITY_LABELS = {
    manage_system_settings: "系统设置",
    manage_users: "用户管理",
    manage_school: "学校管理",
    manage_semesters: "学期管理",
    manage_grade_subjects: "年级科目管理",
    manage_day_schools: "日校管理",
    manage_classrooms: "教室管理",
    manage_time_slots: "时段管理",
    manage_teachers: "教师管理",
    manage_referrals: "推荐看板",
    manage_exams: "考试管理",
    view_exam_scores: "成绩查看",
    edit_exam_scores: "成绩录入",
    view_reports: "统计报表",
    export_reports: "报表导出",
    manage_reserve_setting: "预留设置",
    view_reservations: "预留表",
    generate_reservation_classes: "生成预留班级",
    manage_klasses: "班级管理",
    create_klass: "开班",
    copy_klass: "复制班级",
    manage_students: "学员管理",
    delete_students: "删除学员",
    import_students: "批量导入",
    search_all_students: "全校区搜索学员",
    view_student_exclusions: "排除名单",
    request_student_exclusion: "发起排除申请",
    review_student_exclusion: "排除审批",
    view_communication_ledger: "家校沟通"
  }.freeze

  def self.module_labels_for(role)
    CAPABILITIES.fetch(role.to_s, []).filter_map { |capability| CAPABILITY_LABELS[capability] }
  end

  attr_reader :user, :campuse, :semester

  def initialize(user:, campuse:, semester: nil)
    @user = user
    @campuse = campuse
    @semester = semester
  end

  def role
    @role ||= user_campuse&.role.presence
  end

  def admin?
    role == "admin"
  end

  def manager?
    role == "manager"
  end

  def grade_director?
    role == "grade_director"
  end

  def can?(capability)
    CAPABILITIES.fetch(role, []).include?(capability.to_sym)
  end

  def allowed_grade_ids
    @allowed_grade_ids ||= user && campuse ? user.grades_by_campuse(campuse.id).ids : []
  end

  def allowed_genre_codes
    @allowed_genre_codes ||= grade_director? && user && campuse ? user.genre_ids_by_campuse(campuse.id) : []
  end

  # 成绩收集：管理员可管全部考试；年级主任只能管覆盖了自己授权年级的考试
  def can_create_exams?
    admin? || grade_director?
  end

  def can_manage_exam?(exam)
    return false if exam.blank?
    return true if admin?
    return false unless grade_director?

    (exam.covered_grade_ids & allowed_grade_ids).any?
  end

  # 班级在同年级内共享：年级主任能看到并操作授权年级内的全部班级，
  # grade_director_id 只保留归属标签与审计，不再限制可见性或操作。
  def visible_klasses(scope)
    scope.where(grade_id: allowed_grade_ids)
  end

  def manageable_grade?(grade_id)
    campuse.present? && allowed_grade_ids.include?(grade_id.to_i)
  end

  def can_manage_klass?(klass)
    return false if klass.blank? || campuse.blank?

    klass.campuse_id == campuse.id && manageable_grade?(klass.grade_id)
  end

  def editable_students(scope)
    scope.where(campuse_id: campuse&.id, grade_id: allowed_grade_ids)
  end

  def visible_reservations
    return Reservation.none unless campuse

    scope = Reservation.joins(:student).where(students: { campuse_id: campuse.id, deleted_at: nil })
    if grade_director?
      scope.where(source_semester_klass_id: visible_klasses(campuse.semester_klasses).select(:id))
    else
      scope.where(grade_id: allowed_grade_ids)
        .or(scope.where(source_semester_klass_id: SemesterKlass.where(grade_id: allowed_grade_ids).select(:id)))
    end
  end

  def report_scope(scope)
    scope.where(grade_id: allowed_grade_ids)
  end

  # 班级归属标签：用于「只看归属于我的班级」与归属展示，不再作为操作权限门槛
  def owns_klass?(klass)
    klass.present? && user.present? && klass.grade_director_id == user.id
  end

  private
    def user_campuse
      return @user_campuse if defined?(@user_campuse)

      @user_campuse = user && campuse ? user.user_campuses.find_by(campuse_id: campuse.id) : nil
    end
end
