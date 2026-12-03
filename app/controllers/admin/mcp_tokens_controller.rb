class Admin::McpTokensController < AdminController
  def create
    if Current.campuse.nil?
      redirect_to edit_admin_account_path, alert: "请先选择校区"
      return
    end

    _, raw = McpToken.issue!(
      user: Current.user,
      campuse: Current.campuse,
      name: params.dig(:mcp_token, :name)
    )
    redirect_to edit_admin_account_path,
      notice: "访问令牌已创建，请立即复制保存（只显示一次）",
      flash: { mcp_token_plain: raw }
  rescue ActiveRecord::RecordInvalid => e
    redirect_to edit_admin_account_path, alert: e.record.errors.full_messages.to_sentence
  end

  def destroy
    token = Current.user.mcp_tokens.find_by(id: params[:id])
    if token
      token.revoke!
      redirect_to edit_admin_account_path, notice: "已吊销访问令牌"
    else
      redirect_to edit_admin_account_path, alert: "令牌不存在"
    end
  end
end
