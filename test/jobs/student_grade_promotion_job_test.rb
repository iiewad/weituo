require "test_helper"

class StudentGradePromotionJobTest < ActiveJob::TestCase
  test "promotes every active student one grade and keeps the top grade" do
    seventh = students(:student_7_1)
    eighth = students(:student_8_1)
    ninth = students(:student_9_1)

    StudentGradePromotionJob.perform_now

    assert_equal grades(:grade_8), seventh.reload.grade
    assert_equal grades(:grade_9), eighth.reload.grade
    assert_equal grades(:grade_9), ninth.reload.grade
  end

  test "does not promote a student twice in the same run" do
    student = students(:student_7_1)

    StudentGradePromotionJob.perform_now

    assert_equal 8, student.reload.grade.level
  end

  test "skips deleted students" do
    student = students(:student_7_2)
    student.soft_delete!

    StudentGradePromotionJob.perform_now

    assert_equal 7, student.reload.grade.level
  end

  test "leaves students without a grade untouched" do
    student = Student.create!(name: "无年级学员", campuse: campuses(:campuse_1))

    StudentGradePromotionJob.perform_now

    assert_nil student.reload.grade_id
  end

  test "leaves a grade without a next level untouched" do
    campuse = Campuse.create!(school: schools(:school_1), name: "跳级校区")
    grade = campuse.grades.create!(level: 7, name: "七年级")
    campuse.grades.create!(level: 9, name: "九年级")
    student = Student.create!(name: "跳级学员", campuse: campuse, grade: grade)

    StudentGradePromotionJob.perform_now

    assert_equal grade, student.reload.grade
  end
end
