# 手机端 /m 的公共外壳：统一手机布局，并把鉴权 / 校区 / 学期的失败落点换到手机页面。
# 业务范围（set_current_context、allowed_grade_ids、campuse_semester_klasses）全部复用 AdminController。
module MobileFlow
  extend ActiveSupport::Concern

  included do
    layout "mobile"
  end

  private
    def analytics_channel
      "mobile"
    end

    def request_authentication
      session[:return_to_after_authenticating] = request.url
      redirect_to mobile_login_path
    end

    def require_campuse_access
      return if Current.campuse

      unless bootstrap_mode?
        terminate_session
        redirect_to mobile_login_path, alert: "该账号尚未分配校区，请联系超级管理员"
        return
      end

      # 首版手机端不做建校，引导模式回桌面「学校管理」
      redirect_to admin_schools_path, alert: "系统尚未配置校区，请先在电脑端创建校区"
    end

    def require_semester_context
      return if Current.semester || Current.campuse.nil?
      return if controller_path == "mobile/home"

      redirect_to mobile_root_path, alert: "当前校区还没有学期，请先在电脑端创建学期"
    end
end
