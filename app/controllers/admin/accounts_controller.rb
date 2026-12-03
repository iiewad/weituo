class Admin::AccountsController < AdminController
  before_action :load_mcp_tokens, only: %i[ edit update ]

  # 自助修改密码：只接受密码相关字段；分管年级与权限只能在「用户管理」由超级管理员维护。
  def edit
  end

  def update
    user = Current.user
    current_password = params.dig(:user, :current_password).to_s
    new_password = params.dig(:user, :password).to_s
    confirmation = params.dig(:user, :password_confirmation).to_s

    unless user.authenticate(current_password)
      user.errors.add(:base, "当前密码不正确")
      return render :edit, status: :unprocessable_entity
    end

    if new_password.blank?
      user.errors.add(:base, "新密码不能为空")
      return render :edit, status: :unprocessable_entity
    end

    if new_password != confirmation
      user.errors.add(:base, "两次输入的新密码不一致")
      return render :edit, status: :unprocessable_entity
    end

    if user.update(password: new_password)
      redirect_to edit_admin_account_path, notice: "密码修改成功"
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private
    def load_mcp_tokens
      @mcp_tokens = Current.user.mcp_tokens.includes(:campuse).order(created_at: :desc)
    end
end
