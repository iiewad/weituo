class SessionsController < ApplicationController
  allow_unauthenticated_access only: %i[ new create captcha ]
  rate_limit to: 10, within: 3.minutes, only: :create, name: "login",
    with: -> { redirect_to new_session_path, alert: "Try again later." }
  rate_limit to: 30, within: 1.minute, only: :captcha, name: "captcha",
    with: -> { head :too_many_requests }

  def new
    @captcha_required = login_captcha_required?(session[:login_captcha_name])
  end

  def create
    permitted = params.permit(:name, :password, :captcha)
    name = permitted[:name].to_s

    if login_captcha_required?(name)
      session[:login_captcha_name] = LoginAttempts.normalize_name(name)
      unless Captcha.verify(session.delete(:login_captcha_token), permitted[:captcha])
        return redirect_to new_session_path, alert: "验证码错误或已过期，请重新输入。"
      end
    end

    if user = User.active.authenticate_by(permitted.slice(:name, :password))
      LoginAttempts.clear(ip: request.remote_ip, name: name)
      clear_login_captcha
      start_new_session_for user
      ahoy.authenticate(user)
      ahoy.track "登录"
      redirect_to after_authentication_url
    else
      LoginAttempts.record_failure(ip: request.remote_ip, name: name)
      session[:login_captcha_name] = LoginAttempts.normalize_name(name) if name.present?
      redirect_to new_session_path, alert: "登录失败，请检查用户名或密码。"
    end
  end

  def captcha
    code = Captcha.generate_code
    png = Captcha.render(code)
    Captcha.discard(session[:login_captcha_token])
    session[:login_captcha_token] = Captcha.store(code)

    response.headers["Cache-Control"] = "no-store"
    send_data png, type: "image/png", disposition: "inline"
  end

  def destroy
    ahoy.track "退出登录"
    terminate_session
    redirect_to new_session_path, status: :see_other
  end

  private
    def login_captcha_required?(name)
      LoginAttempts.require_captcha?(ip: request.remote_ip, name: name)
    end

    def clear_login_captcha
      Captcha.discard(session.delete(:login_captcha_token))
      session.delete(:login_captcha_name)
    end
end
