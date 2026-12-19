require "test_helper"

# 阶段 5 P1：意向登记 / 转预留控制器——权限随学员管理、年级限授权年级、Jade 验收文案。
class Admin::StudentIntentionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @campuse = campuses(:campuse_1)
    @student = students(:student_7_1)
    @subject = subjects(:math)
  end

  test "upsert 登记意向并提示续报口径" do
    assert_difference "StudentIntention.count" do
      post upsert_admin_student_intentions_path,
        params: { student_id: @student.id, subject_id: @subject.id, intention: "continue", note: "已口头确认" }
    end

    record = StudentIntention.sole
    assert_equal semesters(:semester_current).id, record.source_semester_id
    assert_equal semesters(:semester_next).id, record.target_semester_id
    assert_equal users(:one).id, record.updated_by_id
    assert_equal "已口头确认", record.note
    assert_redirected_to admin_students_path(anchor: "student-row-#{@student.id}")
    assert_match "下学期意向：续报", flash[:notice]
    assert_match "不续报学员不进入下学期预留名单", flash[:notice]
  end

  test "非法意向值整单拒绝" do
    assert_no_difference "StudentIntention.count" do
      post upsert_admin_student_intentions_path,
        params: { student_id: @student.id, subject_id: @subject.id, intention: "sure" }
    end
    assert_match "续报 / 待定 / 不续报", flash[:alert]
  end

  test "转预留需先升年级，升年级后成功生成待分班预留" do
    post upsert_admin_student_intentions_path,
      params: { student_id: @student.id, subject_id: @subject.id, intention: "continue" }

    assert_no_difference "Reservation.count" do
      post convert_admin_student_intention_path(StudentIntention.sole)
    end
    assert_match "学员当前年级为 七年级，与目标年级 八年级 不一致；如为留级学员，请先确认学员年级，或在目标年级班级页登记预留。", flash[:alert]

    GradePromotion.run!(campuse: @campuse, actor: users(:one))

    assert_difference "Reservation.count" do
      post convert_admin_student_intention_path(StudentIntention.sole)
    end
    assert_match "已生成下学期预留。", flash[:notice]

    reservation = Reservation.sole
    assert_equal semesters(:semester_next).id, reservation.semester_id
    assert_equal grades(:grade_8).id, reservation.grade_id
    assert_nil reservation.semester_klass_id
  end

  test "重复转预留提示已跳过" do
    post upsert_admin_student_intentions_path,
      params: { student_id: @student.id, subject_id: @subject.id, intention: "continue" }
    GradePromotion.run!(campuse: @campuse, actor: users(:one))
    post convert_admin_student_intention_path(StudentIntention.sole)

    assert_no_difference "Reservation.count" do
      post convert_admin_student_intention_path(StudentIntention.sole)
    end
    assert_match "已有同科目预留，已跳过。", flash[:alert]
  end

  test "切换学期后登记与转预留均被拒绝" do
    post upsert_admin_student_intentions_path,
      params: { student_id: @student.id, subject_id: @subject.id, intention: "continue" }
    intention = StudentIntention.sole
    semesters(:semester_next).update!(current: true)

    assert_no_difference "Reservation.count" do
      post convert_admin_student_intention_path(intention)
    end
    assert_match "仅可为当前学期的下学期登记意向或预登记。", flash[:alert]

    assert_no_difference "StudentIntention.where(intention: :discontinue).count" do
      post upsert_admin_student_intentions_path,
        params: { student_id: @student.id, subject_id: subjects(:eng).id, intention: "discontinue" }
    end
    assert_match "仅可为当前学期的下学期登记意向或预登记。", flash[:alert]
  end

  test "预登记：未入班学员生成下学期待分班预留并写 Jade 文案" do
    fresh = students(:student_9_1) # 未在当前学期入班
    assert_difference "Reservation.count" do
      post pre_register_admin_student_intentions_path,
        params: { student_id: fresh.id, subject_id: @subject.id, genre: "CC" }
    end

    assert_redirected_to admin_student_follow_ups_path
    assert_match "该学员当前学期未入班，已登记为下学期预登记（不进入本学期名单与统计）。", flash[:notice]
    reservation = Reservation.sole
    assert_equal semesters(:semester_next).id, reservation.semester_id
    assert_nil reservation.source_semester_klass_id
    assert_equal grades(:grade_9).id, reservation.grade_id
    assert_equal "CC", reservation.genre
  end

  test "预登记：当前学期已入班学员直接提交被拒且不建预留" do
    assert_no_difference "Reservation.count" do
      post pre_register_admin_student_intentions_path,
        params: { student_id: @student.id, subject_id: subjects(:eng).id, genre: "TG" }
    end
    assert_match "该学员当前学期已入班，请通过下学期意向转预留。", flash[:alert]
  end

  test "预登记：非法班型与越权年级被拒绝" do
    assert_no_difference "Reservation.count" do
      post pre_register_admin_student_intentions_path,
        params: { student_id: students(:student_9_1).id, subject_id: @subject.id, genre: "XX" }
    end
    assert_match "请选择目标班型。", flash[:alert]

    director = User.create!(name: "预登记主任", password: "password")
    UserCampuse.create!(user: director, campuse: @campuse, role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ])
    sign_in_as director
    assert_no_difference "Reservation.count" do
      post pre_register_admin_student_intentions_path,
        params: { student_id: students(:student_9_1).id, subject_id: @subject.id, genre: "TG" }
    end
    assert_match "学员或科目不在当前授权范围内", flash[:alert]
  end

  test "切换学期后预登记被拒绝" do
    semesters(:semester_next).update!(current: true)
    assert_no_difference "Reservation.count" do
      post pre_register_admin_student_intentions_path,
        params: { student_id: students(:student_9_1).id, subject_id: @subject.id, genre: "TG" }
    end
    assert_match "仅可为当前学期的下学期登记意向或预登记。", flash[:alert]
  end

  test "年级主任只能给授权年级学员登记意向" do
    director = User.create!(name: "意向主任", password: "password")
    UserCampuse.create!(user: director, campuse: @campuse, role: "grade_director",
      grade_ids: [ grades(:grade_8).id ], genre_ids: [ "TG" ])
    sign_in_as director

    assert_no_difference "StudentIntention.count" do
      post upsert_admin_student_intentions_path,
        params: { student_id: @student.id, subject_id: @subject.id, intention: "continue" }
    end
    assert_match "学员或科目不在当前授权范围内", flash[:alert]
  end

  test "未分配校区的用户无法进入意向操作" do
    outsider = User.create!(name: "无校区用户", password: "password")
    sign_in_as outsider

    post upsert_admin_student_intentions_path,
      params: { student_id: @student.id, subject_id: @subject.id, intention: "continue" }
    assert_redirected_to new_session_path
    assert_match "该账号尚未分配校区", flash[:alert]
    assert_equal 0, StudentIntention.count
  end
end
