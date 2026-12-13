require "test_helper"

class Admin::CoursesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "start creates attendances for enrolled students" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)

    assert_difference -> { course.attendances.count }, 1 do
      assert_difference -> { Ahoy::Event.where(name: "开课").count }, 1 do
        put start_admin_semester_klass_course_path(sk, course)
      end
    end
    assert_redirected_to admin_semester_klass_path(sk)
    assert course.reload.started?
    assert_equal users(:one).id, Ahoy::Event.where(name: "开课").last.user_id
  end

  test "starting an already started course reports it instead of success" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    course.start!

    assert_no_difference -> { course.attendances.count } do
      put start_admin_semester_klass_course_path(sk, course)
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已开课，无需重复操作", flash[:alert]
    assert_nil flash[:notice]
  end

  test "start_through opens all courses up to the chosen lesson" do
    sk = semester_klasses(:sk_math_2)

    assert_difference -> { Attendance.count }, 3 do
      put start_through_admin_semester_klass_courses_path(sk), params: { through_seq: 3 }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已开第 1–3 课", flash[:notice]
    assert_equal 3, sk.courses.where.not(start_date: nil).count
    assert sk.courses.find_by!(seq: 3).started?
  end

  test "start_through skips courses that are already open" do
    sk = semester_klasses(:sk_math_2)
    sk.courses.find_by!(seq: 1).start!

    assert_difference -> { Attendance.count }, 2 do
      put start_through_admin_semester_klass_courses_path(sk), params: { through_seq: 3 }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal 3, sk.courses.where.not(start_date: nil).count
  end

  test "start_through accumulates custom start dates by interval" do
    sk = semester_klasses(:sk_math_2)

    put start_through_admin_semester_klass_courses_path(sk),
      params: { through_seq: 3, start_date: "2026-03-01", interval_days: 5 }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已开第 1–3 课（03-01 ~ 03-11）", flash[:notice]
    assert_equal [ Date.new(2026, 3, 1), Date.new(2026, 3, 6), Date.new(2026, 3, 11) ],
      sk.courses.where(seq: 1..3).order(:seq).pluck(:start_date)
  end

  test "start_through defaults to today with a weekly interval" do
    sk = semester_klasses(:sk_math_2)

    put start_through_admin_semester_klass_courses_path(sk), params: { through_seq: 2 }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal [ Date.today, Date.today + 7 ],
      sk.courses.where(seq: 1..2).order(:seq).pluck(:start_date)
  end

  test "start_through falls back to defaults for blank or invalid input" do
    sk = semester_klasses(:sk_math_2)

    put start_through_admin_semester_klass_courses_path(sk),
      params: { through_seq: 2, start_date: "不是日期", interval_days: "" }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal [ Date.today, Date.today + 7 ],
      sk.courses.where(seq: 1..2).order(:seq).pluck(:start_date)
  end

  test "start_through clamps the interval into range" do
    sk = semester_klasses(:sk_math_2)

    put start_through_admin_semester_klass_courses_path(sk),
      params: { through_seq: 2, start_date: "2026-03-01", interval_days: 9999 }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal [ Date.new(2026, 3, 1), Date.new(2026, 3, 1) + 365 ],
      sk.courses.where(seq: 1..2).order(:seq).pluck(:start_date)
  end

  test "start_through rejects a lesson that is already open" do
    sk = semester_klasses(:sk_math_2)
    sk.courses.find_by!(seq: 1).start!

    assert_no_difference -> { Attendance.count } do
      put start_through_admin_semester_klass_courses_path(sk), params: { through_seq: 1 }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已开课或不存在", flash[:alert]
  end

  test "cannot start a later course before earlier ones" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 2)

    put start_admin_semester_klass_course_path(sk, course)

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "请先开第 1 课", flash[:alert]
    assert_not course.reload.started?
  end

  test "cannot start a class from another campus" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(name: "其他学期", seq: 1)
    sk = SemesterKlass.create!(
      campuse: other_campuse, semester: other_semester,
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 9, times: 1
    )
    course = sk.courses.find_by!(seq: 1)

    put start_admin_semester_klass_course_path(sk, course)

    assert_response :not_found
  end

  test "reschedule updates a started course date only" do
    sk = semester_klasses(:sk_math_2)
    first = sk.courses.find_by!(seq: 1)
    first.start!(Date.new(2026, 3, 1))
    second = sk.courses.find_by!(seq: 2)
    second.start!(Date.new(2026, 3, 8))

    patch reschedule_admin_semester_klass_course_path(sk, first), params: { start_date: "2026-03-02" }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "第 1 课开课日期已改为 03-02", flash[:notice]
    assert_equal Date.new(2026, 3, 2), first.reload.start_date
    assert_equal Date.new(2026, 3, 8), second.reload.start_date
  end

  test "reschedule cascades later started courses by interval" do
    sk = semester_klasses(:sk_math_2)
    first = sk.courses.find_by!(seq: 1)
    first.start!(Date.new(2026, 3, 1))
    second = sk.courses.find_by!(seq: 2)
    second.start!(Date.new(2026, 3, 8))

    patch reschedule_admin_semester_klass_course_path(sk, first),
      params: { start_date: "2026-03-02", cascade: "1", interval_days: 5 }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "第 2 课已按 5 天顺延（至 03-07）", flash[:notice]
    assert_equal Date.new(2026, 3, 2), first.reload.start_date
    assert_equal Date.new(2026, 3, 7), second.reload.start_date
  end

  test "reschedule rejects an unstarted course" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 2)

    patch reschedule_admin_semester_klass_course_path(sk, course), params: { start_date: "2026-03-02" }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "尚未开课", flash[:alert]
    assert_nil course.reload.start_date
  end

  test "reschedule rejects an invalid date" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    course.start!(Date.new(2026, 3, 1))

    patch reschedule_admin_semester_klass_course_path(sk, course), params: { start_date: "不是日期" }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "开课日期无效", flash[:alert]
    assert_equal Date.new(2026, 3, 1), course.reload.start_date
  end

  test "cannot reschedule a class from another campus" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(name: "其他学期", seq: 1)
    sk = SemesterKlass.create!(
      campuse: other_campuse, semester: other_semester,
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 9, times: 1
    )
    course = sk.courses.find_by!(seq: 1)

    patch reschedule_admin_semester_klass_course_path(sk, course), params: { start_date: "2026-03-02" }

    assert_response :not_found
  end

  test "update_classroom sets and clears a course override" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)

    patch update_classroom_admin_semester_klass_course_path(sk, course), params: { classroom_id: classrooms(:one).id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal classrooms(:one), course.reload.classroom
    assert_match "第 1 课教室已改为 A101", flash[:notice]

    patch update_classroom_admin_semester_klass_course_path(sk, course), params: { classroom_id: "" }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_nil course.reload.classroom
    assert_match "已恢复跟随班级默认教室", flash[:notice]
  end

  test "update_classroom rejects a classroom from another campus" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")
    foreign = Classroom.create!(campuse: other_campuse, name: "外区教室")

    patch update_classroom_admin_semester_klass_course_path(sk, course), params: { classroom_id: foreign.id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "所选教室不存在或不属于当前校区", flash[:alert]
    assert_nil course.reload.classroom
  end

  test "cannot update classroom of a class from another campus" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(name: "其他学期", seq: 1)
    sk = SemesterKlass.create!(
      campuse: other_campuse, semester: other_semester,
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 9, times: 1
    )
    course = sk.courses.find_by!(seq: 1)

    patch update_classroom_admin_semester_klass_course_path(sk, course), params: { classroom_id: classrooms(:one).id }

    assert_response :not_found
  end

  test "update_time_slot sets and clears a course override" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)

    patch update_time_slot_admin_semester_klass_course_path(sk, course), params: { time_slot_id: time_slots(:one).id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal time_slots(:one), course.reload.time_slot
    assert_match "第 1 课时段已改为 08:00-09:30", flash[:notice]

    patch update_time_slot_admin_semester_klass_course_path(sk, course), params: { time_slot_id: "" }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_nil course.reload.time_slot
    assert_match "已恢复跟随班级默认时段", flash[:notice]
  end

  test "update_time_slot rejects a time slot from another campus" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")
    foreign = TimeSlot.create!(campuse: other_campuse, start_time: "14:00", end_time: "15:30")

    patch update_time_slot_admin_semester_klass_course_path(sk, course), params: { time_slot_id: foreign.id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "所选时段不存在或不属于当前校区", flash[:alert]
    assert_nil course.reload.time_slot
  end

  test "cannot update time slot of a class from another campus" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(name: "其他学期", seq: 1)
    sk = SemesterKlass.create!(
      campuse: other_campuse, semester: other_semester,
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 9, times: 1
    )
    course = sk.courses.find_by!(seq: 1)

    patch update_time_slot_admin_semester_klass_course_path(sk, course), params: { time_slot_id: time_slots(:one).id }

    assert_response :not_found
  end
end
