require "test_helper"

class Admin::McpTokensControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:two) }

  test "account page lists the MCP token section" do
    get edit_admin_account_path

    assert_response :success
    assert_select "h2", text: "MCP 访问令牌"
    assert_select "form[action='#{admin_mcp_tokens_path}']"
  end

  test "creates a token for the current campus and shows the plaintext once" do
    assert_difference -> { McpToken.count }, 1 do
      post admin_mcp_tokens_path, params: { mcp_token: { name: "我的 Claude" } }
    end

    assert_redirected_to edit_admin_account_path
    raw = flash[:mcp_token_plain]
    assert raw.start_with?(McpToken::TOKEN_PREFIX)
    assert_match "只显示一次", flash[:notice]
    assert_equal McpToken.authenticate(raw).id, McpToken.last.id
    assert_equal campuses(:campuse_1), McpToken.last.campuse
    assert_equal users(:two), McpToken.last.user
  end

  test "revokes only the current user's token" do
    token, = McpToken.issue!(user: users(:two), campuse: campuses(:campuse_1), name: "旧令牌")

    delete admin_mcp_token_path(token)

    assert_redirected_to edit_admin_account_path
    assert token.reload.revoked_at.present?
  end

  test "cannot revoke another user's token" do
    token, = McpToken.issue!(user: users(:one), campuse: campuses(:campuse_1), name: "别人的令牌")

    delete admin_mcp_token_path(token)

    assert_redirected_to edit_admin_account_path
    assert_nil token.reload.revoked_at
  end
end
