class Admin::StudentFollowUpsController < AdminController
  include StudentScope
  include StudentListFilters

  before_action -> { require_capability!(:manage_students, message: "无权限访问该页面") }

  PER_PAGE = 30

  def index
    @q = Student.ransack(params[:q])
    @grades = Current.user.grades_by_campuse(Current.campuse.id).order(:level)

    # 未入班口径：未删除 + 当前学期没有 active 且 status=in 的报名（从未报名、往期在班、本学期退课 / 转出 / 归档都算）
    scoped = @q.result
      .where(campuse_id: Current.campuse.id, grade_id: @grades.ids)
      .active
      .where.not(id: current_semester_in_class_student_ids)

    @manager_filter = normalize_manager_filter(params[:manager])
    @manager_filter_options = manager_filter_options
    @selected_grade_ids = selected_grade_ids
    scoped = apply_manager_filter(scoped) if @manager_filter.present?
    @duplicate_only = params[:duplicate] == "1"
    scoped = scoped.where(name: Student.duplicate_names_in(Current.campuse.id)) if @duplicate_only
    @intention = normalize_sales_intention(params[:intention])
    scoped = scoped.where(id: latest_communication_student_ids(@intention, note_type: "sales")) if @intention

    @contact_status = normalize_contact_status(params[:contact_status])
    @filter_counts = contact_status_counts(scoped) unless grade_director?
    @students = apply_contact_status_filter(scoped, @contact_status, note_type: "sales")
      .includes(:grade, :day_school, :created_by)
      .order(created_at: :desc, id: :desc)
      .page(params[:page]).per(PER_PAGE)

    student_ids = @students.map(&:id)
    @latest_notes = latest_communication_notes(student_ids, note_type: "sales")
    @managers_by_student =
      if @manager_assignments
        @manager_assignments.slice(*student_ids)
      else
        GradeDirectorAssignment.for_students(student_ids, campuse: Current.campuse, semester: Current.semester)
      end
    @left_class_student_ids = left_class_student_ids(student_ids)
    # 阶段 5 P1：存在紧邻下学期时，行内提供「预登记下学期」快捷入口（详情抽屉「下学期预登记」区块内登记）
    @pre_register_available = Current.semester&.related_next_semester.present?
    @exclusions_by_student = StudentExclusion.active
      .where(campuse_id: Current.campuse.id, student_id: student_ids, semester_id: Current.semester&.id)
      .includes(:rich_text_reason)
      .index_by(&:student_id)
  end

  private
    # 三张状态卡（全部未入班 / 未联系 / 已联系）单条聚合查询，不受 contact_status 自身影响。
    def contact_status_counts(scoped)
      contacted = contacted_student_ids_subquery(note_type: "sales")
      row = scoped
        .joins("LEFT JOIN (#{contacted.to_sql}) contacted_students ON contacted_students.student_id = students.id")
        .pick(
          Arel.sql("COUNT(*)"),
          Arel.sql("SUM(CASE WHEN contacted_students.student_id IS NOT NULL THEN 1 ELSE 0 END)"),
          Arel.sql("SUM(CASE WHEN contacted_students.student_id IS NULL THEN 1 ELSE 0 END)")
        )
      all, contacted_count, uncontacted_count = row.map(&:to_i)
      { all:, contacted: contacted_count, uncontacted: uncontacted_count }
    end

    # 本学期有退课 / 转出 / 归档记录的学员，用于列表「曾退课」徽章
    def left_class_student_ids(student_ids)
      return [] if student_ids.empty?

      KlassStudent.unscoped
        .joins(:semester_klass)
        .where(semester_klasses: { semester_id: Current.semester.id }, student_id: student_ids)
        .where("klass_students.archived_at IS NOT NULL OR klass_students.status <> ?", KlassStudent.statuses.fetch("in"))
        .distinct
        .pluck(:student_id)
    end
end
