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

  test "update_settings updates date, classroom, and time slot together" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    course.start!(Date.new(2026, 3, 1))

    patch update_settings_admin_semester_klass_course_path(sk, course),
      params: { start_date: "2026-03-02", classroom_id: classrooms(:one).id, time_slot_id: time_slots(:one).id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal Date.new(2026, 3, 2), course.reload.start_date
    assert_equal classrooms(:one), course.classroom
    assert_equal time_slots(:one), course.time_slot
    assert_match "开课日期 03-02；教室 A101；时段 08:00-09:30", flash[:notice]
  end

  test "update_settings cascades later started courses by interval" do
    sk = semester_klasses(:sk_math_2)
    first = sk.courses.find_by!(seq: 1)
    first.start!(Date.new(2026, 3, 1))
    second = sk.courses.find_by!(seq: 2)
    second.start!(Date.new(2026, 3, 8))

    patch update_settings_admin_semester_klass_course_path(sk, first),
      params: { start_date: "2026-03-02", cascade: "1", interval_days: 5 }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "第 2 课按 5 天顺延（至 03-07）", flash[:notice]
    assert_equal Date.new(2026, 3, 2), first.reload.start_date
    assert_equal Date.new(2026, 3, 7), second.reload.start_date
  end

  test "update_settings clears classroom and time slot when left blank" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    course.start!(Date.new(2026, 3, 1))
    course.update!(classroom: classrooms(:one), time_slot: time_slots(:one))

    patch update_settings_admin_semester_klass_course_path(sk, course),
      params: { start_date: "2026-03-01", classroom_id: "", time_slot_id: "" }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_nil course.reload.classroom
    assert_nil course.time_slot
    assert_match "教室 跟随班级默认；时段 跟随班级默认", flash[:notice]
  end

  test "update_settings ignores the date for an unstarted course" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)

    patch update_settings_admin_semester_klass_course_path(sk, course),
      params: { start_date: "2026-03-02", classroom_id: classrooms(:one).id, time_slot_id: time_slots(:one).id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_nil course.reload.start_date
    assert_equal classrooms(:one), course.classroom
    assert_equal time_slots(:one), course.time_slot
    assert_match "第 1 课设置已更新（教室 A101；时段 08:00-09:30）", flash[:notice]
  end

  test "update_settings rejects an invalid date for a started course" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    course.start!(Date.new(2026, 3, 1))

    patch update_settings_admin_semester_klass_course_path(sk, course),
      params: { start_date: "不是日期", classroom_id: classrooms(:one).id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "开课日期无效", flash[:alert]
    assert_equal Date.new(2026, 3, 1), course.reload.start_date
    assert_nil course.classroom
  end

  test "update_settings rejects a classroom or time slot from another campus" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")
    foreign_classroom = Classroom.create!(campuse: other_campuse, name: "外区教室")
    foreign_time_slot = TimeSlot.create!(campuse: other_campuse, start_time: "14:00", end_time: "15:30")

    patch update_settings_admin_semester_klass_course_path(sk, course), params: { classroom_id: foreign_classroom.id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "所选教室不存在或不属于当前校区", flash[:alert]
    assert_nil course.reload.classroom

    patch update_settings_admin_semester_klass_course_path(sk, course), params: { time_slot_id: foreign_time_slot.id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "所选时段不存在或不属于当前校区", flash[:alert]
    assert_nil course.reload.time_slot
  end

  test "cannot update settings of a class from another campus" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(name: "其他学期", seq: 1)
    sk = SemesterKlass.create!(
      campuse: other_campuse, semester: other_semester,
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 9, times: 1
    )
    course = sk.courses.find_by!(seq: 1)

    patch update_settings_admin_semester_klass_course_path(sk, course), params: { start_date: "2026-03-02" }

    assert_response :not_found
  end

  test "start_through with use_calendar opens courses on the saturday dates" do
    sk = semester_klasses(:sk_math_2)

    assert_difference -> { Attendance.count }, 3 do
      assert_difference -> { Ahoy::Event.where(name: "按校历批量开课").count }, 1 do
        put start_through_admin_semester_klass_courses_path(sk), params: { through_seq: 3, use_calendar: "1" }
      end
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已按校历开第 1–3 课（09-05 ~ 09-19）", flash[:notice]
    assert_equal [ Date.new(2026, 9, 5), Date.new(2026, 9, 12), Date.new(2026, 9, 19) ],
      sk.courses.where(seq: 1..3).order(:seq).pluck(:start_date)
  end

  test "start_through with use_calendar reads the sunday column" do
    sk = semester_klasses(:sk_math_2)
    sk.update_column(:day_type, "sunday")

    put start_through_admin_semester_klass_courses_path(sk), params: { through_seq: 3, use_calendar: "1" }

    assert_redirected_to admin_semester_klass_path(sk)
    # 第 2 次为周日例外；第 3 次未单独录入，默认周六 + 1 天
    assert_equal [ Date.new(2026, 9, 6), Date.new(2026, 9, 20), Date.new(2026, 9, 20) ],
      sk.courses.where(seq: 1..3).order(:seq).pluck(:start_date)
  end

  test "start_through with use_calendar requires a bound day type" do
    sk = semester_klasses(:sk_math_2)
    sk.update_column(:day_type, nil)

    assert_no_difference -> { Attendance.count } do
      put start_through_admin_semester_klass_courses_path(sk), params: { through_seq: 3, use_calendar: "1" }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "还没有绑定上课日", flash[:alert]
    assert_equal 0, sk.courses.where.not(start_date: nil).count
  end

  test "start_through with use_calendar refuses when the calendar misses dates" do
    sk = semester_klasses(:sk_math_2)

    assert_no_difference -> { Attendance.count } do
      put start_through_admin_semester_klass_courses_path(sk), params: { through_seq: 5, use_calendar: "1" }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "校历缺少第 4、5 次的日期", flash[:alert]
    assert_equal 0, sk.courses.where.not(start_date: nil).count
  end

  test "start_through with use_calendar follows the daily calendar phase dates" do
    semester = semesters(:semester_current)
    semester.semester_calendar_entries.delete_all
    semester.update!(calendar_type: "daily")
    semester.semester_calendar_entries.create!(seq: 1, day_type: "phase1", date: Date.new(2027, 1, 20))
    semester.semester_calendar_entries.create!(seq: 2, day_type: "phase1", date: Date.new(2027, 1, 21))
    semester.semester_calendar_entries.create!(seq: 1, day_type: "phase2", date: Date.new(2027, 2, 20))
    semester.semester_calendar_entries.create!(seq: 2, day_type: "phase2", date: Date.new(2027, 2, 21))
    sk = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester:, grade: grades(:grade_7), subject: subjects(:math),
      teacher: teachers(:math_teacher_1), genre: "TG", seq: 9, times: 2
    )

    put start_through_admin_semester_klass_courses_path(sk), params: { through_seq: 2, use_calendar: "1" }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal [ Date.new(2027, 1, 20), Date.new(2027, 1, 21) ],
      sk.courses.order(:seq).pluck(:start_date)

    phase2_sk = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester:, grade: grades(:grade_7), subject: subjects(:math),
      teacher: teachers(:math_teacher_1), genre: "TG", seq: 10, times: 2, phase: 2
    )

    put start_through_admin_semester_klass_courses_path(phase2_sk), params: { through_seq: 2, use_calendar: "1" }

    assert_equal [ Date.new(2027, 2, 20), Date.new(2027, 2, 21) ],
      phase2_sk.courses.order(:seq).pluck(:start_date)
  end

  test "sync_calendar aligns started courses with the calendar" do
    sk = semester_klasses(:sk_math_2)
    sk.courses.find_by!(seq: 1).start!(Date.new(2026, 9, 1))
    sk.courses.find_by!(seq: 2).start!(Date.new(2026, 9, 8))

    assert_difference -> { Ahoy::Event.where(name: "按校历校正课次日期").count }, 1 do
      put sync_calendar_admin_semester_klass_courses_path(sk)
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已按校历校正第 1、2 课的日期", flash[:notice]
    assert_equal [ Date.new(2026, 9, 5), Date.new(2026, 9, 12) ],
      sk.courses.where(seq: 1..2).order(:seq).pluck(:start_date)
    assert_not sk.courses.find_by!(seq: 3).started?
  end

  test "sync_calendar reports when the dates already match" do
    sk = semester_klasses(:sk_math_2)
    sk.courses.find_by!(seq: 1).start!(Date.new(2026, 9, 5))

    put sync_calendar_admin_semester_klass_courses_path(sk)

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已与校历一致", flash[:notice]
  end

  test "sync_calendar requires a bound day type" do
    sk = semester_klasses(:sk_math_2)
    sk.update_column(:day_type, nil)

    put sync_calendar_admin_semester_klass_courses_path(sk)

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "还没有绑定上课日", flash[:alert]
  end

  test "calendar actions reject classes outside the current semester" do
    sk = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_next),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 9, times: 2, day_type: "saturday"
    )

    put start_through_admin_semester_klass_courses_path(sk), params: { through_seq: 2, use_calendar: "1" }
    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "下学期尚处于准备阶段", flash[:alert]

    put sync_calendar_admin_semester_klass_courses_path(sk)
    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "下学期尚处于准备阶段", flash[:alert]
    assert_equal 0, sk.courses.where.not(start_date: nil).count
  end

  # 阶段3：下学期未开课课次可调整教室 / 时段；已开课课次（回退保留数据）与历史学期拒绝
  test "update_settings allows classroom and time slot on preparing unstarted course" do
    sk = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_next),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 71, times: 2
    )
    course = sk.courses.find_by!(seq: 1)

    patch update_settings_admin_semester_klass_course_path(sk, course),
      params: { classroom_id: classrooms(:one).id, time_slot_id: time_slots(:one).id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal classrooms(:one).id, course.reload.classroom_id
    assert_equal time_slots(:one).id, course.time_slot_id
  end

  test "update_settings refuses started courses in a preparing semester" do
    sk = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_next),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 72, times: 2
    )
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)

    patch update_settings_admin_semester_klass_course_path(sk, course),
      params: { classroom_id: classrooms(:two).id }

    assert_redirected_to admin_semester_klass_path(sk)
    # 阶段3补丁：类级执行记录锁先于课次级判定生效（已开课课次即锁全班准备通道）
    assert_match "已有开课、考勤或成绩记录", flash[:alert]
    assert_nil course.reload.classroom_id
  end

  test "update_settings refuses courses in a historical semester" do
    sk = semester_klasses(:sk_math_1)
    course = sk.courses.order(:seq).first

    patch update_settings_admin_semester_klass_course_path(sk, course),
      params: { classroom_id: classrooms(:one).id }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已锁定只读", flash[:alert]
  end
end
