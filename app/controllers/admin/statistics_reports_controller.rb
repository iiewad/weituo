class Admin::StatisticsReportsController < AdminController
  before_action -> { require_capability!(:view_reports, message: "无权限访问该页面") }
  before_action :load_excluded_students, only: %i[index export]

  TABS = %w[overview class].freeze
  # 统计总表的二级页签：默认「汇总」，顺序与顶部统计卡的口径一致
  SECTIONS = %w[summary detail category new expand return].freeze
  SECTION_LABELS = {
    "summary" => "汇总", "detail" => "明细", "category" => "新增分类汇总",
    "new" => "纯新生", "expand" => "拓科", "return" => "回流"
  }.freeze
  # 班级预留只接受这四类筛选；学期的唯一来源是页面顶部共享筛选
  FILTER_KEYS = %w[grade_id_eq subject_id_eq teacher_id_eq genre_eq].freeze

  helper_method :report_tab_path, :statistics_filter_params, :available_report_tabs,
    :report_section_path, :available_report_sections

  # params[:q] 可能被构造为 String / Array；白名单收敛后供页面、导出与预留设置跳转共用
  def self.filter_params(params)
    raw = params[:q]
    filters = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : {}
    filters.slice(*FILTER_KEYS)
      .select { |_, value| value.is_a?(String) || value.is_a?(Numeric) }
      .compact_blank
  end

  def index
    @tab = active_tab
    @section = active_section
    @semesters = Current.campuse.semesters.order(seq: :desc)
    @semester = semester
    @target_semester = @semester&.related_next_semester
    # 页头名单跟随统计学期（全部学期时回落到当前学期）
    @report_semester = @semester || Current.semester
    @report_excluded_students = if @report_semester
      @excluded_students.select { |exclusion| exclusion.semester_id == @report_semester.id }
    else
      @excluded_students
    end

    case @tab
    when "class" then load_class_tab
    else load_overview_tab
    end
  end

  def export
    unless access.can?(:export_reports)
      redirect_to admin_statistics_reports_path(tab: "class", semester_id: semester&.id || "all"),
        alert: "年级主任暂不支持导出统计总表"
      return
    end

    ahoy.track "导出报表", report: "统计报表", semester_id: semester&.id, channel: analytics_channel

    # 导出始终生成完整 10 Sheet，与当前 tab 无关
    send_data StatisticsSheet.new(
      report: summary_report,
      statement_report:,
      statement_filter_summary:,
      grade_report:,
      grade_filter_summary:
    ).to_xlsx,
      filename: "统计报表-#{semester&.name || "全部学期"}-#{Current.campuse.name}.xlsx",
      type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      disposition: "attachment"
  end

  private
    def available_report_tabs
      [ [ "overview", "统计总表" ], [ "class", "班级预留" ] ]
    end

    def active_tab
      tabs = available_report_tabs.map(&:first)
      tabs.include?(params[:tab].to_s) ? params[:tab].to_s : tabs.first
    end

    def active_section
      SECTIONS.include?(params[:section].to_s) ? params[:section].to_s : "summary"
    end

    def available_report_sections
      SECTIONS.map { |key| [ key, SECTION_LABELS.fetch(key) ] }
    end

    def load_overview_tab
      @summary_report = summary_report
      @summary = @summary_report.summary
      @classification_semester = @summary_report.classification_semester
    end

    def load_class_tab
      @statement_semester = statement_semester
      @q = SemesterKlass.ransack(statistics_filter_params)
      @statement_report = statement_report
      @statement_rows = @statement_report.rows
      @statement_summary = @statement_report.summary
    end

    # 统计总表/全部学期时回落到当前学期；班级预留同样使用该学期
    def summary_report
      @summary_report ||= StatisticsReport.new(
        campuse: Current.campuse, semester: semester || Current.semester, grade_ids: allowed_grade_ids
      )
    end

    # 仅导出附加的「新增拓科回流报表」使用：不限学期时展示全部学期
    def grade_report
      @grade_report ||= GradeReport.new(
        campuse: Current.campuse, grade_ids: allowed_grade_ids,
        semester_id: semester&.id
      )
    end

    def grade_filter_summary
      base = semester ? "学期：#{semester.name}" : "全部学期"
      "#{base}#{excluded_summary_suffix(semester&.id)}"
    end

    def statement_report
      @statement_report ||= StatementReport.new(
        statement_scope, campuse: Current.campuse,
        reserve_min_attendances: Current.campuse.reserve_min_attendances
      )
    end

    def statement_scope
      @q ||= SemesterKlass.ransack(statistics_filter_params)
      scope = @q.result.joins(:semester, :grade, :subject)
        .includes(:semester, :grade, :subject, :teacher)
        .where(campuse_id: Current.campuse.id, semester_id: statement_semester.id)
      scope = access.report_scope(scope)
      scope.order("semesters.seq desc, grades.level asc, subjects.name asc, semester_klasses.genre asc, semester_klasses.seq asc")
    end

    # 班级预留报表跟随共享学期：全部学期时显示当前学期
    def statement_semester
      semester || Current.semester
    end

    def statement_filter_summary
      filters = statistics_filter_params
      parts = [ "学期：#{statement_semester.name}" ]
      parts << "年级：#{Current.campuse.grades.find_by(id: filters[:grade_id_eq])&.name}" if filters[:grade_id_eq].present?
      parts << "科目：#{Current.campuse.subjects.find_by(id: filters[:subject_id_eq])&.name}" if filters[:subject_id_eq].present?
      parts << "教师：#{Current.campuse.teachers.find_by(id: filters[:teacher_id_eq])&.name}" if filters[:teacher_id_eq].present?
      if filters[:genre_eq].present?
        parts << "班型：#{SemesterKlass::GENRE_MAP_REVERSE[filters[:genre_eq]] || filters[:genre_eq]}"
      end
      parts << "预留：下学期同科目班至少上 #{Current.campuse.reserve_min_attendances} 次"
      "#{parts.join(" · ")}#{excluded_summary_suffix(statement_semester.id)}"
    end

    def excluded_summary_suffix(semester_id = nil)
      count = if semester_id
        @excluded_counts_by_semester[semester_id].to_i
      else
        @excluded_counts_by_semester.values.sum
      end
      count.positive? ? " · 已排除 #{count} 人（不参与计算）" : ""
    end

    # 页头名单：当前校区 + 账号授权年级内已通过的排除记录（按学期统计）
    def load_excluded_students
      scope = StudentExclusion.approved.where(
        campuse_id: Current.campuse.id,
        student_id: access.editable_students(Student).select(:id)
      )
      @excluded_counts_by_semester = scope.group(:semester_id).count
      @excluded_students = scope
        .includes(:semester, :requested_by, :reviewed_by, :rich_text_reason, student: :grade)
        .order(reviewed_at: :desc, id: :desc)
        .to_a
      # 阶段 5 历史口径：排除名单里的年级取该学员在对应学期所在班级的年级快照，不用学员当前年级
      @excluded_semester_grades = SemesterKlass.joins(:klass_students, :grade)
        .where(semester_id: @excluded_students.filter_map(&:semester_id).uniq,
               klass_students: { student_id: @excluded_students.filter_map(&:student_id).uniq })
        .distinct
        .pluck("klass_students.student_id", "semester_klasses.semester_id", "grades.name")
        .to_h { |(student_id, semester_id, name)| [ [ student_id, semester_id ], name ] }
    end

    # 视图、tab 链接、导出与 ransack 都只读这份收敛后的筛选参数
    def statistics_filter_params
      @statistics_filter_params ||= self.class.filter_params(params)
    end

    def report_tab_path(tab)
      admin_statistics_reports_path(
        tab:,
        section: @section,
        semester_id: @semester&.id || "all",
        q: statistics_filter_params.presence
      )
    end

    def report_section_path(section)
      admin_statistics_reports_path(
        tab: @tab,
        section:,
        semester_id: @semester&.id || "all",
        q: statistics_filter_params.presence
      )
    end

    # 页面首次进入默认当前学期；选择「全部学期」时 semester 为 nil，新增/拓科/回流报表展示全部，续报/班级预留回落到当前学期
    def semester
      return @semester if defined?(@semester)

      @semester = if params.key?(:semester_id)
        if params[:semester_id] == "all"
          nil
        else
          Current.campuse.semesters.find_by(id: params[:semester_id]) || Current.semester
        end
      else
        Current.semester
      end
    end
end
