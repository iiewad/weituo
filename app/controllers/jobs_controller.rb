# 后台任务面板（Mission Control Jobs）的基类控制器：引擎内部控制器都继承它，
# 因此这里统一复用应用登录，并限制只有超级管理员能查看、重试或丢弃后台任务。
class JobsController < ApplicationController
  before_action :require_super_admin

  private
    # 引擎路由里的 root_path 指向任务面板自身，这里回到主应用首页避免循环跳转
    def require_super_admin
      return if Current.user&.super_admin?

      redirect_to main_app.root_path, alert: "无权限访问该页面"
    end
end
