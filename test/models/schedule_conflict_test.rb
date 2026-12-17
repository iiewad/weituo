require "test_helper"

# 学员跨班上课时段冲突的判断口径
class ScheduleConflictTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @semester = semesters(:semester_current)
    @student = students(:student_7_1)
  end

  test "same phase with overlapping default slots conflicts" do
    enrolled = create_klass(seq: 41, time_slot: time_slots(:one))
    target = create_klass(seq: 42, time_slot: time_slots(:one))
    enroll(@student, enrolled)

    assert ScheduleConflict.between?(enrolled, target)
    assert_equal [ enrolled ], ScheduleConflict.conflicting_klasses(@student, target)
    assert_equal [ enrolled.name ], ScheduleConflict.conflicting_klass_names(@student, target)
  end

  test "adjacent or separate slots do not conflict" do
    adjacent = TimeSlot.create!(campuse: @campuse, start_time: "09:30", end_time: "11:00")
    enrolled = create_klass(seq: 43, time_slot: time_slots(:one))
    adjacent_klass = create_klass(seq: 44, time_slot: adjacent)
    separate_klass = create_klass(seq: 45, time_slot: time_slots(:two))
    enroll(@student, enrolled)

    assert_not ScheduleConflict.between?(enrolled, adjacent_klass)
    assert_not ScheduleConflict.between?(enrolled, separate_klass)
    assert_empty ScheduleConflict.conflicting_klasses(@student, adjacent_klass)
  end

  test "different weekend day types do not conflict but a missing day type stays conservative" do
    saturday = create_klass(seq: 46, time_slot: time_slots(:one), day_type: "saturday")
    sunday = create_klass(seq: 47, time_slot: time_slots(:one), day_type: "sunday")
    unspecified = create_klass(seq: 48, time_slot: time_slots(:one))
    enroll(@student, saturday)

    assert_not ScheduleConflict.between?(saturday, sunday)
    assert_empty ScheduleConflict.conflicting_klasses(@student, sunday)
    assert ScheduleConflict.between?(saturday, unspecified)
    assert_equal [ saturday ], ScheduleConflict.conflicting_klasses(@student, unspecified)
  end

  test "classes sharing a daily semester calendar always possibly meet on the same day" do
    daily = @campuse.semesters.create!(name: "按天学期", seq: 9, calendar_type: "daily")
    enrolled = create_klass(seq: 49, time_slot: time_slots(:one), semester: daily)
    target = create_klass(seq: 50, time_slot: time_slots(:one), semester: daily)
    enroll(@student, enrolled)

    assert ScheduleConflict.between?(enrolled, target)
  end

  test "different semesters or phases never conflict" do
    enrolled = create_klass(seq: 51, time_slot: time_slots(:one))
    other_semester = create_klass(seq: 51, time_slot: time_slots(:one), semester: semesters(:semester_next))
    other_phase = create_klass(seq: 52, time_slot: time_slots(:one), phase: 2)
    enroll(@student, enrolled)

    assert_not ScheduleConflict.between?(enrolled, other_semester)
    assert_not ScheduleConflict.between?(enrolled, other_phase)
    assert_empty ScheduleConflict.conflicting_klasses(@student, other_semester)
  end

  test "a class without a default time slot never conflicts" do
    enrolled = create_klass(seq: 53, time_slot: time_slots(:one))
    no_slot = create_klass(seq: 54, time_slot: nil)
    enroll(@student, enrolled)

    assert_not ScheduleConflict.between?(enrolled, no_slot)
    assert_empty ScheduleConflict.conflicting_klasses(@student, no_slot)
  end

  test "only active in-class enrollments participate" do
    enrolled = create_klass(seq: 55, time_slot: time_slots(:one))
    target = create_klass(seq: 56, time_slot: time_slots(:one))
    enrollment = enroll(@student, enrolled)

    enrollment.update!(status: :out)
    assert_empty ScheduleConflict.conflicting_klasses(@student, target)

    enrollment.update!(status: :transfer)
    assert_empty ScheduleConflict.conflicting_klasses(@student, target)

    enrollment.update!(status: :in)
    assert_equal [ enrolled ], ScheduleConflict.conflicting_klasses(@student, target)

    enrollment.archive!
    assert_empty ScheduleConflict.conflicting_klasses(@student, target)
  end

  test "exclude_klass_ids leaves out the source class of a transfer" do
    source = create_klass(seq: 57, time_slot: time_slots(:one))
    target = create_klass(seq: 58, time_slot: time_slots(:one))
    enroll(@student, source)

    assert_equal [ source ], ScheduleConflict.conflicting_klasses(@student, target)
    assert_empty ScheduleConflict.conflicting_klasses(@student, target, exclude_klass_ids: [ source.id ])
  end

  test "batch conflicting student counts mark conflicting classes and ignore clean rosters" do
    overlapping = create_klass(seq: 59, time_slot: time_slots(:one))
    partner = create_klass(seq: 60, time_slot: time_slots(:one))
    separate = create_klass(seq: 61, time_slot: time_slots(:two))
    clean_student = students(:student_7_2)
    out_student = students(:student_7_3)
    enroll(@student, overlapping)
    enroll(@student, partner)
    enroll(clean_student, overlapping)
    enroll(clean_student, separate)
    enroll(out_student, overlapping)
    KlassStudent.create!(semester_klass: partner, student: out_student, status: "out")

    counts = ScheduleConflict.conflicting_student_counts([ overlapping, partner, separate ])

    assert_equal({ overlapping.id => 1, partner.id => 1 }, counts)
  end

  test "batch conflicting student counts check against classes outside the requested subset" do
    visible = create_klass(seq: 62, time_slot: time_slots(:one))
    hidden = create_klass(seq: 63, time_slot: time_slots(:one))
    enroll(@student, visible)
    enroll(@student, hidden)

    assert_equal({ visible.id => 1 }, ScheduleConflict.conflicting_student_counts([ visible ]))
  end

  test "batch conflicting student counts respect day types, phases and non-overlapping slots" do
    saturday = create_klass(seq: 67, time_slot: time_slots(:one), day_type: "saturday")
    sunday = create_klass(seq: 68, time_slot: time_slots(:one), day_type: "sunday")
    other_phase = create_klass(seq: 69, time_slot: time_slots(:one), day_type: "saturday", phase: 2)
    non_overlap = create_klass(seq: 70, time_slot: time_slots(:two), day_type: "saturday")
    same_day = create_klass(seq: 71, time_slot: time_slots(:one), day_type: "saturday")
    enroll(@student, saturday)
    enroll(@student, sunday)
    enroll(@student, other_phase)
    enroll(@student, non_overlap)
    enroll(@student, same_day)

    counts = ScheduleConflict.conflicting_student_counts([ saturday, sunday, other_phase, non_overlap, same_day ])

    assert_equal({ saturday.id => 1, same_day.id => 1 }, counts)
  end

  test "conflicting class names by student only lists active conflicts" do
    target = create_klass(seq: 64, time_slot: time_slots(:one), day_type: "saturday")
    conflicting = create_klass(seq: 65, time_slot: time_slots(:one), day_type: "saturday")
    sunday = create_klass(seq: 66, time_slot: time_slots(:one), day_type: "sunday")
    clean_student = students(:student_7_2)
    enroll(@student, target)
    enroll(@student, conflicting)
    enroll(@student, sunday)
    enroll(clean_student, target)
    KlassStudent.create!(semester_klass: conflicting, student: clean_student, status: "out")

    names = ScheduleConflict.conflicting_klass_names_by_student(
      target, student_ids: [ @student.id, clean_student.id ]
    )

    assert_equal({ @student.id => [ conflicting.name ] }, names)
  end

  private
    def create_klass(seq:, time_slot:, semester: @semester, phase: 1, day_type: nil)
      SemesterKlass.create!(
        campuse: @campuse, semester: semester, grade: grades(:grade_7), subject: subjects(:math),
        teacher: teachers(:math_teacher_1), genre: "TG", phase: phase, seq: seq, times: 1,
        time_slot: time_slot, day_type: day_type
      )
    end

    def enroll(student, klass)
      KlassStudent.create!(semester_klass: klass, student: student, status: "in")
    end
end
