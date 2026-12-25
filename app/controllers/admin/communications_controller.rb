class Admin::CommunicationsController < AdminController
  PER_PAGE_OPTIONS = [ 20, 30, 50, 100 ]
  DEFAULT_PER_PAGE = 30
  RECENT_DAYS = 30
  RECORD_TYPES = %w[all home_school sales].freeze
  PANE_TABS = %w[timeline exam profile].freeze

  before_action -> { require_capability!(:view_communication_ledger, message: "无权限访问该页面") }

  def index
    @keyword = params[:keyword].to_s.strip.presence
    @grade_id = params[:grade_id].presence
    @klass_id = params[:klass_id].presence
    @director_id = params[:director_id].presence
    @only_no_contact = params[:only_no_contact].present?
    @only_enrolled = params[:only_enrolled].present?
    # 预警筛选默认勾选；表单用隐藏空值 + 复选框同名提交，取消勾选时只发隐藏空值 → 关闭。
    @only_warning = warning_filter_param
    @per_page = per_page_param

    load_grade_options
    load_klass_options
    load_director_options

    @students = filtered_students.page(params[:page]).per(@per_page)
    load_stats
    load_last_notes(@students)
    @managers = GradeDirectorAssignment.for_students(
      @students.map(&:id), campuse: Current.campuse, semester: Current.semester
    )
  end

  def timeline
    @embedded = params[:embedded].present?
    @student = find_timeline_student(params[:student_id])
    @pane = normalize_pane(params[:pane])
    load_exam_context
    note = build_fresh_note
    load_timeline_context(note: note)
    if request.format.turbo_stream?
      render_streams(*pane_streams)
    elsif @embedded
      render :timeline, layout: false
    end
  end

  def create
    @embedded = params[:embedded].present?
    @student = visible_students.find(params[:communication_note][:student_id])
    @note = CommunicationNote.new(note_params)
    @note.campuse = Current.campuse
    @note.semester = Current.semester
    @note.author = Current.user

    if @note.save
      log_corrected_write(@note.semester, "沟通记录新增", @note) if @note.semester.present?
      if request.format.turbo_stream?
        prepare_workspace_after_mutation(student: @student, note_type: @note.note_type, focus_note_id: @note.id)
        render_mutation_success_streams(notice: "已添加沟通记录", note_type: @note.note_type)
      else
        redirect_to timeline_destination(@student, anchor: "note-#{@note.id}", note_type: @note.note_type, record_type: params[:record_type], exam_id: params[:exam_id]),
          notice: "已添加沟通记录"
      end
    elsif request.format.turbo_stream?
      render_form_error_stream
    else
      load_timeline_context(note: @note)
      render_timeline_error
    end
  end

  def edit
    @note = editable_note
    return unless ensure_operational_note!(@note)

    @embedded = params[:embedded].present?
    @explicit_record_type = explicit_record_type(params[:record_type])
    @exam_id = params[:exam_id].presence
    load_guardians(@note.student)
    load_exam_records(@note.student)
    render :edit, layout: false if @embedded || turbo_frame_request?
  end

  def update
    @note = editable_note
    return unless ensure_operational_note!(@note)

    @embedded = params[:embedded].present?
    @note.assign_attributes(note_params.except(:student_id, :note_type))

    if @note.save
      log_corrected_write(@note.semester, "沟通记录更新", @note) if @note.semester.present?
      if request.format.turbo_stream?
        prepare_workspace_after_mutation(student: @note.student, note_type: @note.note_type, focus_note_id: @note.id)
        render_mutation_success_streams(notice: "已更新沟通记录", note_type: @note.note_type)
      else
        redirect_to timeline_destination(@note.student_id, anchor: "note-#{@note.id}", note_type: @note.note_type, record_type: params[:record_type], exam_id: params[:exam_id]),
          notice: "已更新沟通记录"
      end
    elsif request.format.turbo_stream?
      @student = find_timeline_student(@note.student_id)
      render_form_error_stream
    else
      @student = find_timeline_student(@note.student_id)
      load_timeline_context(note: @note)
      if @embedded
        render :timeline, status: :unprocessable_entity, layout: false
      else
        render :timeline, status: :unprocessable_entity
      end
    end
  end

  def destroy
    note = visible_notes.find(params[:id])
    unless access.admin?
      redirect_to timeline_destination(note.student_id, note_type: note.note_type, record_type: params[:record_type], exam_id: params[:exam_id]), alert: "只有超级管理员可以删除沟通记录"
      return
    end
    return unless ensure_operational_note!(note)

    student_id = note.student_id
    note_type = note.note_type
    note.destroy!
    log_corrected_write(note.semester, "沟通记录删除", note) if note.semester.present?
    if request.format.turbo_stream?
      prepare_workspace_after_mutation(student: find_timeline_student(student_id), note_type: note_type, focus_note_id: nil)
      render_mutation_success_streams(notice: "已删除沟通记录", note_type: note_type)
    else
      redirect_to timeline_destination(student_id, note_type: note_type, record_type: params[:record_type], exam_id: params[:exam_id]), notice: "已删除沟通记录"
    end
  end

  private
    def find_timeline_student(student_id)
      visible_students
        .includes(:grade, :day_school, :in_semester, :guardians, :received_referral, :referrer)
        .find(student_id)
    end

    # 从成绩页进入工作台时带入 exam_id：显示本场成绩登记表单与历史成绩，非授权考试一律忽略
    def load_exam_context
      return if defined?(@score_exam)

      @score_exam = accessible_exam(params[:exam_id])
      @exam_id = @score_exam&.id
      @score_exam_record = @score_exam && @student.exam_records.includes(:exam_scores).find_by(exam_id: @score_exam.id)
      @score_exam_writable = @score_exam.present? && access.can?(:edit_exam_scores) &&
        SemesterWritePolicy.correctable?(@score_exam.semester)
    end

    def accessible_exam(exam_id)
      return nil if exam_id.blank?

      exam = Current.campuse.exams.includes(:semester, :campuse).find_by(id: exam_id)
      return nil unless exam
      return nil if grade_director? && (exam.covered_grade_ids & allowed_grade_ids).empty?
      return nil unless exam.cohort.where(id: @student.id).exists?

      exam
    end

    def load_timeline_context(note:)
      @pane = normalize_pane(params[:pane]) unless @pane.present?
      @note = note
      @note_type = normalize_note_type(note.note_type)
      @record_type = normalize_record_type(params[:record_type], default: @note_type)
      @explicit_record_type = explicit_record_type(params[:record_type])
      load_exam_context
      notes_scope = @student.communication_notes.recent.includes(
        :author, :guardian, exam_record: { exam: :semester, exam_scores: :subject }
      )
      @notes = @record_type == "all" ? notes_scope : notes_scope.where(note_type: @record_type)
      load_guardians(@student)
      load_exam_records(@student)
      @managers = GradeDirectorAssignment.for_students(
        [ @student.id ], campuse: Current.campuse, semester: Current.semester
      )
      load_overview_context
      load_pane_context
    end

    def load_overview_context
      @current_exclusion = current_semester_exclusion
      @latest_note = @notes.first
      @klass_count = KlassStudent.active.where(student_id: @student.id).count
      @current_semester_klass_count = current_semester_klass_count
      recent_exam_stats = @student.exam_records.joins(:exam)
        .order("exams.created_at DESC, exams.id DESC")
        .limit(StudentExamHistory::MAX_EXAMS)
        .pluck(:total_score, :grade_rank)
      @exam_count = recent_exam_stats.size
      @latest_total = recent_exam_stats.find { |total, _rank| total.present? }&.first
      @best_grade_rank = recent_exam_stats.filter_map { |_total, rank| rank }.min
    end

    def load_pane_context
      case @pane
      when "exam"
        @exam_history = StudentExamHistory.new(student: @student)
      when "profile"
        @exclusions = StudentExclusion
          .where(campuse_id: Current.campuse.id, student_id: @student.id)
          .joins(:semester)
          .includes(:semester, :requested_by, :reviewed_by, :revoked_by, :rich_text_reason)
          .order("semesters.seq DESC, student_exclusions.created_at DESC, student_exclusions.id DESC")
        @klass_history = StudentKlassHistory.new(student: @student)
        @recent_absences = @klass_history.recent_absences
      end
    end

    def current_semester_exclusion
      return nil unless Current.semester

      StudentExclusion
        .where(campuse_id: Current.campuse.id, student_id: @student.id, semester_id: Current.semester.id,
               status: StudentExclusion::ACTIVE_STATUSES)
        .order(created_at: :desc, id: :desc)
        .first
    end

    def current_semester_klass_count
      return 0 unless Current.semester

      KlassStudent.active.where(student_id: @student.id, status: "in")
        .joins(:semester_klass)
        .where(semester_klasses: { semester_id: Current.semester.id })
        .count
    end

    def build_fresh_note(note_type: nil)
      type = normalize_note_type(note_type.presence || params[:note_type])
      note = CommunicationNote.new(
        student: @student,
        happened_at: CommunicationNote.default_happened_at,
        channel: "wechat",
        note_type: type,
        intention: (CommunicationNote::DEFAULT_SALES_INTENTION if type == "sales")
      )
      if params[:exam_record_id].present?
        note.exam_record = @student.exam_records.find_by(id: params[:exam_record_id])
      elsif @score_exam_record
        note.exam_record = @score_exam_record
      end
      note
    end

    def pane_streams
      [
        turbo_stream.replace("communication-main-pane",
          partial: "admin/communications/main_pane", locals: { embedded: @embedded, focus_note_id: nil }),
        turbo_stream.replace("communication-overview-summary",
          partial: "admin/communications/overview_summary", locals: { embedded: @embedded }),
        turbo_stream.update("communication-record-type-field",
          partial: "admin/communications/record_type_input")
      ]
    end

    def prepare_workspace_after_mutation(student:, note_type:, focus_note_id:)
      @student = student
      @pane = "timeline"
      load_exam_context
      note = build_fresh_note(note_type: note_type)
      load_timeline_context(note: note)
      @focus_note_id = focus_note_id
    end

    def render_mutation_success_streams(notice:, note_type:)
      streams = [
        turbo_stream.replace("communication-workspace-flash",
          partial: "admin/communications/workspace_flash", locals: { notice: notice, alert: nil }),
        turbo_stream.replace("communication-overview-summary",
          partial: "admin/communications/overview_summary", locals: { embedded: @embedded }),
        turbo_stream.replace("communication-main-pane",
          partial: "admin/communications/main_pane", locals: { embedded: @embedded, focus_note_id: @focus_note_id }),
        turbo_stream.replace("communication-form-frame",
          partial: "admin/communications/form_panel", locals: form_panel_locals(note: @note))
      ]
      if note_type.to_s == "sales"
        latest_note = @student.communication_notes.sales.recent.first
        streams << turbo_stream.replace("student-follow-up-latest-note-#{@student.id}",
          partial: "admin/student_follow_ups/latest_note_cell",
          locals: { student: @student, latest_note: latest_note && { intention: latest_note.intention, happened_at: latest_note.happened_at, channel: latest_note.channel } })
      end
      render_streams(*streams)
    end

    def render_form_error_stream
      load_exam_context
      load_guardians(@student)
      load_exam_records(@student)
      @note_type = normalize_note_type(@note.note_type)
      @explicit_record_type = explicit_record_type(params[:record_type])
      render_streams(
        turbo_stream.replace("communication-form-frame",
          partial: "admin/communications/form_panel", locals: form_panel_locals(note: @note)),
        status: :unprocessable_entity
      )
    end

    def form_panel_locals(note:)
      {
        note: note,
        guardians: @guardians,
        exam_records: @exam_records,
        embedded: @embedded,
        record_type: @explicit_record_type,
        exam_id: @exam_id,
        step: (@score_exam ? 2 : nil)
      }
    end

    def render_streams(*streams, status: :ok)
      render turbo_stream: streams.join.html_safe, status: status
    end

    def render_timeline_error
      if @embedded
        render :timeline, status: :unprocessable_entity, layout: false
      else
        render :timeline, status: :unprocessable_entity
      end
    end

    def timeline_destination(student, anchor: nil, note_type: nil, record_type: nil, exam_id: nil)
      query = {}
      query[:embedded] = "1" if params[:embedded] == "1"
      query[:anchor] = anchor if anchor.present?
      query[:note_type] = "sales" if note_type.to_s == "sales"
      explicit_type = explicit_record_type(record_type)
      query[:record_type] = explicit_type if explicit_type
      query[:exam_id] = exam_id if exam_id.present?
      admin_communication_timeline_path(student, query)
    end

    def normalize_pane(value)
      pane = value.to_s
      PANE_TABS.include?(pane) ? pane : "timeline"
    end

    def normalize_record_type(value, default:)
      type = value.to_s
      RECORD_TYPES.include?(type) ? type : default
    end

    def explicit_record_type(value)
      type = value.to_s
      RECORD_TYPES.include?(type) ? type : nil
    end
    # 复选框默认勾选：无 query 时视为开；取消勾选时只提交隐藏空值（关闭）；勾选提交 ["", "1"]。
    def warning_filter_param
      raw = params[:only_warning]
      return true if raw.nil?

      Array(raw).compact.any?(&:present?)
    end

    # 编辑口径：本人登记的记录或管理员 / 经理可操作任意记录；家校填写评分或销售沟通保存（已锁定）后仅超级管理员可编辑。
    def editable_note
      note = visible_notes.find(params[:id])
      unless access.admin?
        raise ActiveRecord::RecordNotFound if note.locked?
        raise ActiveRecord::RecordNotFound unless note.author_id == Current.user.id || access.manager?
      end

      note
    end

    # 沟通编辑 / 删除仅限当前学期（或未绑定学期的旧记录）；
    # 阶段4：历史学期处于有效临时解锁时可更正，更晚未来学期只读
    def ensure_operational_note!(note)
      return true if note.semester.blank? || SemesterWritePolicy.correctable?(note.semester)

      redirect_to timeline_destination(note.student_id, note_type: note.note_type, record_type: params[:record_type], exam_id: params[:exam_id]),
        alert: "只能修改或删除当前学期的沟通记录，#{SemesterWritePolicy.message_for(note.semester, requirement: :operational)}"
      false
    end

    def load_guardians(student)
      @guardians = student.guardians.order(:id)
    end

    def load_exam_records(student)
      @exam_records = student.exam_records.includes(exam: :semester).joins(:exam)
        .order("exams.created_at DESC, exam_records.id DESC")
    end

    # 时间线与增删按「当前校区 + 授权年级」取学员：沟通记录跨学期保留，
    # 退课 / 未入班 / 已删除的学员也要能查看与补录（与学员列表的沟通抽屉同口径）。
    def visible_students
      access.editable_students(Student)
    end

    # 台账名单 = 当前校区任一学期在班 + 授权年级（不按学期筛选），排除学员不剔除
    def roster_students
      access.editable_students(Student).active.where(id: in_klass_ids)
    end

    # 在班学员 id：不传学期 = 当前校区任一学期，传学期 = 只算该学期
    def in_klass_ids(semester_id = nil)
      klasses = SemesterKlass.where(campuse_id: Current.campuse.id)
      klasses = klasses.where(semester_id: semester_id) if semester_id
      KlassStudent.active.where(status: "in", semester_klass: klasses).select(:student_id)
    end

    def visible_notes
      CommunicationNote.where(campuse_id: Current.campuse.id, student_id: visible_students.select(:id))
    end

    # 家校沟通台账与相关统计只看家校沟通；销售沟通只在销售池工作台维护。
    def home_school_notes
      visible_notes.home_school
    end

    def filtered_students
      scope = roster_students.includes(:grade, :campuse)
      scope = apply_keyword(scope)
      scope = scope.where(grade_id: @grade_id) if @grade_id
      scope = scope.where(id: klass_student_ids) if @klass_id
      scope = scope.where(id: managed_student_ids) if @director_id
      scope = scope.where.not(id: contacted_recently_ids) if @only_no_contact
      scope = scope.where(id: in_klass_ids(Current.semester.id)) if @only_enrolled
      scope = scope.where(id: warning_student_ids) if @only_warning
      scope.order(:name, :name_seq, :id)
    end

    # 关键词同时命中学员姓名与沟通三部分内容（按本校区全部记录匹配，跨学期）
    def apply_keyword(scope)
      return scope if @keyword.blank?

      pattern = "%#{Student.sanitize_sql_like(@keyword)}%"
      matched_ids = home_school_notes.where(
        "student_issue LIKE :pattern OR parent_feedback LIKE :pattern OR school_plan LIKE :pattern",
        pattern: pattern
      ).distinct.pluck(:student_id)
      scope.where(id: matched_ids).or(scope.where("students.name LIKE ?", pattern))
    end

    def klass_student_ids
      SemesterKlass.where(id: @klass_id, campuse_id: Current.campuse.id).joins(:klass_students)
        .merge(KlassStudent.active.where(status: "in")).select(:student_id)
    end

    def managed_student_ids
      GradeDirectorAssignment.for_students(
        roster_students.ids, campuse: Current.campuse, semester: Current.semester
      ).select { |_student_id, director| director.id == @director_id.to_i }.keys
    end

    def contacted_recently_ids
      home_school_notes.where("happened_at >= ?", RECENT_DAYS.days.ago).select(:student_id)
    end

    # 预警看「最近一次沟通」的评分：最近一次已评定 1-5 任意档位即入列；0（不需要预警）与空（进行中）不入列。
    def warning_student_ids
      latest_scores = home_school_notes.where(student_id: roster_students.ids).recent
        .pluck(:student_id, :score)
        .each_with_object({}) { |(student_id, score), latest| latest[student_id] = score unless latest.key?(student_id) }
      latest_scores.select { |_student_id, score| CommunicationNote::WARNING_LIST_SCORE_RANGE.cover?(score.to_i) }.keys
    end

    def load_grade_options
      @grade_options = Current.campuse.grades.where(id: allowed_grade_ids).order(:level)
    end

    # 班级下拉只列系统当前学期的班级；名单仍可含历史学期在班的学员
    def load_klass_options
      @klass_options = access.visible_klasses(
        SemesterKlass.where(campuse_id: Current.campuse.id, semester_id: Current.semester.id)
      ).includes(:grade, :subject, :teacher, :semester)
        .order("semester_klasses.grade_id, semester_klasses.seq")
    end

    def load_director_options
      @director_options = UserCampuse.student_managers.where(campuse_id: Current.campuse.id)
        .joins(:user).where(users: { archived_at: nil }).includes(:user)
        .map { |uc| [ uc.user.name, uc.user_id ] }
        .uniq
    end

    def load_stats
      roster_ids = roster_students.ids
      contacted_ids = home_school_notes.where("happened_at >= ?", RECENT_DAYS.days.ago)
        .distinct.pluck(:student_id)
      @stats = {
        roster_count: roster_ids.size,
        contacted_count: (roster_ids & contacted_ids).size,
        no_contact_count: roster_ids.size - (roster_ids & contacted_ids).size
      }
    end

    def load_last_notes(students)
      notes = home_school_notes.where(student_id: students.map(&:id)).recent.includes(:author)
      @last_note_by_student = notes.group_by(&:student_id).transform_values(&:first)
      cutoff = RECENT_DAYS.days.ago
      @counts_by_student = notes.group_by(&:student_id).transform_values do |student_notes|
        student_notes.count { |note| note.happened_at >= cutoff }
      end
    end

    def normalize_note_type(value)
      value = value.to_s
      CommunicationNote::NOTE_TYPES.key?(value) ? value : CommunicationNote::DEFAULT_NOTE_TYPE
    end

    def note_params
      params.require(:communication_note).permit(
        :student_id, :guardian_id, :happened_at, :channel, :note_type,
        :student_issue, :parent_feedback, :school_plan, :feedback, :score, :intention, :exam_record_id
      )
    end

    def per_page_param
      PER_PAGE_OPTIONS.include?(params[:per_page].to_i) ? params[:per_page].to_i : DEFAULT_PER_PAGE
    end
end
