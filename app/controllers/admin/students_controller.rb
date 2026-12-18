class Admin::StudentsController < AdminController
  include StudentScope

  before_action -> { require_capability!(:manage_students, message: "无权限访问该页面") }
  before_action -> { require_capability!(:delete_students, message: "无权限删除学员") }, only: %i[destroy delete_batch]
  before_action -> { require_capability!(:delete_students, message: "无权限恢复学员") }, only: :restore

  PER_PAGE = 30
  ABSENCE_STATUSES = %w[absent personal_leave sick_leave].freeze
  ATTENDANCE_STATUS_FILTERS = (%w[absence] + ABSENCE_STATUSES).freeze

  def index
    @q = Student.ransack(params[:q])
    @grades = Current.user.grades_by_campuse(Current.campuse.id).order(:level)
    @day_schools = DaySchool.where(campuse_id: Current.campuse.id).order(:name)
    @semesters = Current.campuse.semesters.order(seq: :desc)
    scoped = @q.result.where(
      campuse_id: Current.campuse.id,
      grade_id: @grades.ids
    )
    @manager_filter = normalize_manager_filter(params[:manager])
    @manager_filter_options = manager_filter_options
    @selected_grade_ids = Array(params[:q].respond_to?(:to_unsafe_h) ? params[:q][:grade_id_in] : nil).map(&:to_s)
    scoped = apply_manager_filter(scoped) if @manager_filter.present?
    @duplicate_only = params[:duplicate] == "1"
    scoped = scoped.where(name: Student.duplicate_names_in(Current.campuse.id)) if @duplicate_only
    @communication_score = normalize_communication_score(params[:communication_score])
    scoped = scoped.where(id: latest_communication_student_ids(@communication_score)) if @communication_score
    @attendance_status = normalize_attendance_status(params[:attendance_status])
    scoped = scoped.where(id: attendance_student_ids(@attendance_status)) if @attendance_status
    base = params[:filter].to_s == "deleted" ? scoped.deleted : scoped.active

    @students = base.includes(:grade, :day_school, :in_semester)
    @students = apply_filter(@students, params[:filter]) if params[:filter].present?
    @students = @students.page(params[:page]).per(PER_PAGE)

    @filter_counts = filter_counts(scoped) unless grade_director?
    student_ids = @students.map(&:id)
    @communication_scores = latest_communication_scores(student_ids)
    @exclusions_by_student = StudentExclusion.active
      .where(campuse_id: Current.campuse.id, student_id: student_ids, semester_id: Current.semester&.id)
      .includes(:rich_text_reason)
      .index_by(&:student_id)
    # 管理人筛选已经算过一遍全量归属，这里直接复用，避免重复 pluck 与 Ruby 排序。
    @managers_by_student =
      if @manager_assignments
        @manager_assignments.slice(*student_ids)
      else
        GradeDirectorAssignment.for_students(student_ids, campuse: Current.campuse, semester: Current.semester)
      end
  end

  # 班级历史抽屉：跨学期班级与考勤汇总，从学员详情里拆出来按需加载
  def klass_history
    @student = editable_student_scope.includes(:grade, :day_school).find(params[:id])
    @history = klass_student_history([ @student.id ])[@student.id] || []
    @attendance_stats = attendance_stats_for(@history)
    @absence_courses = absence_courses_for(@history)
    @drawer_frame_id = helpers.student_klass_history_frame_id(@student)

    render layout: false
  end

  # 成绩历史展板：只查当前学员的成绩单，按需加载到抽屉里
  def exam_history
    @student = editable_student_scope.includes(:grade, :day_school).find(params[:id])
    @history = StudentExamHistory.new(student: @student)
    @drawer_frame_id = helpers.student_exam_history_frame_id(@student)

    render layout: false
  end

  # 沟通记录抽屉：只查当前学员的沟通时间线，按需加载到抽屉里
  def communication_history
    @student = editable_student_scope.includes(:grade, :day_school).find(params[:id])
    @notes = @student.communication_notes.recent.includes(
      :author, :guardian, exam_record: { exam: :semester, exam_scores: :subject }
    )
    @note = CommunicationNote.new(student: @student, happened_at: CommunicationNote.default_happened_at)
    @note.exam_record = @student.exam_records.find_by(id: params[:exam_record_id]) if params[:exam_record_id].present?
    @guardians = @student.guardians.order(:id)
    @exam_records = communication_exam_records(@student)
    @drawer_frame_id = helpers.student_communication_frame_id(@student)

    render layout: false
  end

  # 列表行的详情抽屉按需加载：一个抽屉里依次展示学员信息、班级、成绩与沟通。
  # 外壳只查身份条、概览与档案；班级 / 成绩 / 沟通由嵌套 turbo-frame 并行按需加载。
  def drawer
    @student = editable_student_scope
      .includes(:grade, :day_school, :in_semester, :guardians, :received_referral, :referrer)
      .find(params[:id])
    @grades = Current.user.grades_by_campuse(Current.campuse.id).order(:level)
    @day_schools = DaySchool.where(campuse_id: Current.campuse.id).order(:name)
    @semesters = Current.campuse.semesters.order(seq: :desc)
    @drawer_frame_id = helpers.student_drawer_frame_id(@student)

    @exclusions = StudentExclusion
      .where(campuse_id: Current.campuse.id, student_id: @student.id)
      .joins(:semester)
      .includes(:semester, :requested_by, :reviewed_by, :revoked_by, :rich_text_reason)
      .order("semesters.seq DESC, student_exclusions.created_at DESC, student_exclusions.id DESC")

    load_drawer_overview
    render layout: false
  end

  def create
    unless student_scope_valid?
      redirect_to admin_students_path, alert: "年级、日校或入学学期不在当前授权范围内"
      return
    end

    @student = Student.new(student_params)
    @student.campuse_id = Current.campuse.id
    @student.created_by = Current.user
    @student.require_guardian = true

    if @student.save
      ahoy.track "新建学员", grade_id: @student.grade_id, channel: analytics_channel
      redirect_to admin_students_path, notice: "学员创建成功"
    else
      redirect_to admin_students_path, alert: "学员创建失败，#{@student.errors.full_messages.join("；")}"
    end
  end

  # 开班时搜索不到学员的快速建档入口：只收姓名和年级，返回 JSON 供前端插入多选列表。
  def quick_create
    grade_id = params.dig(:student, :grade_id).to_i
    unless Current.user.grades_by_campuse(Current.campuse.id).exists?(id: grade_id)
      render json: { errors: [ "年级不在当前校区授权范围内" ] }, status: :unprocessable_entity
      return
    end

    student = Student.new(
      name: params.dig(:student, :name).to_s.strip,
      grade_id: grade_id,
      campuse_id: Current.campuse.id,
      created_by: Current.user
    )

    if student.save
      ahoy.track "快速建档", grade_id: grade_id, channel: analytics_channel
      render json: {
        id: student.id,
        name: student.name,
        identity_label: student.identity_label,
        identity_suffix: student.identity_suffix,
        grade_id: student.grade_id,
        grade_name: student.grade&.name
      }
    else
      render json: { errors: student.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # 推荐人选择器的远程候选：只按姓名搜索当前校区学员；超级管理员可跨年级，其他角色限授权年级。
  def options
    query = params[:q].to_s.strip
    return render json: [] if query.blank?

    scope = Student.active.where(campuse_id: Current.campuse.id).includes(:grade)
    scope = scope.where(grade_id: allowed_grade_ids) unless access.can?(:search_all_students)
    scope = scope.where.not(id: params[:exclude_id]) if params[:exclude_id].present?
    scope = scope.where("students.name LIKE ?", "%#{Student.sanitize_sql_like(query)}%")

    render json: scope.order(:name).limit(20).map { |student| { id: student.id, name: student.name, detail: student.identity_detail } }
  end

  def template
    ahoy.track "导出报表", report: "学员导入模板", channel: analytics_channel
    send_data StudentImportTemplate.new.to_xlsx,
      filename: "学员导入模板.xlsx",
      type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
  end

  def import
    grade_ids = Current.user.grades_by_campuse(Current.campuse.id).ids

    unless params[:students_file].present?
      redirect_to admin_students_path, alert: "请选择要导入的 Excel 文件"
      return
    end

    unless File.extname(params[:students_file].original_filename.to_s).casecmp?(".xlsx")
      redirect_to admin_students_path, alert: "请上传 .xlsx 格式的 Excel 文件"
      return
    end

    begin
      created, updated, skipped, failures = Student.add_by_xlsx(
        Current.campuse.id, params[:students_file], grade_ids: grade_ids, created_by: Current.user
      )
    rescue Roo::Error, Zip::Error, Errno::ENOENT
      redirect_to admin_students_path, alert: "Excel 文件读取失败，请确认文件内容与格式"
      return
    end

    message = "新增 #{created} 名学员"
    message += "，更新 #{updated} 名学员" if updated.positive?
    message += "，#{skipped} 行未导入" if skipped.positive?
    ahoy.track "导入学员", created_count: created, updated_count: updated, skipped_count: skipped,
      source: "xlsx", channel: analytics_channel

    # 未导入的学员逐行列在提示下方；明细存缓存，flash 里只放令牌（cookie session 放不下长明细）
    flash_options = { (created.positive? || updated.positive? ? :notice : :alert) => message }
    flash_options[:details_token] = FlashDetails.store(failures) if failures.present?
    redirect_to admin_students_path, flash: flash_options
  rescue ActiveRecord::ActiveRecordError
    redirect_to admin_students_path, alert: "导入失败，本批数据已全部回滚，请检查数据后重试"
  end

  def update
    unless student_scope_valid?
      redirect_to admin_students_path, alert: "年级、日校或入学学期不在当前授权范围内"
      return
    end

    @student = editable_student_scope.find(params[:id])
    @student.require_guardian = true

    if @student.update(student_params)
      redirect_to admin_students_path, notice: "学员信息更新成功"
    else
      redirect_to admin_students_path, alert: "学员信息更新失败，#{@student.errors.full_messages.join("；")}"
    end
  end

  # 软删除：隐藏学员但保留班级与考勤历史，可在「已删除」中恢复
  def destroy
    @student = editable_student_scope.find(params[:id])
    @student.soft_delete!
    redirect_to admin_students_path(student_list_params),
      notice: "#{@student.name} 已删除，可在「已删除」中恢复"
  end

  def restore
    @student = editable_student_scope.find(params[:id])
    @student.restore!
    redirect_to admin_students_path(student_list_params.merge(filter: "deleted")),
      notice: "#{@student.name} 已恢复"
  end

  # 列表勾选后批量软删除：历史班级与考勤保留，可在「已删除」中恢复
  def delete_batch
    students = editable_student_scope.where(id: params[:ids]).to_a
    if students.empty?
      redirect_to admin_students_path(student_list_params), alert: "请选择要删除的学员"
      return
    end

    students.each(&:soft_delete!)
    redirect_to admin_students_path(student_list_params),
      notice: "已删除 #{students.size} 名学员，可在「已删除」中恢复"
  end

  private
    # 抽屉顶部概览条与锚点计数：只取轻量聚合，完整明细由各区块懒加载。
    def load_drawer_overview
      @latest_note = @student.communication_notes.recent.first
      @notes_count = @student.communication_notes.count
      @klass_count = KlassStudent.active.where(student_id: @student.id).count
      @current_semester_klass_count =
        if Current.semester
          KlassStudent.active.where(student_id: @student.id, status: "in")
            .joins(:semester_klass)
            .where(semester_klasses: { semester_id: Current.semester.id })
            .count
        else
          0
        end

      recent_exam_stats = @student.exam_records.joins(:exam)
        .order("exams.created_at DESC, exams.id DESC")
        .limit(StudentExamHistory::MAX_EXAMS)
        .pluck(:total_score, :grade_rank)
      @exam_count = recent_exam_stats.size
      @latest_total = recent_exam_stats.find { |total, _rank| total.present? }&.first
      @best_grade_rank = recent_exam_stats.filter_map { |_total, rank| rank }.min

      @current_exclusion = @exclusions.detect do |exclusion|
        Current.semester && exclusion.semester_id == Current.semester.id &&
          StudentExclusion::ACTIVE_STATUSES.include?(exclusion.status)
      end
    end

    # 沟通预警筛选只认最近一次沟通的评分：每个学员取最新一条记录，未评分视为已解除。
    def latest_communication_student_ids(score)
      latest_scores = CommunicationNote.where(campuse_id: Current.campuse.id).recent
        .pluck(:student_id, :score)
        .each_with_object({}) { |(student_id, latest_score), latest| latest[student_id] = latest_score unless latest.key?(student_id) }
      latest_scores.select { |_student_id, latest_score| latest_score == score }.keys
    end

    # 只接受 1-5 档，其余值（含空值、0、非法字符串）都按「全部」处理。
    def normalize_communication_score(value)
      score = value.to_i
      CommunicationNote::SCORES.key?(score) ? score : nil
    end

    # 考勤筛选只认缺勤 / 缺课 / 事假 / 病假，其余值（含空值）都按「全部」处理。
    def normalize_attendance_status(value)
      value = value.to_s
      ATTENDANCE_STATUS_FILTERS.include?(value) ? value : nil
    end

    # 当前学期在班学员中，任一已开课课次考勤命中该状态的学生 id；「缺勤」是病假 / 事假 / 缺课的并集
    def attendance_student_ids(status)
      statuses = status == "absence" ? ABSENCE_STATUSES : status
      Attendance.joins(:klass_student)
        .where(klass_students: { id: klass_students_in_current_semester.select(:id) })
        .where(status: statuses)
        .select("klass_students.student_id")
    end

    # 学员姓名与「沟通」按钮按最近一次沟通的评价显示颜色：最新一次不是预警（含未评分的历史记录）即不再标色
    def communication_exam_records(student)
      student.exam_records.includes(exam: :semester).joins(:exam)
        .order("exams.created_at DESC, exam_records.id DESC")
    end

    def latest_communication_scores(student_ids)
      CommunicationNote.where(campuse_id: Current.campuse.id, student_id: student_ids).recent
        .pluck(:student_id, :score)
        .each_with_object({}) { |(student_id, score), scores| scores[student_id] = score unless scores.key?(student_id) }
    end

    # 只能操作授权年级内的学员；年级主任与管理员共用该范围
    def editable_student_scope
      access.editable_students(Student)
    end

    # 删除 / 恢复后回到原来的筛选与搜索状态
    def student_list_params
      q = params[:q]
      q = q.to_unsafe_h if q.respond_to?(:to_unsafe_h)
      q = nil if q.blank?
      {
        filter: params[:filter].presence,
        manager: @manager_filter.presence,
        duplicate: ("1" if @duplicate_only),
        communication_score: normalize_communication_score(params[:communication_score]),
        attendance_status: normalize_attendance_status(params[:attendance_status]),
        q: q
      }.compact
    end

    # 「管理人」筛选只影响展示，不改变授权年级内的可编辑范围。
    # 年级主任只有两种范围：年级全部（不按管理人过滤）/ 只看我管理的（mine）。
    # admin/manager 可多选，取值：mine / unassigned（未分配管理人）/ 管理人 id。
    def normalize_manager_filter(values)
      allowed = grade_director? ? %w[mine] : %w[mine unassigned]
      Array(values).map(&:to_s).select do |value|
        allowed.include?(value) ||
          (!grade_director? && value.match?(/\A\d+\z/) && student_manager_grants.any? { |grant| grant.user_id == value.to_i })
      end
    end

    def manager_filter_options
      # 年级主任只有一个「只看我管理的」开关，在视图里单独渲染，不走选项列表。
      return [] if grade_director?

      options = [ [ "未分配管理人", "unassigned" ] ]
      options.unshift([ "我为管理人", "mine" ]) if access.manager?
      managers = student_manager_grants.map(&:user).uniq
      managers = managers.reject { |user| user == Current.user } if access.manager?
      options + managers.sort_by(&:name).map { |user| [ user.name, user.id.to_s ] }
    end

    def student_manager_grants
      @student_manager_grants ||= UserCampuse.student_managers
        .where(campuse_id: Current.campuse.id)
        .joins(:user).where(users: { archived_at: nil })
        .includes(:user)
        .to_a
    end

    def apply_manager_filter(scope)
      ids = scope.pluck(:id)
      @manager_assignments = GradeDirectorAssignment.for_students(
        ids, campuse: Current.campuse, semester: Current.semester
      )

      matched_ids = @manager_filter.flat_map do |filter|
        case filter
        when "mine"
          @manager_assignments.select { |_student_id, director| director == Current.user }.keys
        when "unassigned"
          ids - @manager_assignments.keys
        else
          @manager_assignments.select { |_student_id, director| director.id == filter.to_i }.keys
        end
      end

      scope.where(id: matched_ids.uniq)
    end

    # 当前页学员的全部历史报名，按学期倒序，供详情抽屉追溯在班记录；
    # 不按当前所选学期截断，切换学期后仍能看到所有学期的班级。
    def klass_student_history(student_ids)
      KlassStudent
        .active
        .where(student_id: student_ids)
        .includes(semester_klass: [ :semester, :grade, :subject, :teacher ])
        .group_by(&:student_id)
        .transform_values do |records|
          records.sort_by { |ks| [ -ks.semester_klass.semester.seq.to_i, ks.semester_klass.seq.to_i ] }
        end
    end

    def attendance_stats_for(klass_students)
      ids = klass_students.map(&:id)
      return {} if ids.empty?

      Attendance.where(klass_student_id: ids)
        .group(:klass_student_id, :status)
        .count
        .each_with_object({}) do |((klass_student_id, status), count), memo|
          (memo[klass_student_id] ||= {})[status] = count
        end
    end

    # 班级信息卡片里的缺课明细：按报名记录分组，列出具体缺课的课次序号
    def absence_courses_for(klass_students)
      ids = klass_students.map(&:id)
      return {} if ids.empty?

      Attendance.where(klass_student_id: ids, status: "absent")
        .joins(:course)
        .order("courses.seq")
        .pluck(:klass_student_id, "courses.seq")
        .each_with_object({}) { |(klass_student_id, seq), memo| (memo[klass_student_id] ||= []) << seq }
    end

    # 五个统计卡合并为一条聚合查询。status 是整数 enum，SQL 里必须用整数值。
    def filter_counts(scoped)
      in_status = KlassStudent.statuses.fetch("in")
      out_status = KlassStudent.statuses.fetch("out")
      flags = klass_students_in_current_semester
        .select(
          "klass_students.student_id AS student_id",
          "MAX(CASE WHEN klass_students.status = #{in_status} THEN 1 ELSE 0 END) AS has_in",
          "MAX(CASE WHEN klass_students.status = #{out_status} THEN 1 ELSE 0 END) AS has_out"
        )
        .group("klass_students.student_id")

      row = scoped
        .joins("LEFT JOIN (#{flags.to_sql}) semester_flags ON semester_flags.student_id = students.id")
        .pick(
          Arel.sql("SUM(CASE WHEN students.deleted_at IS NULL THEN 1 ELSE 0 END)"),
          Arel.sql("SUM(CASE WHEN students.deleted_at IS NULL AND COALESCE(semester_flags.has_in, 0) = 1 THEN 1 ELSE 0 END)"),
          Arel.sql("SUM(CASE WHEN students.deleted_at IS NULL AND COALESCE(semester_flags.has_out, 0) = 1 THEN 1 ELSE 0 END)"),
          Arel.sql("SUM(CASE WHEN students.deleted_at IS NULL AND COALESCE(semester_flags.has_in, 0) = 0 AND COALESCE(semester_flags.has_out, 0) = 0 THEN 1 ELSE 0 END)"),
          Arel.sql("SUM(CASE WHEN students.deleted_at IS NOT NULL THEN 1 ELSE 0 END)")
        )
      all, in_class, out_class, not_in_class, deleted = row.map(&:to_i)
      { all:, in_class:, out_class:, not_in_class:, deleted: }
    end
end
