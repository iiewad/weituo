# 阶段4：超级管理员对历史学期的临时解锁更正通道。
# create＝带原因解锁（默认 2 小时，到期惰性自动重锁）；destroy＝手动重新锁定。
class Admin::SemesterUnlocksController < AdminController
  before_action :require_super_admin!

  def create
    semester = Current.campuse.semesters.find(params[:id])
    reason = unlock_reason_param
    outcome, message = semester.unlock_for_correction!(Current.user, reason)
    redirect_to admin_semesters_path, (outcome == :ok ? { notice: message } : { alert: message })
  end

  def destroy
    semester = Current.campuse.semesters.find(params[:id])
    # 到期后先到来的重锁请求按自动落定口径记审计
    semester.settle_expired_unlock! if semester.unlocked_at.present?
    outcome, message = semester.relock!(actor: Current.user)
    flash_kind = outcome == :ok ? { notice: message } : { alert: message }
    redirect_back(fallback_location: admin_semesters_path, **flash_kind)
  end

  private
    def require_super_admin!
      return true if access.admin?

      redirect_back fallback_location: admin_semesters_path,
        alert: "仅超级管理员可以临时解锁历史学期。"
      false
    end

    # 快捷项与补充说明合成原因；「其他」必须有说明
    def unlock_reason_param
      preset = params[:reason_preset].to_s.strip
      detail = params[:reason].to_s.strip
      return detail if preset.blank? || preset == "其他"
      return "#{preset}：#{detail}" if detail.present?

      preset
    end
end
