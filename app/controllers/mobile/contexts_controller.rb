class Mobile::ContextsController < MobileController
  # 手机端的校区 / 学期切换：只改会话，下一次请求由 set_current_context 重新装载
  def update
    campuse = Current.user.campuses.find_by(id: params[:campuse_id])
    semester = campuse&.semesters&.find_by(id: params[:semester_id])

    if campuse.nil?
      redirect_to mobile_root_path, alert: "校区不存在或未授权"
      return
    end

    session[:current_campuse_id] = campuse.id
    session.delete(:current_semester_id)
    session[:current_semester_id] = semester.id if semester

    target = semester ? "#{campuse.name} · #{semester.name}" : campuse.name
    redirect_to mobile_root_path, notice: "已切换到 #{target}"
  end
end
