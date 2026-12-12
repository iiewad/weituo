require "test_helper"

class ClassLifecycleTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "从开班到结课的完整链路" do
    # 1. 开班：自动排 3 次课并导入学员
    assert_difference -> { SemesterKlass.count }, 1 do
      post admin_semester_klasses_path, params: {
        student_ids: [ students(:student_7_2).id ],
        join_course_seq: 1,
        semester_klass: {
          semester_id: semesters(:semester_current).id,
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          campuse_id: campuses(:campuse_1).id,
          genre: "JY", seq: 77, times: 3
        }
      }
    end

    sk = SemesterKlass.order(:id).last
    assert_equal 3, sk.courses.count
    assert_equal [ 1, 2, 3 ], sk.courses.order(:seq).pluck(:seq)
    ks = sk.klass_students.find_by!(student_id: students(:student_7_2).id)
    assert_equal "in", ks.status

    # 2. 第 1 课开课，为在班学员生成正常考勤
    first = sk.courses.find_by!(seq: 1)
    put start_admin_semester_klass_course_path(sk, first)
    assert_response :redirect
    attendance = first.attendances.find_by!(klass_student_id: ks.id)
    assert_equal "normal", attendance.status

    # 3. 缺课后补课销假
    put mark_admin_semester_klass_course_attendance_path(sk, first, attendance, status: "absent")
    assert_equal "absent", attendance.reload.status
    put mark_admin_semester_klass_course_attendance_path(sk, first, attendance, status: "filled")
    assert_equal "filled", attendance.reload.status

    # 4. 退课：只级联已开课课次；未开课课次暂不生成考勤
    put mark_admin_semester_klass_course_attendance_path(sk, first, attendance, status: "quit")
    assert_equal "quit", attendance.reload.status
    assert_equal "out", ks.reload.status
    later_courses = sk.courses.where("seq > 1").to_a
    later_courses.each do |course|
      assert_nil course.attendances.find_by(klass_student_id: ks.id)
    end

    # 5. 班级底部撤销退课：恢复在班，未开课课次等开课时再生成
    put reinstate_admin_semester_klass_klass_student_path(sk, ks)
    assert_equal "normal", attendance.reload.status
    assert_equal "in", ks.reload.status
    later_courses.each do |course|
      assert_nil course.attendances.find_by(klass_student_id: ks.id)
    end

    # 6. 全部课次开课后生成考勤并结课
    assert_not sk.ended?
    later_courses.each do |course|
      put start_admin_semester_klass_course_path(sk, course)
      assert_equal "normal", course.attendances.find_by!(klass_student_id: ks.id).status
    end
    assert sk.reload.ended?
  end

  test "退课后学员保留在班级，后续开课沿用退课状态" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    first = courses(:sk_2_course_1)
    later = courses(:sk_2_course_2)
    first.start!
    attendance = first.attendances.find_by!(klass_student_id: ks.id)

    # 第 1 课标记退课：学员仍在班级列表，后续未开课课次暂不生成考勤
    put mark_admin_semester_klass_course_attendance_path(sk, first, attendance, status: "quit")
    assert_equal "out", ks.reload.status
    assert_includes sk.klass_students.reload, ks
    assert_nil later.attendances.find_by(klass_student_id: ks.id)

    # 后续课次开课后，退课状态被保留
    put start_admin_semester_klass_course_path(sk, later)
    assert_equal "quit", later.attendances.find_by!(klass_student_id: ks.id).status
    assert_includes sk.klass_students.reload, ks
  end

  test "转出后学员保留在班级，后续开课沿用转出状态" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    first = courses(:sk_2_course_1)
    later = courses(:sk_2_course_2)
    first.start!
    attendance = first.attendances.find_by!(klass_student_id: ks.id)

    put transfer_admin_semester_klass_course_attendance_path(
      sk, first, attendance, target_semester_klass_id: semester_klasses(:sk_math_3).id
    )
    assert_equal "transfer", ks.reload.status

    put start_admin_semester_klass_course_path(sk, later)
    assert_equal "transfer", later.attendances.find_by!(klass_student_id: ks.id).status
    assert_includes sk.klass_students.reload, ks
  end

  test "复制班级到当前学期并重建课程与学员" do
    source = semester_klasses(:sk_math_1)
    Reservation.create!(
      student: students(:student_7_4), semester: semesters(:semester_current), subject: source.subject,
      grade: source.grade, genre: source.genre, source_semester: source.semester, source_semester_klass: source
    )

    assert_difference -> { SemesterKlass.count }, 1 do
      post copy_create_admin_semester_klasses_path, params: {
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: source.grade_id,
          teacher_id: source.teacher_id,
          genre: source.genre,
          seq: 66, times: 4
        }
      }
    end

    copy = SemesterKlass.order(:id).last
    assert_response :redirect
    assert_equal semesters(:semester_current).id, copy.semester_id
    assert_equal campuses(:campuse_1).id, copy.campuse_id
    assert_equal 4, copy.courses.count
    assert_equal [ 1, 2, 3, 4 ], copy.courses.order(:seq).pluck(:seq)
    assert copy.klass_students.exists?(student_id: students(:student_7_4).id)
    assert_not copy.klass_students.exists?(student_id: students(:student_7_1).id)
  end
end
