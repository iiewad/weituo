require "test_helper"

# 阶段 5：升年级批次页——预览 + 留级勾选 + 确认执行 + 学年幂等只读 + 权限（admin/manager）。
class Admin::GradePromotionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @campuse = campuses(:campuse_1)
  end

  test "预览页展示年级映射与批次口径句子" do
    get admin_grade_promotion_path
    assert_response :success

    assert_match "七年级", response.body
    assert_match "→ 八年级", response.body
    assert_match "不动（最高年级/无映射）", response.body
    assert_match "执行后", response.body
    assert_match(/升入高一年级/, response.body)
    assert_match "本操作写审计，本学年不可重复执行", response.body
    assert_select "input[type=checkbox][name='held_student_ids[]']", count: 20
  end

  test "勾选留级后预览人数更新且选中态保留" do
    held = students(:student_7_2)
    Reservation.create!(student: students(:student_7_1), semester: semesters(:semester_next),
      subject: subjects(:math), grade: grades(:grade_8), genre: "TG")

    get admin_grade_promotion_path, params: { held_student_ids: [ held.id ] }
    assert_response :success

    body = response.body.gsub(/\s+/, " ")
    assert_match "执行后 19 名学员升入高一年级", body
    assert_match "已选 1 名本次留级", body
    assert_match "影响下学期 1 条预留/预分班", body

    doc = Nokogiri::HTML(response.body)
    assert doc.at_css("input[type=checkbox][value='#{held.id}']")["checked"].present?
    assert_nil doc.at_css("input[type=checkbox][value='#{students(:student_7_1).id}']")["checked"]
  end

  test "确认执行写批次与审计并提示完成，留级学员保持原年级" do
    held = students(:student_7_2)
    assert_difference [ "GradePromotion.count", -> { SemesterAuditLog.where(event: "grade_promotion").count } ] do
      post execute_admin_grade_promotion_path, params: { held_student_ids: [ held.id ] }
    end

    assert_redirected_to admin_grade_promotion_path
    assert_match "已完成本学年升年级（19 人）；个别调整请编辑学员年级。", flash[:notice]
    batch = GradePromotion.for_campuse(@campuse)
    assert_equal 19, batch.promoted_count
    assert_equal 1, batch.held_count
    assert_equal grades(:grade_8), students(:student_7_1).reload.grade
    assert_equal grades(:grade_7), held.reload.grade
  end

  test "同一学年重复执行被幂等拒绝" do
    post execute_admin_grade_promotion_path, params: {}

    assert_no_difference [ "GradePromotion.count", -> { SemesterAuditLog.where(event: "grade_promotion").count } ] do
      post execute_admin_grade_promotion_path, params: { held_student_ids: [ students(:student_8_1).id ] }
    end
    assert_match "同一学年不可重复执行", flash[:alert]
    assert_equal grades(:grade_9), students(:student_8_1).reload.grade # 首次执行已升级
  end

  test "已执行学年页面转为只读摘要并链接审计" do
    GradePromotion.run!(campuse: @campuse, actor: users(:one))

    get admin_grade_promotion_path
    assert_response :success
    assert_match "已完成本学年升年级（20 人）", response.body
    assert_match "查看审计", response.body
    assert_no_match "确认执行升年级", response.body
    assert_no_match "按勾选更新预览", response.body
  end

  test "manager 可执行批次，年级主任无权限" do
    sign_in_as users(:two)
    get admin_grade_promotion_path
    assert_response :success
    post execute_admin_grade_promotion_path, params: {}
    assert_match "已完成本学年升年级", flash[:notice]

    director = User.create!(name: "升年级主任", password: "password")
    UserCampuse.create!(user: director, campuse: @campuse, role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ])
    sign_in_as director

    get admin_grade_promotion_path
    assert_redirected_to root_path
    assert_match "无权限执行此操作", flash[:alert]
    assert_no_difference "GradePromotion.count" do
      post execute_admin_grade_promotion_path, params: {}
    end
    assert_equal 1, GradePromotion.count
  end
end
