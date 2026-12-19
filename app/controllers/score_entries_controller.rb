class ScoreEntriesController < ApplicationController
  allow_unauthenticated_access
  layout "mobile"

  # 多台平板通常共用同一出口 IP，额度要留够
  rate_limit to: 20, within: 3.minutes, only: :unlock,
    with: -> { redirect_to score_entry_path, alert: "尝试次数过多，请稍后再试" }

  before_action :require_score_entry_access, except: %i[show unlock]

  def show
    @campuse = score_entry_campuse
    return render :locked if @campuse.nil?

    @current_exams = current_exams
    return render :closed if @current_exams.empty?

    @name_query = params[:name].to_s.strip
    return if @name_query.blank?

    @students = searchable_students
      .where("students.name LIKE ?", "%#{Student.sanitize_sql_like(@name_query)}%")
      .includes(:grade, :day_school)
      .order(:name, :name_seq, :id)
      .limit(30)
      .to_a
    @records = ExamRecord.where(exam_id: current_exams.map(&:id), student_id: @students.map(&:id))
      .index_by(&:student_id)
  end

  def unlock
    pin = params[:pin].to_s.strip.first(16)
    campuse = Campuse.where.not(score_entry_pin: [ nil, "" ]).find do |row|
      ActiveSupport::SecurityUtils.secure_compare(row.score_entry_pin.to_s, pin)
    end

    if campuse
      session[:score_entry_campuse_id] = campuse.id
      session[:score_entry_pin_digest] = pin_digest(pin)
      redirect_to score_entry_path, notice: "请输入姓名找到自己的成绩单"
    else
      redirect_to score_entry_path, alert: "口令不正确，请向老师确认"
    end
  end

  def student
    require_current_exams! or return
    @student = searchable_students.includes(:grade, :day_school).find(params[:id])
    set_grade_exam! or return
    load_score_form
    @lock_token = @record&.updated_at&.iso8601(6)
    @values = score_values_from_record(@record)
    @total_score = @record&.total_score
    @grade_rank = @record&.grade_rank
  end

  def submit
    require_current_exams! or return
    @student = searchable_students.includes(:grade, :day_school).find(params[:id])
    set_grade_exam! or return

    submission = ExamScoreSubmission.new(
      exam: @exam, student: @student,
      rows: params[:scores],
      total_score: params[:total_score],
      grade_rank: params[:grade_rank],
      lock_token: params[:lock_token]
    )

    if submission.save
      redirect_to score_entry_path, notice: "#{@student.name} 的成绩已保存"
    else
      @errors = submission.errors
      load_score_form
      # 保留旧令牌：确认过冲突提示后要重新打开该学员再提交，避免直接覆盖别人的修改
      @lock_token = params[:lock_token]
      @values = score_values_from_params
      @total_score = params[:total_score]
      @grade_rank = params[:grade_rank]
      render :student, status: :unprocessable_entity
    end
  end

  # 平板交还时清掉口令会话
  def destroy
    session.delete(:score_entry_campuse_id)
    session.delete(:score_entry_pin_digest)
    redirect_to score_entry_path, notice: "已退出成绩收集"
  end

  private
    # 每次请求都重新比对口令摘要：后台改口令或清空口令后，已打开的平板立即失效
    def score_entry_campuse
      return @score_entry_campuse if defined?(@score_entry_campuse)

      @score_entry_campuse = nil
      campuse_id = session[:score_entry_campuse_id]
      digest = session[:score_entry_pin_digest]
      return if campuse_id.blank? || digest.blank?

      campuse = Campuse.find_by(id: campuse_id)
      return if campuse.blank? || campuse.score_entry_pin.blank?

      if ActiveSupport::SecurityUtils.secure_compare(digest, pin_digest(campuse.score_entry_pin))
        @score_entry_campuse = campuse
      end
    end

    def require_score_entry_access
      @campuse = score_entry_campuse
      redirect_to score_entry_path, alert: "口令已失效，请重新输入" if @campuse.nil?
    end

    def require_current_exams!
      return true if current_exams.any?

      redirect_to score_entry_path, alert: "当前没有开放的成绩收集"
      false
    end

    # 当前考试按年级独立，且必须是当前学期的考试；历史 / 下学期 / 未来学期考试即使占用当前指针也不开放
    def current_exams
      @current_exams ||= begin
        current = Semester.effective_current(@campuse.id)
        current ? Exam.current_exams(@campuse.id).where(semester_id: current.id).to_a : []
      end
    end

    # 可搜到的学员 = 各年级当前考试应录名单的并集
    def searchable_students
      @searchable_students ||= Student.where(id: current_exams.flat_map { |exam| exam.cohort.pluck(:id) })
    end

    # 学员属于哪个年级，就进哪个年级的当前考试；考试不属于当前学期时同样视为未开放
    def set_grade_exam!
      exam = Exam.current_for(@campuse.id, @student.grade_id)
      current = Semester.effective_current(@campuse.id)
      @exam = exam if exam && current && exam.semester_id == current.id
      if @exam.nil?
        redirect_to score_entry_path, alert: "本年级当前没有开放的成绩收集"
        return false
      end
      true
    end

    # 满分按考试配置带出且不可改，所以平板只显示这一年级配置过的科目
    def load_score_form
      @record = ExamRecord.includes(:exam_scores).find_by(exam: @exam, student_id: @student.id)
      # 有成绩单时按快照年级取默认满分，学员升年级后不会换成本年级的配置
      @score_grade_id = @record&.grade_id || @student.grade_id
      @subjects = @exam.subjects_for(@score_grade_id)
      @full_scores = @exam.full_score_map
    end

    def pin_digest(pin)
      Digest::SHA256.hexdigest("score_entry:#{pin}")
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
