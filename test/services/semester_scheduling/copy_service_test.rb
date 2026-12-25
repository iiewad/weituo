require "test_helper"

class SemesterScheduling::CopyServiceTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @source_semester = semesters(:semester_current)
    @target_semester = semesters(:semester_next)
    @admin = users(:one)
    @access = AdminAccess.new(user: @admin, campuse: @campuse, semester: @target_semester)
    @service = SemesterScheduling::CopyService.new(
      campuse: @campuse, user: @admin, access: @access,
      target_semester: @target_semester, source_semester: @source_semester
    )
    @math = subjects(:math)
    @eng = subjects(:eng)
    @math_teacher = teachers(:math_teacher_1)
  end

  def create_klass(semester:, seq:, genre: "JY", phase: 1, grade: grades(:grade_7), subject: @math,
                   teacher: @math_teacher, times: 2, classroom: nil, time_slot: nil, day_type: nil,
                   source_semester_klass: nil)
    SemesterKlass.create!(
      campuse: @campuse, semester: semester, grade: grade, subject: subject, teacher: teacher,
      genre: genre, phase: phase, seq: seq, times: times, classroom: classroom, time_slot: time_slot,
      day_type: day_type, source_semester_klass: source_semester_klass
    )
  end

  def enroll(klass, student, status: "in", archived_at: nil)
    KlassStudent.create!(
      semester_klass: klass, student: student, status: status, archived_at: archived_at
    )
  end

  def reserve(source, student, paid: true, semester_klass: nil, source_klass_id: :default, subject: nil, grade: nil)
    Reservation.create!(
      student: student, semester: @target_semester, subject: subject || source.subject,
      grade: grade || grades(:grade_8), genre: "TG", teacher: @math_teacher, paid: paid,
      semester_klass: semester_klass, source_semester: @source_semester,
      source_semester_klass: source_klass_id == :default ? source : source_klass_id
    )
  end

  test "preview creates no writes and execute copies fields, rosters, enrolls conflicts, backfills reservations and seq skips 4" do
    source = create_klass(
      semester: @source_semester, seq: 10, genre: "JY", times: 3,
      classroom: classrooms(:one), time_slot: time_slots(:one), day_type: "saturday"
    )
    # target already has seq 1 / 2 / 3 in the same business key; seq 1 class also holds a slot conflict for s3
    conflict_klass = create_klass(
      semester: @target_semester, seq: 1, genre: "JY", teacher: teachers(:math_teacher_2),
      time_slot: time_slots(:one), day_type: "saturday", times: 1
    )
    create_klass(semester: @target_semester, seq: 2, genre: "JY", teacher: teachers(:math_teacher_2), times: 1)
    create_klass(semester: @target_semester, seq: 3, genre: "JY", teacher: teachers(:math_teacher_2), times: 1)

    s1 = students(:student_7_1)
    s2 = students(:student_7_2)
    s3 = students(:student_7_3)
    s4 = students(:student_7_4)
    [ s1, s2, s3 ].each { |student| enroll(source, student) }
    enroll(source, s4, archived_at: Time.current)
    enroll(conflict_klass, s3)

    r1 = reserve(source, s1, paid: true)
    r2 = reserve(source, s2, paid: false)
    r3 = reserve(source, s3, paid: true)
    r8 = reserve(source, students(:student_8_1), paid: true, grade: grades(:grade_8))
    # reservation in target semester but not linked to this source class must never enter roster
    r_other = Reservation.create!(
      student: students(:student_7_5), semester: @target_semester, subject: @math,
      grade: grades(:grade_8), genre: "TG", teacher: @math_teacher, paid: true,
      source_semester: @source_semester, source_semester_klass: conflict_klass
    )

    plan = @service.build_plan(source_ids: [ source.id ])
    assert_not plan.blocking?
    assert_equal 1, plan.items.size
    item = plan.items.first
    assert_equal :create, item[:action]
    assert_equal 5, item[:seq], "auto seq skips 4 after existing 1..3"
    refute item[:manual_seq]
    assert_equal 3, item[:preview_enrolled]
    assert_equal 1, item[:preview_grade_skipped]
    assert_equal 1, item[:preview_conflicts].size
    assert_match s3.name, item[:preview_conflicts].first
    assert_equal 0, item[:preview_failed]
    assert_empty plan.class_conflicts

    # preview must not write anything
    assert_no_difference -> { SemesterKlass.count } do
      assert_no_difference -> { KlassStudent.count } do
        assert_no_difference -> { Reservation.where(semester_klass_id: nil).count } do
          @service.build_plan(source_ids: [ source.id ])
        end
      end
    end

    result = @service.execute(plan)
    assert_equal 1, result.created_count
    assert_equal 0, result.incremental_count
    assert_equal 3, result.enrolled_count
    assert_equal 1, result.grade_skipped_count
    assert_equal 1, result.conflict_count
    assert_equal 0, result.failed_count
    assert_equal [ source.id ], result.source_klasses.map(&:id)

    copied = SemesterKlass.find(result.target_klass_ids.first)
    assert_equal @target_semester.id, copied.semester_id
    assert_equal @campuse.id, copied.campuse_id
    assert_equal grades(:grade_7).id, copied.grade_id
    assert_equal @math.id, copied.subject_id
    assert_equal "JY", copied.genre
    assert_equal 1, copied.phase
    assert_equal 3, copied.times
    assert_equal @math_teacher.id, copied.teacher_id
    assert_equal classrooms(:one).id, copied.classroom_id
    assert_equal time_slots(:one).id, copied.time_slot_id
    assert_equal "saturday", copied.day_type
    assert_equal source.id, copied.source_semester_klass_id
    assert_equal @admin.id, copied.created_by_id
    assert_equal copied.grade_director_id.to_i,
      GradeDirectorClassOwnership.owner_for(@campuse.id, grades(:grade_7).id, "JY")&.id.to_i
    assert_equal 5, copied.seq
    assert_equal 3, copied.courses.count
    assert_equal 0, Attendance.where(klass_student_id: copied.klass_students.select(:id)).count

    enrolled_ids = copied.klass_students.active.where(status: "in").pluck(:student_id).sort
    assert_equal [ s1.id, s2.id, s3.id ].sort, enrolled_ids
    refute_includes enrolled_ids, s4.id
    refute_includes enrolled_ids, r_other.student_id

    [ r1, r2, r3 ].each do |reservation|
      reservation.reload
      assert_equal copied.id, reservation.semester_klass_id
      assert_equal copied.teacher_id, reservation.teacher_id
    end
    [ r8, r_other ].each do |reservation|
      reservation.reload
      assert_nil reservation.semester_klass_id
    end

    # source class / history untouched
    assert_equal 3, source.courses.count
    assert_equal 3, source.klass_students.active.where(status: "in").count
  end

  test "invalid or missing source ids are rejected by scoping" do
    other_campus = Campuse.create!(school: schools(:school_1), name: "合成校区二", score_entry_pin: "9999")
    other_semester = Semester.create!(campuse: other_campus, name: "合成其他学期", seq: 1, calendar_type: "weekend")
    other_klass = create_klass(semester: @source_semester, seq: 20, genre: "XQ")
    other_klass.update_columns(campuse_id: other_campus.id)
    future_klass = create_klass(semester: @target_semester, seq: 21, genre: "XQ")

    assert_raises ActiveRecord::RecordNotFound do
      @service.build_plan(source_ids: [ other_klass.id ])
    end
    assert_raises ActiveRecord::RecordNotFound do
      @service.build_plan(source_ids: [ future_klass.id ])
    end
    assert_raises ActiveRecord::RecordNotFound do
      @service.build_plan(source_ids: [ 999_999 ])
    end
    assert_raises ActiveRecord::RecordNotFound do
      create_klass(semester: @target_semester, seq: 22, genre: "XQ").update_columns(semester_id: other_semester.id)
      @service.build_plan(source_ids: [ SemesterKlass.find_by!(seq: 22, genre: "XQ").id ])
    end
    assert_operator other_campus.id, :>, 0
  end

  test "manual seq conflict blocks with suggestion, seq containing 4 is rejected, and auto seqs are unique within a batch" do
    source_a = create_klass(semester: @source_semester, seq: 10, genre: "TG")
    source_b = create_klass(semester: @source_semester, seq: 11, genre: "TG")
    s1 = students(:student_7_1)
    s2 = students(:student_7_2)
    enroll(source_a, s1)
    enroll(source_b, s2)
    reserve(source_a, s1)
    reserve(source_b, s2)

    # existing target key (grade7 math TG phase1) holds seq 2 and 3
    conflict_plan = @service.build_plan(source_ids: [ source_a.id ], overrides: { source_a.id.to_s => { seq: "2" } })
    assert conflict_plan.blocking?
    assert_match "指定的序号 2", conflict_plan.hard_errors.join
    assert_match "建议使用序号 5", conflict_plan.hard_errors.join
    assert_raises SemesterScheduling::CopyService::BlockedError do
      @service.execute(conflict_plan)
    end

    four_plan = @service.build_plan(source_ids: [ source_a.id ], overrides: { source_a.id.to_s => { seq: "4" } })
    assert four_plan.blocking?
    assert_match "班级序号不能包含 4", four_plan.hard_errors.join

    # batch auto assigns 5 and 6 without collision
    assert_no_difference -> { SemesterKlass.where(semester_id: @target_semester.id).count } do
      plan = @service.build_plan(source_ids: [ source_a.id, source_b.id ])
      assert_not plan.blocking?
      assert_equal [ 5, 6 ], plan.items.map { |item| item[:seq] }
      assert plan.items.all? { |item| item[:manual_seq] == false }
    end

    assert_difference -> { SemesterKlass.where(semester_id: @target_semester.id).count }, 2 do
      plan = @service.build_plan(source_ids: [ source_a.id, source_b.id ])
      @service.execute(plan)
    end
  end

  test "roster strictly follows source class reservations and student scope paid toggle" do
    source = create_klass(semester: @source_semester, seq: 10, genre: "JY")
    s1 = students(:student_7_1)
    s2 = students(:student_7_2)
    s3 = students(:student_7_3)
    [ s1, s2, s3 ].each { |student| enroll(source, student) }
    r1 = reserve(source, s1, paid: true)
    r2 = reserve(source, s2, paid: false)
    # same target semester + same subject reservation, but not linked to source class
    r3 = reserve(source, s3, paid: true, source_klass_id: nil)

    all_plan = @service.build_plan(source_ids: [ source.id ])
    assert_equal 2, all_plan.items.first[:roster_count]
    assert_equal 2, all_plan.items.first[:preview_enrolled]
    result = @service.execute(all_plan)
    copied = SemesterKlass.find(result.target_klass_ids.first)
    assert_equal [ s1.id, s2.id ].sort, copied.klass_students.active.where(status: "in").pluck(:student_id).sort
    assert_equal copied.id, r1.reload.semester_klass_id
    assert_equal copied.id, r2.reload.semester_klass_id
    assert_nil r3.reload.semester_klass_id

    paid_source = create_klass(
      semester: @source_semester, seq: 11, genre: "JY", subject: @eng, teacher: teachers(:eng_teacher_1)
    )
    p1 = students(:student_7_4)
    p2 = students(:student_7_5)
    enroll(paid_source, p1)
    enroll(paid_source, p2)
    pr1 = reserve(paid_source, p1, paid: true)
    pr2 = reserve(paid_source, p2, paid: false)

    paid_plan = @service.build_plan(source_ids: [ paid_source.id ], student_scope: "paid")
    assert_equal "paid", paid_plan.student_scope
    assert_equal 1, paid_plan.items.first[:roster_count]
    paid_result = @service.execute(paid_plan)
    paid_copied = SemesterKlass.find(paid_result.target_klass_ids.first)
    assert_equal [ p1.id ], paid_copied.klass_students.active.where(status: "in").pluck(:student_id)
    assert_equal paid_copied.id, pr1.reload.semester_klass_id
    assert_nil pr2.reload.semester_klass_id
  end

  test "classes without reservations copy as empty classes while zero-active classes are still skipped" do
    valid_source = create_klass(semester: @source_semester, seq: 10, genre: "JY")
    no_reservation_source = create_klass(semester: @source_semester, seq: 11, genre: "JY", phase: 2)
    zero_active_source = create_klass(semester: @source_semester, seq: 12, genre: "XQ")
    s1 = students(:student_7_1)
    s2 = students(:student_7_3)
    enroll(valid_source, s1)
    reserve(valid_source, s1)
    enroll(no_reservation_source, students(:student_7_2))
    reserve(zero_active_source, s2, source_klass_id: nil)

    plan = @service.build_plan(source_ids: [ valid_source.id, no_reservation_source.id, zero_active_source.id ])
    refute plan.blocking?
    assert_equal [ valid_source.id, no_reservation_source.id ], plan.items.map { |item| item[:source_id] }
    assert_equal [ "无在班学员，不参与批量复制" ], plan.skippable_rejected.map { |entry| entry[:reason] }
    assert_empty plan.hard_errors

    empty_plan = @service.build_plan(source_ids: [ no_reservation_source.id ])
    refute empty_plan.blocking?
    assert_equal 1, empty_plan.items.size
    assert_equal 0, empty_plan.items.first[:roster_count]
    paid_empty_plan = @service.build_plan(source_ids: [ no_reservation_source.id ], student_scope: "paid")
    refute paid_empty_plan.blocking?
    assert_equal 0, paid_empty_plan.items.first[:roster_count]

    result = @service.execute(plan)
    assert_equal 2, result.created_count
    assert_equal 1, result.enrolled_count
    empty_copy = SemesterKlass.find_by!(semester: @target_semester, source_semester_klass: no_reservation_source)
    assert_empty empty_copy.klass_students

    zero_plan = @service.build_plan(source_ids: [ zero_active_source.id ])
    assert zero_plan.blocking?
    assert_equal [ "无在班学员，不参与批量复制" ], zero_plan.skippable_rejected.map { |entry| entry[:reason] }
  end

  test "copies a teacherless source with its subject" do
    source = create_klass(semester: @source_semester, seq: 10, genre: "JY", subject: @eng, teacher: nil)
    enroll(source, students(:student_7_1))
    reserve(source, students(:student_7_1), subject: @eng)

    plan = @service.build_plan(source_ids: [ source.id ])
    assert_not plan.blocking?

    result = @service.execute(plan)
    assert_equal 1, result.created_count
    copied = SemesterKlass.find(result.target_klass_ids.first)
    assert_nil copied.teacher
    assert_equal @eng, copied.subject
  end

  test "invalid overrides are hard errors and block the whole batch" do
    source_a = create_klass(semester: @source_semester, seq: 10, genre: "TG")
    source_b = create_klass(semester: @source_semester, seq: 11, genre: "JY")
    s1 = students(:student_7_1)
    s2 = students(:student_7_2)
    enroll(source_a, s1)
    enroll(source_b, s2)
    reserve(source_a, s1)
    reserve(source_b, s2)

    other_campus = Campuse.create!(school: schools(:school_1), name: "合成跨校区", score_entry_pin: "8888")
    other_room = Classroom.create!(campuse: other_campus, name: "跨校区教室")
    other_slot = TimeSlot.create!(campuse: other_campus, start_time: "08:00", end_time: "09:00")

    plan = @service.build_plan(
      source_ids: [ source_a.id, source_b.id ],
      overrides: {
        source_a.id.to_s => {
          grade_id: "999999", genre: "ZZZ", phase: "3", times: "0",
          teacher_id: teachers(:teacher_7_tg).id, classroom_id: other_room.id,
          time_slot_id: other_slot.id, day_type: "friday"
        }
      }
    )
    assert plan.blocking?
    reason = plan.hard_errors.join("；")
    assert_match "所选年级不存在或不属于本校区", reason
    assert_match "班型无效", reason
    assert_match "阶段无效", reason
    assert_match "课次必须为正整数", reason
    assert_match "所选教室不存在或不属于本校区", reason
    assert_match "所选时段不存在或不属于本校区", reason
    assert_match "上课日无效", reason
    assert_equal 1, plan.hard_errors.size

    # teacher permission check: teacher_7_tg only covers grade 7 / TG
    plan_teacher = @service.build_plan(
      source_ids: [ source_a.id ],
      overrides: { source_a.id.to_s => { genre: "JY", teacher_id: teachers(:teacher_7_tg).id } }
    )
    assert plan_teacher.blocking?
    assert_match "该教师没有该年级 / 班型的带课权限", plan_teacher.hard_errors.join

    # a valid class in the same batch is still rolled back / not executed because of hard errors
    assert_no_difference -> { SemesterKlass.where(semester_id: @target_semester.id).count } do
      assert_raises SemesterScheduling::CopyService::BlockedError do
        @service.execute(plan)
      end
    end

    valid_a = @service.build_plan(
      source_ids: [ source_a.id ], overrides: { source_a.id.to_s => { times: "4", phase: "2", day_type: "sunday" } }
    )
    assert_not valid_a.blocking?
    valid_item = valid_a.items.first
    assert_equal 4, valid_item[:times]
    assert_equal 2, valid_item[:phase]
    assert_equal "sunday", valid_item[:day_type]
    assert_equal @math_teacher.id, valid_item[:teacher].id
    assert_equal @math.id, valid_item[:subject].id
  end

  test "teacher and classroom conflicts block by default and can be overridden with details" do
    overlapping_slot = TimeSlot.create!(
      campuse: @campuse, start_time: "08:30", end_time: "09:00"
    )
    source = create_klass(
      semester: @source_semester, seq: 10, genre: "JY",
      classroom: classrooms(:one), time_slot: time_slots(:one), day_type: "saturday"
    )
    existing = create_klass(
      semester: @target_semester, seq: 8, genre: "JY", phase: 1,
      teacher: @math_teacher, classroom: classrooms(:one),
      time_slot: overlapping_slot, day_type: "saturday", times: 1
    )
    s1 = students(:student_7_1)
    enroll(source, s1)
    reserve(source, s1)

    plan = @service.build_plan(source_ids: [ source.id ])
    assert plan.blocking?
    assert_equal 2, plan.class_conflicts.size
    assert_equal %w[classroom teacher], plan.class_conflicts.map(&:type).sort
    assert plan.class_conflicts.all? { |conflict| conflict.klass_id == existing.id }
    assert_includes plan.blocking_reasons.join, "已知晓，仍然保存"
    assert_no_difference -> { SemesterKlass.where(semester_id: @target_semester.id).count } do
      assert_raises SemesterScheduling::CopyService::BlockedError do
        @service.execute(plan)
      end
    end

    override_plan = @service.build_plan(source_ids: [ source.id ], override_conflicts: true)
    assert_not override_plan.blocking?
    result = @service.execute(override_plan)
    assert_equal 2, result.override_conflicts.size
    assert_equal %w[classroom teacher], result.override_conflicts.map { |detail| detail[:type] }.sort
    assert result.override_conflicts.all? { |detail| detail[:klass_id] == existing.id }
    assert result.override_conflicts.all? { |detail| detail[:detail].present? }
    assert_equal 1, result.created_count
  end

  test "incremental recopy adds only new reservations, keeps class info, is idempotent and handles paid scope and missing first course" do
    source = create_klass(
      semester: @source_semester, seq: 10, genre: "JY",
      classroom: classrooms(:one), time_slot: time_slots(:one), day_type: "saturday"
    )
    s1 = students(:student_7_1)
    s2 = students(:student_7_2)
    s3 = students(:student_7_3)
    s4 = students(:student_7_4)
    [ s1, s2, s3, s4 ].each { |student| enroll(source, student) }
    r1 = reserve(source, s1, paid: true)

    first = @service.execute(@service.build_plan(source_ids: [ source.id ]))
    copied = SemesterKlass.find(first.target_klass_ids.first)
    original_attrs = copied.attributes.slice("teacher_id", "classroom_id", "time_slot_id", "day_type", "times", "seq", "genre", "phase")
    # later manual edits on copied class must not be overwritten nor block incremental
    copied.update!(classroom: classrooms(:two))

    r2 = reserve(source, s2, paid: false)
    r3 = reserve(source, s3, paid: true)
    plan = @service.build_plan(source_ids: [ source.id ])
    assert_not plan.blocking?
    assert_equal 1, plan.items.size
    item = plan.items.first
    assert_equal :incremental, item[:action]
    assert_equal copied.id, item[:copied_klass].id
    assert_equal 2, item[:preview_increment_added]

    result = @service.execute(plan)
    assert_equal 0, result.created_count
    assert_equal 1, result.incremental_count
    assert_equal 2, result.incremental_added_count
    assert_equal 2, result.enrolled_count
    copied.reload
    assert_equal classrooms(:two).id, copied.classroom_id, "incremental must not change copied class info"
    assert_equal original_attrs["teacher_id"], copied.teacher_id
    assert_equal original_attrs["time_slot_id"], copied.time_slot_id
    assert_equal [ s1.id, s2.id, s3.id ].sort, copied.klass_students.active.where(status: "in").pluck(:student_id).sort
    [ r1, r2, r3 ].each do |reservation|
      reservation.reload
      assert_equal copied.id, reservation.semester_klass_id
      assert_equal copied.teacher_id, reservation.teacher_id
    end

    # second run is idempotent
    second_plan = @service.build_plan(source_ids: [ source.id ])
    assert_equal 0, second_plan.items.first[:preview_increment_added]
    assert_no_difference -> { KlassStudent.count } do
      second = @service.execute(second_plan)
      assert_equal 0, second.incremental_added_count
      assert_equal 0, second.enrolled_count
    end

    # paid scope skips newly added unpaid reservation
    r4 = reserve(source, s4, paid: false)
    paid_plan = @service.build_plan(source_ids: [ source.id ], student_scope: "paid")
    assert_equal 0, paid_plan.items.first[:preview_increment_added]
    paid_result = @service.execute(paid_plan)
    assert_equal 0, paid_result.incremental_added_count
    assert_nil r4.reload.semester_klass_id
    refute copied.klass_students.active.exists?(student_id: s4.id)

    # break first course of copied class: new reservation cannot join and stays pending
    copied.courses.where(seq: 1).destroy_all
    r4_retry = @service.build_plan(source_ids: [ source.id ])
    assert_equal 1, r4_retry.items.first[:preview_failed]
    assert_equal 0, r4_retry.items.first[:preview_increment_added]
    retry_result = @service.execute(r4_retry)
    assert_equal 1, retry_result.failed_count
    assert_equal 0, retry_result.incremental_added_count
    assert_nil r4.reload.semester_klass_id
  end

  test "grade director and grade-scoped access boundaries reject without leaking names" do
    director = User.create!(name: "合成年级主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: @campuse, school: schools(:school_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    director_access = AdminAccess.new(user: director, campuse: @campuse, semester: @target_semester)
    service = SemesterScheduling::CopyService.new(
      campuse: @campuse, user: director, access: director_access,
      target_semester: @target_semester, source_semester: @source_semester
    )

    owned_source = create_klass(semester: @source_semester, seq: 10, genre: "TG")
    owned_source.update!(grade_director: director)
    peer_source = create_klass(semester: @source_semester, seq: 11, genre: "TG")
    other_director = create_director(genres: [ "JY" ])
    other_genre_source = create_klass(semester: @source_semester, seq: 12, genre: "JY")
    other_genre_source.update!(grade_director: other_director)
    other_grade_source = create_klass(semester: @source_semester, seq: 13, genre: "TG", grade: grades(:grade_8))
    s1 = students(:student_7_1)
    s2 = students(:student_7_2)
    s3 = students(:student_7_3)
    enroll(owned_source, s1)
    reserve(owned_source, s1)
    enroll(peer_source, s2)
    reserve(peer_source, s2)
    enroll(other_genre_source, s3)
    reserve(other_genre_source, s3)

    # 同年级其他主任 / 其他班型的来源班都可复制
    peer_plan = service.build_plan(source_ids: [ peer_source.id ])
    assert_not peer_plan.blocking?
    peer_result = service.execute(peer_plan)
    peer_copy = SemesterKlass.find(peer_result.target_klass_ids.first)
    assert_equal director.id, peer_copy.grade_director_id

    genre_plan = service.build_plan(source_ids: [ other_genre_source.id ])
    assert_not genre_plan.blocking?
    genre_result = service.execute(genre_plan)
    genre_copy = SemesterKlass.find(genre_result.target_klass_ids.first)
    assert_equal "JY", genre_copy.genre
    assert_equal other_director.id, genre_copy.grade_director_id

    grade_plan = service.build_plan(source_ids: [ other_grade_source.id ])
    assert grade_plan.blocking?
    assert_equal [ { source_id: other_grade_source.id, source_name: nil, reason: "无权复制该班级（不在授权年级范围）", hard: true } ], grade_plan.rejected
    refute_includes grade_plan.hard_errors.join, other_grade_source.name

    # override 年级 outside allowed grades is rejected, but genre override is allowed
    override_plan = service.build_plan(
      source_ids: [ owned_source.id ],
      overrides: { owned_source.id.to_s => { grade_id: grades(:grade_8).id.to_s, genre: "JY" } }
    )
    assert override_plan.blocking?
    assert_match "无权操作该年级的班级", override_plan.hard_errors.join
    refute_match "无权操作该班型", override_plan.hard_errors.join

    ok_plan = service.build_plan(
      source_ids: [ owned_source.id ],
      overrides: { owned_source.id.to_s => { genre: "XQ" } }
    )
    assert_not ok_plan.blocking?
    result = service.execute(ok_plan)
    copied = SemesterKlass.find(result.target_klass_ids.first)
    assert_equal "XQ", copied.genre
    assert_nil copied.grade_director_id, "XQ 槽位无负责人时归属留空"
    assert_equal @target_semester.id, copied.semester_id
    assert_equal @source_semester.id, copied.source_semester_klass.semester_id

    # manager fixture is only allowed grades 8 and 9: grade 7 source rejected without name leak
    manager = users(:two)
    manager_access = AdminAccess.new(user: manager, campuse: @campuse, semester: @target_semester)
    manager_service = SemesterScheduling::CopyService.new(
      campuse: @campuse, user: manager, access: manager_access,
      target_semester: @target_semester, source_semester: @source_semester
    )
    manager_plan = manager_service.build_plan(source_ids: [ owned_source.id ])
    assert manager_plan.blocking?
    assert_equal [ { source_id: owned_source.id, source_name: nil, reason: "无权复制该班级（不在授权年级范围）", hard: true } ], manager_plan.rejected
    refute_includes manager_plan.hard_errors.join, owned_source.name
  end

  private
    def create_director(genres:)
      user = User.create!(name: "复制主任#{User.count}", password: "password")
      UserCampuse.create!(
        user: user, campuse: @campuse, school: schools(:school_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: genres
      )
      user
    end
end
