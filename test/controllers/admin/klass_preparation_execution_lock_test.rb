require "test_helper"

# 阶段 3 补丁（Jade 边界）：准备通道只能作用于尚无执行记录的班级——
# 已有开课课次 / 考勤 / 成绩的下学期班，排课字段、名单、课次设置与删班均按执行数据只读；
# 回退后原当前学期即落入此状态。空班与未开课班仍可编辑、移出、删除。
class Admin::KlassPreparationExecutionLockTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @sk = semester_klasses(:sk_math_n2)
    @sk.create_courses
    @student = students(:student_7_1)
  end

  def add_attendance
    ks = KlassStudent.create!(semester_klass: @sk, student: @student, status: "in")
    Attendance.create!(course: @sk.courses.first, klass_student: ks, status: "normal")
  end

  test "scheduling field edits are refused once a preparing class has started courses" do
    @sk.courses.first.update!(start_date: Date.current)

    patch update_field_admin_semester_klass_path(@sk), params: { field: "seq", semester_klass: { seq: 9 } }

    assert_match "已有开课、考勤或成绩记录", flash[:alert]
    assert_equal 3, @sk.reload.seq
  end

  test "attendance-only execution locks scheduling edits roster and delete on a preparing class" do
    add_attendance
    ks = @sk.klass_students.first
    ks.update!(archived_at: Time.current) # 模拟执行后学员已移出：仅剩考勤痕迹

    patch update_field_admin_semester_klass_path(@sk), params: { field: "seq", semester_klass: { seq: 9 } }
    assert_match "已有开课、考勤或成绩记录", flash[:alert]

    put admin_semester_klass_path(@sk), params: { semester_klass: { seq: 9 } }
    assert_match "已有开课、考勤或成绩记录", flash[:alert]

    delete admin_semester_klass_path(@sk)
    assert_match "已有考勤或成绩记录", flash[:alert]
    assert @sk.reload.persisted?
  end

  test "exam records of class students lock the preparing class and course settings" do
    exam = Exam.create!(campuse: @sk.campuse, semester: @sk.semester, name: "回退期考试", grade_ids: [ 7 ])
    KlassStudent.create!(semester_klass: @sk, student: @student, status: "in")
    ExamRecord.create!(exam: exam, student: @student, grade: grades(:grade_7))

    course = @sk.courses.first
    patch update_settings_admin_semester_klass_course_path(@sk, course),
      params: { classroom_id: classrooms(:one).id }
    assert_match "已有开课、考勤或成绩记录", flash[:alert]
    assert_nil course.reload.classroom_id

    delete remove_batch_admin_semester_klass_klass_students_path(@sk), params: { ids: [ @sk.klass_students.first.id ] }
    assert_match "已有开课、考勤或成绩记录", flash[:alert]
    assert @sk.klass_students.first.reload.archived_at.nil?
  end

  test "edit drawer refuses executing preparing classes but copy drawer stays open" do
    add_attendance

    get drawer_admin_semester_klasses_path(kind: "edit", id: @sk.id)
    assert_redirected_to admin_semester_klass_path(@sk)
    assert_match "已有开课、考勤或成绩记录", flash[:alert]

    # 复制抽屉的源班级只读展示，不受执行锁影响
    get drawer_admin_semester_klasses_path(kind: "copy", id: semester_klasses(:sk_math_1).id)
    assert_response :success
  end

  test "empty preparing classes stay editable and deletable" do
    patch update_field_admin_semester_klass_path(@sk), params: { field: "seq", semester_klass: { seq: 9 } }
    assert_equal 9, @sk.reload.seq

    assert_difference -> { SemesterKlass.unscoped.count }, -1 do
      delete admin_semester_klass_path(@sk)
    end
  end

  test "historical source copy drawer warns about an empty roster when no reservations exist" do
    historical = semester_klasses(:sk_math_1)

    get drawer_admin_semester_klasses_path(kind: "copy", id: historical.id)

    assert_response :success
    assert_match "将生成空班（名单为空），生成后可再调整预分班名单", response.body
  end
end
