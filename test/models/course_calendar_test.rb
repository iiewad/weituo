require "test_helper"

class CourseCalendarTest < ActiveSupport::TestCase
  test "unstarted weekend class shows planned entries from the calendar" do
    entries = calendar_for(semester_klasses(:sk_math_2)).entries(september_range)

    assert_equal [ Date.new(2026, 9, 5), Date.new(2026, 9, 12), Date.new(2026, 9, 19) ],
      entries.map(&:date)
    assert entries.all?(&:planned?)
    assert_equal [ 1, 2, 3 ], entries.map { |entry| entry.course.seq }
  end

  test "sunday class uses sunday entries and falls back to saturday plus one day" do
    klass = semester_klasses(:sk_math_3)
    klass.update!(day_type: "sunday")

    entries = calendar_for(klass).entries(september_range)

    assert_equal [ 1, 2, 3 ], entries.map { |entry| entry.course.seq }
    assert_equal [ Date.new(2026, 9, 6), Date.new(2026, 9, 20), Date.new(2026, 9, 20) ],
      entries.map(&:date)
  end

  test "daily semester uses phase entries per klass phase" do
    semester = Semester.create!(
      campuse: campuses(:campuse_1), name: "暑期学期", seq: 4, current: false, calendar_type: "daily"
    )
    SemesterCalendarEntry.create!(semester: semester, seq: 1, day_type: "phase1", date: Date.new(2026, 7, 1))
    SemesterCalendarEntry.create!(semester: semester, seq: 2, day_type: "phase1", date: Date.new(2026, 7, 2))
    SemesterCalendarEntry.create!(semester: semester, seq: 1, day_type: "phase2", date: Date.new(2026, 7, 20))
    SemesterCalendarEntry.create!(semester: semester, seq: 2, day_type: "phase2", date: Date.new(2026, 7, 21))
    klass = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semester, subject: subjects(:math),
      teacher: teachers(:math_teacher_1), grade: grades(:grade_7), seq: 1, genre: "TG", phase: 1, times: 2
    )

    entries = calendar_for(klass, semester: semester).entries(Date.new(2026, 7, 1)..Date.new(2026, 7, 31))

    assert_equal [ Date.new(2026, 7, 1), Date.new(2026, 7, 2) ], entries.map(&:date)
    assert entries.all?(&:planned?)

    phase2_klass = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semester, subject: subjects(:math),
      teacher: teachers(:math_teacher_1), grade: grades(:grade_7), seq: 2, genre: "TG", phase: 2, times: 2
    )

    phase2_entries = calendar_for(phase2_klass, semester: semester).entries(Date.new(2026, 7, 1)..Date.new(2026, 7, 31))

    assert_equal "phase2", phase2_klass.calendar_day_type
    assert_equal [ Date.new(2026, 7, 20), Date.new(2026, 7, 21) ], phase2_entries.map(&:date)
  end

  test "class without day type or without calendar entry is skipped" do
    no_day_type = calendar_for(semester_klasses(:sk_math_3)).entries(september_range)
    assert_empty no_day_type

    # sk_math_2 的 4-16 课次在校历里没有日期，只展示 1-3
    entries = calendar_for(semester_klasses(:sk_math_2)).entries(Date.new(2026, 9, 1)..Date.new(2026, 12, 31))
    assert_equal [ 1, 2, 3 ], entries.map { |entry| entry.course.seq }
  end

  test "started course uses its actual date and is not repeated as planned" do
    courses(:sk_2_course_1).update!(start_date: Date.new(2026, 9, 8))

    entries = calendar_for(semester_klasses(:sk_math_2)).entries(september_range)

    assert_equal [ Date.new(2026, 9, 8), Date.new(2026, 9, 12), Date.new(2026, 9, 19) ],
      entries.map(&:date)
    first = entries.first
    assert_not first.planned?
    assert_equal 1, first.course.seq
    assert_equal [ true, true ], entries.drop(1).map(&:planned?)
  end

  test "rescheduled course only appears on the new date" do
    course = courses(:sk_2_course_1)
    course.update!(start_date: Date.new(2026, 9, 8))
    course.reschedule!(Date.new(2026, 9, 15))

    calendar = calendar_for(semester_klasses(:sk_math_2))
    assert_empty calendar.entries(Date.new(2026, 9, 5)..Date.new(2026, 9, 5))

    entries = calendar.entries(Date.new(2026, 9, 15)..Date.new(2026, 9, 15))
    assert_equal [ Date.new(2026, 9, 15) ], entries.map(&:date)
    assert_equal [ 1 ], entries.map { |entry| entry.course.seq }
  end

  test "entries are sorted by start time when classes share a date" do
    klass_two = semester_klasses(:sk_math_2)
    klass_two.update!(time_slot: time_slots(:two))
    klass_three = semester_klasses(:sk_math_3)
    klass_three.update!(day_type: "saturday", time_slot: time_slots(:one))

    entries = CourseCalendar.new(
      semester: semesters(:semester_current), klasses: [ klass_two, klass_three ]
    ).entries(Date.new(2026, 9, 5)..Date.new(2026, 9, 5))

    assert_equal [ klass_three.id, klass_two.id ], entries.map { |entry| entry.course.semester_klass_id }
  end

  test "entry is in progress only when started today within its time slot" do
    klass = semester_klasses(:sk_math_2)
    klass.update!(time_slot: time_slots(:one))
    courses(:sk_2_course_1).update!(start_date: Date.new(2026, 9, 5))
    entry = calendar_for(klass).entries(Date.new(2026, 9, 5)..Date.new(2026, 9, 5)).first

    assert entry.in_progress?(Time.utc(2026, 9, 5, 8, 0, 0))
    assert entry.in_progress?(Time.utc(2026, 9, 5, 9, 29, 59))
    assert_not entry.in_progress?(Time.utc(2026, 9, 5, 7, 59, 59))
    assert_not entry.in_progress?(Time.utc(2026, 9, 5, 9, 30, 0))
    assert_not entry.in_progress?(Time.utc(2026, 9, 6, 8, 30, 0))
  end

  test "planned entry and entry without time slot are never in progress" do
    klass = semester_klasses(:sk_math_2)
    klass.update!(time_slot: time_slots(:one))
    planned_entry = calendar_for(klass).entries(Date.new(2026, 9, 5)..Date.new(2026, 9, 5)).first
    assert_not planned_entry.in_progress?(Time.utc(2026, 9, 5, 8, 30, 0))

    klass.update!(time_slot: nil)
    courses(:sk_2_course_1).update!(start_date: Date.new(2026, 9, 5))
    started_entry = calendar_for(klass).entries(Date.new(2026, 9, 5)..Date.new(2026, 9, 5)).first
    assert_not started_entry.in_progress?(Time.utc(2026, 9, 5, 8, 30, 0))
  end

  private
    def calendar_for(klass, semester: semesters(:semester_current))
      CourseCalendar.new(semester: semester, klasses: [ klass ])
    end

    def september_range
      Date.new(2026, 9, 1)..Date.new(2026, 9, 30)
    end
end
