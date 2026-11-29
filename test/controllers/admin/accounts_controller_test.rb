require "test_helper"

class Admin::AccountsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:two) }

  test "edit renders the password form without authorization fields" do
    get edit_admin_account_path

    assert_response :success
    assert_select "input[name='user[current_password]']"
    assert_select "input[name='user[password]']"
    assert_select "input[name='user[password_confirmation]']"
    assert_select "input[name*='grade_ids']", count: 0
    assert_select "select[name*='role']", count: 0
  end

  test "update changes the signed-in user's password" do
    put admin_account_path, params: { user: {
      current_password: "password", password: "newpassword", password_confirmation: "newpassword"
    } }

    assert_redirected_to edit_admin_account_path
    assert_match "密码修改成功", flash[:notice]
    assert users(:two).reload.authenticate("newpassword")
  end

  test "update rejects a wrong current password" do
    put admin_account_path, params: { user: {
      current_password: "wrong", password: "newpassword", password_confirmation: "newpassword"
    } }

    assert_response :unprocessable_entity
    assert_match "当前密码不正确", response.body
    assert users(:two).reload.authenticate("password")
  end

  test "update rejects a mismatched confirmation" do
    put admin_account_path, params: { user: {
      current_password: "password", password: "newpassword", password_confirmation: "different"
    } }

    assert_response :unprocessable_entity
    assert_match "两次输入的新密码不一致", response.body
    assert users(:two).reload.authenticate("password")
  end

  test "update rejects a blank new password" do
    put admin_account_path, params: { user: {
      current_password: "password", password: "", password_confirmation: ""
    } }

    assert_response :unprocessable_entity
    assert_match "新密码不能为空", response.body
    assert users(:two).reload.authenticate("password")
  end

  test "update ignores submitted campus grades and role" do
    user_campuse = user_campuses(:uc_2)

    put admin_account_path, params: { user: {
      current_password: "password", password: "newpassword", password_confirmation: "newpassword",
      user_campuses_attributes: { "0" => { id: user_campuse.id, role: "admin", grade_ids: [ grades(:grade_7).id ] } }
    } }

    assert_redirected_to edit_admin_account_path
    assert_equal "manager", user_campuse.reload.role
    assert_equal [ 8, 9 ], user_campuse.grade_ids.map(&:to_i)
  end
end
