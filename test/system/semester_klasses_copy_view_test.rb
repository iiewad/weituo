require "application_system_test_case"

# 复制视图「批量复制」：勾选 → modal 选学员范围 → 本页右侧 drawer 预览 → drawer 内执行，全程不跳页
class SemesterKlassesCopyViewTest < ApplicationSystemTestCase
  test "batch copy modal previews and executes inside the page drawer" do
    sign_in(name: "user1")
    sk = semester_klasses(:sk_math_2)
    reset_copy_data(sk)
    begin
      KlassStudent.create!(semester_klass: sk, student: students(:student_7_2), status: "in")
      Reservation.create!(student: students(:student_7_1), semester: semesters(:semester_next),
        subject: subjects(:math), grade: grades(:grade_7), genre: "TG", paid: true,
        source_semester: semesters(:semester_current), source_semester_klass: sk)

      visit admin_semester_klasses_path(edit: "copy")
      first("input[name='source_klass_ids[]']:not([disabled])").click
      click_button "批量复制"
      assert_selector "#batch_copy_modal[open]"

      click_button "下一步：复制预览"
      assert_selector "turbo-frame#copy_preview_frame", text: "复制预览"
      assert_selector "turbo-frame#copy_preview_frame .badge", text: "新建班 1"
      assert page.evaluate_script("document.getElementById('klass_copy_preview').checked"), "预览后 drawer 应自动展开"
      assert_current_path admin_semester_klasses_path(edit: "copy")

      click_button "确认执行批量复制"
      assert_selector "turbo-frame#copy_preview_frame", text: "批量复制结果"
      assert_selector "turbo-frame#copy_preview_frame", text: "入班合计 1"
      assert_current_path admin_semester_klasses_path(edit: "copy")

      # 执行后刷新：该行转为「已复制」，勾选框关闭，不再提供重复复制
      click_button "完成"
      visit admin_semester_klasses_path(edit: "copy")
      assert_selector "tr#copy_row_#{sk.id} a", text: "已复制"
      assert_selector "input#copy_pick_#{sk.id}:disabled"
    ensure
      reset_copy_data(sk)
    end
  end

  private

  # 系统测试不套事务：先清掉历史残留（含本用例上次运行的产物），再让 fixture 基线生效
  # 下一学期的 fixture 班固定为 sk_math_n1(id 6) / sk_math_n2(id 7)，其余同维度班都是本用例复制出来的
  def reset_copy_data(sk)
    KlassStudent.unscoped.where(semester_klass_id: sk.id).where.not(student_id: 1).delete_all
    Reservation.unscoped.where(source_semester_klass_id: sk.id).delete_all
    SemesterKlass.unscoped
      .where(semester_id: semesters(:semester_next).id, campuse_id: 1, grade_id: 7, subject_id: 1, genre: "TG")
      .where.not(id: [ 6, 7 ]).each(&:destroy)
  end
end
