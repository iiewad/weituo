class Admin::DashboardsController < AdminController
  def index
    @campuse = Current.campuse
    @semester = Current.semester
    @grades = Current.user.grades_by_campuse(@campuse.id).order(:level)

    # 年级主任首页展示授权年级概览与快捷操作，不计算管理员用的全校统计
    if grade_director?
      @guide_steps = []
      @show_guide = false
      @overview = GradeDirectorOverview.new(campuse: @campuse, semester: @semester, grade_ids: @grades.ids)
      return
    end

    grade_ids = @grades.ids

    @students_scope = Student.active.where(campuse_id: @campuse.id, grade_id: grade_ids)
    @student_count = @students_scope.count
    @new_students_this_semester = @semester ? @students_scope.where(in_semester_id: @semester.id).count : 0
    @teacher_count = Teacher.where(campuse_id: @campuse.id).count
    @recent_students = @students_scope.includes(:grade, :day_school, :in_semester).order(created_at: :desc).limit(5)

    if @semester
      @klasses_scope = visible_klasses(SemesterKlass.where(campuse_id: @campuse.id, semester_id: @semester.id))
      klass_ids = @klasses_scope.select(:id)
      @klass_count = @klasses_scope.count
      @active_student_count = KlassStudent.active.joins(:semester_klass)
        .where(semester_klasses: { id: klass_ids }, status: "in")
        .distinct.count(:student_id)
      @not_in_class_count = @students_scope.where.not(
        id: KlassStudent.active.joins(:semester_klass)
          .where(semester_klasses: { id: klass_ids }, status: "in")
          .select(:student_id)
      ).count

      courses = Course.joins(:semester_klass)
        .where(semester_klasses: { id: klass_ids })
      @total_courses = courses.count
      @started_courses = courses.where.not(start_date: nil).count
      @today_courses = courses.where(start_date: Date.current)
      @recent_klasses = @klasses_scope.includes(:grade, :subject, :teacher).order(created_at: :desc).limit(5).to_a
      @recent_active_counts = KlassStudent.active.where(semester_klass_id: @recent_klasses.map(&:id), status: "in")
        .group(:semester_klass_id).count
    else
      @klass_count = 0
      @active_student_count = 0
      @not_in_class_count = 0
      @total_courses = 0
      @started_courses = 0
      @today_courses = []
      @recent_klasses = []
      @recent_active_counts = {}
    end

    @progress = @total_courses.zero? ? 0 : (@started_courses * 100 / @total_courses)

    @guide_steps = guide_steps
    @show_guide = Current.user.guide_completed_at.nil? || params[:guide].present?
  end

  private
    # 新手引导步骤：按当前数据判断完成状态，配置类步骤按能力开放链接
    def guide_steps
      can_manage_semesters = access.can?(:manage_semesters)
      can_manage_grade_subjects = access.can?(:manage_grade_subjects)
      grade_subjects_ready = Current.semester.present? &&
        Current.campuse.grade_subjects.where(semester_id: Current.semester.id).exists?

      steps = [
        {
          title: "确认校区与学期",
          description: "用顶栏确认当前校区和学期。还没有新学期时，先到学期管理里创建学期并填写名称与序号。",
          done: Current.semester.present?,
          link: can_manage_semesters ? admin_semesters_path : nil,
          link_text: "学期管理"
        },
        {
          title: "配置年级科目与课次",
          description: "在学期管理对应学期的「年级科目」中勾选该学期开设的年级 × 科目，并为每个组合设置默认课次；开班时会自动带出。",
          done: grade_subjects_ready,
          link: can_manage_grade_subjects ? admin_grade_subjects_path : nil,
          link_text: "年级科目管理"
        },
        {
          title: "准备教师与学员",
          description: "在教师管理里维护授课教师（科目随教师），在「未入班学员跟进」里建档或批量导入；学员需要年级和日校（日校由管理员在「日校管理」维护）。",
          done: @teacher_count.positive? && @student_count.positive?,
          link: admin_teachers_path,
          link_text: "教师管理"
        },
        {
          title: "开班",
          description: "在班级管理里新建班级，或把上学期班级复制过来；课次会按年级科目配置自动生成。",
          done: @klass_count.positive?,
          link: admin_semester_klasses_path,
          link_text: "班级管理"
        },
        {
          title: "开课与考勤",
          description: "进入班级详情按顺序开课；点击考勤格记录缺课、请假、退课或转出，搜不到学员时可快速建档。",
          done: @started_courses.positive?,
          link: admin_semester_klasses_path,
          link_text: "去开课"
        },
        {
          title: "看报表、做续报",
          description: "在统计报表查看预留率与生源构成；用「预留」或「复制」把当前学员带到下学期。",
          done: nil,
          link: admin_statistics_reports_path,
          link_text: "统计报表"
        }
      ]
    end
end
