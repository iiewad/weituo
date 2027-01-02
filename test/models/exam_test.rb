require "test_helper"

class ExamTest < ActiveSupport::TestCase
  test "activating a current-semester exam makes it current for its covered grades" do
    exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "阶段测试", grade_ids: [ grades(:grade_7).id, grades(:grade_8).id, grades(:grade_9).id ]
    )

    exam.activate!

    assert exam.reload.current?
    assert exam.current_for?(grades(:grade_7).id)
    assert_not exams(:exam_current).reload.current?
    assert_equal exam, Exam.current_for(campuses(:campuse_1).id, grades(:grade_7).id)
  end

  test "activating an exam outside the current semester is rejected" do
    assert_raises(SemesterWritePolicy::Denied) { exams(:exam_previous).activate! }

    assert exams(:exam_current).reload.current?, "被拒的激活不应改动当前考试指针"
  end

  test "deleting the current exam removes it from current exams" do
    exams(:exam_current).destroy!

    assert_nil Exam.current_for(campuses(:campuse_1).id, grades(:grade_7).id)
    assert_empty Exam.current_exams(campuses(:campuse_1).id)
  end

  test "exam type defaults to weekly and accepts preset types" do
    exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "类型默认考试", grade_ids: [ grades(:grade_7).id ]
    )
    assert_equal "weekly", exam.exam_type
    assert_equal "周测", exam.exam_type_label

    assert exam.update(exam_type: "midterm")
    assert_equal "期中", exam.exam_type_label
  end

  test "exam type rejects unknown values" do
    exam = Exam.new(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "类型非法考试", grade_ids: [ grades(:grade_7).id ], exam_type: "unknown"
    )

    assert_not exam.valid?
    assert exam.errors[:exam_type].any?
  end

  test "name is unique when covered grades overlap" do
    duplicate = Exam.new(
      campuse: campuses(:campuse_1),
      semester: semesters(:semester_current),
      name: exams(:exam_current).name,
      grade_ids: [ grades(:grade_7).id ]
    )

    assert_not duplicate.valid?
    assert duplicate.errors[:name].any?
  end

  test "the same name can be used when covered grades do not overlap" do
    Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "月考", grade_ids: [ grades(:grade_7).id ]
    )

    other_grade = Exam.new(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "月考", grade_ids: [ grades(:grade_8).id ]
    )

    assert other_grade.valid?, other_grade.errors.full_messages.join("；")
  end

  test "the same name can be used in another semester" do
    exam = Exam.new(
      campuse: campuses(:campuse_1),
      semester: semesters(:semester_previous),
      name: exams(:exam_current).name,
      grade_ids: [ grades(:grade_7).id ]
    )

    assert exam.valid?, exam.errors.full_messages.join("；")
  end

  test "semester must belong to the same campus" do
    other_campuse = Campuse.create!(name: "第二校区", school: schools(:school_1))
    exam = Exam.new(
      campuse: other_campuse, semester: semesters(:semester_current),
      name: "跨校区考试", grade_ids: [ grades(:grade_7).id ]
    )

    assert_not exam.valid?
    assert_includes exam.errors[:semester_id], "与校区不一致"
  end

  test "an exam must cover at least one grade" do
    exam = Exam.new(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "无年级考试", grade_ids: []
    )

    assert_not exam.valid?
    assert_includes exam.errors[:grade_ids], "至少覆盖一个年级"
  end

  test "covered grades must belong to the campus" do
    other_campuse = Campuse.create!(name: "第二校区", school: schools(:school_1))
    exam = Exam.new(
      campuse: other_campuse, semester: semesters(:semester_current),
      name: "跨校区年级", grade_ids: [ grades(:grade_7).id ]
    )

    assert_not exam.valid?
    assert_includes exam.errors[:grade_ids], "包含不属于当前校区的年级"
  end

  test "cohort only includes in-class students of the exam semester" do
    cohort_ids = exams(:exam_current).cohort.pluck(:id)

    assert_includes cohort_ids, students(:student_7_1).id
    assert_not_includes cohort_ids, students(:student_7_2).id
  end

  test "cohort only includes the covered grades" do
    exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "七年级考试", grade_ids: [ grades(:grade_7).id ]
    )
    klass = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_8), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", phase: 1, seq: 1, times: 16
    )
    KlassStudent.create!(semester_klass: klass, student: students(:student_8_1), status: "in")

    cohort_ids = exam.cohort.pluck(:id)

    assert_includes cohort_ids, students(:student_7_1).id
    assert_not_includes cohort_ids, students(:student_8_1).id
  end

  test "cohort keeps a recorded student promoted out of the covered grades" do
    exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "七年级考试", grade_ids: [ grades(:grade_7).id ]
    )
    # 成绩单记录的是考试时的年级，学员后来升到八年级仍要能在成绩页看到
    ExamRecord.create!(exam: exam, student: students(:student_8_1), grade: grades(:grade_7))

    assert_includes exam.cohort.pluck(:id), students(:student_8_1).id
  end

  test "cohort keeps a student who submitted then quit" do
    KlassStudent.find_by!(student_id: students(:student_7_1).id, semester_klass_id: semester_klasses(:sk_math_2).id)
      .update!(status: "out")

    assert_includes exams(:exam_current).cohort.pluck(:id), students(:student_7_1).id
  end

  test "a new exam copies the default full scores of the previous exam within its grades" do
    ExamFullScore.create!(
      exam: exams(:exam_previous), grade: grades(:grade_7), subject: subjects(:math), full_score: 120
    )
    ExamFullScore.create!(
      exam: exams(:exam_previous), grade: grades(:grade_8), subject: subjects(:math), full_score: 150
    )

    exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "月考", grade_ids: [ grades(:grade_7).id ]
    )

    assert exam.full_scores_configured?
    assert_equal BigDecimal("120"), exam.full_score_for(grades(:grade_7).id, subjects(:math).id)
    assert_nil exam.full_score_for(grades(:grade_8).id, subjects(:math).id)
  end

  test "subjects_for lists only the subjects configured for the grade" do
    exam = exams(:exam_current)
    ExamFullScore.create!(exam: exam, grade: grades(:grade_7), subject: subjects(:math), full_score: 100)

    assert_equal [ subjects(:math) ], exam.subjects_for(grades(:grade_7).id).to_a
  end

  test "subjects_for returns no subjects when nothing is configured" do
    exam = exams(:exam_current)

    assert_empty exam.subjects_for(grades(:grade_7).id)
  end
end
