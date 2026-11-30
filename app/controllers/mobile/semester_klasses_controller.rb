class Mobile::SemesterKlassesController < MobileController
  include KlassDetailContext

  def index
    all_sks = campuse_semester_klasses.includes(:grade, :subject, :teacher, :courses).to_a

    # 筛选项取未过滤的班级集合，切换任一条件时其它选项仍完整
    @grades = all_sks.map(&:grade).uniq.sort_by(&:level)
    @subjects = all_sks.map(&:subject).uniq.sort_by(&:name)
    @teachers = all_sks.map(&:teacher).uniq.sort_by(&:name)

    @filter = sanitize_filter(klass_filter)
    @sks = all_sks.select { |sk| klass_matches?(sk) }

    @active_counts = KlassStudent.active.where(semester_klass_id: @sks.map(&:id), status: "in")
      .group(:semester_klass_id).count
    @grade_groups = @sks
      .sort_by { |sk| [ sk.grade.level, sk.subject.name, *sk.display_order_key ] }
      .group_by(&:grade).sort_by { |grade, _| grade.level }
  end

  # 一次只操作一个课次：默认最近开课的课次，?course_id= 指向未开课课次时静默回退
  def attendance
    @sk = campuse_semester_klasses.includes(:semester, :grade, :subject, :campuse).find(params[:id])
    set_klass_row_context
    @started_courses = @courses.select(&:started?)
    @course = @started_courses.find { |course| course.id == params[:course_id].to_i } ||
      @started_courses.max_by { |course| [ course.start_date, course.seq ] }
    # 开课必须按顺序：只有第一个未开课课次可以从手机端开，其余等它开完再出现
    @next_course = @courses.find { |course| !course.started? }
  end

  private
    def klass_filter
      {
        grade_id: params.dig(:filter, :grade_id).presence&.to_i,
        subject_id: params.dig(:filter, :subject_id).presence&.to_i,
        teacher_id: params.dig(:filter, :teacher_id).presence&.to_i
      }.compact
    end

    # 只保留当前列表里存在的筛选值，手改 URL 传了不存在的 id 时按未筛选处理
    def sanitize_filter(filter)
      filter.select do |key, value|
        case key
        when :grade_id then @grades.any? { |grade| grade.id == value }
        when :subject_id then @subjects.any? { |subject| subject.id == value }
        when :teacher_id then @teachers.any? { |teacher| teacher.id == value }
        end
      end
    end

    def klass_matches?(sk)
      (@filter[:grade_id].nil? || sk.grade_id == @filter[:grade_id]) &&
        (@filter[:subject_id].nil? || sk.subject_id == @filter[:subject_id]) &&
        (@filter[:teacher_id].nil? || sk.teacher_id == @filter[:teacher_id])
    end
end
