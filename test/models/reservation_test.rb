require "test_helper"

class ReservationTest < ActiveSupport::TestCase
  def build(attributes = {})
    Reservation.new(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_8), teacher: teachers(:math_teacher_1), genre: "JY", **attributes
    )
  end

  test "one reservation per student, semester and subject" do
    build.save!

    duplicate = build(grade: grades(:grade_7))
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:student_id], "该学员已预留该学期同科目"

    assert build(subject: subjects(:eng), teacher: teachers(:eng_teacher_1)).valid?
  end

  test "teacher is optional until a class is generated" do
    reservation = build(teacher: nil, source_semester: semesters(:semester_previous), source_semester_klass: semester_klasses(:sk_math_1))

    assert reservation.valid?

    reservation.save!
    assert_equal semesters(:semester_previous), reservation.source_semester
    assert_nil build.source_semester
  end

  test "source semester survives deleting the source class" do
    reservation = build(source_semester: semesters(:semester_previous), source_semester_klass: semester_klasses(:sk_math_1))
    reservation.save!

    semester_klasses(:sk_math_1).destroy!

    assert_nil reservation.reload.source_semester_klass
    assert_equal semesters(:semester_previous), reservation.source_semester
  end

  test "rejects an unknown genre" do
    reservation = build(genre: "XX")

    assert_not reservation.valid?
    assert_includes reservation.errors.attribute_names, :genre
  end

  test "pending until a class is generated" do
    reservation = build
    reservation.save!
    assert Reservation.pending.exists?(reservation.id)

    reservation.update!(semester_klass: semester_klasses(:sk_math_1))
    assert_not Reservation.pending.exists?(reservation.id)  end

  test "generated class follows the source class phase" do
    assert_equal 1, build.phase

    second_phase = SemesterKlass.create!(
      campuse: campuses(:campuse_1), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      seq: 5, genre: "TG", grade: grades(:grade_7), semester: semesters(:semester_current), times: 1, phase: 2
    )
    assert_equal 2, build(source_semester_klass: second_phase).phase
  end

  test "deleting a semester with reservations is refused" do
    build.save!
    reservation_count = Reservation.count
    semester = semesters(:semester_next)

    assert_raises(ActiveRecord::RecordNotDestroyed) { semester.destroy! }

    assert_equal reservation_count, Reservation.count
    assert_match "业务数据", semester.errors.full_messages.join
  end

  test "editable_grade_list matches editable_grades on the preloaded path" do
    with_source = build(
      student: students(:student_7_2), source_semester: semesters(:semester_previous),
      source_semester_klass: semester_klasses(:sk_math_1)
    )
    with_source.save!
    loaded = Reservation.includes(student: { campuse: :grades }, source_semester_klass: :grade).find(with_source.id)

    assert_kind_of ActiveRecord::Relation, with_source.editable_grades
    assert_equal with_source.editable_grades.map(&:id), loaded.editable_grade_list.map(&:id)
    assert_equal [ grades(:grade_7).id, grades(:grade_8).id ].sort, loaded.editable_grade_list.map(&:id).sort

    without_source = build(student: students(:student_7_3))
    without_source.save!
    loaded_without_source = Reservation.includes(student: { campuse: :grades }, source_semester_klass: :grade)
      .find(without_source.id)
    assert_equal without_source.editable_grades.map(&:id), loaded_without_source.editable_grade_list.map(&:id)
    assert_equal 3, loaded_without_source.editable_grade_list.size
  end

  test "editable_grade_list has no next grade for a top grade source" do
    top_source = SemesterKlass.create!(
      campuse: campuses(:campuse_1), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      semester: semesters(:semester_previous), grade: grades(:grade_9), genre: "TG", seq: 1, times: 1
    )
    reservation = build(
      student: students(:student_7_4), source_semester: semesters(:semester_previous),
      source_semester_klass: top_source
    )
    reservation.save!
    loaded = Reservation.includes(student: { campuse: :grades }, source_semester_klass: :grade).find(reservation.id)

    assert_equal [ grades(:grade_9).id ], loaded.editable_grade_list.map(&:id)
  end
end
