require "test_helper"

class GradeDirectorAssignmentTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @semester = semesters(:semester_current)
    @student = students(:student_7_1)
  end

  test "assigns the student to the highest genre class" do
    tg = create_director("提高班主任", genres: [ "TG" ])
    jy = create_director("精英班主任", genres: [ "JY" ])

    assert_equal tg, @student.grade_director

    klass = create_klass(genre: "JY")
    KlassStudent.create!(semester_klass: klass, student: @student, status: "in")

    assert_equal jy, @student.grade_director
  end

  test "prefers the student's current grade when the highest genre spans grades" do
    grade7_director = create_director("七年级主任", genres: [ "TG" ], grades: [ grades(:grade_7).id ])
    grade8_director = create_director("八年级主任", genres: [ "TG" ], grades: [ grades(:grade_8).id ])

    grade8_klass = SemesterKlass.create!(
      campuse: @campuse, semester: @semester, grade: grades(:grade_8),
      subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", phase: 1, seq: 1, times: 1
    )
    KlassStudent.create!(semester_klass: grade8_klass, student: @student, status: "in")

    assert_equal grade7_director, @student.grade_director

    @student.update!(grade_id: grades(:grade_8).id)

    assert_equal grade8_director, @student.grade_director
  end

  test "recalculates after the highest genre enrollment is withdrawn" do
    create_director("提高班主任", genres: [ "TG" ])
    jy = create_director("精英班主任", genres: [ "JY" ])
    klass = create_klass(genre: "JY")
    klass_student = KlassStudent.create!(semester_klass: klass, student: @student, status: "in")

    assert_equal jy, @student.grade_director

    klass_student.update!(status: "out")

    assert_equal "提高班主任", @student.grade_director.name
  end

  test "refreshes after quitting the highest genre class through attendance" do
    tg = create_director("提高班主任", genres: [ "TG" ])
    jy = create_director("精英班主任", genres: [ "JY" ])
    klass = create_klass(genre: "JY")
    klass_student = KlassStudent.create!(semester_klass: klass, student: @student, status: "in")
    course = klass.courses.first
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student:, status: "normal")

    assert_equal jy, @student.grade_director

    attendance.mark_quit!

    assert_equal tg, @student.reload.grade_director
  end

  test "refreshes after transferring the highest genre class" do
    jy = create_director("精英班主任", genres: [ "JY" ])
    xq = create_director("兴趣班主任", genres: [ "XQ" ])
    source = create_klass(genre: "JY")
    source_ks = KlassStudent.create!(semester_klass: source, student: @student, status: "in")
    course = source.courses.first
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student: source_ks, status: "normal")
    target = create_klass(genre: "XQ")

    assert_equal jy, @student.grade_director

    Attendance.transaction do
      attendance.mark_transfer!
      @student.join_klass(target, transfer_from: source)
    end

    assert_equal xq, @student.reload.grade_director
  end

  test "ignores archived and transfer enrollments" do
    tg = create_director("提高班主任", genres: [ "TG" ])
    jy = create_director("精英班主任", genres: [ "JY" ])
    klass = create_klass(genre: "JY")
    klass_student = KlassStudent.create!(semester_klass: klass, student: @student, status: "in")

    klass_student.update!(status: "transfer")
    assert_equal tg, @student.grade_director

    klass_student.update!(status: "in", archived_at: Time.current)
    assert_equal tg, @student.grade_director
  end

  test "does not fall back when the highest genre has no director" do
    create_director("提高班主任", genres: [ "TG" ])
    klass = create_klass(genre: "CC")
    KlassStudent.create!(semester_klass: klass, student: @student, status: "in")

    assert_nil @student.grade_director
  end

  test "falls back to the previous semester when the current semester has no enrollment" do
    director = create_director("提高班主任", genres: [ "TG" ])
    old_klass = SemesterKlass.create!(
      campuse: @campuse, semester: semesters(:semester_previous), grade: grades(:grade_7),
      subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", phase: 1, seq: 20, times: 1
    )
    other_student = students(:student_7_2)
    KlassStudent.create!(semester_klass: old_klass, student: other_student, status: "in")

    assert_equal director, other_student.grade_director
  end

  test "skips semesters without enrollment when looking back" do
    director = create_director("提高班主任", genres: [ "TG" ])
    old_klass = SemesterKlass.create!(
      campuse: @campuse, semester: semesters(:semester_previous), grade: grades(:grade_7),
      subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", phase: 1, seq: 21, times: 1
    )
    other_student = students(:student_7_2)
    KlassStudent.create!(semester_klass: old_klass, student: other_student, status: "in")
    future = Semester.create!(campuse: @campuse, name: "future", seq: 10)

    assignments = GradeDirectorAssignment.for_students(
      [ other_student.id ], campuse: @campuse, semester: future
    )

    assert_equal director, assignments[other_student.id]
  end

  test "keeps the semester's highest genre manager after every current class is withdrawn" do
    create_director("提高班主任", genres: [ "TG" ])
    jy = create_director("精英班主任", genres: [ "JY" ])
    jy_row = KlassStudent.create!(
      semester_klass: create_klass(genre: "JY"), student: @student, status: "in"
    )

    assert_equal jy, @student.grade_director

    jy_row.update!(status: "out")
    assert_equal "提高班主任", @student.grade_director.name

    klass_students(:ks_2).update!(status: "out")

    assert_equal jy, @student.grade_director
  end

  test "uses the class's manager when the only current enrollment was transferred out" do
    jy = create_director("精英班主任", genres: [ "JY" ])
    other_student = students(:student_7_2)
    KlassStudent.create!(
      semester_klass: create_klass(genre: "JY"), student: other_student, status: "transfer"
    )

    assert_equal jy, other_student.grade_director
  end

  test "returns assignments for a batch of students" do
    director = create_director("提高班主任", genres: [ "TG" ])

    assignments = GradeDirectorAssignment.for_students(
      [ @student.id, students(:student_7_2).id ], campuse: @campuse, semester: @semester
    )

    assert_equal director, assignments[@student.id]
    assert_nil assignments[students(:student_7_2).id]
  end

  test "manager with matching grade and genre is the student's manager" do
    manager = create_manager("管理员甲", genres: [ "TG" ])

    assert_equal manager, @student.grade_director
  end

  test "highest genre manager wins over a lower genre grade director" do
    create_director("提高班主任", genres: [ "TG" ])
    jy_manager = create_manager("精英管理员", genres: [ "JY" ])
    klass = create_klass(genre: "JY")
    KlassStudent.create!(semester_klass: klass, student: @student, status: "in")

    assert_equal jy_manager, @student.grade_director
  end

  test "manager with no matching genre leaves the student unassigned" do
    create_manager("管理员甲", genres: [ "JY" ])

    assert_nil @student.grade_director
  end

  test "assigns a never-enrolled student to the creator" do
    director = create_director("录入班主任", genres: [ "TG" ])
    student = Student.create!(name: "新录入", campuse: @campuse, grade: grades(:grade_7), created_by: director)

    assert_equal director, student.grade_director
  end

  test "does not assign a never-enrolled student to a creator outside their grades" do
    director = create_director("八年级主任", genres: [ "TG" ], grades: [ grades(:grade_8).id ])
    student = Student.create!(name: "外年级新录入", campuse: @campuse, grade: grades(:grade_7), created_by: director)

    assert_nil student.grade_director
  end

  test "does not assign a never-enrolled student to an admin creator" do
    admin = User.create!(name: "校务管理员", password: "password")
    UserCampuse.create!(user: admin, campuse: @campuse, role: "admin", grade_ids: [ grades(:grade_7).id ])
    student = Student.create!(name: "管理员录入", campuse: @campuse, grade: grades(:grade_7), created_by: admin)

    assert_nil student.grade_director
  end

  test "keeps a student with an unmanaged class unassigned instead of using the creator" do
    creator = create_director("录入班主任", genres: [ "TG" ])
    @student.update!(created_by: creator)
    KlassStudent.create!(semester_klass: create_klass(genre: "CC"), student: @student, status: "in")

    assert_nil @student.reload.grade_director
  end

  test "class ownership wins over the student's creator" do
    tg = create_director("提高班主任", genres: [ "TG" ])
    creator = create_director("录入班主任", genres: [ "JY" ])
    @student.update!(created_by: creator)
    klass = create_klass(genre: "TG")
    KlassStudent.create!(semester_klass: klass, student: @student, status: "in")

    assert_equal tg, @student.reload.grade_director
  end

  private
    def create_manager(name, genres:, grades: [ grades(:grade_7).id ])
      user = User.create!(name:, password: "password")
      UserCampuse.create!(
        user:, campuse: @campuse, role: "manager",
        grade_ids: grades, genre_ids: genres
      )
      user
    end

    def create_director(name, genres:, grades: [ grades(:grade_7).id ])
      user = User.create!(name:, password: "password")
      UserCampuse.create!(
        user:, campuse: @campuse, role: "grade_director",
        grade_ids: grades, genre_ids: genres
      )
      user
    end

    def create_klass(genre:)
      SemesterKlass.create!(
        campuse: @campuse, semester: @semester, grade: grades(:grade_7),
        subject: subjects(:math), teacher: teachers(:math_teacher_1),
        genre:, phase: 1, seq: 1, times: 1
      )
    end
end
