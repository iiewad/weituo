require "test_helper"

# 阶段 5 P1：在班学员管理列表意向列 / 筛选计数 + 学员详情「下学期意向」区块。
class Admin::StudentsIntentionUiTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @campuse = campuses(:campuse_1)
    @student = students(:student_7_1)
  end

  test "列表展示意向徽章、计数与筛选" do
    # student_8_1 也进入当前学期在班名单，但不登记意向——用于验证按学员行过滤
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_3), student: students(:student_8_1), status: "in")
    create_intention(subject: subjects(:math), intention: "continue")
    create_intention(subject: subjects(:eng), intention: "discontinue", note: "转去别的科目")

    get admin_students_path
    assert_response :success
    body = response.body.gsub(/\s+/, " ")
    assert_match "下学期意向筛选", body
    assert_match "数学·续报", body
    assert_match "英语·不续报", body
    assert_match "已转预留 0", body
    assert_match "续报 1", body
    assert_match "不续报 1", body
    assert_includes body, "student-row-#{students(:student_8_1).id}"
    assert_includes body, "未登记"

    get admin_students_path(renew_intention: "discontinue")
    assert_response :success
    assert_includes response.body, "student-row-#{@student.id}"
    assert_not_includes response.body, "student-row-#{students(:student_8_1).id}"

    get admin_students_path(renew_intention: "continue", renew_subject_id: subjects(:eng).id)
    assert_response :success
    # 意向=续报 且科目=英语：无任何意向记录命中
    assert_not_includes response.body, "student-row-#{@student.id}"
    assert_includes response.body, "暂无符合条件的学员"
  end

  test "转预留后列表标记已转预留且不再计数为零" do
    record = create_intention(subject: subjects(:math), intention: "continue")
    GradePromotion.run!(campuse: @campuse, actor: users(:one))
    StudentIntentionService.convert(record, actor: users(:one))

    get admin_students_path
    assert_response :success
    body = response.body.gsub(/\s+/, " ")
    assert_match "已转预留 1", body
    assert_match(/数学·续报\s*✓/, body)
  end

  test "详情抽屉展示下学期意向与转预留入口" do
    create_intention(subject: subjects(:math), intention: "continue")

    get drawer_admin_student_path(@student)
    assert_response :success
    body = response.body.gsub(/\s+/, " ")
    assert_match "下学期意向 · current next", body
    assert_match "下学期意向：续报/待定/不续报。不续报学员不进入下学期预留名单。", body
    assert_match "数学", body
    assert_select "form[action=?]", upsert_admin_student_intentions_path do
      assert_select "select[name=intention] option[selected][value=?]", "continue"
    end
    assert_select "form[action=?]", convert_admin_student_intention_path(StudentIntention.sole) do
      assert_select "button", text: "转预留"
    end
  end

  test "已有预留的科目显示已转预留不再给转预留按钮" do
    record = create_intention(subject: subjects(:math), intention: "continue")
    GradePromotion.run!(campuse: @campuse, actor: users(:one))
    StudentIntentionService.convert(record, actor: users(:one))

    get drawer_admin_student_path(@student)
    assert_response :success
    assert_match "已转预留", response.body
    assert_select "form[action=?]", convert_admin_student_intention_path(StudentIntention.sole), count: 0
  end

  test "没有下学期时不渲染意向区块与筛选" do
    semesters(:semester_current).update!(seq: 9) # 当前学期变成最后一个学期

    get admin_students_path
    assert_response :success
    assert_no_match "下学期意向筛选", response.body

    get drawer_admin_student_path(@student)
    assert_response :success
    assert_no_match "student-section-intentions", response.body
  end

  test "未入班学员抽屉展示下学期预登记，在班学员不展示" do
    get drawer_admin_student_path(students(:student_9_1), from: "follow_up")
    assert_response :success
    body = response.body.gsub(/\s+/, " ")
    assert_match "下学期预登记 · current next", body
    assert_match "不进入本学期名单与统计", body
    assert_select "form[action=?]", pre_register_admin_student_intentions_path, count: 2 # 数学 / 英语各一行
    assert_select "form[action=?]", pre_register_admin_student_intentions_path do
      assert_select "input[type=submit][value=?]", "预登记"
    end

    get drawer_admin_student_path(@student)
    assert_response :success
    assert_no_match "student-section-pre-register", response.body
  end

  test "预登记后抽屉显示已预登记且不再给按钮" do
    fresh = students(:student_9_1)
    post pre_register_admin_student_intentions_path,
      params: { student_id: fresh.id, subject_id: subjects(:math).id, genre: "TG" }
    assert_match "已登记为下学期预登记", flash[:notice]

    get drawer_admin_student_path(fresh, from: "follow_up")
    assert_response :success
    body = response.body.gsub(/\s+/, " ")
    assert_match "已预登记", body
    assert_match "英语", body # 未预登记的科目仍可登记
  end

  test "未入班跟进页行内提供预登记下学期入口，无下学期时隐藏" do
    get admin_student_follow_ups_path
    assert_response :success
    assert_match "预登记下学期", response.body

    semesters(:semester_current).update!(seq: 9) # 没有紧邻下学期
    get admin_student_follow_ups_path
    assert_response :success
    assert_no_match "预登记下学期", response.body
  end

  private
    def create_intention(subject:, intention:, note: nil)
      StudentIntention.create!(student: @student, campuse: @campuse,
        source_semester: semesters(:semester_current), target_semester: semesters(:semester_next),
        subject: subject, intention: intention, note: note, updated_by: users(:one))
    end
end
