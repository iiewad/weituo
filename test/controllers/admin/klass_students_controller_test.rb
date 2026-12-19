require "test_helper"

class Admin::KlassStudentsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "archives an enrollment instead of deleting its attendance" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    attendance = Attendance.create!(course: courses(:sk_2_course_1), klass_student: ks, status: "normal")

    assert_no_difference -> { KlassStudent.unscoped.count } do
      delete admin_semester_klass_klass_student_path(sk, ks)
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert ks.reload.archived_at.present?
    assert Attendance.exists?(attendance.id)
    assert_not_includes sk.klass_students.reload, ks
  end

  test "reinstate restores a quit student" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    course = courses(:sk_2_course_1)
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student: ks, status: "normal")
    attendance.mark_quit!

    put reinstate_admin_semester_klass_klass_student_path(sk, ks)

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal "in", ks.reload.status
    assert_equal "normal", attendance.reload.status
  end

  test "restores an archived enrollment" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    ks.archive!

    put restore_admin_semester_klass_klass_student_path(sk, ks)

    assert_redirected_to admin_semester_klass_path(sk)
    assert_nil ks.reload.archived_at
    assert_includes sk.klass_students.reload, ks
  end

  test "reinstate rejects a transferred enrollment" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    course = courses(:sk_2_course_1)
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student: ks, status: "normal")
    attendance.mark_transfer!

    put reinstate_admin_semester_klass_klass_student_path(sk, ks)

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "请在转入的班级中再转出回本班", flash[:alert]
    assert_equal "transfer", ks.reload.status
    assert_equal "transfer", attendance.reload.status
  end

  test "remove_batch archives the selected enrollments" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    other = KlassStudent.create!(semester_klass: sk, student: students(:student_7_2), status: "in")

    assert_no_difference -> { KlassStudent.unscoped.count } do
      delete remove_batch_admin_semester_klass_klass_students_path(sk), params: { ids: [ ks.id, other.id ] }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已移出 2 名学员", flash[:notice]
    assert ks.reload.archived_at.present?
    assert other.reload.archived_at.present?
  end

  test "remove_batch refuses to remove students once the class has started" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    sk.courses.find_by!(seq: 1).update!(start_date: Date.current)

    delete remove_batch_admin_semester_klass_klass_students_path(sk), params: { ids: [ ks.id ] }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "本班已有开课记录，不能移出学员", flash[:alert]
    assert_nil ks.reload.archived_at
  end

  test "destroy refuses to remove a student once the class has started" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    sk.courses.find_by!(seq: 1).update!(start_date: Date.current)

    delete admin_semester_klass_klass_student_path(sk, ks)

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "本班已有开课记录，不能移出学员", flash[:alert]
    assert_nil ks.reload.archived_at
  end

  test "remove_batch with no selection archives nothing" do
    sk = semester_klasses(:sk_math_2)

    delete remove_batch_admin_semester_klass_klass_students_path(sk), params: { ids: [] }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "请选择要移出的学员", flash[:alert]
    assert_nil klass_students(:ks_2).reload.archived_at
  end

  test "purge_batch hard deletes the enrollment and its attendances for super admins" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    course = courses(:sk_2_course_1)
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student: ks, status: "normal")

    assert_difference -> { KlassStudent.unscoped.count }, -1 do
      delete purge_batch_admin_semester_klass_klass_students_path(sk), params: { ids: [ ks.id ] }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已硬删除 1 名学员", flash[:notice]
    assert_not Attendance.exists?(attendance.id)
  end

  test "purge_batch also deletes an archived enrollment" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    ks.archive!

    assert_difference -> { KlassStudent.unscoped.count }, -1 do
      delete purge_batch_admin_semester_klass_klass_students_path(sk), params: { ids: [ ks.id ] }
    end

    assert_match "已硬删除 1 名学员", flash[:notice]
  end

  test "purge_batch is denied for managers" do
    manager = create_grade7_manager
    sign_in_as manager
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)

    assert_no_difference -> { KlassStudent.unscoped.count } do
      delete purge_batch_admin_semester_klass_klass_students_path(sk), params: { ids: [ ks.id ] }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "只有超级管理员可以硬删除班级学员", flash[:alert]
  end

  test "purge_batch is denied for a grade director who owns the class" do
    director = create_grade7_director
    sk = semester_klasses(:sk_math_2)
    sk.update!(grade_director: director)
    ks = klass_students(:ks_2)
    sign_in_as director

    assert_no_difference -> { KlassStudent.unscoped.count } do
      delete purge_batch_admin_semester_klass_klass_students_path(sk), params: { ids: [ ks.id ] }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "只有超级管理员可以硬删除班级学员", flash[:alert]
  end

  test "purge_batch is denied for a grade director who does not own the class" do
    director = create_grade7_director
    sk = semester_klasses(:sk_math_2)
    sk.update!(grade_director: users(:one))
    ks = klass_students(:ks_2)
    sign_in_as director

    assert_no_difference -> { KlassStudent.unscoped.count } do
      delete purge_batch_admin_semester_klass_klass_students_path(sk), params: { ids: [ ks.id ] }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "只有超级管理员可以硬删除班级学员", flash[:alert]
  end

  test "quit_batch quits the selected students from the chosen course" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    other = KlassStudent.create!(semester_klass: sk, student: students(:student_7_2), status: "in")
    course = courses(:sk_2_course_1)
    course.update!(start_date: Date.current)
    first = course.attendances.create!(klass_student: ks, status: "normal")
    second = course.attendances.create!(klass_student: other, status: "normal")

    put quit_batch_admin_semester_klass_klass_students_path(sk),
      params: { ids: [ ks.id, other.id ], course_id: course.id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已退课 2 名学员", flash[:notice]
    assert_equal "quit", first.reload.status
    assert_equal "quit", second.reload.status
    assert_equal "out", ks.reload.status
    assert_equal "out", other.reload.status
    assert_equal users(:one), first.marked_by
  end

  test "quit_batch skips students whose attendance cannot quit" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    skip_ks = KlassStudent.create!(semester_klass: sk, student: students(:student_7_2), status: "transfer")
    course = courses(:sk_2_course_1)
    course.update!(start_date: Date.current)
    course.attendances.create!(klass_student: ks, status: "normal")
    course.attendances.create!(klass_student: skip_ks, status: "transfer")

    put quit_batch_admin_semester_klass_klass_students_path(sk),
      params: { ids: [ ks.id, skip_ks.id ], course_id: course.id }

    assert_match "已退课 1 名学员", flash[:notice]
    assert_match "跳过 1 名状态不符的学员", flash[:notice]
    assert_equal "out", ks.reload.status
    assert_equal "transfer", skip_ks.reload.status
  end

  test "quit_batch with no selection or an unstarted course is rejected" do
    sk = semester_klasses(:sk_math_2)

    put quit_batch_admin_semester_klass_klass_students_path(sk), params: { ids: [] }
    assert_match "请选择要退课的学员", flash[:alert]

    put quit_batch_admin_semester_klass_klass_students_path(sk),
      params: { ids: [ klass_students(:ks_2).id ], course_id: sk.courses.find_by!(seq: 3).id }
    assert_match "请选择已开课的课次", flash[:alert]
  end

  test "transfer_batch transfers the selected students to the target class" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    target = semester_klasses(:sk_math_3)
    course = courses(:sk_2_course_1)
    later_course = courses(:sk_2_course_2)
    [ course, later_course ].each { |row| row.update!(start_date: Date.current) }
    attendance = course.attendances.create!(klass_student: ks, status: "normal")
    later_attendance = later_course.attendances.create!(klass_student: ks, status: "absent")
    target.courses.find_by!(seq: 1).update!(start_date: Date.current)

    put transfer_batch_admin_semester_klass_klass_students_path(sk),
      params: { ids: [ ks.id ], course_id: course.id, target_semester_klass_id: target.id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已将 1 名学员转出到 #{target.name}", flash[:notice]
    # 转出课次本身记为「转出」；之后已开课、已有真实考勤的行保留不变
    assert_equal "transfer", attendance.reload.status
    assert_equal target.id, attendance.transfer_target_klass_id
    assert_equal "absent", later_attendance.reload.status
    assert_equal "transfer", ks.reload.status
    target_ks = target.klass_students.find_by!(student_id: ks.student_id)
    assert_equal sk, target_ks.transfer_source_klass
    # 入班课次与源班转出课次同序号对齐为第 1 课，目标班第 1 课起正常出勤
    assert_equal 1, target_ks.transfer_in_seq
    assert_equal "normal", target.courses.find_by!(seq: 1).attendances.find_by!(klass_student_id: target_ks.id).status
  end

  test "transfer_batch can return a student from the transfer-in lesson of the target class" do
    class_a = semester_klasses(:sk_math_2)
    class_b = semester_klasses(:sk_math_3)
    ks = klass_students(:ks_2)
    a_first = class_a.courses.find_by!(seq: 1)
    b_first = class_b.courses.find_by!(seq: 1)
    [ a_first, b_first ].each { |course| course.update!(start_date: Date.current) }
    a_first.attendances.create!(klass_student: ks, status: "normal")

    # A 第 2 课转出到 B：入班课次同序号对齐第 2 课，B 第 1 课记为「转入」
    a_second = class_a.courses.find_by!(seq: 2)
    a_second.update!(start_date: Date.current)
    a_second.attendances.create!(klass_student: ks)
    put transfer_batch_admin_semester_klass_klass_students_path(class_a),
      params: { ids: [ ks.id ], course_id: a_second.id, target_semester_klass_id: class_b.id }
    b_ks = class_b.klass_students.find_by!(student_id: ks.student_id)
    assert_equal 2, b_ks.transfer_in_seq
    assert_equal "transfer_in", b_first.attendances.find_by!(klass_student_id: b_ks.id).status

    # 从 B 第 1 课（尚未在 B 就读的转入行）反向转回 A，不应被跳过
    put transfer_batch_admin_semester_klass_klass_students_path(class_b),
      params: { ids: [ b_ks.id ], course_id: b_first.id, target_semester_klass_id: class_a.id }

    assert_match "已将 1 名学员转出到 #{class_a.name}", flash[:notice]
    assert_equal "in", ks.reload.status
    assert_equal "transfer", b_ks.reload.status
    # 原班第 1 课真实考勤原样保留
    assert_equal "normal", a_first.attendances.find_by!(klass_student_id: ks.id).status
  end

  test "transfer_batch requires a target class and skips students already enrolled there" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    course = courses(:sk_2_course_1)
    course.update!(start_date: Date.current)
    course.attendances.create!(klass_student: ks, status: "normal")

    put transfer_batch_admin_semester_klass_klass_students_path(sk),
      params: { ids: [ ks.id ], course_id: course.id }
    assert_match "请选择要转入的班级", flash[:alert]

    target = semester_klasses(:sk_math_3)
    KlassStudent.create!(semester_klass: target, student: ks.student, status: "in")
    put transfer_batch_admin_semester_klass_klass_students_path(sk),
      params: { ids: [ ks.id ], course_id: course.id, target_semester_klass_id: target.id }
    assert_match "跳过 1 名状态不符的学员", flash[:notice]
    assert_equal "in", ks.reload.status
  end

  test "transfer_batch skips students whose target class conflicts with another enrolled class" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    target = semester_klasses(:sk_math_3)
    target.update!(time_slot: time_slots(:one))
    blocking = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 66, times: 1, time_slot: time_slots(:one)
    )
    KlassStudent.create!(semester_klass: blocking, student: ks.student, status: "in")
    course = courses(:sk_2_course_1)
    course.update!(start_date: Date.current)
    course.attendances.create!(klass_student: ks, status: "normal")
    target.courses.find_by!(seq: 1).update!(start_date: Date.current)

    put transfer_batch_admin_semester_klass_klass_students_path(sk),
      params: { ids: [ ks.id ], course_id: course.id, target_semester_klass_id: target.id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已将 0 名学员转出到 #{target.name}", flash[:notice]
    assert_match "1 名因时段冲突未转出：#{ks.student.identity_label}（#{blocking.name}）", flash[:notice]
    assert_equal "in", ks.reload.status
    assert_not target.klass_students.exists?(student_id: ks.student_id)
  end

  # 阶段3：下学期（准备中）班级的名单增删仅限未开课的班；历史学期拒绝
  test "preparing unstarted class allows roster removal and restore" do
    sk = semester_klasses(:sk_math_n2)
    ks = sk.klass_students.create!(student: students(:student_7_1), status: "in")

    delete admin_semester_klass_klass_student_path(sk, ks)
    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已移出班级", flash[:notice]
    assert ks.reload.archived_at.present?

    put restore_admin_semester_klass_klass_student_path(sk, ks)
    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已恢复到班级", flash[:notice]
    assert_nil ks.reload.archived_at
  end

  test "preparing unstarted class allows batch roster removal" do
    sk = semester_klasses(:sk_math_n2)
    ks1 = sk.klass_students.create!(student: students(:student_7_1), status: "in")
    ks2 = sk.klass_students.create!(student: students(:student_7_2), status: "in")

    delete remove_batch_admin_semester_klass_klass_students_path(sk), params: { ids: [ ks1.id, ks2.id ] }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已移出 2 名学员", flash[:notice]
    assert ks1.reload.archived_at.present?
    assert ks2.reload.archived_at.present?
  end

  test "preparing class with started courses refuses roster changes" do
    sk = semester_klasses(:sk_math_n2)
    ks = sk.klass_students.create!(student: students(:student_7_1), status: "in")
    sk.courses.create!(seq: 1, start_date: Date.current)

    delete admin_semester_klass_klass_student_path(sk, ks)

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "下学期准备班的名单调整仅限未开课的班", flash[:alert]
    assert_nil ks.reload.archived_at
  end

  test "historical semester class refuses roster changes" do
    sk = semester_klasses(:sk_math_1)
    ks = klass_students(:ks_1)
    assert_equal sk.id, ks.semester_klass_id

    delete admin_semester_klass_klass_student_path(sk, ks)

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "历史学期已锁定", flash[:alert]
    assert_nil ks.reload.archived_at
  end

  private
    def create_grade7_manager
      user = User.create!(name: "硬删除经理#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "manager",
        grade_ids: [ grades(:grade_7).id ]
      )
      user
    end

    def create_grade7_director
      user = User.create!(name: "硬删除主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
      )
      user
    end
end
