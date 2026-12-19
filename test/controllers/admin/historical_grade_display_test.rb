require "test_helper"

# 阶段 5 历史年级口径抽查：历史页年级取班级/成绩单/预留快照，修改学员当前年级后不漂移。
class Admin::HistoricalGradeDisplayTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @historical = semesters(:semester_previous)
  end

  test "历史成绩修正页头部年级取成绩单快照" do
    exam = exams(:exam_previous)
    student = klass_students(:ks_1).student
    ExamRecord.create!(exam: exam, student: student, grade: grades(:grade_7), total_score: 150)
    @historical.unlock_for_correction!(users(:one), "口径抽查")

    student.update_columns(grade_id: grades(:grade_9).id) # 学员当前年级已漂移

    get edit_admin_exam_score_path(exam, student)
    assert_response :success
    assert_match "七年级", response.body
    assert_no_match(/九年级/, response.body)
  end

  test "无成绩单时修正页回落到学员当前年级" do
    student = Student.create!(name: "口径学员", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_2), student: student, status: "in")
    student.update_columns(grade_id: grades(:grade_8).id)

    get edit_admin_exam_score_path(exams(:exam_current), student)
    assert_response :success
    assert_match "八年级", response.body
  end

  test "历史班级页按班级年级快照展示，不随学员当前年级漂移" do
    sk = semester_klasses(:sk_math_1)
    assert_equal grades(:grade_7), sk.grade
    KlassStudent.where(semester_klass_id: sk.id).joins(:student)
      .update_all("students.grade_id = #{grades(:grade_9).id}")

    get admin_semester_klass_path(sk)
    assert_response :success
    assert_match "七年级", response.body
    assert_no_match(/九年级/, response.body)
  end

  test "统计报表排除名单按排除学期的班级年级展示" do
    student = klass_students(:ks_1).student
    StudentExclusion.create!(campuse: campuses(:campuse_1), semester: @historical,
      student:, requested_by: users(:one), reviewed_by: users(:one),
      reviewed_at: 1.day.ago, status: "approved", reason: "口径抽查")
    student.update_columns(grade_id: grades(:grade_9).id)

    get admin_statistics_reports_path, params: { semester_id: @historical.id }
    assert_response :success
    assert_includes response.body, "口径抽查"
    assert_includes response.body, "七年级"
    assert_not_includes response.body, "九年级"
  end
end
