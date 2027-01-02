class Admin::SemesterKlassesController < AdminController
  include KlassDetailContext

  before_action -> { require_capability!(:manage_klasses, message: "无权限访问该页面") }

  # 批量编辑表格允许单格修改的字段（结构字段在非空 / 锁定场景由 batch_field_check 拦截）
  BATCH_STRUCTURAL_FIELDS = %i[grade_id phase subject_id genre times].freeze
  BATCH_EDIT_FIELDS = (BATCH_STRUCTURAL_FIELDS + %i[seq teacher_id classroom_id time_slot_id day_type]).freeze
  OVERVIEW_GENRE_ORDER = %w[CC XQ XZ JY TG].freeze

  # 复制：管理员 / 经理可复制任意班级；年级主任可复制授权年级内的全部班级（见 copy / copy_create）
  before_action -> { require_capability!(:copy_klass, message: "无权限访问该页面") },
    only: :copy_create
  before_action -> { require_capability!(:manage_reserve_setting, message: "年级主任无权限访问该页面") },
    only: :update_reserve_setting

  def export_attendances
    semester = selected_semester
    if semester.blank?
      redirect_to admin_semester_klasses_path, alert: "当前校区还没有学期"
      return
    end

    ahoy.track "导出报表", report: "班级考勤表", semester_id: semester.id, channel: analytics_channel
    send_data AttendanceWorkbook.new(
      campuse: Current.campuse,
      semester: semester,
      grade_ids: allowed_grade_ids
    ).to_xlsx,
      filename: "班级考勤表-#{semester.name}-#{Current.campuse.name}.xlsx",
      type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      disposition: "attachment"
  end

  # 预留设置：统计报表页头直接查看 / 调整本校区的最少上课次数
  def update_reserve_setting
    value = Integer(params[:reserve_min_attendances].to_s, exception: false)
    if value.nil? || value.negative?
      redirect_to statistics_reports_path, alert: "请输入不小于 0 的整数"
      return
    end

    if Current.campuse.update(reserve_min_attendances: value)
      redirect_to statistics_reports_path, notice: "预留设置已更新：最少上课 #{value} 次"
    else
      redirect_to statistics_reports_path, alert: "预留设置更新失败"
    end
  end

  def index
    @semesters = Current.campuse.semesters.order(:seq)
    if invalid_semester_filter?
      redirect_to admin_semester_klasses_path, alert: "所选学期不存在或不属于当前校区"
      return
    end
    @semester = selected_semester
    @operational_view = operational_semester?(@semester)
    @semester_status = @semester ? SemesterWritePolicy.status_for(@semester) : nil
    @preparing_view = @semester_status == :preparing
    @can_create_klass = Current.semester.present? && new_klass_semester_allowed?(@semester)
    # 只看归属于我：按班级归属（grade_director_id）过滤；超级管理员 / 管理员默认不勾选，年级主任默认勾选
    @mine = params.key?(:mine) ? params[:mine].present? : grade_director?
    @q = SemesterKlass.ransack(klass_search_params)
    @sks = visible_klasses(@q.result).where(
      campuse_id: Current.campuse.id,
      semester_id: @semester&.id,
    ).includes(:grade, :subject, :teacher, :grade_director, :semester, :courses, :time_slot).distinct.to_a
    @sks = @sks.select { |sk| access.owns_klass?(sk) } if @mine
    @overview_view = overview_view_mode?
    @batch_edit = batch_edit_mode? && (@operational_view || @preparing_view)
    @sks.sort_by! { |sk| [ sk.grade.level, sk.subject.name, *sk.display_order_key ] }
    @active_counts = KlassStudent.active.where(semester_klass_id: @sks.map(&:id), status: "in").group(:semester_klass_id).count
    # 预留率按预留表的登记口径：在班学员中已登记下学期同科目预留的人数 / 在班人数
    set_class_category_rates
    # 年级主任看不到汇总统计卡，就不必聚合课次数据
    unless grade_director?
      @total_courses = @sks.sum { |sk| sk.times.to_i }
      @started_courses = @sks.sum { |sk| sk.courses.count(&:started?) }
    end
    @grade_groups = @sks.group_by(&:grade).sort_by { |grade, _| grade.level }
    set_klass_filter_options
    # 复制视图：来源可为当前或历史学期（目标固定为下学期），只读展示预留率与复制入口
    @copy_view = copy_view_mode? && access.can?(:copy_klass) &&
      %i[current historical].include?(@semester_status) && copy_view_target_semester.present?
    if @overview_view
      set_overview_context
    elsif @batch_edit
      set_batch_edit_context
    elsif @copy_view
      set_copy_view_context(@sks.map(&:id))
    end
    # 开班抽屉按需加载（drawer action），列表页不再预置教师 / 归属 / 年级科目配置
  end

  def create
    raw_semester_id = params.dig(:semester_klass, :semester_id)
    semester = new_klass_semester(raw_semester_id)
    if semester.blank?
      redirect_to admin_semester_klasses_path, alert: new_klass_semester_denial_message(raw_semester_id)
      return
    end

    unless allowed_grade_ids.include?(params.dig(:semester_klass, :grade_id).to_i)
      redirect_to admin_semester_klasses_path, alert: "无权操作该年级的班级"
      return
    end

    @sk = SemesterKlass.new(semester_klass_params.except(:teacher_id, :subject_id))
    @sk.campuse_id = Current.campuse.id
    @sk.semester_id = semester.id
    @sk.created_by = Current.user
    teacher, subject, subject_error = resolve_teacher_and_subject(@sk)
    if subject_error
      redirect_to admin_semester_klasses_path(semester_id: semester.id), alert: subject_error
      return
    end
    if teacher && !teacher.covers?(@sk.grade_id, @sk.genre)
      redirect_to admin_semester_klasses_path, alert: "该教师没有该年级 / 班型的带课权限"
      return
    end
    @sk.teacher = teacher
    @sk.subject = subject
    @sk.times = configured_times_for(@sk.grade_id, @sk.subject_id, semester: semester) if @sk.times.blank?
    @sk.seq = SemesterKlass.next_seq(
      campuse_id: @sk.campuse_id,
      semester_id: @sk.semester_id,
      grade_id: @sk.grade_id,
      subject_id: @sk.subject_id,
      genre: @sk.genre,
      phase: @sk.phase
    )
    owner = resolve_grade_director(grade_id: @sk.grade_id, genre: @sk.genre)
    if owner == :invalid
      redirect_to admin_semester_klasses_path, alert: "所选归属人与该班级的年级/班型不匹配"
      return
    end
    @sk.grade_director = owner

    if @sk.save
      added, created, skipped, grade_mismatch, same_subject_names, conflict_labels = apply_students(@sk)
      ahoy.track "创建班级", klass_id: @sk.id, semester_id: @sk.semester_id, grade_id: @sk.grade_id,
        subject_id: @sk.subject_id, genre: @sk.genre, phase: @sk.phase, added_count: added,
        channel: analytics_channel
      message = klass_saved_notice("班级创建成功", added, created, skipped, grade_mismatch, same_subject_names, conflict_labels)
      redirect_to admin_semester_klass_path(@sk), flash: conflict_labels.any? ? { warning: message } : { notice: message }
    else
      redirect_to admin_semester_klasses_path(semester_id: semester.id), alert: "班级创建失败，#{@sk.errors.full_messages.join("；")}"
    end
  end

  def update
    grade_id = params.dig(:semester_klass, :grade_id)
    if grade_id.present? && !allowed_grade_ids.include?(grade_id.to_i)
      redirect_to admin_semester_klasses_path, alert: "无权操作该年级的班级"
      return
    end

    @sk = find_prep_editable_klass!(params[:id])
    unless access.can_manage_klass?(@sk)
      redirect_to admin_semester_klass_path(@sk), alert: "无权操作该年级的班级"
      return
    end

    # 已有学员的班与历史临时解锁只开放排课字段：年级 / 阶段 / 科目 / 班型 / 课次数改动明确拒绝；
    # 尚无学员的空班可完整编辑班级信息，不静默忽略
    if structure_change_locked?(@sk)
      if locked_field_change?(@sk)
        redirect_to admin_semester_klass_path(@sk), alert: klass_field_lock_message(@sk)
        return
      end
    end

    teacher, subject, subject_error = resolve_teacher_and_subject(@sk)
    if subject_error
      redirect_to admin_semester_klasses_path, alert: subject_error
      return
    end
    if structure_change_locked?(@sk) && subject.id != @sk.subject_id
      redirect_to admin_semester_klass_path(@sk), alert: klass_field_lock_message(@sk)
      return
    end
    attrs = semester_klass_params.except(:teacher_id, :subject_id).merge(teacher_id: teacher&.id, subject_id: subject.id)
    # 换教师（或年级/班型改动）时校验带课权限；存量不匹配班级改其它字段不受影响
    effective_grade = attrs[:grade_id] || @sk.grade_id
    effective_genre = attrs[:genre] || @sk.genre
    if teacher && (teacher.id != @sk.teacher_id || effective_grade != @sk.grade_id || effective_genre != @sk.genre)
      unless teacher.covers?(effective_grade, effective_genre)
        redirect_to admin_semester_klasses_path, alert: "该教师没有该年级 / 班型的带课权限"
        return
      end
    end
    attrs[:times] = @sk.times if attrs[:times].blank?
    owner = resolve_grade_director(grade_id: attrs[:grade_id] || @sk.grade_id, genre: attrs[:genre] || @sk.genre)
    if owner == :invalid
      redirect_to admin_semester_klasses_path, alert: "所选归属人与该班级的年级/班型不匹配"
      return
    end
    attrs[:grade_director] = owner

    if @sk.update(attrs)
      log_corrected_write(@sk.semester, "班级信息更正", @sk)
      redirect_to admin_semester_klass_path(@sk), notice: "班级更新成功"
    else
      redirect_to admin_semester_klasses_path, alert: "班级更新失败，#{@sk.errors.full_messages.join("；")}"
    end
  end

  # 班级详情「学员名单」抽屉：只追加学员（移出 / 退课 / 转出仍在考勤表勾选操作）
  def add_students
    @sk = find_roster_editable_klass!(params[:id])
    unless access.can_manage_klass?(@sk)
      redirect_to admin_semester_klass_path(@sk), alert: "无权操作该年级的班级"
      return
    end

    reservation_ids = Array(params[:reservation_ids]).reject(&:blank?)
    if reservation_ids.any? && !access.can?(:view_reservations)
      redirect_to admin_semester_klass_path(@sk), alert: "无权限从预留表选择学员"
      return
    end

    if params[:students_text].blank? && Array(params[:student_ids]).reject(&:blank?).empty?
      if reservation_ids.any?
        available = roster_reservation_scope(@sk)
          .where(id: reservation_ids)
          .where.not(student_id: @sk.klass_students.select(:student_id))
        unless available.exists?
          redirect_to admin_semester_klass_path(@sk), alert: "所选预留学员已进班或不可用"
          return
        end
      else
        redirect_to admin_semester_klass_path(@sk), alert: "请选择或粘贴要加入的学员"
        return
      end
    end

    added, created, skipped, grade_mismatch, same_subject_names, conflict_labels = apply_students(@sk)
    if added.positive? || created.positive?
      log_corrected_write(@sk.semester, "名单加入", nil, added: added, created: created)
    end
    message = klass_saved_notice("学员名单已更新", added, created, skipped, grade_mismatch, same_subject_names, conflict_labels)
    redirect_to admin_semester_klass_path(@sk), flash: conflict_labels.any? ? { warning: message } : { notice: message }
  end

  # 批量编辑表格：一次只提交一个字段，turbo_stream 回显整行（成功 / 失败都保持行内选项最新）
  def update_field
    @sk = find_prep_editable_klass!(params[:id])
    unless access.can_manage_klass?(@sk)
      render_batch_row_update(alert: "无权操作该年级的班级")
      return
    end

    field = params[:field].to_s
    unless BATCH_EDIT_FIELDS.map(&:to_s).include?(field)
      head :bad_request
      return
    end

    value = params.dig(:semester_klass, field)
    error = batch_field_check(field, value)
    if error
      render_batch_row_update(alert: error)
      return
    end

    attrs = { field.to_sym => value }.merge(batch_ownership_attrs(field, value))
    if field == "subject_id" && @sk.teacher && @sk.teacher.subject_id.to_s != value.to_s
      attrs[:teacher_id] = nil
    end
    if @sk.update(attrs)
      log_corrected_write(@sk.semester, "班级排课字段更正", @sk, field: field)
      # 冲突照常保存，只给红色告警（与 CopyService 冲突可覆盖口径一致）
      set_batch_edit_context
      conflicts = @klass_conflicts.fetch(@sk.id, [])
      if conflicts.any?
        render_batch_row_update(alert: "已更新：#{@sk.name}，存在#{conflicts.map(&:type_label).uniq.join("/")}：" \
          "#{conflicts.map(&:detail_label).uniq.join("；")}")
      else
        render_batch_row_update(notice: "已更新：#{@sk.name}")
      end
    else
      @sk.reload
      render_batch_row_update(alert: "班级更新失败，#{@sk.errors.full_messages.join("；")}")
    end
  end

  # 删除班级：当前学期连同课次、报名与考勤记录一并删除，仅超级管理员可执行；
  # 下学期仅可删「无学员且未开课」的准备班（创建即生成的未开课课次不算业务数据）
  def destroy
    @sk = campuse_klasses.find(params[:id])

    if SemesterWritePolicy.preparing?(@sk.semester)
      unless access.can_manage_klass?(@sk)
        redirect_to admin_semester_klass_path(@sk), alert: "无权操作该年级的班级"
        return
      end
      if @sk.klass_students.exists? || @sk.courses.where.not(start_date: nil).exists?
        redirect_to admin_semester_klass_path(@sk),
          alert: "该班级已有学员或已开课，不能删除；请先移出预分班学员。"
        return
      elsif @sk.execution_recorded?
        redirect_to admin_semester_klass_path(@sk),
          alert: "该班级已有考勤或成绩记录，不能删除；请等该学期成为当前学期后由超级管理员处理。"
        return
      end
    else
      if SemesterWritePolicy.historical?(@sk.semester)
        redirect_to admin_semester_klass_path(@sk),
          alert: @sk.semester.correction_unlocked? ? "临时解锁仅用于更正，不支持删除学期、班级或学员。" : "历史学期已锁定，不能删除。"
        return
      end
      SemesterWritePolicy.allow!(@sk.semester, requirement: :operational, record: @sk)
      unless access.admin?
        redirect_to admin_semester_klass_path(@sk), alert: "只有超级管理员可以删除班级"
        return
      end
    end

    name = @sk.name
    @sk.destroy
    redirect_to admin_semester_klasses_path, notice: "已删除班级 #{name}"
  end

  def copy_create
    target_semester = copy_target_semester
    source = campuse_klasses.find_by(id: params[:source_klass_id].presence || params[:return_klass_id])

    if source.nil?
      redirect_to admin_semester_klasses_path, alert: "未找到要复制的班级"
      return
    end

    # 来源可为当前或历史学期（历史只读参照）；准备中 / 更晚学期明确拒绝
    source_status = SemesterWritePolicy.status_for(source.semester)
    unless %i[current historical].include?(source_status)
      redirect_to admin_semester_klasses_path,
        alert: "只能复制当前或历史学期的班级，#{SemesterWritePolicy.message_for(source.semester, requirement: :operational)}"
      return
    end

    if target_semester.nil?
      redirect_to admin_semester_klass_path(source),
        alert: "只能复制到当前学期的下一学期，请先在学期管理中创建下学期"
      return
    end

    unless access.can_manage_klass?(source)
      redirect_to admin_semester_klasses_path, alert: "无权复制该班级"
      return
    end

    # 已复制过的班级不再新建：班级信息锁定，只把新预留、尚未入班的学员补进已复制的班级
    if source && (copied_klass = SemesterScheduling::CopyService.copied_klass_for(source.id, target_semester, campuse: Current.campuse))
      add_new_reserved_students(source, copied_klass, target_semester)
      return
    end

    unless allowed_grade_ids.include?(params.dig(:semester_klass, :grade_id).to_i)
      redirect_to admin_semester_klasses_path, alert: "无权操作该年级的班级"
      return
    end

    @sk = SemesterKlass.new(semester_klass_params.except(:teacher_id, :subject_id))
    @sk.subject = source.subject
    if params.dig(:semester_klass, :phase).blank?
      @sk.phase = SemesterScheduling::CopyService.default_phase_for(source)
    end
    if target_semester.weekend? && !params[:semester_klass].key?(:day_type)
      @sk.day_type = SemesterScheduling::CopyService.default_day_type_for(@sk.phase)
    end
    @sk.source_semester_klass = source
    @sk.semester_id = target_semester.id
    @sk.campuse_id = Current.campuse.id
    @sk.created_by = Current.user
    teacher, subject, subject_error = resolve_teacher_and_subject(@sk)
    if subject_error
      redirect_to admin_semester_klasses_path, alert: subject_error
      return
    end
    if teacher && !teacher.covers?(@sk.grade_id, @sk.genre)
      redirect_to admin_semester_klasses_path, alert: "该教师没有该年级 / 班型的带课权限"
      return
    end
    @sk.teacher = teacher
    @sk.subject = subject
    @sk.grade_director = GradeDirectorClassOwnership.owner_for(
      Current.campuse.id, @sk.grade_id, @sk.genre
    )

    if @sk.save
      outcome = SemesterScheduling::CopyService.enroll_roster(
        @sk, SemesterScheduling::CopyService.roster_reservations(source, target_semester, student_scope: copy_student_scope)
      )
      same_subject_names = outcome[:same_subject_names]
      conflict_labels = outcome[:conflict_labels]
      same_subject_notice = same_subject_names.any? ? "，其中 #{same_subject_names.join("、")} 已在同学期同科目其他班，请确认" : ""
      conflict_notice = conflict_labels.any? ? "，#{conflict_labels.size} 人因时段冲突已一并加入，请后续手动调整：#{conflict_labels.join("、")}" : ""
      ahoy.track "复制班级", klass_id: @sk.id, target_semester_id: target_semester.id,
        source_klass_id: source&.id, grade_id: @sk.grade_id,
        subject_id: @sk.subject_id, channel: analytics_channel

      if target_semester == Current.semester
        destination = admin_semester_klass_path(@sk)
        message = "复制成功，已生成 #{@sk.name}#{same_subject_notice}#{conflict_notice}"
      else
        destination = params[:return_klass_id].present? && source ? admin_semester_klass_path(source) : admin_semester_klass_path(@sk)
        message = "复制成功，已在 #{target_semester.name} 生成 #{@sk.name}#{same_subject_notice}#{conflict_notice}"
      end
      redirect_to destination, flash: conflict_labels.any? ? { warning: message } : { notice: message }
    else
      destination = source ? admin_semester_klass_path(source) : admin_semester_klasses_path
      redirect_to destination, alert: "复制失败，#{@sk.errors.full_messages.join("；")}"
    end
  end

  # 复制视图批量复制：复用 CopyService 生成预览，写进页面右侧 drawer 的 turbo-frame，不跳页
  def preview_batch_copy
    return head :not_found unless batch_copy_allowed?

    @copy_batch_submission = batch_copy_submission
    @copy_batch_plan = batch_copy_service.build_plan(**@copy_batch_submission)
    render :preview_batch_copy, layout: false
  rescue ActiveRecord::RecordNotFound
    head :not_found
  end

  # 批量复制执行：整批单事务；阻断或失败时把原因回写到同一 drawer
  def batch_copy
    return head :not_found unless batch_copy_allowed?

    @copy_batch_submission = batch_copy_submission
    plan = batch_copy_service.build_plan(**@copy_batch_submission)
    if plan.blocking?
      @copy_batch_plan = plan
      @copy_batch_alert = "无法执行批量复制：#{plan.blocking_reasons.join("；")}"
      render :preview_batch_copy, status: :unprocessable_entity, layout: false
      return
    end

    @copy_batch_result = batch_copy_service.execute(plan)
    track_klass_batch_copy(plan, @copy_batch_result)
    render :preview_batch_copy, layout: false
  rescue ActiveRecord::RecordNotFound
    head :not_found
  rescue SemesterScheduling::CopyService::BlockedError => e
    @copy_batch_alert = "无法执行批量复制：#{e.message}"
    render :preview_batch_copy, status: :unprocessable_entity, layout: false
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, ActiveRecord::StatementInvalid, ActiveRecord::ActiveRecordError => e
    @copy_batch_alert = "批量复制失败，已整批回滚：#{e.message}"
    render :preview_batch_copy, status: :unprocessable_entity, layout: false
  end

  def export_attendance
    @sk = campuse_klasses.includes(:semester, :campuse, :teacher, :time_slot, :classroom).find(params[:id])
    ahoy.track "导出报表", report: "单班考勤表", klass_id: @sk.id, channel: analytics_channel
    send_data AttendanceSheet.new(@sk).to_xlsx,
      filename: "#{@sk.name}-#{@sk.semester.name}-考勤表.xlsx",
      type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      disposition: "attachment"
  end

  # 预留下学期：仅登记预留，或把勾选的在班学员直接加入 / 开设下学期班级
  def reserve
    @sk = find_operational_klass!(params[:id])
    unless access.can_manage_klass?(@sk)
      redirect_to admin_semester_klass_path(@sk), alert: "无权操作该年级的班级"
      return
    end
    next_semester = @sk.semester.related_next_semester

    if next_semester.blank? || !SemesterWritePolicy.preparable?(next_semester)
      redirect_to admin_semester_klass_path(@sk), alert: "下学期尚未创建，无法预留"
      return
    end

    student_ids = Array(params[:student_ids]).reject(&:blank?)
    students = @sk.klass_students.where(status: "in", student_id: student_ids).includes(:student).map(&:student)

    if students.empty?
      redirect_to admin_semester_klass_path(@sk), alert: "请选择要预留的学员"
      return
    end

    case params[:mode].presence_in(%w[join create])
    when "join" then reserve_join_existing(students, next_semester)
    when "create" then reserve_create_klass(students, next_semester)
    else reserve_only(students, next_semester)
    end
  end

  def show
    @sk = campuse_klasses
      .includes(:semester, :grade, :subject, :teacher, :grade_director, :classroom, :time_slot)
      .find(params[:id])
    @view_mode = params[:view] == "scores" && access.can?(:view_exam_scores) ? "scores" : "attendance"
    set_klass_context
    set_score_table_context if @view_mode == "scores"
  end

  # 班级详情的开班 / 编辑 / 复制 / 学员名单抽屉按需加载：只查当前班级，避免首屏渲染含全量学员的表单
  def drawer
    @drawer_kind = params[:kind].presence_in(%w[new edit copy roster]) || "new"
    if @drawer_kind == "new"
      @sk = SemesterKlass.new
      # 开班仅限当前学期与下学期；未传 semester_id 默认当前学期，显式传入非法/锁定学期明确拒绝，不静默回退
      if params[:semester_id].present?
        requested = Current.campuse.semesters.find_by(id: params[:semester_id])
        if requested.nil?
          redirect_to admin_semester_klasses_path, alert: "所选学期不存在或不属于当前校区"
          return
        end
        unless new_klass_semester_allowed?(requested)
          redirect_to admin_semester_klasses_path(semester_id: requested.id),
            alert: SemesterWritePolicy.message_for(requested, requirement: :preparation)
          return
        end
        @drawer_semester = requested
      else
        @drawer_semester = Current.semester
      end
      @drawer_semesters = new_klass_semester_options
    elsif @drawer_kind == "roster"
      @sk = find_roster_editable_klass!(params[:id])
      unless access.can_manage_klass?(@sk)
        redirect_to admin_semester_klass_path(@sk), alert: "无权操作该年级的班级"
        return
      end
      @sk = campuse_klasses.includes(:semester, :grade, :subject, :teacher, :grade_director).find(@sk.id)
      @drawer_existing_klass_students = @sk.klass_students.includes(:student).to_a
      enrolled_ids = @drawer_existing_klass_students.map(&:student_id)
      @drawer_roster_candidates = roster_candidates_for(@sk).reject { |student| enrolled_ids.include?(student.id) }
      @drawer_roster_reservation_filters = roster_reservation_filters(@sk)
      @drawer_roster_reservation_filter_grades,
        @drawer_roster_reservation_filter_subjects,
        @drawer_roster_reservation_filter_genres = roster_reservation_filter_options(@sk)
      @drawer_roster_reservations = roster_reservations_for(
        @sk, exclude_student_ids: enrolled_ids, filters: @drawer_roster_reservation_filters
      )
    else
      @sk = campuse_klasses
        .includes(:semester, :grade, :subject, :teacher, :grade_director)
        .find(params[:id])
      # 编辑抽屉：当前学期照常，下学期（准备中）开放排课准备，
      # 下学期班已有执行记录时按执行数据只读，不开编辑抽屉；
      # 历史学期仅在有效临时解锁（更正）时开放，未来学期策略拒绝；
      # 复制抽屉的来源学期（当前 / 历史均可）由下方 copy 分支单独控制
      if @drawer_kind == "edit" && !SemesterWritePolicy.preparable?(@sk.semester) && !historical_correction?(@sk)
        SemesterWritePolicy.allow!(@sk.semester, requirement: :operational, record: @sk)
      elsif @drawer_kind == "edit" && SemesterWritePolicy.preparing?(@sk.semester) && @sk.execution_recorded?
        redirect_to admin_semester_klass_path(@sk),
          alert: "该班级已有开课、考勤或成绩记录，下学期准备通道仅支持尚无执行记录的班级；请等该学期成为当前学期后操作。"
        return
      end
      if @drawer_kind == "edit" && !access.can_manage_klass?(@sk)
        redirect_to admin_semester_klass_path(@sk), alert: "无权操作该年级的班级"
        return
      end
    end
    @drawer_frame_id = helpers.klass_drawer_frame_id(@drawer_kind, @sk.persisted? ? @sk : nil)

    unless @drawer_kind == "roster"
      @classrooms = Current.campuse.classrooms.order(:name)
      @time_slots = Current.campuse.time_slots.order(:start_time, :end_time)
      @subjects = Current.campuse.subjects.order(:position, :id)
      set_teacher_groups
      times_semester = case @drawer_kind
      when "new" then @drawer_semester
      when "edit" then @sk.semester
      else Current.semester
      end
      set_grade_subject_times_defaults(semester: times_semester)
      set_grade_director_options
      @new_class_candidates = new_class_candidates
    end

    if @drawer_kind == "copy"
      unless access.can?(:copy_klass) && access.can_manage_klass?(@sk)
        redirect_to admin_semester_klass_path(@sk), alert: "无权限复制该班级"
        return
      end
      # 来源可为当前或历史学期；准备中 / 更晚学期明确拒绝
      unless %i[current historical].include?(SemesterWritePolicy.status_for(@sk.semester))
        SemesterWritePolicy.allow!(@sk.semester, requirement: :operational, record: @sk)
      end

      @target_semester = copy_view_target_semester
      unless @target_semester && SemesterWritePolicy.preparable?(@target_semester)
        redirect_to admin_semester_klass_path(@sk), alert: "只能复制到当前学期的下一学期，请先在学期管理中创建下学期"
        return
      end

      @active_counts = { @sk.id => @sk.klass_students.where(status: "in").count }
      @copy_reservations_by_klass = copy_reservations_by_klass([ @sk.id ])
      @copied_klass_by_source_id = copied_klasses_from_sources([ @sk.id ])
    end

    render layout: false
  end

  private
  def reserve_only(students, next_semester)
    grade = Grade.find_by(id: params[:new_grade_id])
    # 教师可不指定，留到预留表生成分班时再选
    teacher = @sk.campuse.teachers.active.find_by(id: params[:new_teacher_id], subject_id: @sk.subject_id) if params[:new_teacher_id].present?
    genre = params[:new_genre].presence
    # 预留只校验授权年级与目标班型合法性；同年级主任可跨班型预留，生成 / 分班也不再按原班型授权限制
    reserve_checks = {
      grade_found: grade.present?,
      grade_in_reserve_ids: grade.present? && reserve_grade_ids.include?(grade.id),
      genre_valid: SemesterKlass::GENRE_MAP.value?(genre)
    }
    unless reserve_checks.values.all?
      Rails.logger.warn format(
        "[reserve_check] failed klass_id=%d sk_grade_id=%d reserve_grade_ids=%s user_id=%d user_role=%s " \
        "campuse_id=%d new_grade_id=%s new_genre=%s checks=%s",
        @sk.id, @sk.grade_id, reserve_grade_ids.inspect, Current.user.id, access.role.inspect,
        Current.campuse.id, params[:new_grade_id].inspect, genre.inspect,
        reserve_checks.reject { |_, ok| ok }.keys.inspect
      )
      redirect_to admin_semester_klass_path(@sk), alert: "请选择目标年级和班型"
      return
    end
    if params[:new_teacher_id].present? && teacher.blank?
      redirect_to admin_semester_klass_path(@sk), alert: "所选教师不是本科目的在任教师"
      return
    end
    if teacher && !teacher.covers?(grade.id, genre)
      redirect_to admin_semester_klass_path(@sk), alert: "该教师没有该年级 / 班型的带课权限"
      return
    end

    reserved = 0
    skipped = 0
    ActiveRecord::Base.transaction do
      students.each do |student|
        reservation = Reservation.find_or_initialize_by(
          student_id: student.id, semester_id: next_semester.id, subject_id: @sk.subject_id
        )
        # 已经生成下学期班级的记录不再改动
        if reservation.semester_klass_id.present?
          skipped += 1
          next
        end

        reservation.assign_attributes(grade: grade, genre: genre, teacher: teacher, source_semester: @sk.semester, source_semester_klass: @sk)
        if reservation.save
          reserved += 1
        else
          skipped += 1
        end
      end
    end

    if reserved.zero?
      redirect_to admin_semester_klass_path(@sk), alert: "没有学员被预留，可能已全部登记"
      return
    end

    notice = "已预留 #{reserved} 名学员到 #{next_semester.name}，可在「预留表」中分班"
    notice += "（跳过 #{skipped} 人）" if skipped.positive?
    redirect_to admin_semester_klass_path(@sk), notice: notice
  end

  def reserve_join_existing(students, next_semester)
    klass = visible_klasses(Current.campuse.semester_klasses)
      .where(semester_id: next_semester.id, subject_id: @sk.subject_id, grade_id: reserve_grade_ids)
      .includes(:semester, :subject, :grade, :teacher)
      .find_by(id: params[:target_klass_id])

    if klass.nil?
      redirect_to admin_semester_klass_path(@sk), alert: "请选择 #{next_semester.name} 本科目的已有班级"
      return
    end

    reservations = []
    skipped_placed = 0
    enrolled = grade_skipped = failed = 0
    subject_conflicts = []
    conflict_labels = []
    ActiveRecord::Base.transaction do
      reservations, skipped_placed = build_reserve_reservations(
        students, next_semester, grade: klass.grade, genre: klass.genre, teacher: klass.teacher
      )
      next if reservations.empty?

      enrolled, grade_skipped, subject_conflicts, conflict_labels, failed =
        SemesterScheduling::PlacementService.enroll(klass, reservations)
    end

    if reservations.empty?
      redirect_to admin_semester_klass_path(@sk), alert: "没有可加入 #{klass.name} 的学员，可能已全部排入 #{next_semester.name} 同科目班级"
      return
    end

    ahoy.track "预留加入班级", enrolled_count: enrolled, klass_id: klass.id,
      source_klass_id: @sk.id, channel: analytics_channel

    message = "已将 #{enrolled} 名学员加入班级 #{klass.name}，预留已标记为已进班"
    message += "（另有 #{grade_skipped} 名年级与所选班级不符，已跳过并保留待分班预留）" if grade_skipped.positive?
    message += "（跳过 #{skipped_placed} 人已排班）" if skipped_placed.positive?
    message += "（另有 #{conflict_labels.size} 人因时段冲突已一并加入，请后续手动调整：#{conflict_labels.join("、")}）" if conflict_labels.any?
    message += "（另有 #{subject_conflicts.join("、")} 已在同学期同科目其他班，已一并加入，请确认）" if subject_conflicts.any?
    message += "（另有 #{failed} 名未能加入，请检查班级课次）" if failed.positive?
    redirect_to admin_semester_klass_path(@sk), flash: conflict_labels.any? ? { warning: message } : { notice: message }
  rescue ActiveRecord::RecordInvalid => e
    redirect_to admin_semester_klass_path(@sk), alert: "加入班级失败：#{e.record.errors.full_messages.join("；")}"
  end

  def reserve_create_klass(students, next_semester)
    grade = Grade.find_by(id: params[:new_grade_id])
    genre = params[:new_genre].presence
    unless grade.present? && reserve_grade_ids.include?(grade.id) && SemesterKlass::GENRE_MAP.value?(genre)
      redirect_to admin_semester_klass_path(@sk), alert: "请选择目标年级和班型"
      return
    end
    unless allowed_grade_ids.include?(grade.id)
      redirect_to admin_semester_klass_path(@sk), alert: "无权操作该年级的班级"
      return
    end

    teacher = @sk.campuse.teachers.active.find_by(id: params[:new_teacher_id], subject_id: @sk.subject_id) if params[:new_teacher_id].present?
    if params[:new_teacher_id].present? && teacher.blank?
      redirect_to admin_semester_klass_path(@sk), alert: "所选教师不是本科目的在任教师"
      return
    end
    if teacher && !teacher.covers?(grade.id, genre)
      redirect_to admin_semester_klass_path(@sk), alert: "该教师没有该年级 / 班型的带课权限"
      return
    end

    phase = params[:new_phase].to_i
    phase = @sk.phase unless SemesterKlass::PHASE_PREFIX.key?(phase)

    if students.none? { |student| student.grade_id == grade.id }
      redirect_to admin_semester_klass_path(@sk),
        alert: "所选学员尚未升级到目标年级（本学年升年级请在「升年级」页预览并确认执行），请先将学员升到目标年级后再开设班级"
      return
    end

    klass = nil
    reservations = []
    skipped_placed = 0
    enrolled = grade_skipped = failed = 0
    subject_conflicts = []
    conflict_labels = []
    grade_unavailable = false
    ActiveRecord::Base.transaction do
      reservations, skipped_placed = build_reserve_reservations(
        students, next_semester, grade: grade, genre: genre, teacher: teacher
      )
      if reservations.any? && reservations.none? { |reservation| reservation.student.grade_id == grade.id }
        grade_unavailable = true
        raise ActiveRecord::Rollback
      end
      next if reservations.empty?

      klass = SemesterScheduling::PlacementService.create_klass_for(
        campuse: Current.campuse, user: Current.user, semester: next_semester,
        grade: grade, subject: @sk.subject, genre: genre, phase: phase, teacher: teacher,
        times: configured_times_for(grade.id, @sk.subject_id, semester: next_semester)
      )
      enrolled, grade_skipped, subject_conflicts, conflict_labels, failed =
        SemesterScheduling::PlacementService.enroll(klass, reservations)
    end

    if grade_unavailable
      redirect_to admin_semester_klass_path(@sk),
        alert: "所选学员尚未升级到目标年级（本学年升年级请在「升年级」页预览并确认执行），请先将学员升到目标年级后再开设班级"
      return
    end
    if klass.nil?
      redirect_to admin_semester_klass_path(@sk), alert: "没有可加入新班级的学员，可能已全部排入 #{next_semester.name} 同科目班级"
      return
    end

    ahoy.track "预留开设班级", klass_id: klass.id, source_klass_id: @sk.id,
      enrolled_count: enrolled, channel: analytics_channel

    message = "已在 #{next_semester.name} 开设新班级 #{klass.name}，加入 #{enrolled} 名学员，预留已标记为已进班"
    message += "（另有 #{grade_skipped} 名年级与班级不符，已跳过并保留待分班预留）" if grade_skipped.positive?
    message += "（跳过 #{skipped_placed} 人已排班）" if skipped_placed.positive?
    message += "（另有 #{conflict_labels.size} 人因时段冲突已一并加入，请后续手动调整：#{conflict_labels.join("、")}）" if conflict_labels.any?
    message += "（另有 #{subject_conflicts.join("、")} 已在同学期同科目其他班，已一并加入，请确认）" if subject_conflicts.any?
    message += "（另有 #{failed} 名未能加入，请检查班级课次）" if failed.positive?
    redirect_to admin_semester_klass_path(@sk), flash: conflict_labels.any? ? { warning: message } : { notice: message }
  rescue ActiveRecord::RecordInvalid => e
    redirect_to admin_semester_klass_path(@sk), alert: "开设班级失败：#{e.record.errors.full_messages.join("；")}"
  end

  def build_reserve_reservations(students, next_semester, grade:, genre:, teacher:)
    reservations = []
    skipped = 0
    students.each do |student|
      reservation = Reservation.find_or_initialize_by(
        student_id: student.id, semester_id: next_semester.id, subject_id: @sk.subject_id
      )
      if reservation.semester_klass_id.present?
        skipped += 1
        next
      end

      reservation.assign_attributes(
        grade: grade, genre: genre, teacher: teacher,
        source_semester: @sk.semester, source_semester_klass: @sk
      )
      if reservation.save
        reservations << reservation
      else
        skipped += 1
      end
    end
    [ reservations, skipped ]
  end

  # 总览视图分组：科目（按科目排序号）→ 班型（超常 / 兴趣 / 创新 / 精英 / 提高）→ 阶段 / 序号；
  # 班级学员只取未移出且在班（status = in）的学员，按姓名与重名序号排列；
  # 重复比对由总览前端按用户勾选的班级范围即时计算（未选班级不参与）。
  def set_overview_context
    @overview_students_by_klass_id = KlassStudent.active
      .where(semester_klass_id: @sks.map(&:id), status: "in")
      .includes(:student)
      .to_a
      .group_by(&:semester_klass_id)
      .transform_values { |rows| rows.map(&:student).sort_by { |student| [ student.name.to_s, student.name_seq.to_i ] } }
    @overview_subject_groups = @sks
      .group_by(&:subject)
      .sort_by { |subject, _| [ subject.position.to_i, subject.code.to_s, subject.name.to_s ] }
      .map do |subject, subject_sks|
        {
          subject: subject,
          genres: subject_sks
            .group_by(&:genre)
            .sort_by { |genre, _| [ OVERVIEW_GENRE_ORDER.index(genre) || OVERVIEW_GENRE_ORDER.size, genre ] }
            .map do |genre, genre_sks|
              {
                genre: genre,
                label: SemesterKlass::GENRE_MAP_REVERSE[genre] || genre,
                badge_class: SemesterKlass::GENRE_BADGE.fetch(genre, "badge-ghost"),
                classes: genre_sks.sort_by { |sk| [ *sk.display_order_key, sk.grade.level ] }
              }
            end
        }
      end
  end

  # 班级卡的纯新 / 拓科 / 回流 / 老生人数：纯新 / 回流按 GradeReport 学期口径，
  # 拓科与老生按本班科目判定：老生 = 上学期读同科目；拓科 = 上学期在读但上学期未读本班科目。
  # 班级管理展示真实在班，不应用排除。
  def set_class_category_rates
    @category_counts = {}
    @filter_summary = {
      active_count: 0, reserve_count: 0, reserve_rate: 0.0,
      paid_count: 0, paid_rate: 0.0,
      new_count: 0, new_rate: 0.0, expand_count: 0, expand_rate: 0.0,
      return_count: 0, return_rate: 0.0
    }
    return unless @semester && @sks.any?

    category_ids = GradeReport.new(
      campuse: Current.campuse, grade_ids: allowed_grade_ids,
      semester_id: @semester.id, apply_exclusions: false
    ).category_student_ids
    new_ids = category_ids[:new]
    return_ids = category_ids[:return]
    student_ids = KlassStudent.active
      .where(semester_klass_id: @sks.map(&:id), status: "in")
      .pluck(:semester_klass_id, :student_id)
      .group_by(&:first)
      .transform_values { |pairs| pairs.map(&:last) }
    all_student_ids = student_ids.values.flatten.uniq
    # 预留率只看预留表登记：本班在班学员里登记了下学期同科目预留的人数；按「科目 + 学员」配对避免跨班重复
    next_semester = @semester.related_next_semester
    reserved_rows = if next_semester
      Reservation.where(
        semester_id: next_semester.id,
        subject_id: @sks.map(&:subject_id).uniq,
        student_id: all_student_ids
      ).pluck(:subject_id, :student_id, :paid, :semester_klass_id)
    else
      []
    end
    reserved_pairs = reserved_rows.map { |subject_id, student_id, _paid, _semester_klass_id| [ subject_id, student_id ] }.to_set
    paid_pairs = reserved_rows.select { |_subject_id, _student_id, paid, _semester_klass_id| paid }
      .map { |subject_id, student_id, _paid, _semester_klass_id| [ subject_id, student_id ] }.to_set
    placed_pairs = reserved_rows.select { |_subject_id, _student_id, _paid, semester_klass_id| semester_klass_id.present? }
      .map { |subject_id, student_id, _paid, _semester_klass_id| [ subject_id, student_id ] }.to_set
    # 班级卡片按「预留下学期：已缴费 / 已入班 / 在班人数」展示，不用比率
    @placed_reserve_counts = {}
    @paid_reserve_counts = {}
    @sks.each do |sk|
      ids = student_ids.fetch(sk.id, [])
      @placed_reserve_counts[sk.id] = ids.count { |id| placed_pairs.include?([ sk.subject_id, id ]) }
      @paid_reserve_counts[sk.id] = ids.count { |id| paid_pairs.include?([ sk.subject_id, id ]) }
    end

    # 上学期在读学员与同科目就读配对：老生与拓科都以此为准
    previous_semester = @semester.related_previous_semester
    previous_rows = if previous_semester && all_student_ids.any?
      KlassStudent.active
        .joins(:semester_klass)
        .where(
          semester_klasses: { campuse_id: Current.campuse.id, semester_id: previous_semester.id },
          student_id: all_student_ids,
          status: "in"
        )
        .pluck("semester_klasses.subject_id", :student_id)
    else
      []
    end
    previous_student_ids = previous_rows.map(&:last).to_set
    subject_ids = @sks.map(&:subject_id).uniq
    previous_subject_pairs = previous_rows.filter_map { |subject_id, student_id|
      [ subject_id, student_id ] if subject_ids.include?(subject_id)
    }.to_set
    @old_student_counts = {}
    expand_student_ids = Set.new
    @category_counts = @sks.to_h do |sk|
      ids = student_ids.fetch(sk.id, [])
      old_ids = ids.select { |id| previous_subject_pairs.include?([ sk.subject_id, id ]) }
      expand_ids = ids.select { |id|
        previous_student_ids.include?(id) && !previous_subject_pairs.include?([ sk.subject_id, id ])
      }
      @old_student_counts[sk.id] = old_ids.size
      expand_student_ids.merge(expand_ids)
      [
        sk.id,
        {
          new: ids.count { |id| new_ids.include?(id) },
          expand: expand_ids.size,
          return: ids.count { |id| return_ids.include?(id) }
        }
      ]
    end

    # 顶部筛选汇总：在班 / 预留按筛选后的班级取并集去重，分类同理
    active_ids = all_student_ids
    reserve_ids = @sks.flat_map { |sk|
      student_ids.fetch(sk.id, []).select { |id| reserved_pairs.include?([ sk.subject_id, id ]) }
    }.uniq
    paid_ids = @sks.flat_map { |sk|
      student_ids.fetch(sk.id, []).select { |id| paid_pairs.include?([ sk.subject_id, id ]) }
    }.uniq
    total = active_ids.size
    new_count = active_ids.count { |id| new_ids.include?(id) }
    expand_count = active_ids.count { |id| expand_student_ids.include?(id) }
    return_count = active_ids.count { |id| return_ids.include?(id) }
    @filter_summary = {
      active_count: total,
      reserve_count: reserve_ids.size,
      reserve_rate: category_rate(reserve_ids.size, total),
      paid_count: paid_ids.size,
      paid_rate: category_rate(paid_ids.size, reserve_ids.size),
      new_count: new_count,
      new_rate: category_rate(new_count, total),
      expand_count: expand_count,
      expand_rate: category_rate(expand_count, total),
      return_count: return_count,
      return_rate: category_rate(return_count, total)
    }
  end

  def category_rate(count, total)
    total.zero? ? 0.0 : (count.to_f / total).round(4)
  end

  # 学期由 selected_semester 单独解析，避免失效 / 跨校区的 semester_id_eq 继续参与 ransack 导致空列表
  def klass_search_params
    q = params[:q]
    q.respond_to?(:except) ? q.except(:semester_id_eq) : q
  end

  # 科目 / 班型 / 阶段 / 教师只列出当前学期、当前用户可见班级里实际出现的取值；
  # 年级按账号被授权的校区年级字典列出，避免某年级还没有学员 / 班级时筛选栏缺项。
  def set_klass_filter_options
    option_scope = visible_klasses(SemesterKlass.where(
      campuse_id: Current.campuse.id,
      semester_id: @semester&.id,
    ))
    present_genres = option_scope.distinct.pluck(:genre)
    present_phases = option_scope.distinct.pluck(:phase)

    @filter_grades = Current.user.grades_by_campuse(Current.campuse.id).order(:level)
    @filter_subjects = Current.campuse.subjects.where(id: option_scope.select(:subject_id)).order(:id)
    @filter_genres = SemesterKlass::GENRE_MAP.select { |_, code| present_genres.include?(code) }
    @filter_phases = SemesterKlass::PHASE_MAP.select { |value, _| present_phases.include?(value) }
    @filter_teachers = Current.campuse.teachers
      .where(id: option_scope.where.not(teacher_id: nil).select(:teacher_id))
      .includes(:subject).order(:name)

    @selected_grade_ids = selected_filter_values(:grade_id_in)
    @selected_subject_ids = selected_filter_values(:subject_id_in)
    @selected_genres = selected_filter_values(:genre_in)
    @selected_phases = selected_filter_values(:phase_in)
    @filter_active = klass_filter_active?
  end

  def selected_filter_values(key)
    q = params[:q]
    q = q.to_unsafe_h if q.respond_to?(:to_unsafe_h)
    return [] unless q.is_a?(Hash)

    Array(q[key.to_s]).map(&:to_s)
  end

  # 学期切换不算「筛选」，避免重置时把用户刚切到的历史学期跳回当前学期
  def klass_filter_active?
    q = params[:q]
    q = q.to_unsafe_h if q.respond_to?(:to_unsafe_h)
    return false unless q.is_a?(Hash)

    q.except("semester_id_eq").values.any?(&:present?)
  end

  # 班级详情页上下文；考勤行流式替换只需 set_klass_row_context
  def set_klass_context
    @sks = visible_klasses(SemesterKlass.where(
      campuse_id: Current.campuse.id,
      semester_id: @sk.semester_id,
    )).includes(:grade, :subject, :teacher)
    @classrooms = Current.campuse.classrooms.order(:name)
    @time_slots = Current.campuse.time_slots.order(:start_time, :end_time)
    # 校历绑定：周末学期按班级上课日取周六 / 周日列，暑寒学期按班级期段取一期 / 二期列
    @calendar_day_type = @sk.calendar_day_type
    @calendar_dates_for_klass = @sk.calendar_dates
    set_klass_row_context
    set_reserve_drawer_context
    set_makeup_context
    @archived_klass_students = @sk.archived_klass_students.includes(:student).order(archived_at: :desc).to_a
    # 开课需按顺序：工具栏只提供下一个未开课课次
    @next_course = @courses.find { |course| !course.started? }
    @active_student_count = @klass_students.count { |klass_student| klass_student.status == "in" }
    @left_klass_students = @klass_students.reject { |klass_student| klass_student.status == "in" }
    @leave_attendance_by_klass_student = Attendance
      .joins(:course)
      .where(klass_student_id: @left_klass_students.map(&:id))
      .where(
        "attendances.status IN (?) OR attendances.transfer_target_klass_id IS NOT NULL",
        Attendance.statuses.values_at("quit", "transfer")
      )
      .includes(:course)
      .order("courses.seq")
      .group_by(&:klass_student_id)
      .transform_values(&:first)
    # 转出提示取带目标班指针的那一行；发起转出的真实考勤会保留原状态，不再靠 status=transfer 识别
    transfer_student_ids = @left_klass_students.select(&:transfer?).map(&:id)
    @transfer_target_by_klass_student = Attendance
      .joins(:course)
      .where(klass_student_id: transfer_student_ids)
      .where.not(transfer_target_klass_id: nil)
      .includes(:transfer_target_klass)
      .order("courses.seq DESC")
      .to_a
      .index_by(&:klass_student_id)
    # 开班 / 编辑抽屉按需加载（drawer action），这里不再预置表单用的教师、归属、年级科目配置
  end

  # 成绩表视图：该班学期里覆盖本班年级、且为本班科目配置了收集满分的周测
  def set_score_table_context
    @score_exams = Exam.where(
      campuse_id: @sk.campuse_id,
      semester_id: @sk.semester_id,
      exam_type: "weekly"
    ).includes(:exam_full_scores).order(:created_at, :id).select do |exam|
      exam.covered_grade_ids.include?(@sk.grade_id) &&
        exam.exam_full_scores.any? { |full_score| full_score.grade_id == @sk.grade_id && full_score.subject_id == @sk.subject_id }
    end
    @score_cells = {}
    return if @score_exams.empty? || @klass_students.empty?

    records = ExamRecord.where(
      exam_id: @score_exams.map(&:id),
      student_id: @klass_students.map(&:student_id).uniq
    ).includes(:exam_scores)
    records.each do |record|
      score = record.exam_scores.find { |exam_score| exam_score.subject_id == @sk.subject_id }
      @score_cells[[ record.exam_id, record.student_id ]] = score if score
    end
  end

  # 预留抽屉：下学期同科目、目标年级范围内的可见班级（加入已有班级用）
  def set_reserve_drawer_context
    @reserve_target_klasses = []
    @reserve_target_counts = {}
    return if @next_semester.blank?

    @reserve_target_klasses = visible_klasses(Current.campuse.semester_klasses)
      .where(semester_id: @next_semester.id, subject_id: @sk.subject_id, grade_id: @reserve_grade_ids)
      .includes(:grade, :subject, :teacher)
      .to_a
      .sort_by { |klass| [ klass.grade.level, klass.display_order_key ] }
    @reserve_target_counts = KlassStudent.active.where(
      semester_klass_id: @reserve_target_klasses.map(&:id), status: "in"
    ).group(:semester_klass_id).count
  end

  # 跨班补课：先选本班课次，再从「原班该课次已标缺课 / 事假 / 病假」的学员里选人。
  # 补课记录不属于本班报名。
  def set_makeup_context
    @makeup_records = MakeupAttendance
      .where(semester_klass_id: @sk.id)
      .includes(:student, :course, :source_semester_klass)
      .order(:student_id, :course_id)
      .to_a
    @makeup_records_by_student = @makeup_records.group_by(&:student_id)
    @makeup_editable = campuse_writable_klasses.exists?(id: @sk.id)
    @makeup_candidates_by_course = Hash.new { |hash, key| hash[key] = [] }
    @makeup_course_ids_by_student = Hash.new { |hash, key| hash[key] = [] }
    @makeup_source_klass_ids = {}
    @makeup_source_by_student = {}
    @makeup_students = []
    return unless @makeup_editable

    host_courses_by_seq = @courses.select(&:started?).index_by(&:seq)
    return if host_courses_by_seq.empty?

    enrolled_student_ids = @klass_students.select { |klass_student| klass_student.status == "in" }
      .map(&:student_id).to_set
    # 只取三列：同年级 / 科目整学期的缺课记录可能有上千行，
    # 实例化成 AR 对象并预加载 course / student / semester_klass 的代价远大于在 Ruby 里分组。
    Attendance
      .joins(:course, klass_student: :semester_klass)
      .where(status: MakeupAttendance::SOURCE_STATUSES)
      .where(klass_students: { status: "in", archived_at: nil })
      .where(semester_klasses: {
        campuse_id: @sk.campuse_id,
        semester_id: @sk.semester_id,
        grade_id: @sk.grade_id,
        subject_id: @sk.subject_id
      })
      .where.not(klass_students: { semester_klass_id: @sk.id })
      .where.not(courses: { start_date: nil })
      .distinct
      .order("klass_students.student_id", "courses.seq", "klass_students.semester_klass_id")
      .pluck("courses.seq", "klass_students.student_id", "klass_students.semester_klass_id")
      .each do |course_seq, student_id, source_klass_id|
        host_course = host_courses_by_seq[course_seq]
        next if host_course.blank? || enrolled_student_ids.include?(student_id)

        @makeup_candidates_by_course[host_course.id] << student_id
        @makeup_course_ids_by_student[student_id] << host_course.id
        @makeup_source_klass_ids[student_id] ||= source_klass_id
      end

    @makeup_candidates_by_course.each_value(&:uniq!)
    @makeup_course_ids_by_student.each_value(&:uniq!)

    # 已经登记过本次补课的学员不再出现在该课次的候选里
    registered_by_course = @makeup_records.group_by(&:course_id)
      .transform_values { |records| records.map(&:student_id).to_set }
    @makeup_candidates_by_course.each do |course_id, student_ids|
      student_ids.reject! { |student_id| registered_by_course[course_id]&.include?(student_id) }
    end
    @makeup_course_ids_by_student.each do |student_id, course_ids|
      course_ids.reject! { |course_id| registered_by_course[course_id]&.include?(student_id) }
    end

    candidate_ids = @makeup_course_ids_by_student.select { |_student_id, course_ids| course_ids.any? }.keys
    @makeup_students = Student.where(id: candidate_ids)
      .includes(:grade).order(:name, :name_seq).to_a
    # 来源班只给最终候选学员取，避免为整学期的缺课学员加载班级
    source_klasses = SemesterKlass.where(id: @makeup_source_klass_ids.values_at(*candidate_ids).compact.uniq)
      .index_by(&:id)
    @makeup_source_by_student = candidate_ids.to_h { |student_id|
      [ student_id, source_klasses[@makeup_source_klass_ids[student_id]] ]
    }
  end

  # 总览视图：只读，按科目 / 班型分区展示班级名、教师、上课时段与在班学员
  def overview_view_mode?
    params[:edit] == "overview"
  end

  # 批量编辑表格：列表页 ?edit=1 时渲染可编辑表格，行内下拉 / 数字格逐格即时保存
  def batch_edit_mode?
    params[:edit] == "1"
  end

  # 复制视图：只读展示预留率与复制入口
  def copy_view_mode?
    params[:edit] == "copy"
  end

  def set_batch_edit_context
    @classrooms = Current.campuse.classrooms.order(:name).to_a
    @time_slots = Current.campuse.time_slots.order(:start_time, :end_time).to_a
    @classroom_options = @classrooms.map { |classroom| [ classroom.name, classroom.id ] }
    @time_slot_options = @time_slots.map { |slot| [ slot.label, slot.id ] }
    @day_type_options = SemesterKlass::DAY_TYPE_LABELS.map { |value, label| [ label, value ] }
    @batch_phase_options = SemesterKlass::PHASE_MAP.map { |value, label| [ label, value ] }
    @batch_grade_options = Current.user.grades_by_campuse(Current.campuse.id).order(:level).map { |grade| [ grade.name, grade.id ] }
    @batch_subject_options = Current.campuse.subjects.order(:position, :id).map { |subject| [ subject.name, subject.id ] }
    @batch_genre_options = SemesterKlass::GENRE_MAP.to_a
    # 教师格选项按行过滤（年级 + 科目 + 班型），一次载入全校区在任教师并按组合缓存，避免逐行过滤 / 查询
    @batch_edit_teachers = Current.campuse.teachers.active.to_a
    @batch_edit_teacher_options = Hash.new do |hash, key|
      subject_id, grade_id, genre = key
      hash[key] = @batch_edit_teachers
        .select { |teacher| teacher.subject_id == subject_id && teacher.covers?(grade_id, genre) }
        .map { |teacher| [ teacher.name, teacher.id ] }
    end
    klass_ids = @sk ? [ @sk.id ] : @sks.map(&:id)
    @batch_has_students_klass_ids = if klass_ids.empty?
      Set.new
    else
      KlassStudent.unscoped.where(semester_klass_id: klass_ids).distinct.pluck(:semester_klass_id).to_set
    end
    semester = @semester || @sk&.semester
    @batch_execution_locked_klass_ids = if semester && SemesterWritePolicy.preparing?(semester)
      batch_execution_recorded_ids(klass_ids, semester)
    else
      Set.new
    end
    set_batch_edit_conflicts
  end

  # 批量编辑行内锁定的判定口径与 SemesterKlass#execution_recorded? 一致：一次批量查询，避免逐行 exists
  def batch_execution_recorded_ids(klass_ids, semester)
    recorded = Set.new
    return recorded if klass_ids.empty?

    recorded.merge(Course.where(semester_klass_id: klass_ids).where.not(start_date: nil).distinct.pluck(:semester_klass_id))
    recorded.merge(Attendance.joins(:course).where(courses: { semester_klass_id: klass_ids })
      .distinct.pluck("courses.semester_klass_id"))
    recorded.merge(MakeupAttendance.where(semester_klass_id: klass_ids).distinct.pluck(:semester_klass_id))
    exam_student_ids = ExamRecord.joins(:exam)
      .where(exams: { semester_id: semester.id })
      .where(student_id: KlassStudent.where(semester_klass_id: klass_ids).select(:student_id))
      .distinct.pluck(:student_id)
    if exam_student_ids.any?
      recorded.merge(KlassStudent.where(semester_klass_id: klass_ids, student_id: exam_student_ids)
        .distinct.pluck(:semester_klass_id))
    end
    recorded
  end

  # 冲突标记范围 = 同校区同学期全部班级（年级主任表内只列自己的班，撞别人的班也是真冲突）；
  # 请求内 memo：update_field 成功分支先算一次拿 alert 明细，回显整行时不再重算
  def set_batch_edit_conflicts
    return @klass_conflicts if defined?(@klass_conflicts)

    semester = @semester || @sk&.semester
    if semester
      scope = SemesterKlass.where(campuse_id: semester.campuse_id, semester_id: semester.id)
        .includes(:semester, :grade, :subject, :teacher, :classroom, :time_slot).to_a
      @klass_conflicts = SemesterScheduling::ConflictChecker.batch_by_klass(scope)
      @conflicting_student_counts = ScheduleConflict.conflicting_student_counts(scope, all_klasses: scope)
    else
      @klass_conflicts = {}
      @conflicting_student_counts = {}
    end
  end

  # 复制视图上下文：预留率与可复制标记（列全部筛选班级）
  def set_copy_view_context(klass_ids)
    set_copy_view_reserve_rates(klass_ids)
    @copied_klasses_by_source = copied_klasses_by_source(klass_ids)
    # 已复制过的班不再重复复制：勾选框与行尾抽屉入口一并关掉（增量补充走单班复制抽屉）
    @copyable_klass_ids = copyable_klass_ids(klass_ids) - @copied_klasses_by_source.keys.to_set
  end

  # 下一学期中按 source_semester_klass_id 回链到本班集合的复制班（与 CopyService 的已复制判定一致）
  def copied_klasses_by_source(klass_ids)
    return {} if klass_ids.empty? || !access.can?(:copy_klass)

    target = copy_view_target_semester
    return {} if target.blank?

    SemesterKlass.where(semester_id: target.id, source_semester_klass_id: klass_ids)
      .includes(:grade, :subject).index_by(&:source_semester_klass_id)
  end

  # 复制视图「预留率」列：本班在班学员中登记下学期同科目预留的人数 / 在班人数，仅展示不做门槛判断
  def set_copy_view_reserve_rates(klass_ids)
    @copy_reserve_rates = {}
    return if klass_ids.empty? || @semester.nil?

    next_semester = copy_view_target_semester
    klasses = SemesterKlass.where(id: klass_ids).to_a
    student_ids = KlassStudent.active.where(semester_klass_id: klass_ids, status: "in")
      .pluck(:semester_klass_id, :student_id).group_by(&:first)
      .transform_values { |pairs| pairs.map(&:last) }
    reserved_rows = if next_semester
      Reservation.where(
        semester_id: next_semester.id,
        subject_id: SemesterKlass.where(id: klass_ids).select(:subject_id),
        student_id: student_ids.values.flatten.uniq
      ).pluck(:subject_id, :student_id)
    else
      []
    end
    reserved_pairs = reserved_rows.to_set
    klasses.each do |sk|
      ids = student_ids.fetch(sk.id, [])
      reserve_count = ids.count { |id| reserved_pairs.include?([ sk.subject_id, id ]) }
      active_count = ids.size
      @copy_reserve_rates[sk.id] = {
        text: active_count.positive? ? format("%.1f%%", reserve_count * 100.0 / active_count) : "-",
        reserve_count: reserve_count,
        active_count: active_count
      }
    end
  end

  # 复制视图可复制范围：有 copy_klass 权限、来源为当前或历史学期、存在下学期目标；
  # 无学员预留也可勾选 / 打开复制抽屉（复制后班级暂无学员），是否复制由用户自行判断
  def copyable_klass_ids(klass_ids)
    return Set.new if klass_ids.empty? || !access.can?(:copy_klass)
    return Set.new if @semester.blank? || !%i[current historical].include?(SemesterWritePolicy.status_for(@semester))

    target = copy_view_target_semester
    return Set.new if target.blank?

    SemesterKlass.where(id: klass_ids, semester_id: @semester.id).map(&:id).to_set
  end

  # 已有学员后锁定结构字段；空班可完整编辑年级 / 阶段 / 科目 / 班型 / 课次数
  # 阶段4：历史学期处于有效临时解锁（班级信息更正通道）
  def historical_correction?(sk)
    SemesterWritePolicy.historical?(sk.semester) && sk.semester.correction_unlocked?
  end

  def structure_change_locked?(sk)
    sk.all_klass_students.exists? || historical_correction?(sk)
  end

  def klass_field_lock_message(sk)
    if SemesterWritePolicy.preparing?(sk.semester)
      "下学期班级当前仅支持排课与名单准备。"
    elsif SemesterWritePolicy.historical?(sk.semester)
      "临时解锁期间班级仅支持排课字段更正，年级、科目、班型、阶段与课次数不可修改。"
    else
      "班级已有学员，仅支持调整排课字段，年级、阶段、科目、班型与课次数不可修改。"
    end
  end

  # 结构字段只有提交了新值且与现值不同才算改动（禁用控件不提交，留空走现值）
  def locked_field_change?(sk)
    submitted = semester_klass_params
    %i[genre subject_id grade_id phase times].any? do |field|
      value = submitted[field]
      value.present? && value.to_s != sk.public_send(field).to_s
    end
  end

  # 单格提交的权限与联动校验；教室 / 时段归属由模型校验兜底
  def batch_field_check(field, value)
    if BATCH_STRUCTURAL_FIELDS.map(&:to_s).include?(field) && structure_change_locked?(@sk)
      return klass_field_lock_message(@sk)
    end

    if field == "day_type" && value.present? && @sk.semester.daily?
      return "暑寒学期按班级期段取校历一期 / 二期日期，无需设置上课日"
    end

    case field
    when "grade_id"
      return "请选择年级" if value.blank?
      return "无权操作该年级的班级" unless allowed_grade_ids.include?(value.to_i)
      if @sk.teacher && value.to_i != @sk.grade_id && !@sk.teacher.covers?(value.to_i, @sk.genre)
        return "该教师没有该年级 / 班型的带课权限"
      end
    when "genre"
      return "请选择班型" if value.blank?
      if @sk.teacher && value != @sk.genre && !@sk.teacher.covers?(@sk.grade_id, value)
        return "该教师没有该年级 / 班型的带课权限"
      end
    when "subject_id"
      subject = Current.campuse.subjects.find_by(id: value)
      return "所选科目不存在" if subject.nil?
    when "teacher_id"
      return nil if value.blank?

      teacher = Current.campuse.teachers.find_by(id: value)
      return "教师不存在" if teacher.nil?
      return "该教师不带本科目" if teacher.subject_id != @sk.subject_id
      return "该教师没有该年级 / 班型的带课权限" unless teacher.covers?(@sk.grade_id, @sk.genre)
    end

    nil
  end

  # 年级 / 班型变化后重新匹配归属人（按目标年级 + 班型槽位）
  def batch_ownership_attrs(field, value)
    return {} unless %w[grade_id genre].include?(field)

    target_grade_id = field == "grade_id" ? value.to_i : @sk.grade_id
    target_genre = field == "genre" ? value.to_s : @sk.genre
    owner = @sk.grade_director
    return {} if owner && GradeDirectorClassOwnership.valid_owner?(owner, Current.campuse.id, target_grade_id, target_genre)

    new_owner = GradeDirectorClassOwnership.owner_for(Current.campuse.id, target_grade_id, target_genre)
    new_owner == owner ? {} : { grade_director: new_owner }
  end

  def render_batch_row_update(notice: nil, alert: nil)
    flash.now[:notice] = notice if notice
    flash.now[:alert] = alert if alert
    set_batch_edit_context
    @active_counts = KlassStudent.active.where(semester_klass_id: @sk.id, status: "in").group(:semester_klass_id).count
    render turbo_stream: [
      turbo_stream.replace("klass_row_#{@sk.id}",
        partial: "admin/semester_klasses/batch_edit_row", locals: { sk: @sk }),
      turbo_stream.update("klass_batch_flash", partial: "admin/shared/alert")
    ]
  end

  # 开班 / 复制时只列出当前校区的教师，科目按教师所属科目分组
  def set_teacher_groups
    teachers = Current.campuse.teachers.active.includes(:subject).order(:subject_id, :name).to_a
    # 已存档教师仍要能显示在所属班级的编辑表单里，避免保存时被替换
    if @sk&.teacher_id.present? && teachers.none? { |teacher| teacher.id == @sk.teacher_id }
      teachers << @sk.teacher
    end
    @teacher_groups = teachers.group_by(&:subject)
      .sort_by { |subject, _| subject.id }
      .map { |subject, list| [ subject.name, list.map { |teacher| [ teacher.name, teacher.id ] } ] }
    # 年级 / 班型权限（空 = 不限，不进映射）：前端 klass-times 按当前选择过滤教师下拉
    @teacher_scopes = teachers.filter_map { |teacher|
      scopes = { "g" => Array(teacher.grade_ids).map(&:to_i), "n" => Array(teacher.genre_ids).map(&:to_s) }
      [ teacher.id, scopes ] if scopes["g"].any? || scopes["n"].any?
    }.to_h
  end

  def set_grade_director_options
    grants = UserCampuse.student_managers.where(campuse_id: Current.campuse.id)
      .joins(:user).where(users: { archived_at: nil }).includes(:user).to_a
    grade_ids = grants.flat_map { |grant| Array(grant.grade_ids) }.map(&:to_i).uniq
    grades_by_level = grade_ids.empty? ? [] : Grade.where(id: grade_ids).order(:level).to_a

    @grade_director_options = grants.map do |grant|
      owned_ids = Array(grant.grade_ids).map(&:to_i)
      grades = grades_by_level.select { |grade| owned_ids.include?(grade.id) }.map(&:name)
      genres = Array(grant.genre_ids).map { |code| SemesterKlass::GENRE_MAP_REVERSE[code] }.compact
      [ "#{grant.user.name}（#{grades.join("、")} · #{genres.join("、")}）", grant.user_id ]
    end
    if @sk&.grade_director_id && @grade_director_options.none? { |_, id| id == @sk.grade_director_id }
      @grade_director_options << [ "#{@sk.grade_director.name}（当前归属）", @sk.grade_director_id ]
    end
  end

  # 班级表单的归属选择："auto" 自动匹配，"none" 不指定，数字为用户 id。
  # 归属跟随 (年级, 班型) 槽位：新建或年级/班型变化时用 owner_for，未变化时保留原归属。
  def resolve_grade_director(grade_id:, genre:)
    if grade_director?
      if @sk&.persisted? && @sk.grade_id == grade_id.to_i && @sk.genre == genre.to_s
        return @sk.grade_director
      end

      return GradeDirectorClassOwnership.owner_for(Current.campuse.id, grade_id, genre)
    end

    raw = params.dig(:semester_klass, :grade_director_id)
    return @sk&.grade_director if raw.nil? && @sk&.persisted?
    return GradeDirectorClassOwnership.owner_for(Current.campuse.id, grade_id, genre) if raw.blank? || raw == "auto"
    return nil if raw == "none"

    owner = User.find_by(id: raw)
    return :invalid if owner.blank?
    return owner if @sk&.grade_director_id == owner.id &&
      @sk.grade_id == grade_id.to_i && @sk.genre == genre.to_s

    GradeDirectorClassOwnership.valid_owner?(owner, Current.campuse.id, grade_id, genre) ? owner : :invalid
  end

  # 开班目标学期：仅当前学期与下学期；未传默认当前学期，显式传入非法 / 跨校区 / 历史 / 更晚学期返回 nil
  def new_klass_semester(raw_id)
    return Current.semester if raw_id.blank?

    semester = Current.campuse.semesters.find_by(id: raw_id)
    return nil if semester.blank? || !new_klass_semester_allowed?(semester)

    semester
  end

  def new_klass_semester_denial_message(raw_id)
    if raw_id.present?
      requested = Current.campuse.semesters.find_by(id: raw_id)
      return "所选学期不存在或不属于当前校区" if requested.nil?
      return SemesterWritePolicy.message_for(requested, requirement: :preparation) unless new_klass_semester_allowed?(requested)
    end

    "当前校区还没有学期，无法开班"
  end

  # 可开班学期：仅当前学期与当前学期的下一学期（下学期）
  def new_klass_semester_allowed?(semester)
    return false if semester.blank?
    return false unless semester.campuse_id == Current.campuse.id

    SemesterWritePolicy.preparable?(semester)
  end

  # 开班可选学期 = 当前学期 + 下学期（按 seq 排序）
  def new_klass_semester_options
    current = Semester.effective_current(Current.campuse.id)
    return Current.campuse.semesters.none if current.nil?

    ids = [ current.id, current.related_next_semester&.id ].compact
    Current.campuse.semesters.where(id: ids).order(:seq)
  end

  def configured_times_for(grade_id, subject_id, semester: Current.semester)
    Current.campuse.grade_subjects.find_by(
      semester_id: semester.id, grade_id: grade_id, subject_id: subject_id
    )&.times || 16
  end

  def set_grade_subject_times_defaults(semester: Current.semester)
    @grade_subject_times = grade_subject_times_map(semester)
    # 开班抽屉可切换学期，课次默认值按所选学期即时带出
    if @drawer_semesters
      @grade_subject_times_by_semester = @drawer_semesters.to_h { |s| [ s.id.to_s, grade_subject_times_map(s) ] }
    end
    @teacher_subjects = Current.campuse.teachers.active.pluck(:id, :subject_id)
      .to_h { |teacher_id, subject_id| [ teacher_id.to_s, subject_id ] }
    @teacher_subjects[@sk.teacher_id.to_s] = @sk.subject_id if @sk&.teacher_id
  end

  def grade_subject_times_map(semester)
    Current.campuse.grade_subjects.where(semester_id: semester.id).pluck(:grade_id, :subject_id, :times)
      .to_h { |grade_id, subject_id, times| [ "#{grade_id}-#{subject_id}", times ] }
  end

  def new_class_candidates
    Student.active.where(
      campuse_id: Current.campuse.id,
      grade_id: Current.user.grades_by_campuse(Current.campuse.id).ids
    ).includes(:grade).order(:name)
  end

  # 班级学员名单抽屉的可选学员：只列同年级有档案的学员，已入班由调用方剔除
  def roster_candidates_for(semester_klass)
    Student.active.where(
      campuse_id: Current.campuse.id,
      grade_id: semester_klass.grade_id
    ).includes(:grade).order(:name)
  end

  # 学员名单抽屉「从预留表选」：本班对应学期的可见待分班预留，可按年级 / 科目 / 班型预筛选
  def roster_reservations_for(semester_klass, exclude_student_ids: [], filters: {})
    scope = roster_reservation_scope(semester_klass)
      .includes(:student, :source_semester_klass, :source_semester, :teacher)
    scope = scope.where(grade_id: filters[:grade_id]) if filters[:grade_id].present?
    scope = scope.where(subject_id: filters[:subject_id]) if filters[:subject_id].present?
    scope = scope.where(genre: filters[:genre]) if filters[:genre].present?
    scope = scope.where.not(student_id: exclude_student_ids) if exclude_student_ids.any?
    scope.to_a.sort_by { |reservation| [ reservation.student.name.to_s, reservation.id ] }
  end

  def roster_reservation_scope(semester_klass)
    return Reservation.none unless access.can?(:view_reservations)

    access.visible_reservations.pending.where(semester_id: semester_klass.semester_id)
  end

  # 抽屉首次打开默认按本班年级 / 科目 / 班型预筛选；显式传空参数表示「全部」
  def roster_reservation_filters(semester_klass)
    {
      grade_id: reservation_filter_value(:reservation_grade_id, semester_klass.grade_id),
      subject_id: reservation_filter_value(:reservation_subject_id, semester_klass.subject_id),
      genre: reservation_filter_value(:reservation_genre, semester_klass.genre)
    }
  end

  def reservation_filter_value(key, default)
    return default.to_s unless params.key?(key.to_s)

    params[key].to_s
  end

  def roster_reservation_filter_options(semester_klass)
    base = roster_reservation_scope(semester_klass)
    grade_ids = (base.distinct.pluck(:grade_id) | [ semester_klass.grade_id ]).compact
    subject_ids = (base.distinct.pluck(:subject_id) | [ semester_klass.subject_id ]).compact
    genre_codes = (base.distinct.pluck(:genre) | [ semester_klass.genre ]).compact
    [
      Current.campuse.grades.where(id: grade_ids).order(:level),
      Current.campuse.subjects.where(id: subject_ids).order(:position, :id),
      SemesterKlass::GENRE_MAP.select { |_name, code| genre_codes.include?(code) }
    ]
  end

  # 开班 / 学员名单抽屉时的学员来源：粘贴名单优先，否则按勾选的学员 / 预留 id 加入
  def apply_students(semester_klass)
    if params[:students_text].present?
      return join_students_from_text(semester_klass, params[:students_text], default_seq: params[:join_course_seq])
    end

    student_ids = Array(params[:student_ids]).reject(&:blank?)
    reservation_ids = Array(params[:reservation_ids]).reject(&:blank?)
    if reservation_ids.any?
      student_ids |= roster_reservation_scope(semester_klass).where(id: reservation_ids).pluck(:student_id)
    end
    return [ 0, 0, 0, 0, [], [] ] if student_ids.empty?

    max_seq = [ semester_klass.times.to_i, 1 ].max
    join_seq = [ [ params[:join_course_seq].to_i, 1 ].max, max_seq ].min
    candidates = Student.where(id: student_ids, campuse_id: semester_klass.campuse_id)
      .where.not(id: semester_klass.klass_students.select(:student_id))
    grade_ok = candidates.where(grade_id: semester_klass.grade_id).to_a
    # 年级与班级不符的学员不能进班，统计后在结果里明确提示，不再静默丢弃
    grade_mismatch = candidates.count - grade_ok.size
    added = 0
    same_subject_names = []
    conflict_labels = []
    grade_ok.each do |student|
      conflict_names = ScheduleConflict.conflicting_klass_names(student, semester_klass)
      # 同科目已在其他班仍允许加入，记录姓名在提示里提醒确认
      same_subject_conflict = student.enrolled_in_same_subject?(semester_klass)
      if student.join_klass(semester_klass, course_seq: join_seq)
        added += 1
        same_subject_names << student.identity_label if same_subject_conflict
        conflict_labels << "#{student.identity_label}（#{conflict_names.join("、")}）" if conflict_names.any?
      end
    end

    [ added, 0, 0, grade_mismatch, same_subject_names, conflict_labels ]
  end

  # 粘贴名单：每行「姓名」或「姓名,入班课次」；课次留空用表单里的入班课次。
  # 姓名在本班年级没有档案时直接建档后再入班；已在班的同名学员跳过。
  def join_students_from_text(semester_klass, text, default_seq:)
    max_seq = [ semester_klass.times.to_i, 1 ].max
    fallback = default_seq.to_i.clamp(1, max_seq)
    candidates = Student.active.where(campuse_id: semester_klass.campuse_id, grade_id: semester_klass.grade_id)
    added = 0
    created = 0
    skipped = 0
    same_subject_names = []
    conflict_labels = []

    text.to_s.split("\n").each do |line|
      name, seq = parse_student_line(line)
      next if name.blank?

      student = candidates.where(name: name)
        .where.not(id: semester_klass.klass_students.select(:student_id))
        .order(:id).first

      if student.blank?
        # 同名学员都在班或档案已被删除时跳过，其余按本班年级新建
        if candidates.where(name: name).exists? ||
           Student.deleted.where(campuse_id: semester_klass.campuse_id, grade_id: semester_klass.grade_id, name: name).exists?
          skipped += 1
          next
        end

        student = Student.new(
          name: name, grade_id: semester_klass.grade_id, campuse_id: semester_klass.campuse_id,
          created_by: Current.user
        )
        begin
          unless student.save
            skipped += 1
            next
          end
        rescue ActiveRecord::ActiveRecordError
          skipped += 1
          next
        end
        created += 1
      end

      conflict_names = ScheduleConflict.conflicting_klass_names(student, semester_klass)
      same_subject_conflict = student.enrolled_in_same_subject?(semester_klass)
      if student.join_klass(semester_klass, course_seq: [ seq || fallback, max_seq ].min)
        added += 1
        same_subject_names << student.identity_label if same_subject_conflict
        conflict_labels << "#{student.identity_label}（#{conflict_names.join("、")}）" if conflict_names.any?
      end
    end

    [ added, created, skipped, 0, same_subject_names, conflict_labels ]
  end

  # 兼容「姓名,课次」「姓名 课次」两种写法
  def parse_student_line(line)
    parts = line.to_s.strip.split(/[,，\t]/).map(&:strip)
    parts = parts.first.to_s.split(/\s+/) if parts.size < 2
    seq = parts[1].to_i
    [ parts[0].to_s, (seq.positive? ? seq : nil) ]
  end

  def klass_saved_notice(base, added, created, skipped, grade_mismatch = 0, same_subject_names = [], conflict_labels = [])
    parts = []
    parts << "已加入 #{added} 名学员" if added.positive?
    parts << "其中新建 #{created} 名学员" if created.positive?
    parts << "跳过 #{skipped} 行（已在班或姓名无效）" if skipped.positive?
    parts << "#{grade_mismatch} 人因年级与班级不符未加入" if grade_mismatch.positive?
    parts << "#{conflict_labels.size} 人因时段冲突已一并加入，请后续手动调整：#{conflict_labels.join("、")}" if conflict_labels.any?
    parts << "#{same_subject_names.join("、")} 已在同学期同科目其他班，已一并加入，请确认" if same_subject_names.any?
    parts.empty? ? base : "#{base}，#{parts.join("，")}"
  end

  # 复制表单的名单来源：本班在目标学期已登记的预留记录
  def copy_reservations_by_klass(klass_ids)
    Reservation.where(semester_id: @target_semester.id, source_semester_klass_id: klass_ids)
      .includes(:student)
      .group_by(&:source_semester_klass_id)
  end

  # 目标学期里由这些来源班级复制出来的班级：存在时复制抽屉只补学员，不再改班级信息
  def copied_klasses_from_sources(source_ids)
    SemesterKlass.where(semester_id: @target_semester.id, source_semester_klass_id: source_ids)
      .includes(:semester, :grade, :subject, :teacher, :klass_students)
      .index_by(&:source_semester_klass_id)
  end

  # 已复制过的班级：只把新预留、尚未入班的学员补充到已复制的班级
  def add_new_reserved_students(source, copied_klass, target_semester)
    outcome = SemesterScheduling::CopyService.add_new_reserved_students(
      source: source, copied_klass: copied_klass, target_semester: target_semester,
      student_scope: copy_student_scope
    )
    added = outcome[:added]
    conflict_labels = outcome[:conflict_labels]
    ahoy.track "补充预留学员", klass_id: copied_klass.id, source_klass_id: source.id,
      target_semester_id: target_semester.id, added: added, channel: analytics_channel
    message = "本班已复制，班级信息不可再修改；已补充 #{added} 名新预留学员到 #{copied_klass.name}"
    message += "，#{conflict_labels.size} 人因时段冲突已一并加入，请后续手动调整：#{conflict_labels.join("、")}" if conflict_labels.any?
    redirect_to admin_semester_klass_path(copied_klass), flash: conflict_labels.any? ? { warning: message } : { notice: message }
  end

  # 复制的学员名单只有两种口径：全部登记预留 / 仅预留已缴费
  def copy_roster_reservations(source, target_semester)
    SemesterScheduling::CopyService.roster_reservations(
      source, target_semester, student_scope: copy_student_scope
    )
  end

  def copy_student_scope
    params[:student_scope] == "paid" ? "paid" : "all"
  end

  # 复制进班后把对应的待分班预留指向复制出的班级，避免预留表里仍显示待分班、被再次分班
  def mark_reservation_generated(reservation, klass)
    SemesterScheduling::CopyService.mark_reservation_generated(reservation, klass)
  end

  # 目标学期固定为当前学期的下一学期；显式传入其它学期返回 nil，不静默回退
  def copy_target_semester
    target = Current.semester&.related_next_semester
    return target if params[:target_semester_id].blank?

    return target if target && params[:target_semester_id].to_s == target.id.to_s

    nil
  end

  # 复制视图的目标学期：无论来源是当前还是历史学期，目标都是当前学期的紧邻下学期
  def copy_view_target_semester
    Current.semester&.related_next_semester
  end

  # 列表学期筛选：显式传入的 semester_id 不存在或跨校区时报错，不静默回落到当前学期
  def invalid_semester_filter?
    raw_id = params[:semester_id].presence || ransack_semester_id
    raw_id.present? && !Current.campuse.semesters.exists?(id: raw_id)
  end

  # 复制视图批量复制入口：能力 + 当前学期存在下一学期（与视图 batch_copy 开关同口径）
  def batch_copy_allowed?
    access.can?(:copy_klass) && Current.semester&.related_next_semester.present?
  end

  def batch_copy_submission
    source_ids = Array(params[:source_klass_ids]).reject(&:blank?).map(&:to_i).uniq
    # 已复制过的班级不再进入计划（与复制视图置灰口径一致），名单回显到预览里说明原因
    copied_ids = SemesterKlass.where(
      semester_id: copy_view_target_semester.id, source_semester_klass_id: source_ids
    ).pluck(:source_semester_klass_id)
    @batch_copy_copied_names = SemesterKlass.where(id: copied_ids).includes(:grade, :subject).map(&:name)
    {
      source_ids: source_ids - copied_ids,
      student_scope: params[:student_scope] == "paid" ? "paid" : "all",
      override_conflicts: %w[1 true on].include?(params[:override_conflicts].to_s)
    }
  end

  # 批量复制来源学期：取所选来源班级所在学期（复制视图已限定当前 / 历史），目标固定为下学期
  def batch_copy_source_semester
    @batch_copy_source_semester ||= begin
      source_ids = Array(params[:source_klass_ids]).reject(&:blank?)
      SemesterKlass.where(campuse_id: Current.campuse.id, id: source_ids).first&.semester || Current.semester
    end
  end

  def batch_copy_service
    @batch_copy_service ||= SemesterScheduling::CopyService.new(
      campuse: Current.campuse, user: Current.user, access: access,
      target_semester: copy_view_target_semester, source_semester: batch_copy_source_semester
    )
  end

  # 班级管理复制视图批量复制的 Ahoy 事件
  def track_klass_batch_copy(plan, result)
    skipped_count = result.grade_skipped_count + result.failed_count
    ahoy.track "批量复制班级",
      source_klass_ids: result.source_klasses.map(&:id),
      target_klass_ids: result.target_klass_ids,
      created_count: result.created_count,
      incremental_count: result.incremental_count,
      enrolled_count: result.enrolled_count,
      new_enrolled_count: result.new_enrolled_count,
      incremental_added_count: result.incremental_added_count,
      skipped_count: skipped_count,
      grade_skipped_count: result.grade_skipped_count,
      conflict_count: result.conflict_count,
      conflict_labels: result.conflict_labels,
      failed_count: result.failed_count,
      same_subject_names: result.same_subject_names,
      student_scope: plan.student_scope,
      override_conflicts: result.override_conflicts,
      source_semester_id: Current.semester.id,
      target_semester_id: Current.semester.related_next_semester.id,
      channel: analytics_channel
  end

  # 预留设置表单在统计报表页头，保存后回到当前页签
  def statistics_reports_path
    tab = Admin::StatisticsReportsController::TABS.include?(params[:tab].to_s) ? params[:tab].to_s : "class"
    section = params[:section].presence_in(Admin::StatisticsReportsController::SECTIONS)
    admin_statistics_reports_path(
      tab:,
      section:,
      semester_id: params[:semester_id].presence || Current.semester&.id || "all",
      q: Admin::StatisticsReportsController.filter_params(params).presence
    )
  end

  # 教师选填：新建或更换教师时科目跟随教师；仅改科目时取表单所选科目，原教师不匹配则清空
  def resolve_teacher_and_subject(klass)
    teacher_id = params.dig(:semester_klass, :teacher_id).presence
    raw_subject_id = params.dig(:semester_klass, :subject_id).presence

    if teacher_id.present?
      teacher = Current.campuse.teachers.find(teacher_id)
      return [ teacher, teacher.subject, nil ] if klass.new_record? || teacher.id != klass.teacher_id

      if raw_subject_id.present?
        subject = Current.campuse.subjects.find_by(id: raw_subject_id)
        return [ nil, nil, "所选科目不存在" ] if subject.blank?
        return [ nil, subject, nil ] if subject.id != teacher.subject_id

        return [ teacher, subject, nil ]
      end

      return [ teacher, teacher.subject, nil ]
    end

    if raw_subject_id.present?
      subject = Current.campuse.subjects.find_by(id: raw_subject_id)
      return [ nil, nil, "所选科目不存在" ] if subject.blank?
      return [ nil, subject, nil ]
    end

    return [ nil, klass.subject, nil ] if klass.subject_id.present?

    [ nil, nil, "请选择科目（或选择教师自动带出）" ]
  end

  def semester_klass_params
    params.require(:semester_klass).permit(:genre, :seq, :times, :teacher_id, :subject_id, :grade_id, :phase, :classroom_id, :time_slot_id, :day_type)
  end
end
