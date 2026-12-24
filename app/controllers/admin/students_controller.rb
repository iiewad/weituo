class Admin::StudentsController < AdminController
  include StudentScope
  include StudentListFilters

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
    @selected_grade_ids = selected_grade_ids
    scoped = apply_manager_filter(scoped) if @manager_filter.present?
    @duplicate_only = params[:duplicate] == "1"
    scoped = Student.filter_by_duplicate_names(scoped, Current.campuse.id) if @duplicate_only
    @communication_score = normalize_communication_score(params[:communication_score])
    scoped = scoped.where(id: latest_communication_student_ids(@communication_score, note_type: "home_school")) if @communication_score
    @attendance_status = normalize_attendance_status(params[:attendance_status])
    scoped = scoped.where(id: attendance_student_ids(@attendance_status)) if @attendance_status

    # 阶段 5 P1：下学期续报意向筛选与计数（仅当前学期的紧邻下学期；计数限当前可见学员）
    @renew_intention = normalize_renew_intention(params[:renew_intention])
    @renew_subject_id = params[:renew_subject_id].presence
    @next_semester = Current.semester&.related_next_semester
    if @next_semester
      @renew_base = StudentIntention.where(
        campuse_id: Current.campuse.id, target_semester_id: @next_semester.id, student_id: scoped.select(:id)
      )
      @renew_counts = @renew_base.group(:intention).count
      @renew_converted_count = @renew_base.where(intention: "continue").joins(
        "INNER JOIN reservations r ON r.student_id = student_intentions.student_id" \
        " AND r.semester_id = student_intentions.target_semester_id" \
        " AND r.subject_id = student_intentions.subject_id"
      ).count
      @renew_subject_options = Subject.where(id: @renew_base.select(:subject_id)).ordered
      filtered = @renew_base
      filtered = filtered.where(intention: @renew_intention) if @renew_intention
      filtered = filtered.where(subject_id: @renew_subject_id) if @renew_subject_id
      scoped = scoped.where(id: filtered.select(:student_id)) if @renew_intention || @renew_subject_id
    end

    # 在班学员管理只保留当前学期在班学员与已删除学员；旧筛选值（全部 / 有退课 / 未入班）一律按在班处理
    @filter = normalize_filter(params[:filter])
    base = @filter == "deleted" ? scoped.deleted : scoped.active.where(id: current_semester_in_class_student_ids)
    @students = base.includes(:grade, :day_school, :in_semester)
      .page(params[:page]).per(PER_PAGE)

    @filter_counts = filter_counts(scoped) unless grade_director?
    student_ids = @students.map(&:id)
    @merge_destinations = StudentMerge.destinations_for(student_ids)

    if @next_semester
      @intentions_by_student = @renew_base.where(student_id: student_ids).includes(:subject).group_by(&:student_id)
      @converted_reservation_keys = Reservation.where(student_id: student_ids, semester_id: @next_semester.id)
        .pluck(:student_id, :subject_id).map { |pair| [ pair[0].to_s, pair[1].to_s ] }.to_set
    end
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
    history = StudentKlassHistory.new(student: @student)
    @history = history.klass_students
    @attendance_stats = history.attendance_stats
    @absence_courses = history.absence_courses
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
    @from = params[:from] == "follow_up" ? "follow_up" : nil
    @notes = @student.communication_notes.home_school.recent.includes(
      :author, :guardian, exam_record: { exam: :semester, exam_scores: :subject }
    )
    @drawer_frame_id = helpers.student_communication_frame_id(@student)

    render layout: false
  end

  # 列表行的详情抽屉按需加载：一个抽屉里依次展示学员信息、班级、成绩与沟通。
  # 外壳只查身份条、概览与档案；班级 / 成绩 / 沟通由嵌套 turbo-frame 并行按需加载。
  def drawer
    @student = editable_student_scope
      .includes(:grade, :day_school, :in_semester, :guardians, :received_referral, :referrer)
      .find(params[:id])
    @from = params[:from] == "follow_up" ? "follow_up" : nil
    @drawer_frame_id = requested_drawer_id_param(:drawer_frame_id, helpers.student_drawer_frame_id(@student))
    @drawer_id = requested_drawer_id_param(:drawer_id, helpers.student_drawer_id(@student))

    @exclusions = StudentExclusion
      .where(campuse_id: Current.campuse.id, student_id: @student.id)
      .joins(:semester)
      .includes(:semester, :requested_by, :reviewed_by, :revoked_by, :rich_text_reason)
      .order("semesters.seq DESC, student_exclusions.created_at DESC, student_exclusions.id DESC")

    @merge_record = StudentMerge.includes(:actor, :source_student, :target_student).find_by(source_student_id: @student.id)
    @merge_destination = StudentMerge.final_target_for(@student) if @merge_record
    @merges_as_target = @student.merges_as_target.includes(:actor, :source_student).recent.to_a
    @merge_candidates_count =
      if @student.deleted?
        0
      else
        StudentMergeService.candidates_for(@student, scope: editable_student_scope).count
      end

    load_drawer_overview
    load_drawer_intentions
    render layout: false
  end

  # 学员编辑抽屉：档案编辑表单从详情抽屉拆出，按需加载。
  def edit
    @student = editable_student_scope
      .includes(:grade, :day_school, :guardians, :received_referral, :referrer)
      .find(params[:id])
    if @student.merged?
      redirect_to admin_students_path(student_list_params), alert: "该学员已合并至其他学员，不能编辑"
      return
    end
    @grades = Current.user.grades_by_campuse(Current.campuse.id).order(:level)
    @day_schools = DaySchool.where(campuse_id: Current.campuse.id).order(:name)
    @semesters = Current.campuse.semesters.order(seq: :desc)
    @drawer_frame_id = helpers.student_edit_frame_id(@student)
    @from = params[:from] == "follow_up" ? "follow_up" : nil

    render layout: false
  end

  def create
    unless student_scope_valid?
      redirect_to admin_student_follow_ups_path, alert: "年级、日校或入学学期不在当前授权范围内"
      return
    end

    @student = Student.new(student_params)
    @student.campuse_id = Current.campuse.id
    @student.created_by = Current.user
    @student.require_guardian = true

    if @student.save
      ahoy.track "新建学员", grade_id: @student.grade_id, channel: analytics_channel
      redirect_to admin_student_follow_ups_path, notice: "学员创建成功"
    else
      redirect_to admin_student_follow_ups_path, alert: "学员创建失败，#{@student.errors.full_messages.join("；")}"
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
      redirect_to admin_student_follow_ups_path, alert: "请选择要导入的 Excel 文件"
      return
    end

    unless File.extname(params[:students_file].original_filename.to_s).casecmp?(".xlsx")
      redirect_to admin_student_follow_ups_path, alert: "请上传 .xlsx 格式的 Excel 文件"
      return
    end

    begin
      created, updated, skipped, failures = Student.add_by_xlsx(
        Current.campuse.id, params[:students_file], grade_ids: grade_ids, created_by: Current.user
      )
    rescue Roo::Error, Zip::Error, Errno::ENOENT
      redirect_to admin_student_follow_ups_path, alert: "Excel 文件读取失败，请确认文件内容与格式"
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
    redirect_to admin_student_follow_ups_path, flash: flash_options
  rescue ActiveRecord::ActiveRecordError
    redirect_to admin_student_follow_ups_path, alert: "导入失败，本批数据已全部回滚，请检查数据后重试"
  end

  def update
    @student = editable_student_scope.find(params[:id])
    if @student.merged?
      redirect_to update_destination_path, alert: "该学员已合并至其他学员，不能编辑"
      return
    end
    unless student_scope_valid?(current_in_semester_id: @student.in_semester_id)
      redirect_to update_destination_path, alert: "年级、日校或入学学期不在当前授权范围内"
      return
    end

    @student.require_guardian = true

    if @student.update(student_params)
      redirect_to update_destination_path, notice: "学员信息更新成功"
    else
      redirect_to update_destination_path, alert: "学员信息更新失败，#{@student.errors.full_messages.join("；")}"
    end
  end

  # 软删除：隐藏学员但保留班级与考勤历史，可在「已删除」中恢复
  def destroy
    @student = editable_student_scope.find(params[:id])
    @student.soft_delete!
    destination =
      if params[:from] == "follow_up"
        admin_student_follow_ups_path(follow_up_list_params)
      else
        admin_students_path(student_list_params)
      end
    redirect_to destination, notice: "#{@student.name} 已删除，可在「已删除」中恢复"
  end

  def restore
    @student = editable_student_scope.find(params[:id])
    if @student.merged?
      destination = StudentMerge.final_target_for(@student)
      redirect_to admin_students_path(student_list_params.merge(filter: "deleted")),
        alert: "该学员已合并至「#{destination&.identity_label || "其他学员"}」，不能恢复"
      return
    end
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
      @latest_note = @student.communication_notes.home_school.recent.first
      @notes_count = @student.communication_notes.home_school.count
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

    # 阶段 5 P1：「下学期意向」区块数据——科目取当前学期在班班级，意向与转预留状态按紧邻下学期
    def load_drawer_intentions
      @next_semester = Current.semester&.related_next_semester
      return if @next_semester.blank?

      current_klass_ids = KlassStudent.active
        .where(student_id: @student.id, status: "in")
        .joins(:semester_klass)
        .where(semester_klasses: { semester_id: Current.semester.id })
        .pluck("semester_klasses.id")
      @intention_subjects = Subject.where(
        id: SemesterKlass.where(id: current_klass_ids).select(:subject_id)
      ).ordered
      @pre_register_subjects = Current.campuse.subjects.ordered
      @student_intentions = StudentIntention
        .where(student_id: @student.id, target_semester_id: @next_semester.id)
        .index_by(&:subject_id)
      @intention_reservations = Reservation
        .where(student_id: @student.id, semester_id: @next_semester.id)
        .index_by(&:subject_id)
    end

    # 考勤筛选只认缺勤 / 缺课 / 事假 / 病假，其余值（含空值）都按「全部」处理。
    def normalize_attendance_status(value)
      value = value.to_s
      ATTENDANCE_STATUS_FILTERS.include?(value) ? value : nil
    end

    # 下学期意向筛选只认续报 / 待定 / 不续报；科目筛选限字符串 id
    def normalize_renew_intention(value)
      value = value.to_s
      StudentIntention::INTENTIONS.key?(value) ? value : nil
    end

    # 当前学期在班学员中，任一已开课课次考勤命中该状态的学生 id；「缺勤」是病假 / 事假 / 缺课的并集
    def attendance_student_ids(status)
      statuses = status == "absence" ? ABSENCE_STATUSES : status
      Attendance.joins(:klass_student)
        .where(klass_students: { id: klass_students_in_current_semester.select(:id) })
        .where(status: statuses)
        .select("klass_students.student_id")
    end

    # 只能操作授权年级内的学员；年级主任与管理员共用该范围
    def editable_student_scope
      access.editable_students(Student)
    end

    # 同一学员在页面多个区块出现时，允许调用方传入唯一的抽屉 / turbo-frame id
    def requested_drawer_id_param(key, fallback)
      value = params[key].to_s
      value.match?(/\A[A-Za-z0-9_-]{1,100}\z/) ? value : fallback
    end

    # 在班学员管理只剩两张状态卡：在班学员（默认）与已删除
    def normalize_filter(value)
      value.to_s == "deleted" ? "deleted" : "in_class"
    end

    # 从跟进页打开详情抽屉编辑后回到跟进页
    def update_destination_path
      params[:from] == "follow_up" ? admin_student_follow_ups_path : admin_students_path
    end

    # 删除 / 恢复后回到原来的筛选与搜索状态
    def student_list_params
      {
        filter: (normalize_filter(params[:filter]) if params[:filter].present?),
        manager: normalize_manager_filter(params[:manager]).presence,
        duplicate: ("1" if params[:duplicate] == "1"),
        communication_score: normalize_communication_score(params[:communication_score]),
        attendance_status: normalize_attendance_status(params[:attendance_status]),
        renew_intention: normalize_renew_intention(params[:renew_intention]).presence,
        renew_subject_id: params[:renew_subject_id].presence,
        q: normalized_q_params
      }.compact
    end

    # 两张状态卡合并为一条聚合查询：当前学期在班学员（active）+ 已删除学员。
    def filter_counts(scoped)
      row = scoped
        .joins("LEFT JOIN (#{current_semester_in_class_student_ids.to_sql}) in_class_students ON in_class_students.student_id = students.id")
        .pick(
          Arel.sql("SUM(CASE WHEN students.deleted_at IS NULL AND in_class_students.student_id IS NOT NULL THEN 1 ELSE 0 END)"),
          Arel.sql("SUM(CASE WHEN students.deleted_at IS NOT NULL THEN 1 ELSE 0 END)")
        )
      in_class, deleted = row.map(&:to_i)
      { in_class:, deleted: }
    end
end
