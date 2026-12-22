require "application_system_test_case"

class BatchEditTest < ApplicationSystemTestCase
  # Turbo 回显后会按焦点元素的 id 找回焦点：整表控件 id 重复时会被第一行的同名控件抢走，
  # 浏览器随之把该行滚进视口，用户看到的是「改一格就跳回表头」
  # 用可编辑的上课日格验证：Turbo 回显后焦点仍留在原格
  test "逐格保存后焦点留在原格" do
    sign_in
    sk = semester_klasses(:sk_math_3)
    cell_id = "klass_#{sk.id}_day_type"

    visit admin_semester_klasses_path(edit: 1)
    assert_selector "select##{cell_id}:not([disabled])"

    page.execute_script(<<~JS)
      const el = document.getElementById("#{cell_id}");
      el.focus();
      el.value = "sunday";
      el.dispatchEvent(new Event("change", { bubbles: true }));
    JS

    assert_selector ".toast", text: "已更新"
    assert_equal cell_id, page.evaluate_script("document.activeElement.id")
    assert_equal "sunday", sk.reload.day_type
  end
end
