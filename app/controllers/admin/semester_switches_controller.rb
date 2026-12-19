# 当前学期切换入口（阶段 2）：结学期检查确认页 → 切换；回退通道仅超级管理员、仅退一步、必填原因。
class Admin::SemesterSwitchesController < AdminController
  before_action -> { require_capability!(:manage_semesters) }

  def new
    @campuse = Current.campuse
    @target = @campuse.semesters.find_by(id: params[:semester_id])
    @report = SemesterSwitchService.check(@campuse, @target)
  end

  def create
    campuse = Current.campuse
    target = campuse.semesters.find_by(id: params[:semester_id])
    acknowledged = Array(params[:acknowledged]).map(&:to_s)
    report = SemesterSwitchService.check(campuse, target, acknowledged:)

    kind, result = SemesterSwitchService.switch!(campuse:, target:, actor: Current.user, report:)
    if kind == :ok
      redirect_to admin_semesters_path,
        notice: "已切换到「#{result.target.name}」：「#{result.old.name}」已锁定为历史学期，" \
                "其 #{result.closed_exam_pointers} 个当前考试设置已自动关闭" \
                "#{result.carryover_pending.positive? ? "；#{result.carryover_pending} 条待分班预留已进入「当前学期待处理」" : ""}。"
    else
      redirect_to admin_semester_switch_path(semester_id: params[:semester_id]),
        alert: result.blockers.map(&:label).first || "切换未完成，请重新检查"
    end
  end

  def rollback_new
    require_super_admin_for_rollback or return
    @campuse = Current.campuse
    @info = SemesterSwitchService.rollback_check(@campuse)
  end

  def rollback
    require_super_admin_for_rollback or return

    campuse = Current.campuse
    info = SemesterSwitchService.rollback_check(campuse)
    if info[:previous].nil?
      redirect_to admin_semesters_path, alert: "当前学期已是该校区最早的学期，无法退回"
      return
    end

    reason = params[:reason].to_s.strip
    if reason.blank?
      redirect_to admin_semester_switch_rollback_path, alert: "退回当前学期必须填写原因"
      return
    end

    has_data = info[:data_counts].values.any? { |count| count.to_i.positive? }
    if has_data && !%w[1 true on].include?(params[:confirm_data].to_s)
      redirect_to admin_semester_switch_rollback_path, alert: "被退回学期已有业务数据，请勾选确认后再退回"
      return
    end

    kind, summary = SemesterSwitchService.rollback!(campuse:, actor: Current.user, reason:)
    if kind == :ok
      redirect_to admin_semesters_path,
        notice: "已退回当前学期「#{summary.target.name}」；「#{summary.old.name}」及其数据已保留，作为下学期重新准备；" \
                "原当前学期的年级当前考试需在「成绩管理」重新设置（回退不自动恢复）"
    else
      redirect_to admin_semesters_path, alert: "退回失败：目标学期无效，请刷新后重试"
    end
  end

  private
    def require_super_admin_for_rollback
      return true if access.admin?

      redirect_to admin_semesters_path, alert: "只有超级管理员可以退回当前学期"
      false
    end
end
