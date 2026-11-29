class Mobile::SessionsController < SessionsController
  layout "mobile"

  private
    # 登录失败、限流、退出都回手机登录页，而不是桌面登录页
    def new_session_path(*)
      mobile_login_path
    end

    # 从 /m 页面被拦下时回到原地址，否则进手机工作台
    def after_authentication_url
      target = session.delete(:return_to_after_authenticating).to_s
      path = begin
        URI.parse(target).path.to_s
      rescue URI::InvalidURIError
        ""
      end

      path.start_with?("/m") ? target : mobile_root_path
    end
end
