# 每场考试的「年级 × 科目 → 默认满分」配置：平板与后台修正都按它带出满分。
# 管理员看到考试覆盖的全部年级；年级主任只看自己授权年级（也只改这些行）。
class Admin::ExamFullScoresController < AdminController
  before_action :load_exam
  before_action :authorize_exam_management!

  def show
    load_matrix
    @full_scores = @exam.full_score_map
    @converted_full_scores = @exam.exam_full_scores.where.not(converted_full_score: nil)
      .pluck(:grade_id, :subject_id, :converted_full_score)
      .each_with_object({}) { |(grade_id, subject_id, full_score), map| map[[ grade_id, subject_id ]] = full_score }
    @ranked_keys = @exam.exam_full_scores.where(ranked: true).pluck(:grade_id, :subject_id).to_set
  end

  # 只重建当前账号可见年级的配置，其他年级的配置保持不动
  def update
    load_matrix

    rows = params[:full_scores]
    rows = {} unless rows.is_a?(ActionController::Parameters)
    converted_rows = params[:converted_full_scores]
    converted_rows = {} unless converted_rows.is_a?(ActionController::Parameters)
    ranked_rows = params[:ranked]
    ranked_rows = {} unless ranked_rows.is_a?(ActionController::Parameters)
    grade_ids = @grades.map(&:id)

    ExamFullScore.transaction do
      @exam.exam_full_scores.where(grade_id: grade_ids).delete_all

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
      @exam = Current.campuse.exams.find(params[:exam_id])
    end

    # 与考试管理同口径：管理员全部，年级主任只能管覆盖了自己授权年级的考试
    def authorize_exam_management!
      return if access.can_manage_exam?(@exam)

      redirect_to admin_exams_path, alert: "无权限管理该考试"
    end

    def load_matrix
      ids = if grade_director?
        @exam.covered_grade_ids & access.allowed_grade_ids
      else
        @exam.covered_grade_ids
      end
      @grades = Current.campuse.grades.where(id: ids).order(:level, :name)
      @subjects = Current.campuse.subjects.order(:code, :name)
    end
end
