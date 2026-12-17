require "test_helper"

class SemesterScheduling::PlacementServiceTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @source_semester = semesters(:semester_current)
    @target_semester = semesters(:semester_next)
    @admin = users(:one)
    @access = AdminAccess.new(user: @admin, campuse: @campuse, semester: @target_semester)
    @service = SemesterScheduling::PlacementService.new(
      campuse: @campuse, user: @admin, access: @access,
      target_semester: @target_semester, source_semester: @source_semester
    )
    @math = subjects(:math)
    @math_teacher = teachers(:math_teacher_1)
  end

  def create_klass(seq:, genre: "JY", phase: 1, grade: grades(:grade_7), subject: @math,
                   teacher: @math_teacher, times: 2, semester: @source_semester, campuse: @campuse,
                   source_semester_klass: nil, classroom: nil, time_slot: nil, day_type: nil)
    SemesterKlass.create!(
      campuse: campuse, semester: semester, grade: grade, subject: subject, teacher: teacher,
      genre: genre, phase: phase, seq: seq, times: times, classroom: classroom,
      time_slot: time_slot, day_type: day_type, source_semester_klass: source_semester_klass
    )
  end

  def create_reservation(student, source_klass:, grade: nil, genre: nil, teacher: :source,
                         subject: nil, semester: nil, paid: false, semester_klass: nil,
                         source_semester_klass: :source_klass)
    source_ref = source_semester_klass == :source_klass ? source_klass : source_semester_klass
    resolved_teacher = teacher == :source ? source_klass&.teacher : teacher
    Reservation.create!(
      student: student,
      semester: semester || @target_semester,
      subject: subject || @math,
      grade: grade || source_klass&.grade || grades(:grade_7),
      teacher: resolved_teacher,
      genre: genre || source_klass&.genre || "JY",
      source_semester: @source_semester,
      source_semester_klass: source_ref,
      semester_klass: semester_klass,
      paid: paid
    )
  end

  def new_fields(overrides = {})
    {
      target_type: "new", grade_id: grades(:grade_7).id.to_s, genre: "JY", phase: "1",
      times: "2", teacher_id: @math_teacher.id.to_s, classroom_id: "", time_slot_id: "",
      day_type: ""
    }.merge(overrides)
  end

  def other_campus_resources
    other_campus = Campuse.create!(school: schools(:school_1), name: "合成安置校区", score_entry_pin: "6666")
    other_room = Classroom.create!(campuse: other_campus, name: "跨校区教室")
    other_slot = TimeSlot.create!(campuse: other_campus, start_time: "08:00", end_time: "09:00")
    [ other_campus, other_room, other_slot ]
  end

  test "preview and execute place reservations into a new class with settings and backfill without touching source or attendance" do
    source_klass = create_klass(seq: 10, genre: "JY", times: 2)
    source_klass.courses.find_by!(seq: 1).update!(start_date: Date.current)
    student_one = students(:student_7_2)
    student_two = students(:student_7_3)
    source_enrollment = KlassStudent.create!(semester_klass: source_klass, student: student_one, status: "in")
    source_attendance = Attendance.create!(
      course: source_klass.courses.find_by!(seq: 1), klass_student: source_enrollment, status: "normal"
    )
    r1 = create_reservation(student_one, source_klass: source_klass, paid: true)
    r2 = create_reservation(student_two, source_klass: source_klass, paid: false)
    key = r1.group_key_string

    counts_before = [ SemesterKlass.count, KlassStudent.count, Attendance.count ]
    plan = @service.build_plan(
      reservation_ids: [ r2.id, r1.id ],
      groups: {
        key => {
          target_type: "new", genre: "JY", phase: "1", times: "2",
          teacher_id: @math_teacher.id.to_s, classroom_id: classrooms(:one).id.to_s,
          time_slot_id: time_slots(:one).id.to_s, day_type: "saturday"
        }
      }
    )
    assert_not plan.blocking?
    assert_equal 1, plan.groups.size
    group = plan.groups.first
    assert_equal :new, group[:target_type]
    assert_equal grades(:grade_7), group[:grade]
    assert_equal @math, group[:subject]
    assert_equal "JY", group[:genre]
    assert_equal 1, group[:phase]
    assert_equal 2, group[:times]
    assert_equal @math_teacher, group[:teacher]
    assert_equal classrooms(:one), group[:classroom]
    assert_equal time_slots(:one), group[:time_slot]
    assert_equal "saturday", group[:day_type]
    assert_equal 1, group[:preview_seq]
    assert_equal 2, group[:preview_enrolled]
    assert_equal 0, group[:preview_grade_skipped]
    assert_empty group[:preview_conflicts]
    assert_empty group[:conflicts]
    assert_equal counts_before, [ SemesterKlass.count, KlassStudent.count, Attendance.count ], "preview must not write"
    assert_equal [ r1.id, r2.id ], Reservation.pending.where(id: [ r1.id, r2.id ]).order(:id).pluck(:id)

    result = @service.execute(plan)
    assert_equal 2, result.placed_count
    assert_equal 0, result.grade_skipped_count
    assert_equal 0, result.failed_count
    assert_empty result.conflict_labels
    assert_empty result.same_subject_names
    assert_equal [ source_klass.id ], result.source_klass_ids
    assert_equal 1, result.targets.size
    target_info = result.targets.first
    assert_equal "new", target_info[:type]
    assert_equal 2, target_info[:enrolled]
    assert_equal 0, target_info[:grade_skipped]
    assert_equal 0, target_info[:failed]

    target = SemesterKlass.find(target_info[:klass_id])
    assert_equal @target_semester, target.semester
    assert_equal @campuse, target.campuse
    assert_equal grades(:grade_7), target.grade
    assert_equal @math, target.subject
    assert_equal @math_teacher, target.teacher
    assert_equal "JY", target.genre
    assert_equal 1, target.phase
    assert_equal 2, target.times
    assert_equal 1, target.seq
    assert_equal classrooms(:one), target.classroom
    assert_equal time_slots(:one), target.time_slot
    assert_equal "saturday", target.day_type
    assert_equal @admin.id, target.created_by_id
    assert_nil target.source_semester_klass_id
    assert_equal 2, target.courses.count
    assert_equal 0, Attendance.where(course_id: target.courses.select(:id)).count

    assert_equal target.id, r1.reload.semester_klass_id
    assert_equal @math_teacher.id, r1.teacher_id
    assert_equal target.id, r2.reload.semester_klass_id
    assert_equal @math_teacher.id, r2.teacher_id
    assert_equal [ student_one.id, student_two.id ],
      KlassStudent.active.where(semester_klass_id: target.id).pluck(:student_id).sort
    assert r1.paid?
    assert_not r2.paid?

    source_klass.reload
    assert_equal @source_semester, source_klass.semester
    assert_equal 1, KlassStudent.active.where(semester_klass_id: source_klass.id).count
    assert_equal 2, source_klass.courses.count
    assert_equal Date.current, source_klass.courses.find_by!(seq: 1).start_date
    assert_equal "normal", source_attendance.reload.status
  end

  test "copied class suggestions prefer matching genre, phase and teacher; copied target is the only allowed existing target" do
    source_klass = create_klass(seq: 20, genre: "JY", times: 2)
    reservation = create_reservation(students(:student_7_1), source_klass: source_klass)
    copied_tg = create_klass(
      seq: 20, genre: "TG", semester: @target_semester, source_semester_klass: semester_klasses(:sk_math_2)
    )
    copied_teacher_two = create_klass(
      seq: 2, genre: "JY", semester: @target_semester, teacher: teachers(:math_teacher_2),
      source_semester_klass: semester_klasses(:sk_math_2)
    )
    copied_best = create_klass(
      seq: 1, genre: "JY", semester: @target_semester,
      source_semester_klass: semester_klasses(:sk_math_2)
    )
    copied_previous = create_klass(
      seq: 21, genre: "JY", semester: @source_semester,
      source_semester_klass: semester_klasses(:sk_math_2)
    )
    copied_eng = create_klass(
      seq: 1, genre: "JY", subject: subjects(:eng), teacher: teachers(:eng_teacher_1),
      semester: @target_semester, source_semester_klass: semester_klasses(:sk_eng_c1)
    )
    copied_grade8 = create_klass(
      seq: 1, genre: "JY", grade: grades(:grade_8), semester: @target_semester,
      source_semester_klass: semester_klasses(:sk_math_2)
    )

    available_ids = @service.available_copied_klasses.map(&:id)
    assert_includes available_ids, copied_best.id
    assert_includes available_ids, copied_teacher_two.id
    assert_includes available_ids, copied_tg.id
    refute_includes available_ids, copied_previous.id
    refute_includes available_ids, semester_klasses(:sk_math_n1).id

    plan = @service.build_plan(reservation_ids: [ reservation.id ])
    assert_not plan.blocking?
    group = plan.groups.first
    assert_equal :copied, group[:target_type]
    assert_equal copied_best.id, group[:copied_klass].id
    assert_equal copied_best.id,
      @service.suggestion_for(group[:reservations], [ copied_teacher_two, copied_best ])[:copied_klass].id
    assert_equal 1, group[:preview_enrolled]

    arbitrary = @service.build_plan(
      reservation_ids: [ reservation.id ],
      groups: { reservation.group_key_string => { target_type: "copied", klass_id: semester_klasses(:sk_math_n1).id.to_s } }
    )
    assert arbitrary.blocking?
    assert_includes arbitrary.rejected_groups.first[:reason], "所选目标班不符合条件（须为目标学期复制来的同年级同科目班级）"
    assert_match "所选目标班不符合条件", arbitrary.hard_errors.join

    wrong_subject = @service.build_plan(
      reservation_ids: [ reservation.id ],
      groups: { reservation.group_key_string => { target_type: "copied", klass_id: copied_eng.id.to_s } }
    )
    assert wrong_subject.blocking?
    assert_includes wrong_subject.rejected_groups.first[:reason], "所选目标班不符合条件"

    wrong_grade = @service.build_plan(
      reservation_ids: [ reservation.id ],
      groups: { reservation.group_key_string => { target_type: "copied", klass_id: copied_grade8.id.to_s } }
    )
    assert wrong_grade.blocking?
    assert_includes wrong_grade.rejected_groups.first[:reason], "所选目标班不符合条件"

    assert_no_difference "SemesterKlass.count" do
      result = @service.execute(plan)
      assert_equal 1, result.placed_count
      assert_equal "copied", result.targets.first[:type]
      assert_equal copied_best.id, result.targets.first[:klass_id]
    end
    assert_equal copied_best.id, reservation.reload.semester_klass_id
    assert_equal copied_best.teacher_id, reservation.teacher_id
    assert KlassStudent.active.exists?(semester_klass_id: copied_best.id, student_id: reservation.student_id)
    assert_equal 0, Attendance.where(course_id: copied_best.courses.select(:id)).count
  end

  test "pending scope query and plan reject generated reservations without writing" do
    source_a = create_klass(seq: 30, genre: "JY", phase: 1)
    source_b = create_klass(seq: 30, genre: "JY", phase: 2)
    pending_reservation = create_reservation(students(:student_7_1), source_klass: source_a, paid: true)
    generated_reservation = create_reservation(
      students(:student_7_2), source_klass: source_a, semester_klass: semester_klasses(:sk_math_n1)
    )
    source_b_reservation = create_reservation(students(:student_7_3), source_klass: source_b)
    nil_source_reservation = create_reservation(
      students(:student_7_4), source_klass: nil, source_semester_klass: nil, genre: "JY", teacher: @math_teacher
    )
    other_semester_reservation = create_reservation(
      students(:student_7_5), source_klass: source_a, semester: @source_semester
    )

    scoped_ids = @service.pending_reservations_for([ source_a ]).pluck(:id)
    assert_equal [ pending_reservation.id ], scoped_ids
    refute_includes scoped_ids, generated_reservation.id
    refute_includes scoped_ids, source_b_reservation.id
    refute_includes scoped_ids, nil_source_reservation.id
    refute_includes scoped_ids, other_semester_reservation.id

    plan = @service.build_plan(reservation_ids: [ pending_reservation.id, generated_reservation.id ])
    assert_not plan.blocking?
    assert_equal 1, plan.rejected_reservations.size
    rejected = plan.rejected_reservations.first
    assert_equal generated_reservation, rejected[:reservation]
    assert_not rejected[:hard]
    assert_equal "该预留已分班（当前归属：#{semester_klasses(:sk_math_n1).name}），不参与安置", rejected[:reason]
    assert_equal [ pending_reservation.id ], plan.groups.first[:reservations].map(&:id)

    result = @service.execute(plan)
    assert_equal 1, result.placed_count
    assert_equal [ pending_reservation.id ], result.reservation_ids
    assert_equal 1, result.targets.size
    assert_equal semester_klasses(:sk_math_n1).id, generated_reservation.reload.semester_klass_id
    assert_equal @source_semester.id, other_semester_reservation.reload.semester_id
  end

  test "invalid new class fields are rejected with clear reasons and server enforces access boundaries" do
    source_klass = create_klass(seq: 40, genre: "JY", times: 2)
    reservation = create_reservation(students(:student_7_1), source_klass: source_klass)
    source_no_teacher = create_klass(seq: 41, genre: "JY", phase: 2, times: 2)
    no_teacher_reservation = create_reservation(
      students(:student_7_2), source_klass: source_no_teacher, teacher: nil
    )
    key = reservation.group_key_string
    other_campus, other_room, other_slot = other_campus_resources

    valid = @service.build_plan(reservation_ids: [ reservation.id ], groups: { key => new_fields })
    assert_not valid.blocking?
    assert_equal 1, valid.groups.first[:preview_enrolled]

    expectations = {
      { genre: "ZZZ" } => "班型无效",
      { grade_id: "999999" } => "所选年级不存在或不属于本校区",
      { phase: "3" } => "阶段无效",
      { times: "0" } => "课次必须为正整数",
      { teacher_id: teachers(:eng_teacher_1).id.to_s } => "所选教师不存在、已存档或科目不符",
      { classroom_id: other_room.id.to_s } => "所选教室不存在或不属于本校区",
      { time_slot_id: other_slot.id.to_s } => "所选时段不存在或不属于本校区",
      { day_type: "friday" } => "上课日无效"
    }
    expectations.each do |overrides, message|
      plan = @service.build_plan(
        reservation_ids: [ reservation.id ], groups: { key => new_fields(overrides) }
      )
      assert plan.blocking?, "expected #{overrides} to block"
      assert_equal 1, plan.rejected_groups.size
      assert_includes plan.rejected_groups.first[:reason], message
      assert_includes plan.hard_errors.join, message
    end

    no_teacher_plan = @service.build_plan(
      reservation_ids: [ no_teacher_reservation.id ],
      groups: { no_teacher_reservation.group_key_string => new_fields.except(:teacher_id) }
    )
    assert no_teacher_plan.blocking?
    assert_includes no_teacher_plan.rejected_groups.first[:reason], "未选择本科目的在任教师，无法生成班级"

    @target_semester.update_columns(calendar_type: "daily")
    @target_semester.reload
    daily_plan = @service.build_plan(
      reservation_ids: [ reservation.id ],
      groups: { key => new_fields(day_type: "saturday") }
    )
    assert_not daily_plan.blocking?, "daily semester ignores day_type"
    assert_nil daily_plan.groups.first[:day_type]

    director = User.create!(name: "合成安置主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: @campuse, school: schools(:school_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    director_access = AdminAccess.new(user: director, campuse: @campuse, semester: @target_semester)
    director_service = SemesterScheduling::PlacementService.new(
      campuse: @campuse, user: director, access: director_access,
      target_semester: @target_semester, source_semester: @source_semester
    )
    denied_genre = director_service.build_plan(
      reservation_ids: [ reservation.id ],
      groups: { key => new_fields(genre: "JY", day_type: "") }
    )
    assert denied_genre.blocking?
    assert_includes denied_genre.rejected_groups.first[:reason], "无权操作该班型的班级"

    denied_grade = director_service.build_plan(
      reservation_ids: [ reservation.id ],
      groups: { key => new_fields(grade_id: grades(:grade_8).id.to_s, day_type: "") }
    )
    assert denied_grade.blocking?
    assert_includes denied_grade.rejected_groups.first[:reason], "无权操作该年级的班级"

    error = assert_raises SemesterScheduling::PlacementService::UnauthorizedGenre do
      SemesterScheduling::PlacementService.create_klass_for(
        campuse: @campuse, user: director, semester: @target_semester, grade: grades(:grade_7),
        subject: @math, genre: "JY", phase: 1, teacher: @math_teacher, access: director_access
      )
    end
    assert_equal "无权操作该班型的班级", error.message
    assert_operator other_campus.id, :>, 0
  end

  test "grade mismatched students are skipped, stay pending, and a new class is not created when nobody matches" do
    source_klass = create_klass(seq: 50, genre: "JY", times: 2)
    copied = create_klass(
      seq: 30, genre: "JY", semester: @target_semester,
      source_semester_klass: semester_klasses(:sk_math_2)
    )
    reservation = create_reservation(
      students(:student_7_1), source_klass: source_klass, grade: grades(:grade_8)
    )
    assert_no_difference "SemesterKlass.count" do
      plan = @service.build_plan(reservation_ids: [ reservation.id ])
      assert_not plan.blocking?
      group = plan.groups.first
      assert_equal grades(:grade_8), group[:grade]
      assert group[:skip_new_class]
      assert_equal 0, group[:preview_enrolled]
      assert_equal 1, group[:preview_grade_skipped]
      assert_equal "尚未升级到目标年级（八年级）", group[:preview_skipped].first[:reason]

      result = @service.execute(plan)
      assert_equal 0, result.placed_count
      assert_equal 1, result.grade_skipped_count
      assert_empty result.targets
    end
    assert_nil reservation.reload.semester_klass_id

    mismatch = create_reservation(
      students(:student_8_1), source_klass: source_klass, grade: grades(:grade_7)
    )
    plan = @service.build_plan(reservation_ids: [ mismatch.id ])
    assert_not plan.blocking?
    assert_equal :copied, plan.groups.first[:target_type]
    assert_equal copied.id, plan.groups.first[:copied_klass].id
    assert_equal 0, plan.groups.first[:preview_enrolled]
    assert_equal 1, plan.groups.first[:preview_grade_skipped]
    result = @service.execute(plan)
    assert_equal 0, result.placed_count
    assert_equal 1, result.grade_skipped_count
    assert_equal 0, result.targets.first[:enrolled]
    assert_equal 1, result.targets.first[:grade_skipped]
    assert_nil mismatch.reload.semester_klass_id
    refute KlassStudent.active.exists?(semester_klass_id: copied.id, student_id: mismatch.student_id)
  end

  test "conflicting and same-subject students are enrolled with warnings" do
    skipped_klass = semester_klasses(:sk_math_n1)
    skipped_klass.update_columns(time_slot_id: time_slots(:one).id, day_type: "saturday")
    copied = create_klass(
      seq: 31, genre: "JY", semester: @target_semester, time_slot: time_slots(:one),
      day_type: "saturday", source_semester_klass: semester_klasses(:sk_math_2)
    )
    source_klass = create_klass(seq: 60, genre: "JY", times: 2)
    conflict_student = students(:student_7_1)
    same_subject_student = students(:student_7_2)
    KlassStudent.create!(semester_klass: skipped_klass, student: conflict_student, status: "in")
    assert KlassStudent.active.exists?(semester_klass_id: skipped_klass.id, student_id: conflict_student.id)
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_n2), student: same_subject_student, status: "in")
    conflict_reservation = create_reservation(conflict_student, source_klass: source_klass)
    ok_reservation = create_reservation(same_subject_student, source_klass: source_klass)

    plan = @service.build_plan(reservation_ids: [ conflict_reservation.id, ok_reservation.id ])
    assert_not plan.blocking?
    group = plan.groups.first
    assert_equal :copied, group[:target_type]
    assert_equal copied.id, group[:copied_klass].id
    assert_equal 2, group[:preview_enrolled]
    assert_equal 1, group[:preview_conflicts].size
    assert_includes group[:preview_conflicts].first, conflict_student.identity_label
    assert_includes group[:preview_conflicts].first, skipped_klass.name
    assert_equal [ conflict_student.identity_label, same_subject_student.identity_label ], group[:preview_same_subject]
    assert_empty group[:preview_skipped]

    result = @service.execute(plan)
    assert_equal 2, result.placed_count
    assert_equal 0, result.grade_skipped_count
    assert_equal 1, result.conflict_count
    assert_includes result.conflict_labels.first, conflict_student.identity_label
    assert_equal [ conflict_student.identity_label, same_subject_student.identity_label ], result.same_subject_names
    assert_equal 2, result.same_subject_count
    assert_equal copied.id, conflict_reservation.reload.semester_klass_id
    assert_equal copied.teacher_id, conflict_reservation.teacher_id
    assert_equal copied.id, ok_reservation.reload.semester_klass_id
    assert_equal copied.teacher_id, ok_reservation.teacher_id
    assert KlassStudent.active.exists?(semester_klass_id: copied.id, student_id: same_subject_student.id)
    assert KlassStudent.active.exists?(semester_klass_id: copied.id, student_id: conflict_student.id)
    assert_equal 0, Attendance.where(course_id: copied.courses.select(:id)).count
  end

  test "teacher and classroom conflicts on a new class block by default and can be overridden with detail" do
    existing = semester_klasses(:sk_math_n1)
    existing.update_columns(
      classroom_id: classrooms(:one).id, time_slot_id: time_slots(:one).id, day_type: "saturday"
    )
    source_klass = create_klass(seq: 70, genre: "JY", times: 2)
    reservation = create_reservation(students(:student_7_1), source_klass: source_klass)
    fields = new_fields(
      phase: "1", classroom_id: classrooms(:one).id.to_s,
      time_slot_id: time_slots(:one).id.to_s, day_type: "saturday"
    )

    plan = @service.build_plan(
      reservation_ids: [ reservation.id ], groups: { reservation.group_key_string => fields }
    )
    assert plan.blocking?
    assert_equal 2, plan.class_conflicts.size
    assert_equal %w[classroom teacher], plan.class_conflicts.map(&:type).sort
    assert plan.class_conflicts.all? { |conflict| conflict.klass_id == existing.id }
    assert plan.class_conflicts.all? { |conflict| conflict.candidate_klass_id == -1 }
    assert plan.class_conflicts.all? { |conflict| conflict.candidate_phase == 1 }
    assert_includes plan.blocking_reasons.join, "已知晓，仍然保存"
    assert_no_difference "SemesterKlass.count" do
      assert_raises SemesterScheduling::PlacementService::BlockedError do
        @service.execute(plan)
      end
    end
    assert_nil reservation.reload.semester_klass_id

    override_plan = @service.build_plan(
      reservation_ids: [ reservation.id ],
      groups: { reservation.group_key_string => fields },
      override_conflicts: true
    )
    assert_not override_plan.blocking?
    result = @service.execute(override_plan)
    assert_equal 1, result.placed_count
    assert_equal 2, result.override_conflicts.size
    assert_equal %w[classroom teacher], result.override_conflicts.map { |detail| detail[:type] }.sort
    assert result.override_conflicts.all? { |detail| detail[:klass_id] == existing.id }
    assert result.override_conflicts.all? { |detail| detail[:detail].present? }
    assert_equal "new", result.targets.first[:type]
    created = SemesterKlass.find(result.targets.first[:klass_id])
    assert_equal classrooms(:one).id, created.classroom_id
    assert_equal time_slots(:one).id, created.time_slot_id
    assert_equal "saturday", created.day_type
    assert_equal 1, created.phase
    assert_equal created.id, reservation.reload.semester_klass_id
  end

  test "business skips do not roll back valid groups, while a class-level failure rolls back the whole batch" do
    source_a = create_klass(seq: 80, genre: "JY", times: 2)
    source_b = create_klass(seq: 81, genre: "JY", phase: 2, times: 2)
    valid_reservation = create_reservation(students(:student_7_1), source_klass: source_a)
    skipped_reservation = create_reservation(
      students(:student_7_2), source_klass: source_b, grade: grades(:grade_8)
    )
    plan = @service.build_plan(reservation_ids: [ valid_reservation.id, skipped_reservation.id ])
    assert_not plan.blocking?
    assert_equal 2, plan.groups.size
    result = nil
    assert_difference "SemesterKlass.count", 1 do
      result = @service.execute(plan)
    end
    assert_equal 1, result.placed_count
    assert_equal 1, result.grade_skipped_count
    assert_equal 1, result.targets.size
    assert_equal 1, result.targets.first[:enrolled]
    first_part_class_id = result.targets.first[:klass_id]
    assert_equal first_part_class_id, valid_reservation.reload.semester_klass_id
    assert_nil skipped_reservation.reload.semester_klass_id

    @source_semester = @target_semester
    fresh_service = SemesterScheduling::PlacementService.new(
      campuse: @campuse, user: @admin, access: @access,
      target_semester: @target_semester, source_semester: @source_semester
    )
    source_c = create_klass(seq: 90, genre: "JY", phase: 1, times: 2)
    source_d = create_klass(seq: 91, genre: "JY", phase: 1, teacher: teachers(:math_teacher_2), times: 2)
    r_c = create_reservation(students(:student_7_3), source_klass: source_c)
    r_d = create_reservation(students(:student_7_4), source_klass: source_d)
    batch_plan = fresh_service.build_plan(reservation_ids: [ r_c.id, r_d.id ])
    assert_not batch_plan.blocking?
    assert_equal 2, batch_plan.groups.size
    assert_not_equal batch_plan.groups.first[:preview_seq], batch_plan.groups.last[:preview_seq]

    # Simulate a concurrent class taking the second group's seq between preview and execute.
    blocking_klass = create_klass(
      seq: batch_plan.groups.last[:preview_seq], genre: "JY", phase: 1,
      teacher: teachers(:math_teacher_2), semester: @target_semester, times: 1
    )
    assert blocking_klass.persisted?
    assert_no_difference [ "SemesterKlass.count", "KlassStudent.count" ] do
      assert_raises(ActiveRecord::RecordInvalid) do
        fresh_service.execute(batch_plan)
      end
    end
    assert_nil r_c.reload.semester_klass_id
    assert_nil r_d.reload.semester_klass_id
    assert SemesterKlass.exists?(first_part_class_id), "earlier successful batch must remain untouched"
    assert_nil SemesterKlass.find_by(
      semester: @target_semester, grade: grades(:grade_7), subject: @math, genre: "JY", phase: 1,
      seq: batch_plan.groups.first[:preview_seq]
    )
  end

  test "ids are scoped to current campus and target/previous semester, and grade director sees only visible reservations" do
    source_ok = create_klass(seq: 100, genre: "JY", times: 2)
    source_current = create_klass(seq: 101, genre: "JY", phase: 2, semester: @target_semester, times: 1)
    reservation_current_source = create_reservation(
      students(:student_7_1), source_klass: source_current, source_semester_klass: source_current
    )
    assert_raises ActiveRecord::RecordNotFound do
      @service.build_plan(reservation_ids: [ reservation_current_source.id ])
    end

    reservation_previous_target = create_reservation(
      students(:student_7_2), source_klass: source_ok, semester: @source_semester
    )
    assert_raises ActiveRecord::RecordNotFound do
      @service.build_plan(reservation_ids: [ reservation_previous_target.id ])
    end

    reservation_nil_source = create_reservation(
      students(:student_7_3), source_klass: nil, source_semester_klass: nil,
      genre: "JY", teacher: @math_teacher
    )
    assert_raises ActiveRecord::RecordNotFound do
      @service.build_plan(reservation_ids: [ reservation_nil_source.id ])
    end

    other_campus, = other_campus_resources
    foreign_student = students(:student_9_10)
    foreign_student.update_columns(campuse_id: other_campus.id)
    foreign_reservation = create_reservation(
      foreign_student, source_klass: source_ok, grade: grades(:grade_9), genre: "JY"
    )
    assert_raises ActiveRecord::RecordNotFound do
      @service.build_plan(reservation_ids: [ foreign_reservation.id ])
    end

    director = User.create!(name: "合成安置权限主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: @campuse, school: schools(:school_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    director_access = AdminAccess.new(user: director, campuse: @campuse, semester: @target_semester)
    director_service = SemesterScheduling::PlacementService.new(
      campuse: @campuse, user: director, access: director_access,
      target_semester: @target_semester, source_semester: @source_semester
    )
    source_tg = create_klass(seq: 102, genre: "TG", times: 2)
    source_jy = create_klass(seq: 103, genre: "JY", times: 2)
    source_grade8 = create_klass(seq: 104, genre: "TG", grade: grades(:grade_8), times: 2)
    copied_hidden = create_klass(
      seq: 30, genre: "TG", grade: grades(:grade_8), semester: @target_semester,
      source_semester_klass: semester_klasses(:sk_math_2)
    )
    refute_includes director_service.available_copied_klasses.map(&:id), copied_hidden.id

    r_allowed = create_reservation(students(:student_7_4), source_klass: source_tg)
    r_jy = create_reservation(students(:student_7_5), source_klass: source_jy)
    r_hidden = create_reservation(students(:student_8_1), source_klass: source_grade8)
    assert_equal [ r_allowed.id ], director_service.pending_reservations_for([ source_tg ]).pluck(:id)
    assert_empty director_service.pending_reservations_for([ source_grade8 ])

    hidden_plan = director_service.build_plan(reservation_ids: [ r_hidden.id ])
    assert hidden_plan.blocking?
    assert_equal 1, hidden_plan.rejected_reservations.size
    rejected = hidden_plan.rejected_reservations.first
    assert_nil rejected[:reservation]
    assert_equal r_hidden.id, rejected[:reservation_id]
    assert_equal "无权限安置该预留学员", rejected[:reason]
    assert rejected[:hard]
    assert_equal [ "预留 ##{r_hidden.id} 无权限安置" ], hidden_plan.hard_errors
    refute_includes hidden_plan.hard_errors.join, students(:student_8_1).name
    refute_includes hidden_plan.hard_errors.join, source_grade8.name

    mixed_plan = director_service.build_plan(reservation_ids: [ r_allowed.id, r_hidden.id ])
    assert mixed_plan.blocking?
    assert_no_difference "SemesterKlass.count" do
      assert_raises SemesterScheduling::PlacementService::BlockedError do
        director_service.execute(mixed_plan)
      end
    end
    assert_nil r_allowed.reload.semester_klass_id

    jy_plan = director_service.build_plan(reservation_ids: [ r_jy.id ])
    assert jy_plan.blocking?
    assert_includes jy_plan.rejected_groups.first[:reason], "无权操作该班型的班级"

    allowed_plan = director_service.build_plan(reservation_ids: [ r_allowed.id ])
    assert_not allowed_plan.blocking?
    assert_equal :new, allowed_plan.groups.first[:target_type]
    assert_equal "TG", allowed_plan.groups.first[:genre]
    result = director_service.execute(allowed_plan)
    assert_equal 1, result.placed_count
    created = SemesterKlass.find(result.targets.first[:klass_id])
    assert_equal "TG", created.genre
    assert_equal @target_semester, created.semester
    assert_equal grades(:grade_7), created.grade
    assert_equal created.id, r_allowed.reload.semester_klass_id
  end

  test "same-batch new classes mutually detect teacher and classroom conflicts and require override" do
    source_a = create_klass(seq: 120, genre: "JY", times: 2)
    source_b = create_klass(seq: 121, genre: "JY", grade: grades(:grade_8), times: 2)
    reservation_a = create_reservation(students(:student_7_1), source_klass: source_a)
    reservation_b = create_reservation(students(:student_8_1), source_klass: source_b)
    shared_fields = new_fields(
      classroom_id: classrooms(:one).id.to_s, time_slot_id: time_slots(:one).id.to_s,
      day_type: "saturday"
    )
    fields = {
      reservation_a.group_key_string => shared_fields,
      reservation_b.group_key_string => shared_fields.merge(grade_id: grades(:grade_8).id.to_s)
    }

    plan = @service.build_plan(
      reservation_ids: [ reservation_a.id, reservation_b.id ], groups: fields
    )
    assert plan.blocking?
    assert_equal 2, plan.class_conflicts.size
    assert_equal %w[classroom teacher], plan.class_conflicts.map(&:type).sort
    assert plan.class_conflicts.all? { |conflict| conflict.klass_id == -1 }
    assert plan.class_conflicts.all? { |conflict| conflict.candidate_klass_id == -2 }
    assert_includes plan.blocking_reasons.join, "已知晓，仍然保存"
    assert_no_difference "SemesterKlass.count" do
      assert_raises SemesterScheduling::PlacementService::BlockedError do
        @service.execute(plan)
      end
    end
    assert_nil reservation_a.reload.semester_klass_id
    assert_nil reservation_b.reload.semester_klass_id

    override_plan = @service.build_plan(
      reservation_ids: [ reservation_a.id, reservation_b.id ], groups: fields, override_conflicts: true
    )
    assert_not override_plan.blocking?
    result = nil
    assert_difference "SemesterKlass.count", 2 do
      result = @service.execute(override_plan)
    end
    assert_equal 2, result.placed_count
    assert_equal 2, result.override_conflicts.size
    assert_equal %w[classroom teacher], result.override_conflicts.map { |detail| detail[:type] }.sort
    assert result.override_conflicts.all? { |detail| detail[:klass_id] == -1 }
    assert result.override_conflicts.all? { |detail| detail[:candidate_klass_id] == -2 }
    assert result.override_conflicts.all? { |detail| detail[:detail].present? }
    assert_equal 2, result.targets.count { |target| target[:type] == "new" }
    assert_equal reservation_a.id, result.targets.find { |target| target[:reservation_ids].include?(reservation_a.id) }[:reservation_ids].first
    assert_equal result.targets.find { |target| target[:reservation_ids].include?(reservation_a.id) }[:klass_id],
      reservation_a.reload.semester_klass_id
    assert_equal result.targets.find { |target| target[:reservation_ids].include?(reservation_b.id) }[:klass_id],
      reservation_b.reload.semester_klass_id
  end

  test "same-batch new classes detect teacher-only conflicts independently" do
    source_a = create_klass(seq: 130, genre: "JY", times: 2)
    source_b = create_klass(seq: 131, genre: "JY", grade: grades(:grade_8), times: 2)
    reservation_a = create_reservation(students(:student_7_1), source_klass: source_a)
    reservation_b = create_reservation(students(:student_8_1), source_klass: source_b)
    fields = {
      reservation_a.group_key_string => new_fields(
        classroom_id: classrooms(:one).id.to_s, time_slot_id: time_slots(:one).id.to_s,
        day_type: "saturday"
      ),
      reservation_b.group_key_string => new_fields(
        grade_id: grades(:grade_8).id.to_s,
        classroom_id: classrooms(:two).id.to_s, time_slot_id: time_slots(:one).id.to_s,
        day_type: "saturday"
      )
    }

    plan = @service.build_plan(
      reservation_ids: [ reservation_a.id, reservation_b.id ], groups: fields
    )
    assert plan.blocking?
    assert_equal 1, plan.class_conflicts.size
    conflict = plan.class_conflicts.first
    assert_equal "teacher", conflict.type
    assert_equal -1, conflict.klass_id
    assert_equal -2, conflict.candidate_klass_id
    assert_includes plan.blocking_reasons.join, "存在 1 条教师 / 教室冲突"
  end

  test "same-batch new classes detect classroom-only conflicts independently" do
    teacher_two = teachers(:math_teacher_2)
    source_a = create_klass(seq: 140, genre: "JY", times: 2)
    source_b = create_klass(seq: 141, genre: "JY", grade: grades(:grade_8), teacher: teacher_two, times: 2)
    reservation_a = create_reservation(students(:student_7_1), source_klass: source_a)
    reservation_b = create_reservation(students(:student_8_1), source_klass: source_b)
    fields = {
      reservation_a.group_key_string => new_fields(
        classroom_id: classrooms(:one).id.to_s, time_slot_id: time_slots(:one).id.to_s,
        day_type: "saturday"
      ),
      reservation_b.group_key_string => new_fields(
        grade_id: grades(:grade_8).id.to_s, teacher_id: teacher_two.id.to_s,
        classroom_id: classrooms(:one).id.to_s, time_slot_id: time_slots(:one).id.to_s,
        day_type: "saturday"
      )
    }

    plan = @service.build_plan(
      reservation_ids: [ reservation_a.id, reservation_b.id ], groups: fields
    )
    assert plan.blocking?
    assert_equal 1, plan.class_conflicts.size
    conflict = plan.class_conflicts.first
    assert_equal "classroom", conflict.type
    assert_equal -1, conflict.klass_id
    assert_equal -2, conflict.candidate_klass_id
    assert_includes plan.blocking_reasons.join, "存在 1 条教师 / 教室冲突"
  end

  test "mixed new and copied classes report conflicts with both existing and same-batch candidates" do
    teacher_two = teachers(:math_teacher_2)
    copied = create_klass(
      seq: 40, genre: "JY", semester: @target_semester,
      classroom: classrooms(:one), time_slot: time_slots(:one), day_type: "saturday",
      source_semester_klass: semester_klasses(:sk_math_2)
    )
    source_a = create_klass(seq: 150, genre: "JY", times: 2)
    source_b = create_klass(seq: 151, genre: "JY", grade: grades(:grade_8), teacher: teacher_two, times: 2)
    reservation_a = create_reservation(students(:student_7_1), source_klass: source_a)
    reservation_b = create_reservation(students(:student_8_1), source_klass: source_b)
    fields = {
      reservation_a.group_key_string => new_fields(
        classroom_id: classrooms(:one).id.to_s, time_slot_id: time_slots(:one).id.to_s,
        day_type: "saturday"
      ),
      reservation_b.group_key_string => new_fields(
        grade_id: grades(:grade_8).id.to_s, teacher_id: teacher_two.id.to_s,
        classroom_id: classrooms(:one).id.to_s, time_slot_id: time_slots(:one).id.to_s,
        day_type: "saturday"
      )
    }

    plan = @service.build_plan(
      reservation_ids: [ reservation_a.id, reservation_b.id ], groups: fields
    )
    assert plan.blocking?
    assert_equal 4, plan.class_conflicts.size
    copied_conflicts = plan.class_conflicts.select { |conflict| conflict.klass_id == copied.id }
    same_batch_conflicts = plan.class_conflicts.select { |conflict| conflict.klass_id == -1 }
    assert_equal 3, copied_conflicts.size
    assert_equal 1, same_batch_conflicts.size
    assert_equal [ "classroom" ], same_batch_conflicts.map(&:type)
    assert_equal -1, same_batch_conflicts.first.klass_id
    assert_equal -2, same_batch_conflicts.first.candidate_klass_id
    assert_equal %w[classroom classroom teacher], copied_conflicts.map(&:type).sort

    override_plan = @service.build_plan(
      reservation_ids: [ reservation_a.id, reservation_b.id ], groups: fields, override_conflicts: true
    )
    assert_not override_plan.blocking?
    result = nil
    assert_difference "SemesterKlass.count", 2 do
      result = @service.execute(override_plan)
    end
    assert_equal 2, result.placed_count
    assert_equal 4, result.override_conflicts.size
    assert result.override_conflicts.any? { |detail| detail[:klass_id] == copied.id && detail[:type] == "teacher" }
    assert result.override_conflicts.any? { |detail| detail[:klass_id] == copied.id && detail[:type] == "classroom" }
    assert result.override_conflicts.any? { |detail| detail[:klass_id] == -1 && detail[:type] == "classroom" }
  end

  test "grade director copied placement filters selectable copied classes and rejects unauthorized genre by server" do
    director = User.create!(name: "合成复制权限主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: @campuse, school: schools(:school_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    director_access = AdminAccess.new(user: director, campuse: @campuse, semester: @target_semester)
    director_service = SemesterScheduling::PlacementService.new(
      campuse: @campuse, user: director, access: director_access,
      target_semester: @target_semester, source_semester: @source_semester
    )
    source_tg = create_klass(seq: 160, genre: "TG", times: 2)
    copied_tg = create_klass(
      seq: 40, genre: "TG", semester: @target_semester, teacher: teachers(:math_teacher_2),
      source_semester_klass: semester_klasses(:sk_math_2)
    )
    copied_jy = create_klass(
      seq: 41, genre: "JY", semester: @target_semester,
      source_semester_klass: semester_klasses(:sk_math_2)
    )
    reservation = create_reservation(students(:student_7_4), source_klass: source_tg)

    assert_includes director_service.available_copied_klasses.map(&:id), copied_jy.id
    selectable_ids = director_service.selectable_copied_klasses.map(&:id)
    assert_includes selectable_ids, copied_tg.id
    refute_includes selectable_ids, copied_jy.id

    forged_plan = director_service.build_plan(
      reservation_ids: [ reservation.id ],
      groups: { reservation.group_key_string => { target_type: "copied", klass_id: copied_jy.id } }
    )
    assert forged_plan.blocking?
    assert_includes forged_plan.hard_errors.join, "无权操作该班型的班级"
    assert_empty forged_plan.groups

    suggestion_plan = director_service.build_plan(reservation_ids: [ reservation.id ])
    assert_not suggestion_plan.blocking?
    assert_equal copied_tg.id, suggestion_plan.groups.first[:copied_klass].id
  end
end
