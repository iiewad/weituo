class Mobile::ContextsController < MobileController
  # 手机端只切换校区；学期统一取学期管理里的「当前学期」，下一次请求由 set_current_context 重新装载
  def update
    campuse = Current.user.campuses.find_by(id: params[:campuse_id])

    if campuse.nil?
      redirect_to mobile_root_path, alert: "校区不存在或未授权"
      return
    end

    session[:current_campuse_id] = campuse.id
    redirect_to mobile_root_path, notice: "已切换到 #{campuse.name}"
  end
end
