class SessionsController < ApplicationController
  allow_unauthenticated_access only: %i[ new create ]
  rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to new_session_path, alert: "Try again later." }

  def new
  end

  def create
    if user = User.active.authenticate_by(params.permit(:name, :password))
      start_new_session_for user
      ahoy.authenticate(user)
      ahoy.track "登录"
      redirect_to after_authentication_url
    else
      redirect_to new_session_path, alert: "登录失败，请检查用户名或密码。"
    end
  end

  def destroy
    ahoy.track "退出登录"
    terminate_session
    redirect_to new_session_path, status: :see_other
  end
end
