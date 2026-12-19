# 阶段 5：年度升年级批次页（admin/manager）。7 月 1 日起可执行，预览 + 确认执行 + 审计 + 学年幂等。
class Admin::GradePromotionsController < AdminController
  before_action -> { require_capability!(:manage_semesters) }

  def show
    @campuse = Current.campuse
    @year_start = GradePromotion.academic_year_start
    @year_label = GradePromotion.year_label(@year_start)
    @batch = GradePromotion.for_campuse(@campuse)

    if @batch&.executed?
      @preview = nil
    else
      @held_ids = Array(params[:held_student_ids]).map(&:to_i).reject(&:zero?)
      @preview = GradePromotion.preview(@campuse, held_ids: @held_ids)
    end
  end

  def execute
    @campuse = Current.campuse
    @year_start = GradePromotion.academic_year_start
    @year_label = GradePromotion.year_label(@year_start)
    held_ids = Array(params[:held_student_ids]).map(&:to_i).reject(&:zero?)

    existing = GradePromotion.for_campuse(@campuse)
    if existing&.executed?
      redirect_to admin_grade_promotion_path,
        alert: "本学年升年级已执行（#{@year_label} #{existing.promoted_count} 人），同一学年不可重复执行；个别调整请编辑学员年级。" and return
    end

    batch = GradePromotion.run!(campuse: @campuse, actor: Current.user, held_ids: held_ids)
    redirect_to admin_grade_promotion_path,
      notice: "已完成本学年升年级（#{batch.promoted_count} 人）；个别调整请编辑学员年级。"
  end
end
