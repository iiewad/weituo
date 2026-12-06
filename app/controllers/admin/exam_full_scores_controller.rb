# 每场考试的「年级 × 科目 → 默认满分」配置：平板与后台修正都按它带出满分。
class Admin::ExamFullScoresController < AdminController
  before_action -> { require_capability!(:manage_exams, message: "只有超级管理员可以配置默认满分") }

  def show
    load_exam
    load_matrix
    @full_scores = @exam.full_score_map
    @converted_full_scores = @exam.exam_full_scores.where.not(converted_full_score: nil)
      .pluck(:grade_id, :subject_id, :converted_full_score)
      .each_with_object({}) { |(grade_id, subject_id, full_score), map| map[[ grade_id, subject_id ]] = full_score }
    @ranked_keys = @exam.exam_full_scores.where(ranked: true).pluck(:grade_id, :subject_id).to_set
  end

  # 整页提交：留空的格子等于删掉该年级这一科（平板不再出现该科）
  def update
    load_exam
    load_matrix

    rows = params[:full_scores]
    rows = {} unless rows.is_a?(ActionController::Parameters)
    converted_rows = params[:converted_full_scores]
    converted_rows = {} unless converted_rows.is_a?(ActionController::Parameters)
    ranked_rows = params[:ranked]
    ranked_rows = {} unless ranked_rows.is_a?(ActionController::Parameters)

    ExamFullScore.transaction do
      @exam.exam_full_scores.delete_all

      rows.each do |grade_id, subject_values|
        next unless subject_values.is_a?(ActionController::Parameters)
        next unless @grades.any? { |grade| grade.id == grade_id.to_i }

        subject_values.each do |subject_id, raw_full_score|
          full_score = raw_full_score.to_s.strip
          next if full_score.blank?
          next unless @subjects.any? { |subject| subject.id == subject_id.to_i }

          @exam.exam_full_scores.create!(
            grade_id: grade_id, subject_id: subject_id, full_score: full_score,
            converted_full_score: converted_rows.dig(grade_id, subject_id).to_s.strip.presence,
            ranked: ranked_rows.dig(grade_id, subject_id).to_s == "1"
          )
        end
      end
    end

    # 勾选状态变了要重算 / 清理已有成绩的单科排名，放后台避免保存时卡住
    ExamScoreRankJob.perform_later(@exam.id)

    redirect_to admin_exam_full_scores_path(@exam), notice: "默认满分已保存"
  rescue ActiveRecord::RecordInvalid => e
    redirect_to admin_exam_full_scores_path(@exam),
      alert: "默认满分保存失败，#{e.record.errors.full_messages.join("；")}"
  end

  private
    def load_exam
      @exam = Current.campuse.exams.includes(:semester).find(params[:exam_id])
    end

    def load_matrix
      @grades = Current.campuse.grades.order(:level, :name)
      @subjects = Current.campuse.subjects.order(:code, :name)
    end
end
