require "test_helper"

class SemesterKlassTest < ActiveSupport::TestCase
  test "join_klass fills absences before the entry course and attendances after it" do
    sk = semester_klasses(:sk_math_1)
    sk.courses.order(:seq).limit(4).each(&:start!)
    student = students(:student_7_2)

    student.join_klass(sk, course_seq: 4)

    ks = sk.klass_students.find_by!(student_id: student.id)
    sk.courses.where("seq < ?", 4).each do |row|
      assert_equal "absent", row.attendances.find_by!(klass_student_id: ks.id).status
    end
    assert_equal "normal", sk.courses.find_by!(seq: 4).attendances.find_by!(klass_student_id: ks.id).status
  end

  test "join_klass can skip backfilling absences for transfers" do
    sk = semester_klasses(:sk_math_1)
    sk.courses.find_by!(seq: 1).start!
    student = students(:student_7_2)

    student.join_klass(sk, course_seq: 3, mark_previous_absent: false)

    ks = sk.klass_students.find_by!(student_id: student.id)
    [ 1, 2, 3 ].each do |seq|
      assert_nil sk.courses.find_by!(seq: seq).attendances.find_by(klass_student_id: ks.id)
    end
  end

  test "creates times courses after create" do
    sk = SemesterKlass.create!(
      campuse: campuses(:campuse_1),
      subject: subjects(:math),
      teacher: teachers(:math_teacher_1),
      semester: semesters(:semester_previous),
      grade: grades(:grade_7),
      genre: "JY",
      seq: 99,
      times: 3
    )

    assert_equal 3, sk.courses.count
    assert_equal [ 1, 2, 3 ], sk.courses.order(:seq).pluck(:seq)
  end

  test "increasing times adds the missing courses" do
    sk = semester_klasses(:sk_math_3)
    assert_equal 16, sk.courses.count

    sk.update!(times: 20)

    assert_equal (1..20).to_a, sk.courses.order(:seq).pluck(:seq)
  end

  test "decreasing times removes the extra unstarted courses" do
    sk = semester_klasses(:sk_math_3)

    sk.update!(times: 12)

    assert_equal (1..12).to_a, sk.courses.order(:seq).pluck(:seq)
  end

  test "times cannot drop below the started courses" do
    sk = semester_klasses(:sk_math_3)
    sk.courses.find_by!(seq: 1).start!
    sk.courses.find_by!(seq: 2).start!

    assert_not sk.update(times: 1)
    assert_includes sk.errors[:times], "已有 2 个课次开课，不能小于该值"
    assert_equal 16, sk.reload.times
    assert_equal 16, sk.courses.count
  end

  test "grade cannot change once the class has students" do
    sk = semester_klasses(:sk_math_1)

    assert_not sk.update(grade_id: grades(:grade_8).id)
    assert_includes sk.errors[:grade_id], "班级已有学员，不能修改年级"
    assert_equal grades(:grade_7), sk.reload.grade
  end

  test "grade can change while the class is empty" do
    sk = semester_klasses(:sk_math_3)

    assert sk.update(grade_id: grades(:grade_8).id)
    assert_equal grades(:grade_8), sk.reload.grade
  end

  test "subject genre and times cannot change once the class has students" do
    sk = semester_klasses(:sk_math_1)

    assert_not sk.update(subject_id: subjects(:eng).id)
    assert_includes sk.errors[:subject_id], "班级已有学员，不能修改科目"

    sk.reload
    assert_not sk.update(genre: "JY")
    assert_includes sk.errors[:genre], "班级已有学员，不能修改班型"

    sk.reload
    assert_not sk.update(times: 20)
    assert_includes sk.errors[:times], "班级已有学员，不能修改课次数"
    assert_equal 16, sk.reload.times
  end

  test "ended when every course has a start date" do
    sk = semester_klasses(:sk_math_1)
    assert_not sk.ended?

    sk.courses.update_all(start_date: Date.today)
    assert sk.ended?
  end

  test "next seq increments and skips numbers containing 4" do
    sk = semester_klasses(:sk_math_1)
    attrs = {
      campuse_id: sk.campuse_id, semester_id: sk.semester_id,
      grade_id: sk.grade_id, subject_id: sk.subject_id, genre: sk.genre
    }

    # 现有 sk_math_1 序号为 1
    assert_equal 2, SemesterKlass.next_seq(**attrs)

    sk.update_column(:seq, 3)
    assert_equal 5, SemesterKlass.next_seq(**attrs)
  end

  test "name is built from phase, grade, subject, genre and seq" do
    assert_equal "一期7数提1", semester_klasses(:sk_math_1).name
  end

  test "each genre gets a distinct badge color" do
    classes = SemesterKlass::GENRE_MAP.values.map { |genre| SemesterKlass.new(genre: genre).genre_badge_class }
    assert_equal classes.uniq.size, classes.size
    assert_equal "badge-primary", SemesterKlass.new(genre: "TG").genre_badge_class
    assert_equal "badge-ghost", SemesterKlass.new(genre: "其他").genre_badge_class
  end

  test "phase allows the same genre and seq twice in one semester" do
    sk = semester_klasses(:sk_math_3)
    duplicate = SemesterKlass.new(
      semester: sk.semester, campuse: sk.campuse, grade: sk.grade, subject: sk.subject,
      teacher: sk.teacher, genre: sk.genre, seq: sk.seq, times: 4, phase: 2
    )

    assert duplicate.valid?, duplicate.errors.full_messages.to_sentence
    assert duplicate.save
    assert_equal "二期#{sk.name.delete_prefix("一期")}", duplicate.name
  end

  test "same phase still rejects a duplicate combination" do
    sk = semester_klasses(:sk_math_3)
    duplicate = SemesterKlass.new(
      semester: sk.semester, campuse: sk.campuse, grade: sk.grade, subject: sk.subject,
      teacher: sk.teacher, genre: sk.genre, seq: sk.seq, times: 4, phase: 1
    )

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:seq], "同年级 / 科目 / 班型 / 阶段下已存在该序号，不可重复"
  end

  test "next seq is scoped by phase" do
    sk = semester_klasses(:sk_math_3)
    attrs = {
      campuse_id: sk.campuse_id, semester_id: sk.semester_id,
      grade_id: sk.grade_id, subject_id: sk.subject_id, genre: sk.genre
    }

    SemesterKlass.create!(
      semester: sk.semester, campuse: sk.campuse, grade: sk.grade, subject: sk.subject,
      teacher: sk.teacher, genre: sk.genre, seq: 7, times: 1, phase: 2
    )

    # 一期已有 1、2、3；下一个是 4，含 4 跳到 5
    assert_equal 5, SemesterKlass.next_seq(**attrs, phase: 1)
    assert_equal 8, SemesterKlass.next_seq(**attrs, phase: 2)
  end

  test "phase cannot change once the class has students" do
    sk = semester_klasses(:sk_math_1)

    assert_not sk.update(phase: 2)
    assert_includes sk.errors[:phase], "班级已有学员，不能修改阶段"
    assert_equal 1, sk.reload.phase
  end

  test "phase can change while the class is empty" do
    sk = semester_klasses(:sk_math_3)

    assert sk.update(phase: 2)
    assert_equal "二期7数提3", sk.reload.name
  end

  test "active and inactive students" do
    sk = semester_klasses(:sk_math_1)
    assert_equal [ "7_学生1" ], sk.current_active_students.pluck(:name)
    assert_empty sk.inactive_students

    klass_students(:ks_1).update!(status: "out")

    assert_empty sk.current_active_students
    assert_equal [ "7_学生1" ], sk.inactive_students.pluck(:name)
  end

  test "validates unique class combination within a semester" do
    sk = semester_klasses(:sk_math_1)
    duplicate = SemesterKlass.new(
      campuse: sk.campuse, subject: sk.subject, teacher: sk.teacher,
      semester: sk.semester, grade: sk.grade, genre: sk.genre, seq: sk.seq, times: sk.times
    )

    assert_not duplicate.valid?
    assert duplicate.errors[:seq].any?
  end

  test "rejects a subject that differs from the teacher subject" do
    sk = semester_klasses(:sk_math_1)
    sk.subject = subjects(:eng)

    assert_not sk.valid?
    assert_includes sk.errors[:subject_id], "与教师科目不一致"
  end

  test "ransackable attributes and associations are declared" do
    assert_includes SemesterKlass.ransackable_attributes, "grade_id"
    assert_includes SemesterKlass.ransackable_associations, "courses"
    assert_includes SemesterKlass.ransackable_associations, "campuse"
  end

  test "classroom is optional and must belong to the same campus" do
    sk = semester_klasses(:sk_math_3)

    assert sk.update(classroom: classrooms(:one))
    assert_equal classrooms(:one), sk.reload.classroom

    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")
    foreign = Classroom.create!(campuse: other_campuse, name: "外区教室")
    assert_not sk.update(classroom: foreign)
    assert_includes sk.errors[:classroom_id], "与班级不属于同一校区"

    sk.classroom_id = 999_999
    assert_not sk.valid?
    assert_includes sk.errors[:classroom_id], "教室不存在"

    assert sk.update(classroom: nil)
  end

  test "changing the default classroom does not write course overrides" do
    sk = semester_klasses(:sk_math_1)

    sk.update!(classroom: classrooms(:one))

    assert sk.courses.pluck(:classroom_id).all?(&:nil?)
  end

  test "time slot is optional and must belong to the same campus" do
    sk = semester_klasses(:sk_math_3)

    assert sk.update(time_slot: time_slots(:one))
    assert_equal time_slots(:one), sk.reload.time_slot

    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")
    foreign = TimeSlot.create!(campuse: other_campuse, start_time: "14:00", end_time: "15:30")
    assert_not sk.update(time_slot: foreign)
    assert_includes sk.errors[:time_slot_id], "与班级不属于同一校区"

    sk.time_slot_id = 999_999
    assert_not sk.valid?
    assert_includes sk.errors[:time_slot_id], "时段不存在"

    assert sk.update(time_slot: nil)
  end

  test "changing the default time slot does not write course overrides" do
    sk = semester_klasses(:sk_math_1)

    sk.update!(time_slot: time_slots(:one))

    assert sk.courses.pluck(:time_slot_id).all?(&:nil?)
  end

  test "day type is optional and limited to saturday or sunday" do
    sk = semester_klasses(:sk_math_3)

    assert sk.update(day_type: "sunday")
    assert_equal "sunday", sk.reload.day_type

    assert sk.update(day_type: nil)
    assert sk.update(day_type: "")
    assert_nil sk.reload.day_type
    assert_not sk.update(day_type: "all")
    assert sk.errors[:day_type].any?
  end

  test "calendar dates follow the bound day type and semester calendar type" do
    sk = semester_klasses(:sk_math_2)

    assert_equal "saturday", sk.calendar_day_type
    assert_equal Date.new(2026, 9, 5), sk.calendar_dates[1]

    sk.update_column(:day_type, "sunday")
    assert_equal Date.new(2026, 9, 6), sk.calendar_dates[1]
    assert_equal Date.new(2026, 9, 20), sk.calendar_dates[2]

    sk.update_column(:day_type, nil)
    assert_nil sk.calendar_day_type
    assert_equal({}, sk.calendar_dates)

    daily_semester = Semester.create!(
      campuse: campuses(:campuse_1), name: "2027 寒假学期", seq: 9, calendar_type: "daily"
    )
    daily_semester.semester_calendar_entries.create!(seq: 1, day_type: "phase1", date: Date.new(2027, 1, 20))
    daily_semester.semester_calendar_entries.create!(seq: 1, day_type: "phase2", date: Date.new(2027, 2, 20))
    daily_klass = SemesterKlass.create!(
      campuse: campuses(:campuse_1), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      semester: daily_semester, grade: grades(:grade_7), genre: "JY", seq: 1, times: 1
    )

    assert_equal "phase1", daily_klass.calendar_day_type
    assert_equal({ 1 => Date.new(2027, 1, 20) }, daily_klass.calendar_dates)

    daily_klass.update_column(:phase, 2)
    assert_equal "phase2", daily_klass.calendar_day_type
    assert_equal({ 1 => Date.new(2027, 2, 20) }, daily_klass.calendar_dates)
  end
end
