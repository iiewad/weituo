class Admin::ExamScoresController < AdminController
  PER_PAGE = 30

  before_action -> { require_capability!(:view_exam_scores, message: "无权限访问该页面") }, only: %i[index export]
  before_action -> { require_capability!(:edit_exam_scores, message: "无权限修改成绩") },
    only: %i[edit drawer update import_template import]

  def index
    load_exam
    load_context
    roster = filtered_roster.includes(:grade, :day_school)
      .order(:grade_id, :name, :name_seq, :id)
    @students = if @sort_subject_id
      paginate_sorted_roster(roster.to_a)
    else
      roster.page(params[:page]).per(PER_PAGE)
    end
    @records = exam_records_for(@students.map(&:id))
  end

  def export
    load_exam
    load_context
    students = filtered_roster.includes(:grade, :day_school)
      .order(:grade_id, :name, :name_seq, :id).to_a
    records = exam_records_for(students.map(&:id))

    send_data ExamScoreSheet.new(exam: @exam, students: students, records: records, subjects: @subjects).to_xlsx,
      filename: "#{@exam.name}-成绩-#{Current.campuse.name}.xlsx",
      type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
  end

  # 按当前筛选生成导入模板：名单 + 本场考试收集的科目；已录成绩带到模板里，方便核对后整批回传
  def import_template
    load_exam
    load_context
    students = filtered_roster.includes(:grade, :day_school)
      .order(:grade_id, :name, :name_seq, :id).to_a
    students = only_managed_students(students) if grade_director?
    records = exam_records_for(students.map(&:id))

    send_data ExamScoreImportSheet.new(exam: @exam, students: students, records: records).to_xlsx,
      filename: "#{@exam.name}-成绩导入模板.xlsx",
      type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
  end

  # 批量导入成绩：只改表格里填了分数的科目，未填的科目与总分/排名保持原值
  def import
    load_exam
    return unless ensure_operational_exam_for_write!

    unless params[:scores_file].present?
      redirect_to admin_exam_scores_path(@exam), alert: "请选择要导入的 Excel 文件"
      return
    end
    unless File.extname(params[:scores_file].original_filename.to_s).casecmp?(".xlsx")
      redirect_to admin_exam_scores_path(@exam), alert: "请上传 .xlsx 格式的 Excel 文件"
      return
    end

    students = cohort.includes(:grade, :day_school).to_a
    begin
      result = ExamScoreImport.new(exam: @exam, file: params[:scores_file], students: students).call
    rescue Roo::Error, Zip::Error, Errno::ENOENT
      redirect_to admin_exam_scores_path(@exam), alert: "Excel 文件读取失败，请使用导入模板重新填写"
      return
    end

    if result[:created].positive? || result[:updated].positive?
      log_corrected_write(@exam.semester, "成绩批量导入", nil,
        created: result[:created], updated: result[:updated])
    end
    message = "导入完成：新增 #{result[:created]} 名、更新 #{result[:updated]} 名学员成绩"
    message += "，#{result[:skipped]} 行未导入" if result[:skipped].positive?
    ahoy.track "导入成绩", exam_id: @exam.id, created_count: result[:created],
      updated_count: result[:updated], skipped_count: result[:skipped],
      source: "xlsx", channel: analytics_channel

    flash_options = { (result[:created].positive? || result[:updated].positive? ? :notice : :alert) => message }
    flash_options[:details_token] = FlashDetails.store(result[:failures]) if result[:failures].present?
    redirect_to admin_exam_scores_path(@exam), flash: flash_options
  rescue ActiveRecord::ActiveRecordError
    redirect_to admin_exam_scores_path(@exam), alert: "导入失败，请检查数据后重试"
  end

  def edit
    load_exam
    return unless ensure_operational_exam_for_write!

    load_score_form
  end

  # 列表行「登记」抽屉按需加载：只在打开时查该学员的成绩，避免列表逐行预渲染表单
  def drawer
    load_exam
    return unless ensure_operational_exam_for_write!

    load_score_form
    @drawer_frame_id = helpers.exam_score_drawer_frame_id(@student)
    @workspace = params[:workspace].present?
    @embedded = params[:embedded].present?
    render layout: false
  end

  def update
    load_exam
    return unless ensure_operational_exam_for_write!

    @student = cohort.includes(:grade, :day_school).find(params[:id])
    @workspace = params[:workspace].present?
    @embedded = params[:embedded].present?
    record_existed = ExamRecord.exists?(exam_id: @exam.id, student_id: @student.id)
    submission = ExamScoreSubmission.new(
      exam: @exam, student: @student, rows: params[:scores],
      total_score: params[:total_score], grade_rank: params[:grade_rank],
      lock_token: params[:lock_token]
    )

    if submission.save
      log_corrected_write(@exam.semester, "成绩后台修正", submission.record, student_id: @student.id)
      if turbo_frame_request?
        @record = ExamRecord.includes(:exam_scores).find(submission.record.id)
        row_subjects = exam_subjects
        flash.now[:notice] = "已更新 #{@student.name} 的成绩"
        streams = [
          turbo_stream.replace(
            "exam_score_row_#{@student.id}",
            partial: "admin/exam_scores/row",
            locals: { exam: @exam, student: @student, record: @record, subjects: row_subjects }
          )
        ]
        if @workspace
          # 工作台内保存：原地刷新成绩表单、成绩历史与工作台提示，沟通表单输入与抽屉保持不动
          assign_score_form(@record)
          @errors = []
          @drawer_frame_id = helpers.exam_score_drawer_frame_id(@student)
          streams << turbo_stream.replace(@drawer_frame_id, template: "admin/exam_scores/drawer")
          streams << turbo_stream.replace(
            "exam-score-history-#{@student.id}",
            partial: "admin/exam_scores/exam_history_board",
            locals: { student: @student, history: StudentExamHistory.new(student: @student) }
          )
          if @embedded
            streams << turbo_stream.replace(
              "communication-workspace-flash",
              partial: "admin/communications/workspace_flash",
              locals: { notice: flash.now[:notice] }
            )
          end
          unless record_existed
            streams << turbo_stream.replace(
              "communication-exam-record-field",
              partial: "admin/communications/exam_record_field",
              locals: { exam_records: workspace_exam_records(@student), selected: @record.id }
            )
          end
        else
          streams << turbo_stream.update("flash", partial: "admin/shared/alert")
        end
        render turbo_stream: streams
      else
        redirect_to admin_exam_scores_path(@exam), notice: "已更新 #{@student.name} 的成绩"
      end
    else
      @errors = submission.errors
      @values = score_values_from_params
      @record = ExamRecord.find_by(exam: @exam, student: @student)
      @score_grade_id = @record&.grade_id || @student.grade_id
      @subjects = @exam.subjects_for(@score_grade_id)
      @full_scores = @exam.full_score_map
      @total_score = params[:total_score]
      @grade_rank = params[:grade_rank]
      # 保留旧令牌：抽屉里需关闭重开（重新加载）再提交，避免覆盖别人的修改
      @lock_token = params[:lock_token]

      if turbo_frame_request?
        # 校验失败：把抽屉里的表单换成带错误的版本，抽屉保持打开
        @drawer_frame_id = helpers.exam_score_drawer_frame_id(@student)
        streams = [ turbo_stream.replace(@drawer_frame_id, template: "admin/exam_scores/drawer") ]
        if @workspace && @embedded
          streams << turbo_stream.replace(
            "communication-workspace-flash",
            partial: "admin/communications/workspace_flash",
            locals: { alert: "成绩保存失败，请检查表单中的提示" }
          )
        end
        render turbo_stream: streams, status: :unprocessable_entity
      else
        render :edit, status: :unprocessable_entity
      end
    end
  end

  private
    def load_exam
      @exam = Current.campuse.exams.includes(:semester, :campuse).find(params[:exam_id])
      # 考试覆盖年级与年级主任的授权年级没有交集时，等同于看不到这场考试
      if grade_director? && (@exam.covered_grade_ids & allowed_grade_ids).empty?
        raise ActiveRecord::RecordNotFound
      end
    end

    # 当前学期照常；阶段4：历史学期处于有效临时解锁时可后台修正 / 导入成绩
    # （平板录入不在此列，仍仅当前学期）
    def ensure_operational_exam_for_write!
      return true if SemesterWritePolicy.correctable?(@exam.semester)

      redirect_to admin_exam_scores_path(@exam),
        alert: "只能修改当前学期考试的成绩，#{SemesterWritePolicy.message_for(@exam.semester, requirement: :operational)}"
      false
    end

    # 年级主任的导入模板只列自己分管的学员（管理人按考试所属学期计算）
    def only_managed_students(students)
      assignments = GradeDirectorAssignment.for_students(
        students.map(&:id), campuse: Current.campuse, semester: @exam.semester
      )
      students.select { |student| assignments[student.id] == Current.user }
    end

    # 应录名单：考试所属学期的在班学员，再按当前账号授权年级过滤
    def cohort
      @exam.cohort.where(grade_id: allowed_grade_ids)
    end

    def load_score_form
      @student = cohort.includes(:grade, :day_school).find(params[:id])
      assign_score_form(ExamRecord.includes(:exam_scores).find_by(exam: @exam, student_id: @student.id))
    end

    def assign_score_form(record)
      @record = record
      # 有成绩单时按快照年级取默认满分，学员升年级后不会换成本年级的配置
      @score_grade_id = @record&.grade_id || @student.grade_id
      @subjects = @exam.subjects_for(@score_grade_id)
      @full_scores = @exam.full_score_map
      @lock_token = @record&.updated_at&.iso8601(6)
      @values = score_values_from_record(@record)
      @total_score = @record&.total_score
      @grade_rank = @record&.grade_rank
    end

    def workspace_exam_records(student)
      student.exam_records.includes(exam: :semester).joins(:exam)
        .order("exams.created_at DESC, exam_records.id DESC")
    end

    def load_context
      @grades = Current.campuse.grades.where(id: allowed_grade_ids).order(:level)
      @subjects = exam_subjects
      # 年级筛选为多选，越权或非法的 id 直接忽略
      @grade_ids = Array(params[:grade_ids]).filter_map do |raw_id|
        id = raw_id.to_i
        id if allowed_grade_ids.include?(id)
      end.uniq
      @klasses = filterable_klasses
      # 非法或越权的班级 id 直接忽略，不报错也不过滤
      @klass_id = @klasses.find_by(id: params[:klass_id])&.id
      @genres = genre_options
      @genre_codes = Array(params[:genre_ids]).map(&:to_s).select { |code| @genres.value?(code) }.uniq
      # 各科列头排序：科目必须属于当前校区；方向缺省视为未排序
      @sort_dir = params[:sort_dir].to_s.presence_in(%w[asc desc])
      @sort_subject_id = @subjects.find_by(id: params[:sort_subject_id])&.id if @sort_dir
      @sort_dir = nil if @sort_subject_id.nil?
      @status = params[:status].to_s.presence_in(%w[all done pending]) || "all"
      @name = params[:name].to_s.strip
      @stats = statistics
      @completion_rate = @stats[:total].zero? ? 0 : (@stats[:done] * 100.0 / @stats[:total]).round(1)
      @grade_stats = grade_statistics
    end

    # 明细、导出与排序都只看收集过的科目：各年级满分配置的并集，未配置的科目不出现
    def exam_subjects
      Current.campuse.subjects
        .where(id: @exam.exam_full_scores.select(:subject_id))
        .ordered
    end

    def filtered_roster
      scope = cohort
      scope = scope.where(grade_id: @grade_ids) if @grade_ids.any?
      if @klass_id
        scope = scope.where(id: KlassStudent.active.where(status: "in", semester_klass_id: @klass_id).select(:student_id))
      end
      if @genre_codes.any?
        genre_klass_ids = @klasses.where(genre: @genre_codes).select(:id)
        scope = scope.where(id: KlassStudent.active.where(status: "in", semester_klass_id: genre_klass_ids).select(:student_id))
      end
      scope = scope.where("students.name LIKE ?", "%#{Student.sanitize_sql_like(@name)}%") if @name.present?

      case @status
      when "done" then scope.where(id: recorded_student_ids)
      when "pending" then scope.where.not(id: recorded_student_ids)
      else scope
      end
    end

    # 班级筛选的可选范围与班级管理一致：当前校区 + 授权年级，取考试所属学期的班级
    # （考试可能是历史学期，不能用 Current.semester 的班级）
    def filterable_klasses
      visible_klasses(Current.campuse.semester_klasses)
        .where(semester_id: @exam.semester_id)
        .joins(:grade)
        .includes(:grade, :subject, :teacher)
        .order("grades.level ASC, semester_klasses.subject_id ASC, semester_klasses.phase ASC, semester_klasses.seq ASC")
    end

    # 按某科分数排序：仍按年级分组，年级内按该科分数排；未录该科的学员排在最后
    def paginate_sorted_roster(students)
      scores = ExamScore.joins(:exam_record)
        .where(exam_records: { exam_id: @exam.id }, subject_id: @sort_subject_id)
        .pluck("exam_records.student_id", :score).to_h
      descending = @sort_dir == "desc"
      ordered = students.sort_by do |student|
        score = scores[student.id]
        [
          student.grade_id,
          score.nil? ? 1 : 0,
          score.nil? ? 0 : (descending ? -score.to_d : score.to_d),
          student.name, student.name_seq.to_i, student.id
        ]
      end

      Kaminari.paginate_array(ordered).page(params[:page]).per(PER_PAGE)
    end

    # 班型筛选的选项只取考试学期里本人可见班级实际出现的班型
    def genre_options
      codes = @klasses.pluck(:genre).uniq
      SemesterKlass::GENRE_MAP.select { |_name, code| codes.include?(code) }
    end

    def recorded_student_ids
      ExamRecord.where(exam_id: @exam.id).select(:student_id)
    end

    def statistics
      total = cohort.count
      done = cohort.where(id: recorded_student_ids).count
      { total: total, done: done, pending: total - done }
    end

    def grade_statistics
      @grades.map do |grade|
        base = cohort.where(grade_id: grade.id)
        total = base.count
        done = base.where(id: recorded_student_ids).count
        { grade: grade, total: total, done: done,
          rate: total.zero? ? 0 : (done * 100.0 / total).round(1) }
      end
    end

    def exam_records_for(student_ids)
      ExamRecord.where(exam_id: @exam.id, student_id: student_ids)
        .includes(:grade, :exam_scores).index_by(&:student_id)
    end

    def score_values_from_record(record)
      (record&.exam_scores || []).each_with_object({}) do |row, values|
        values[row.subject_id] = {
          score: row.score, full_score: row.full_score,
          converted_score: row.converted_score, converted_full_score: row.converted_full_score,
          subject_rank: row.subject_rank
        }
      end
    end

    def score_values_from_params
      scores = params[:scores]
      return {} unless scores.is_a?(ActionController::Parameters) || scores.is_a?(Hash)

      scores.to_unsafe_h.each_with_object({}) do |(subject_id, values), result|
        next unless values.is_a?(ActionController::Parameters) || values.is_a?(Hash)

        result[subject_id.to_i] = {
          score: values[:score], full_score: values[:full_score], subject_rank: values[:subject_rank]
        }
      end
    end
end
