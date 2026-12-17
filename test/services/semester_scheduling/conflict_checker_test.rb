require "test_helper"

class SemesterScheduling::ConflictCheckerTest < ActiveSupport::TestCase
  setup do
    @semester = semesters(:semester_current)
    @next_semester = semesters(:semester_next)
    @math = subjects(:math)
    @teacher_one = teachers(:math_teacher_1)
    @teacher_two = teachers(:math_teacher_2)
    @slot_one = time_slots(:one) # 08:00-09:30
    @slot_two = time_slots(:two) # 10:00-11:30
    @room_one = classrooms(:one)
    @room_two = classrooms(:two)
  end

  def build_klass(id:, phase: 1, semester: @semester, campuse_id: @campuse_id || 1, teacher: @teacher_one,
                  classroom: @room_one, time_slot: @slot_one, day_type: "saturday", seq: 1)
    klass = SemesterKlass.new(
      campuse_id: campuse_id, semester: semester, grade: grades(:grade_7), subject: @math,
      teacher: teacher, classroom: classroom, time_slot: time_slot, genre: "TG", phase: phase,
      seq: seq, times: 2, day_type: day_type
    )
    klass.id = id
    klass
  end

  test "reports teacher and classroom conflicts in the same campus, semester and phase" do
    candidate = build_klass(id: 1, phase: 1, day_type: "saturday")
    other = build_klass(id: 2, phase: 1, day_type: "saturday")

    conflicts = SemesterScheduling::ConflictChecker.klass_conflicts(candidate, against: [ other ])

    assert_equal 2, conflicts.size
    teacher = conflicts.find(&:teacher?)
    classroom = conflicts.find(&:classroom?)
    assert teacher.present?
    assert classroom.present?
    assert teacher.overridable?
    assert classroom.overridable?
    assert_equal "教师冲突", teacher.type_label
    assert_equal "教室冲突", classroom.type_label
    assert_equal other.id, teacher.klass_id
    assert_equal other.name, teacher.klass_name
    assert_equal candidate.id, teacher.candidate_klass_id
    assert_equal candidate.phase, teacher.candidate_phase
    assert_includes teacher.detail_label, @teacher_one.name
    assert_includes classroom.detail_label, @room_one.name
    json = teacher.as_json
    assert_equal "teacher", json[:type]
    assert_equal @teacher_one.name, json[:object]
    assert_equal other.id, json[:klass_id]
  end

  test "classes in different phases do not conflict" do
    candidate = build_klass(id: 1, phase: 1, day_type: "saturday")
    other = build_klass(id: 2, phase: 2, day_type: "saturday")

    assert_empty SemesterScheduling::ConflictChecker.klass_conflicts(candidate, against: [ other ])
  end

  test "teacher conflict only when the classroom is blank" do
    candidate = build_klass(id: 1, classroom: nil)
    other = build_klass(id: 2, classroom: nil)

    conflicts = SemesterScheduling::ConflictChecker.klass_conflicts(candidate, against: [ other ])

    assert_equal 1, conflicts.size
    assert conflicts.first.teacher?
  end

  test "classroom conflict only when teachers differ" do
    candidate = build_klass(id: 1, teacher: @teacher_two, classroom: @room_one)
    other = build_klass(id: 2, teacher: @teacher_one, classroom: @room_one)

    conflicts = SemesterScheduling::ConflictChecker.klass_conflicts(candidate, against: [ other ])

    assert_equal 1, conflicts.size
    assert conflicts.first.classroom?
  end

  test "different day types on weekend semesters do not conflict" do
    candidate = build_klass(id: 1, day_type: "saturday")
    other = build_klass(id: 2, day_type: "sunday")

    assert_empty SemesterScheduling::ConflictChecker.klass_conflicts(candidate, against: [ other ])
  end

  test "missing day type is treated conservatively as possibly same day" do
    candidate = build_klass(id: 1, day_type: nil)
    other = build_klass(id: 2, day_type: "saturday")

    conflicts = SemesterScheduling::ConflictChecker.klass_conflicts(candidate, against: [ other ])

    assert_equal 2, conflicts.size
  end

  test "non-overlapping time slots do not conflict" do
    candidate = build_klass(id: 1, time_slot: @slot_one)
    other = build_klass(id: 2, time_slot: @slot_two)

    assert_empty SemesterScheduling::ConflictChecker.klass_conflicts(candidate, against: [ other ])
  end

  test "partially overlapping time slots conflict" do
    overlap = TimeSlot.create!(campuse: campuses(:campuse_1), start_time: "09:00", end_time: "10:00")
    candidate = build_klass(id: 1, time_slot: overlap)
    other = build_klass(id: 2, time_slot: @slot_one)

    conflicts = SemesterScheduling::ConflictChecker.klass_conflicts(candidate, against: [ other ])

    assert_equal 2, conflicts.size
  end

  test "both sides must have a default time slot" do
    candidate = build_klass(id: 1)
    other = build_klass(id: 2, time_slot: nil)

    assert_empty SemesterScheduling::ConflictChecker.klass_conflicts(candidate, against: [ other ])
    assert_empty SemesterScheduling::ConflictChecker.klass_conflicts(build_klass(id: 1, time_slot: nil), against: [ other ])
  end

  test "ignores other semesters and other campuses" do
    candidate = build_klass(id: 1)
    other_semester = build_klass(id: 2, semester: @next_semester)
    assert_empty SemesterScheduling::ConflictChecker.klass_conflicts(candidate, against: [ other_semester ])

    other_campus = build_klass(id: 3, campuse_id: 2, semester: @semester)
    assert_empty SemesterScheduling::ConflictChecker.klass_conflicts(candidate, against: [ other_campus ])
  end

  test "ignores itself and returns empty when candidate has no slot or semester" do
    candidate = build_klass(id: 1)
    assert_empty SemesterScheduling::ConflictChecker.klass_conflicts(candidate, against: [ candidate ])

    assert_empty SemesterScheduling::ConflictChecker.klass_conflicts(
      build_klass(id: 1, time_slot: nil), against: [ build_klass(id: 2) ]
    )
    no_semester = build_klass(id: 1)
    no_semester.semester = nil
    assert_empty SemesterScheduling::ConflictChecker.klass_conflicts(no_semester, against: [ build_klass(id: 2) ])
  end

  test "index_by_id keys classes by id" do
    one = build_klass(id: 1)
    two = build_klass(id: 2)

    indexed = SemesterScheduling::ConflictChecker.index_by_id([ one, two ])

    assert_equal({ 1 => one, 2 => two }, indexed)
  end

  test "batch_by_klass groups conflicts per klass and omits clean klasses" do
    one = build_klass(id: 1, seq: 1)
    two = build_klass(id: 2, seq: 2, teacher: @teacher_two, classroom: @room_two)
    three = build_klass(id: 3, seq: 3, classroom: nil)

    conflicts = SemesterScheduling::ConflictChecker.batch_by_klass([ one, two, three ])

    assert_equal [ 1, 3 ], conflicts.keys.sort
    assert_equal 1, conflicts[1].size
    assert conflicts[1].first.teacher?
    assert_equal three.name, conflicts[1].first.klass_name
    assert_equal one.name, conflicts[1].first.candidate_klass_name
    assert_equal 1, conflicts[3].size
    assert_equal one.name, conflicts[3].first.klass_name
  end

  test "batch_by_klass ignores different day types, phases and non-overlapping slots" do
    saturday = build_klass(id: 10, seq: 10, day_type: "saturday")
    sunday = build_klass(id: 11, seq: 11, day_type: "sunday")
    non_overlap = build_klass(id: 12, seq: 12, time_slot: @slot_two)
    other_phase = build_klass(id: 13, seq: 13, phase: 2)
    unspecified_day = build_klass(id: 14, seq: 14, day_type: nil)

    conflicts = SemesterScheduling::ConflictChecker.batch_by_klass(
      [ saturday, sunday, non_overlap, other_phase ]
    )
    assert_empty conflicts

    conservative = SemesterScheduling::ConflictChecker.batch_by_klass([ saturday, unspecified_day ])
    assert_equal [ saturday.id, unspecified_day.id ].sort, conservative.keys.sort
    assert_equal 2, conservative[saturday.id].size
    assert_equal 2, conservative[unspecified_day.id].size
  end

  test "student conflict struct is not overridable" do
    conflict = SemesterScheduling::ConflictChecker::Conflict.new(
      type: "student", object_name: "合成学员", klass_id: 2, klass_name: "冲突班",
      candidate_klass_id: 1, candidate_klass_name: "候选班", detail: "时段重叠"
    )

    assert conflict.student?
    refute conflict.overridable?
    assert_equal "学员冲突", conflict.type_label
    assert_equal "学员冲突：合成学员（冲突班：冲突班）", conflict.label
    assert_equal "时段重叠", conflict.detail_label
  end
end
