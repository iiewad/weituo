require "test_helper"

class Admin::SubjectsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "create adds a subject" do
    assert_difference -> { Subject.count }, 1 do
      post admin_subjects_path, params: { subject: { code: "BIO", name: "生物" } }
    end

    assert_redirected_to admin_grade_subjects_path
    assert_match "科目已添加", flash[:notice]
  end

  test "create rejects duplicate code" do
    assert_no_difference -> { Subject.count } do
      post admin_subjects_path, params: { subject: { code: subjects(:math).code, name: "重复科目" } }
    end

    assert_match "添加失败", flash[:alert]
  end

  test "update changes a subject" do
    subject = Subject.create!(code: "BIO", name: "生物", campuse: campuses(:campuse_1))

    patch admin_subject_path(subject), params: { subject: { code: "BIO2", name: "生物学" } }

    assert_redirected_to admin_grade_subjects_path
    assert_equal "BIO2", subject.reload.code
    assert_equal "生物学", subject.name
  end

  test "update saves the ordering position" do
    subject = subjects(:math)

    patch admin_subject_path(subject), params: { subject: { position: "3" } }

    assert_redirected_to admin_grade_subjects_path
    assert_equal 3, subject.reload.position
  end

  test "create saves the ordering position" do
    post admin_subjects_path, params: { subject: { code: "BIO", name: "生物", position: "2" } }

    assert_equal 2, Subject.find_by!(code: "BIO").position
  end

  test "cannot delete a subject used by teachers" do
    subject = subjects(:math)
    assert Teacher.exists?(subject_id: subject.id)

    assert_no_difference -> { Subject.count } do
      delete admin_subject_path(subject)
    end

    assert_match "教师", flash[:alert]
  end

  test "cannot delete a subject referenced by exam full scores" do
    subject = Subject.create!(code: "PHY", name: "物理", campuse: campuses(:campuse_1))
    exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "满分引用考试", grade_ids: [ grades(:grade_7).id ]
    )
    ExamFullScore.create!(exam: exam, grade: grades(:grade_7), subject: subject, full_score: 100)

    assert_no_difference -> { Subject.count } do
      delete admin_subject_path(subject)
    end

    assert_match "考试满分设置", flash[:alert]
  end

  test "deletes an unused subject" do
    subject = Subject.create!(code: "BIO", name: "生物", campuse: campuses(:campuse_1))

    assert_difference -> { Subject.count }, -1 do
      delete admin_subject_path(subject)
    end

    assert_match "科目已删除", flash[:notice]
  end

  test "managers can maintain subjects" do
    sign_in_as users(:two)

    assert_difference -> { Subject.count }, 1 do
      post admin_subjects_path, params: { subject: { code: "BIO", name: "生物" } }
    end

    assert_redirected_to admin_grade_subjects_path
    assert_match "科目已添加", flash[:notice]
  end
end
