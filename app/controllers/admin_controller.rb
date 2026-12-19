class AdminController < ApplicationController
  before_action :set_current_context, if: :authenticated?
  before_action :require_campuse_access, if: :authenticated?
  before_action :require_semester_context, if: :authenticated?

  helper_method :access, :grade_director?, :allowed_genre_codes, :operational_semester?, :preparable_semester?

  rescue_from SemesterWritePolicy::Denied, with: :handle_semester_write_denied

  # 不依赖学期上下文的页面：新校区还没有学期时仍可访问（配置页与看板）
  SEMESTER_OPTIONAL_CONTROLLERS = %w[
    admin/dashboards admin/course_calendars admin/schools admin/campuses admin/semesters
    admin/semester_switches admin/semester_setup admin/users admin/day_schools admin/classrooms admin/time_slots admin/teachers admin/accounts admin/analytics
  ].freeze

  def index;end

  private
    def require_admin
      return if bootstrap_mode?
      return if access.admin?

      redirect_to root_path, alert: "只有超级管理员可以执行此操作"
    end

    def require_capability!(capability, message: "无权限执行此操作")
      return if access.can?(capability)

      redirect_to root_path, alert: message
    end

    def access
      @access ||= AdminAccess.new(user: Current.user, campuse: Current.campuse, semester: Current.semester)
    end

    # 业务事件埋点区分桌面 / 手机；手机端各控制器覆写为 "mobile"
    def analytics_channel
      "desktop"
    end

    def allowed_grade_ids
      access.allowed_grade_ids
    end

    # 年级主任开班限授权班型；班级在同年级内共享可见与操作
    def grade_director?
      access.grade_director?
    end

    def allowed_genre_codes
      access.allowed_genre_codes
    end

    def visible_klasses(scope)
      access.visible_klasses(scope)
    end

    def klass_genre_allowed?(genre)
      access.klass_genre_allowed?(genre)
    end

    # 当前校区、当前学期、授权年级内的班级；列表类页面默认取当前学期
    def campuse_semester_klasses
      scope = visible_klasses(Current.campuse.semester_klasses)
      scope = scope.where(semester_id: Current.semester.id) if Current.semester
      scope
    end

    # 按 id 打开的班级详情 / 考勤 / 报名等页面：不限学期（可从班级列表筛选进入历史学期），
    # 但仍限当前校区与授权年级（同年级的年级主任共享全部班级）
    def campuse_klasses
      visible_klasses(Current.campuse.semester_klasses)
    end

    # 可写班级：仅当前学期；历史学期已锁定、下学期仅准备类（排课与名单等）、更晚的未来学期只读
    def campuse_writable_klasses
      return campuse_klasses.none if Current.semester.blank?

      campuse_klasses.where(semester_id: Current.semester.id)
    end

    def operational_semester?(semester = Current.semester)
      SemesterWritePolicy.operational?(semester)
    end

    def preparable_semester?(semester = Current.semester)
      SemesterWritePolicy.preparable?(semester)
    end

    # 运营类写操作班级：先按既有可见范围找班级，再校验所属学期必须是当前学期；
    # 历史 / 下学期 / 未来学期抛出统一策略拒绝，由 handle_semester_write_denied 转成中文提示。
    def find_operational_klass!(klass_id, message: nil)
      klass = campuse_klasses.find(klass_id)
      SemesterWritePolicy.allow!(klass.semester, requirement: :operational, message: message, record: klass)
      klass
    end

    # 阶段4：更正通道班级守卫——当前学期照常；历史学期须处于有效临时解锁，
    # 准备 / 未来学期不受解锁影响。删除学期/班级、硬删、批量删除等仍走运营通道。
    def find_correction_klass!(klass_id, message: nil)
      klass = campuse_klasses.find(klass_id)
      SemesterWritePolicy.allow!(klass.semester, requirement: :correction, message: message, record: klass)
      klass
    end

    # 下学期准备白名单的班级编辑通道：当前学期照常，下学期（准备中）放行排课类修改
    # （年级 / 科目 / 班型 / 阶段 / 课次数等仍由调用方按字段拒绝），历史与未来学期抛策略拒绝；
    # 准备中班级已有开课 / 考勤 / 成绩等执行记录时按执行数据只读（回退保留数据防借准备态改动）；
    # 阶段4：历史学期处于有效临时解锁时同样放行（仍按排课字段口径，结构字段由调用方拒绝）。
    def find_prep_editable_klass!(klass_id)
      klass = campuse_klasses.find(klass_id)
      return klass if SemesterWritePolicy.operational?(klass.semester)
      if SemesterWritePolicy.preparing?(klass.semester)
        return klass unless klass.execution_recorded?

        message = "该班级已有开课、考勤或成绩记录，下学期准备通道仅支持尚无执行记录的班级；请等该学期成为当前学期后操作。"
        SemesterWritePolicy.allow!(klass.semester, requirement: :operational, message: message, record: klass)
      end
      return klass if SemesterWritePolicy.correctable?(klass.semester)

      SemesterWritePolicy.allow!(klass.semester, requirement: :operational, record: klass)
      klass
    end

    # 预分班名单增删通道：当前学期照常；下学期仅限尚无执行记录的班
    # （回退保留数据的下学期班已有开课 / 考勤 / 成绩时，名单调整要等它重新成为当前学期）；
    # 阶段4：历史学期处于有效临时解锁时放行（更正名单本就针对已开课的历史班）。
    def find_roster_editable_klass!(klass_id)
      klass = campuse_klasses.find(klass_id)
      return klass if SemesterWritePolicy.operational?(klass.semester)
      return klass if SemesterWritePolicy.preparing?(klass.semester) && !klass.execution_recorded?
      return klass if SemesterWritePolicy.correctable?(klass.semester)

      message = "下学期准备班的名单调整仅限未开课的班，该班级已有开课、考勤或成绩记录，请等该学期成为当前学期后操作。" if SemesterWritePolicy.preparing?(klass.semester)
      SemesterWritePolicy.allow!(klass.semester, requirement: :operational, message: message, record: klass)
      klass
    end

    def ensure_operational_semester!(semester, message: nil, record: nil)
      SemesterWritePolicy.allow!(semester, requirement: :operational, message: message, record: record)
    end

    # 阶段4：学期级更正守卫（考勤标注、成绩修正、沟通记录、排除审批等按学期定位的入口）
    def ensure_correction_semester!(semester, message: nil, record: nil)
      SemesterWritePolicy.allow!(semester, requirement: :correction, message: message, record: record)
    end

    # 阶段4：解锁期更正审计——仅历史学期（临时解锁有效期内）的写操作留痕；
    # 当前学期的常规写不记。changes 取保存后的 previous_changes，时间戳字段略去。
    def log_corrected_write(semester, action, record = nil, extra = {})
      return unless SemesterWritePolicy.historical?(semester) && semester.correction_unlocked?

      details = { action: action }.merge(extra)
      if record
        details[:object] = "#{record.class.name}##{record.id}"
        changes = record.previous_changes.to_h.except("created_at", "updated_at", "last_login_at")
        details[:changes] = changes if changes.any?
      end
      SemesterAuditLog.create!(
        campuse: semester.campuse, actor: Current.user, event: "corrected_write",
        to_semester: semester, reason: semester.unlock_reason, details: details
      )
    end

    def ensure_preparable_semester!(semester, message: nil, record: nil)
      SemesterWritePolicy.allow!(semester, requirement: :preparation, message: message, record: record)
    end

    def semester_write_denied_message(semester, requirement: :operational)
      SemesterWritePolicy.message_for(semester, requirement: requirement)
    end

    def handle_semester_write_denied(error)
      message = error.message
      fallback = semester_denied_fallback_path(error)
      respond_to do |format|
        format.html { redirect_back fallback_location: fallback, alert: message }
        format.turbo_stream { redirect_back fallback_location: fallback, alert: message }
        format.json { render json: { error: message }, status: :unprocessable_entity }
        format.any { redirect_back fallback_location: fallback, alert: message }
      end
    end

    def semester_denied_fallback_path(error)
      return admin_semester_klass_path(error.record) if error.record.is_a?(SemesterKlass) && !controller_path.start_with?("mobile/")
      return mobile_root_path if controller_path.start_with?("mobile/")
      return admin_reservations_path if controller_path == "admin/reservations"
      return admin_exams_path if controller_path.start_with?("admin/exams") || controller_path.start_with?("admin/exam_")

      Current.campuse ? admin_semester_klasses_path : root_path
    end

    # 页面的学期筛选（班级列表用 q[semester_id_eq]，预留表 / 导出用 semester_id）：
    # 只解析当前校区内的学期，非法或跨校区 id 回落到当前学期
    def selected_semester
      raw_id = params[:semester_id].presence || ransack_semester_id
      Current.campuse.semesters.find_by(id: raw_id) || Current.semester
    end

    def ransack_semester_id
      q = params[:q]
      q = q.to_unsafe_h if q.respond_to?(:to_unsafe_h)
      return nil unless q.is_a?(Hash)

      q["semester_id_eq"].presence || q[:semester_id_eq].presence
    end

    # 切换学期 / 校区后回到班级详情等带 id 的页面会跨上下文 RecordNotFound，这类页面改回班级列表
    def redirect_after_context_switch(notice)
      if class_scoped_referer?
        redirect_to admin_semester_klasses_path, notice: notice
      else
        redirect_back fallback_location: root_path, notice: notice
      end
    end

    # referer 指向某个具体班级（show / edit / 导出，或嵌套的课次·考勤页）时为 true；
    # 班级列表、statement 等不带 id 的集合页为 false——它们切换后能在新上下文正常渲染，回退原页即可。
    # 用路由识别而非字面路径，路由改名时不会静默失效。
    def class_scoped_referer?
      path = begin
        URI.parse(request.referer.to_s).path
      rescue URI::InvalidURIError
        ""
      end
      return false if path.blank?

      params = Rails.application.routes.recognize_path(path)
      params[:semester_klass_id].present? ||
        (params[:controller] == "admin/semester_klasses" && params[:id].present?)
    rescue ActionController::RoutingError
      false
    end

    def set_current_context
      Current.campuse = Current.school = Current.semester = nil

      campuse = Current.user.campuses.find_by(id: session[:current_campuse_id]) ||
                Current.user.campuses.order(:id).first
      return unless campuse

      session[:current_campuse_id] = campuse.id
      Current.campuse = campuse
      Current.school = campuse.school
      session[:current_school_id] = campuse.school_id

      # 当前学期只认学期管理里的「当前学期」标记（semesters.current），不再支持会话内切换
      Current.semester = Semester.effective_current(campuse.id)
    end

    # 新建校区在创建学期之前没有 Current.semester，依赖学期的页面统一引导去「学期管理」，
    # 避免各页面裸引用 Current.semester.id 直接 500
    def require_semester_context
      return if Current.semester || Current.campuse.nil?
      return if SEMESTER_OPTIONAL_CONTROLLERS.include?(controller_path)

      if access.can?(:manage_semesters)
        redirect_to admin_semesters_path, alert: "当前校区还没有学期，请先创建学期"
      else
        redirect_to root_path, alert: "当前校区还没有学期，请联系管理员先创建学期"
      end
    end

    def require_campuse_access
      return if Current.campuse

      unless bootstrap_mode?
        terminate_session
        redirect_to new_session_path, alert: "该账号尚未分配校区，请联系超级管理员"
        return
      end

      # 引导模式：只放行学校管理，其余页面一律引导去创建校区
      return if controller_path == "admin/schools"

      redirect_to admin_schools_path, alert: "系统尚未配置校区，请先在学校管理中创建校区"
    end
end
