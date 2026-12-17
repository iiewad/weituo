require "test_helper"

class SemesterScheduling::RescheduleServiceTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @semester = semesters(:semester_next)
    @admin = users(:one)
    @access = AdminAccess.new(user: @admin, campuse: @campuse, semester: @semester)
    @service = SemesterScheduling::RescheduleService.new(
      campuse: @campuse, access: @access, semester: @semester
    )
    @math = subjects(:math)
    @math_teacher = teachers(:math_teacher_1)
  end

  def create_klass(seq:, genre: "JY", phase: 1, grade: grades(:grade_7), subject: @math,
                   teacher: @math_teacher, times: 2, classroom: nil, time_slot: nil, day_type: nil,
                   semester: @semester, campuse: @campuse)
    SemesterKlass.create!(
      campuse: campuse, semester: semester, grade: grade, subject: subject, teacher: teacher,
      genre: genre, phase: phase, seq: seq, times: times, classroom: classroom,
      time_slot: time_slot, day_type: day_type
    )
  end

  def enroll(klass, student)
    KlassStudent.create!(semester_klass: klass, student: student, status: "in")
  end

  test "preview and execute update only time_slot, classroom and day_type with snapshots and day_type course impact" do
    klass = create_klass(seq: 10, genre: "JY", times: 3)
    klass.courses.find_by!(seq: 1).update!(start_date: Date.current)
    student = students(:student_7_1)
    enroll(klass, student)
    started_course = klass.courses.find_by!(seq: 1)
    attendance = Attendance.create!(
      course: started_course, klass_student: klass.klass_students.find_by!(student: student), status: "normal"
    )
    before_attrs = klass.attributes.slice(
      "teacher_id", "grade_id", "phase", "times", "seq", "subject_id", "source_semester_klass_id",
      "created_by_id", "grade_director_id"
    )

    plan = @service.build_plan(
      klass_ids: [ klass.id ],
      unified: {
        time_slot_id: time_slots(:one).id.to_s,
        classroom_id: classrooms(:one).id.to_s,
        day_type: "saturday"
      }
    )
    assert_not plan.blocking?
    assert_equal 1, plan.items.size
    item = plan.items.first
    assert_equal [ :time_slot_id, :classroom_id, :day_type ], item[:changed_fields]
    assert_equal "未指定", item[:before][:time_slot_label]
    assert_equal "未指定", item[:before][:classroom_label]
    assert_equal "未指定", item[:before][:day_type_label]
    assert_equal time_slots(:one).label, item[:after][:time_slot_label]
    assert_equal classrooms(:one).name, item[:after][:classroom_label]
    assert_equal "周六班", item[:after][:day_type_label]
    assert_equal 2, item[:unstarted_course_count]
    assert_equal 1, item[:started_course_count]
    assert_equal 2, plan.unstarted_course_count
    assert_equal 1, plan.started_course_count
    assert_equal 2, plan.day_type_unstarted_count
    assert_equal 1, plan.day_type_started_count

    assert_nil klass.reload.time_slot_id, "preview must not write"

    result = @service.execute(plan)
    assert_equal 1, result.changed_count
    assert_equal 2, result.day_type_unstarted_count
    assert_equal 1, result.day_type_started_count
    assert_equal klass.id, result.items.first[:klass_id]
    assert_equal [ :time_slot_id, :classroom_id, :day_type ], result.items.first[:changed_fields]

    klass.reload
    assert_equal time_slots(:one).id, klass.time_slot_id
    assert_equal classrooms(:one).id, klass.classroom_id
    assert_equal "saturday", klass.day_type
    assert_equal before_attrs, klass.attributes.slice(*before_attrs.keys)
    assert_equal Date.current, started_course.reload.start_date
    assert_nil klass.courses.find_by!(seq: 2).start_date
    assert_equal 3, klass.courses.count
    assert_equal 1, Attendance.where(course: klass.courses).count
    assert_equal "normal", attendance.reload.status
  end

  test "blank unified fields are unchanged; per-class changes override unified; empty or unchanged plans block" do
    klass_a = create_klass(
      seq: 10, genre: "JY", classroom: classrooms(:one), time_slot: time_slots(:one), day_type: "saturday"
    )
    klass_b = create_klass(seq: 11, genre: "JY", teacher: teachers(:math_teacher_2))

    plan = @service.build_plan(
      klass_ids: [ klass_a.id, klass_b.id ],
      unified: { classroom_id: classrooms(:two).id.to_s, time_slot_id: "", day_type: "" }
    )
    assert_not plan.blocking?
    assert_equal [ klass_a.id, klass_b.id ], plan.items.map { |item| item[:klass_id] }
    plan.items.each do |item|
      assert_equal [ :classroom_id ], item[:changed_fields]
      assert_equal classrooms(:two).id, item[:attr_after][:classroom_id]
    end
    assert_equal time_slots(:one).id, plan.items.first[:attr_after][:time_slot_id]
    assert_equal "saturday", plan.items.first[:attr_after][:day_type]

    overridden = @service.build_plan(
      klass_ids: [ klass_a.id, klass_b.id ],
      unified: { classroom_id: classrooms(:two).id.to_s },
      changes: { klass_a.id.to_s => { classroom_id: classrooms(:one).id.to_s } }
    )
    assert_not overridden.blocking?
    assert_equal [ klass_b.id ], overridden.items.map { |item| item[:klass_id] }
    assert_equal classrooms(:two).id, overridden.items.first[:attr_after][:classroom_id]
    assert_equal 1, overridden.unchanged.size
    assert_equal klass_a.id, overridden.unchanged.first[:klass].id

    unchanged = @service.build_plan(klass_ids: [ klass_a.id ], unified: { classroom_id: classrooms(:one).id.to_s })
    assert unchanged.blocking?
    assert_equal 1, unchanged.unchanged.size
    assert_equal "所选字段与当前值一致，无需修改", unchanged.unchanged.first[:reason]
    assert_equal [ "没有需要修改的班级" ], unchanged.blocking_reasons
    assert_raises SemesterScheduling::RescheduleService::BlockedError do
      @service.execute(unchanged)
    end

    empty = @service.build_plan(klass_ids: [])
    assert empty.blocking?
    assert_equal [ "请先选择要调整的班级" ], empty.hard_errors
  end

  test "out-of-scope and cross-campus ids are rejected" do
    klass = create_klass(seq: 10, genre: "JY", time_slot: time_slots(:one))
    other_campus = Campuse.create!(school: schools(:school_1), name: "合成重排校区", score_entry_pin: "7777")
    other_room = Classroom.create!(campuse: other_campus, name: "跨校区教室")
    other_slot = TimeSlot.create!(campuse: other_campus, start_time: "08:00", end_time: "09:00")
    previous_klass = create_klass(seq: 12, genre: "JY", semester: semesters(:semester_current))
    other_semester = Semester.create!(
      campuse: other_campus, name: "合成重排学期", seq: 1, calendar_type: "weekend", current: false
    )
    other_campus_klass = create_klass(
      seq: 13, genre: "JY", campuse: other_campus, semester: other_semester
    )

    room_plan = @service.build_plan(
      klass_ids: [ klass.id ], unified: { classroom_id: other_room.id.to_s }
    )
    assert room_plan.blocking?
    assert_match "所选教室不存在或不属于本校区", room_plan.hard_errors.join

    slot_plan = @service.build_plan(
      klass_ids: [ klass.id ], unified: { time_slot_id: other_slot.id.to_s }
    )
    assert slot_plan.blocking?
    assert_match "所选时段不存在或不属于本校区", slot_plan.hard_errors.join

    assert_raises ActiveRecord::RecordNotFound do
      @service.build_plan(klass_ids: [ previous_klass.id ], unified: { classroom_id: classrooms(:two).id.to_s })
    end
    assert_raises ActiveRecord::RecordNotFound do
      @service.build_plan(klass_ids: [ other_campus_klass.id ], unified: { classroom_id: classrooms(:two).id.to_s })
    end
    assert_raises ActiveRecord::RecordNotFound do
      @service.build_plan(klass_ids: [ 999_999 ], unified: { classroom_id: classrooms(:two).id.to_s })
    end
  end

  test "day_type validation respects weekend and daily semesters" do
    klass = create_klass(seq: 10, genre: "JY")

    invalid = @service.build_plan(klass_ids: [ klass.id ], unified: { day_type: "friday" })
    assert invalid.blocking?
    assert_match "上课日无效", invalid.hard_errors.join

    @semester.update_columns(calendar_type: "daily")
    daily = SemesterScheduling::RescheduleService.new(
      campuse: @campuse, access: @access, semester: @semester.reload
    )
    daily_plan = daily.build_plan(klass_ids: [ klass.id ], unified: { day_type: "saturday" })
    assert daily_plan.blocking?
    assert_match "目标学期不是周末学期，不能修改上课日", daily_plan.hard_errors.join

    slot_plan = daily.build_plan(klass_ids: [ klass.id ], unified: { time_slot_id: time_slots(:one).id.to_s })
    assert_not slot_plan.blocking?
    assert_equal [ :time_slot_id ], slot_plan.items.first[:changed_fields]
  end

  test "reverse student conflict check hard-blocks and no class in the batch is written" do
    class_a = create_klass(
      seq: 10, genre: "JY", time_slot: time_slots(:one), day_type: "saturday", teacher: @math_teacher
    )
    class_b = create_klass(
      seq: 11, genre: "JY", time_slot: time_slots(:two), day_type: "saturday", teacher: teachers(:math_teacher_2)
    )
    class_c = create_klass(seq: 12, genre: "JY", teacher: @math_teacher)
    student = students(:student_7_1)
    enroll(class_a, student)
    enroll(class_b, student)

    plan = @service.build_plan(
      klass_ids: [ class_b.id ], unified: { time_slot_id: time_slots(:one).id.to_s }
    )
    assert plan.blocking?
    assert_equal 1, plan.student_conflicts.size
    conflict = plan.student_conflicts.first
    assert_equal "student", conflict.type
    assert_equal student.identity_label, conflict.object_name
    assert_equal class_a.id, conflict.klass_id
    assert_equal class_a.name, conflict.klass_name
    assert_equal class_b.id, conflict.candidate_klass_id
    assert_equal class_b.name, conflict.candidate_klass_name
    assert_equal 1, conflict.candidate_phase
    assert_match "学员 #{student.identity_label} 在同学期同阶段已加入班级 #{class_a.name}，时段重叠", conflict.detail_label
    assert_includes plan.blocking_reasons.join, "学员冲突硬拦截"
    assert_raises SemesterScheduling::RescheduleService::BlockedError do
      @service.execute(plan)
    end
    assert_equal time_slots(:two).id, class_b.reload.time_slot_id

    batch_plan = @service.build_plan(
      klass_ids: [ class_b.id, class_c.id ],
      unified: { time_slot_id: time_slots(:one).id.to_s },
      changes: { class_c.id.to_s => { classroom_id: classrooms(:two).id.to_s } }
    )
    assert batch_plan.blocking?
    assert_equal 2, batch_plan.items.size
    assert batch_plan.student_conflicts.any?
    assert_raises SemesterScheduling::RescheduleService::BlockedError do
      @service.execute(batch_plan)
    end
    assert_nil class_c.reload.classroom_id, "whole batch must not write when any student conflict exists"
  end

  test "students in a different phase or different day_type do not conflict" do
    class_a = create_klass(
      seq: 10, genre: "JY", phase: 1, time_slot: time_slots(:one), day_type: "saturday", teacher: @math_teacher
    )
    class_d = create_klass(
      seq: 10, genre: "JY", phase: 2, time_slot: time_slots(:two), day_type: "saturday",
      teacher: teachers(:math_teacher_2)
    )
    class_e = create_klass(
      seq: 13, genre: "JY", phase: 1, time_slot: time_slots(:two), day_type: "sunday",
      teacher: teachers(:math_teacher_2)
    )
    student = students(:student_7_1)
    enroll(class_a, student)
    enroll(class_d, student)
    enroll(class_e, student)

    phase_plan = @service.build_plan(
      klass_ids: [ class_d.id ], unified: { time_slot_id: time_slots(:one).id.to_s }
    )
    assert_not phase_plan.blocking?
    assert_empty phase_plan.student_conflicts
    assert_empty phase_plan.class_conflicts
    @service.execute(phase_plan)
    assert_equal time_slots(:one).id, class_d.reload.time_slot_id

    day_plan = @service.build_plan(
      klass_ids: [ class_e.id ], unified: { time_slot_id: time_slots(:one).id.to_s }
    )
    assert_not day_plan.blocking?
    assert_empty day_plan.student_conflicts
    assert_empty day_plan.class_conflicts
    @service.execute(day_plan)
    assert_equal time_slots(:one).id, class_e.reload.time_slot_id
  end

  test "teacher and classroom conflicts in the same phase block unless overridden; different phases and blank classroom do not report" do
    class_a = create_klass(
      seq: 10, genre: "JY", phase: 1, teacher: @math_teacher,
      classroom: classrooms(:one), time_slot: time_slots(:one), day_type: "saturday"
    )
    class_b = create_klass(
      seq: 11, genre: "JY", phase: 1, teacher: @math_teacher, classroom: classrooms(:one), day_type: "saturday"
    )
    class_other_phase = create_klass(
      seq: 12, genre: "JY", phase: 2, teacher: @math_teacher,
      classroom: classrooms(:one), day_type: "saturday"
    )
    class_blank_room = create_klass(
      seq: 13, genre: "JY", phase: 1, teacher: teachers(:math_teacher_2), classroom: nil, day_type: "saturday"
    )

    plan = @service.build_plan(
      klass_ids: [ class_b.id ], unified: { time_slot_id: time_slots(:one).id.to_s }
    )
    assert plan.blocking?
    assert_equal 2, plan.class_conflicts.size
    assert_equal %w[classroom teacher], plan.class_conflicts.map(&:type).sort
    assert plan.class_conflicts.all? { |conflict| conflict.klass_id == class_a.id }
    assert plan.class_conflicts.all? { |conflict| conflict.candidate_klass_id == class_b.id }
    assert plan.class_conflicts.all? { |conflict| conflict.candidate_phase == 1 }
    assert plan.class_conflicts.all? { |conflict| conflict.detail_label.present? }
    assert_includes plan.blocking_reasons.join, "已知晓，仍然保存"
    assert_raises SemesterScheduling::RescheduleService::BlockedError do
      @service.execute(plan)
    end
    assert_nil class_b.reload.time_slot_id

    override_plan = @service.build_plan(
      klass_ids: [ class_b.id ], unified: { time_slot_id: time_slots(:one).id.to_s }, override_conflicts: true
    )
    assert_not override_plan.blocking?
    result = @service.execute(override_plan)
    assert_equal 1, result.changed_count
    assert_equal 2, result.override_conflicts.size
    assert_equal %w[classroom teacher], result.override_conflicts.map { |detail| detail[:type] }.sort
    assert result.override_conflicts.all? { |detail| detail[:candidate_klass_id] == class_b.id }
    assert_equal time_slots(:one).id, class_b.reload.time_slot_id

    other_phase_plan = @service.build_plan(
      klass_ids: [ class_other_phase.id ], unified: { time_slot_id: time_slots(:one).id.to_s }
    )
    assert_not other_phase_plan.blocking?, "different phase must not produce teacher or classroom conflicts"
    assert_empty other_phase_plan.class_conflicts

    blank_room_plan = @service.build_plan(
      klass_ids: [ class_blank_room.id ], unified: { time_slot_id: time_slots(:one).id.to_s }
    )
    assert_not blank_room_plan.blocking?, "blank classroom must not produce a classroom conflict"
    assert_empty blank_room_plan.class_conflicts
  end

  test "grade director can only reschedule visible grade classes and rejected rows do not leak names" do
    director = User.create!(name: "合成重排主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: @campuse, school: schools(:school_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    director_access = AdminAccess.new(user: director, campuse: @campuse, semester: @semester)
    service = SemesterScheduling::RescheduleService.new(
      campuse: @campuse, access: director_access, semester: @semester
    )
    visible = create_klass(seq: 20, genre: "TG", phase: 2)
    hidden_grade = create_klass(
      seq: 20, genre: "TG", phase: 2, grade: grades(:grade_8), teacher: @math_teacher
    )

    hidden_plan = service.build_plan(
      klass_ids: [ hidden_grade.id ], unified: { classroom_id: classrooms(:two).id.to_s }
    )
    assert hidden_plan.blocking?
    assert_equal 1, hidden_plan.rejected.size
    assert_equal({
      klass_id: hidden_grade.id, klass_name: nil, reason: "无权操作该年级的班级", hard: true
    }, hidden_plan.rejected.first)
    assert_equal [ "班级 ##{hidden_grade.id} 无权操作（不在授权年级范围）" ], hidden_plan.hard_errors
    refute_includes hidden_plan.hard_errors.join, hidden_grade.name

    mixed_plan = service.build_plan(
      klass_ids: [ visible.id, hidden_grade.id ], unified: { classroom_id: classrooms(:two).id.to_s }
    )
    assert mixed_plan.blocking?
    assert_raises SemesterScheduling::RescheduleService::BlockedError do
      service.execute(mixed_plan)
    end
    assert_nil visible.reload.classroom_id

    ok_plan = service.build_plan(
      klass_ids: [ visible.id ], unified: { classroom_id: classrooms(:two).id.to_s }
    )
    assert_not ok_plan.blocking?
    result = service.execute(ok_plan)
    assert_equal 1, result.changed_count
    assert_equal classrooms(:two).id, visible.reload.classroom_id
  end
end
