require "test_helper"

class McpTokenTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @campuse = campuses(:campuse_1)
  end

  test "issues a token that authenticates and never stores the plaintext" do
    token, raw = McpToken.issue!(user: @user, campuse: @campuse, name: "Claude")

    assert raw.start_with?(McpToken::TOKEN_PREFIX)
    assert_equal McpToken.digest(raw), token.token_digest
    assert_not_equal raw, token.token_digest
    assert_equal token, McpToken.authenticate(raw)
  end

  test "rejects unknown, revoked and expired tokens" do
    token, raw = McpToken.issue!(user: @user, campuse: @campuse, name: "Claude")

    assert_nil McpToken.authenticate("wtmcp_wrong")
    assert_nil McpToken.authenticate(nil)

    token.revoke!
    assert_nil McpToken.authenticate(raw)
  end

  test "expired tokens cannot authenticate" do
    token, raw = McpToken.issue!(user: @user, campuse: @campuse, name: "Claude", expires_at: 1.day.ago)

    assert_nil McpToken.authenticate(raw)
  end

  test "removing the campus grant invalidates the token" do
    _, raw = McpToken.issue!(user: @user, campuse: @campuse, name: "Claude")
    user_campuses(:uc_1).destroy!

    assert_nil McpToken.authenticate(raw)
  end

  test "archived users cannot authenticate" do
    token, raw = McpToken.issue!(user: @user, campuse: @campuse, name: "Claude")
    @user.update!(archived_at: Time.current)

    assert_nil McpToken.authenticate(raw)
    assert_not token.reload.usable?
  end
end
