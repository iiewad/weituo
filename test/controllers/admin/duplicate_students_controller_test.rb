require "test_helper"

class Admin::DuplicateStudentsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index lists duplicate students regardless of in-class status" do
    in_class_first = Student.create!(name: "重名检查测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    in_class_second = Student.create!(name: "重名检查测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    not_in_class_first = Student.create!(name: "未入班重名", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    not_in_class_second = Student.create!(name: "未入班重名", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    other_grade = Student.create!(name: "重名检查测试", campuse: campuses(:campuse_1), grade: grades(:grade_8))
    unique = Student.create!(name: "不重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    deleted = Student.create!(name: "半重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    active = Student.create!(name: "半重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    enroll_in_current_semester!(in_class_first)
    enroll_in_current_semester!(in_class_second)
    deleted.soft_delete!

    get admin_duplicate_students_path

    assert_response :success
    assert_select "h1", text: "重名检查"
    assert_select "a[title='重名检查'][aria-current='page']"
    assert_select "tr#student-row-#{in_class_first.id}", text: /序号 1/
    assert_select "tr#student-row-#{in_class_second.id}", text: /序号 2/
    assert_select "tr#student-row-#{not_in_class_first.id}", text: /序号 1/
    assert_select "tr#student-row-#{not_in_class_second.id}", text: /序号 2/
    assert_select "tr#student-row-#{other_grade.id}", count: 0
    assert_select "tr#student-row-#{unique.id}", count: 0
    assert_select "tr#student-row-#{deleted.id}", count: 0
    assert_select "tr#student-row-#{active.id}", count: 0
    assert_select "p.text-2xl", count: 0
  end

  test "index links each row to detail edit and merge with duplicate list origin" do
    target = Student.create!(name: "列表重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    source = Student.create!(name: "列表重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))

    get admin_duplicate_students_path

    assert_response :success
    assert_select "tr#student-row-#{target.id} a[href=?]",
      new_admin_student_merge_path(target_student_id: target.id, from: "duplicates"), text: "合并"
    assert_select "tr#student-row-#{source.id} a[href=?]",
      new_admin_student_merge_path(target_student_id: source.id, from: "duplicates"), text: "合并"
  end

  test "drawer and edit opened from duplicate list keep the origin" do
    target = Student.create!(name: "抽屉重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    Student.create!(name: "抽屉重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))

    get drawer_admin_student_path(target, from: "duplicates")

    assert_response :success
    assert_select "a[href=?]", new_admin_student_merge_path(target_student_id: target.id, from: "duplicates"), text: "合并重名档案"

    get edit_admin_student_path(target, from: "duplicates")

    assert_response :success
    assert_select "form input[type='hidden'][name='from'][value='duplicates']"
  end

  test "grade director only sees duplicates in authorized grades" do
    director = User.create!(name: "重名主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    grade7_first = Student.create!(name: "主任重名", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    grade7_second = Student.create!(name: "主任重名", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    grade8_first = Student.create!(name: "主任重名", campuse: campuses(:campuse_1), grade: grades(:grade_8))
    grade8_second = Student.create!(name: "主任重名", campuse: campuses(:campuse_1), grade: grades(:grade_8))
    sign_in_as director

    get admin_duplicate_students_path

    assert_response :success
    assert_no_match "名重名学员", response.body
    assert_select "tr#student-row-#{grade7_first.id}"
    assert_select "tr#student-row-#{grade7_second.id}"
    assert_select "tr#student-row-#{grade8_first.id}", count: 0
    assert_select "tr#student-row-#{grade8_second.id}", count: 0
  end

  private
    def enroll_in_current_semester!(student, klass: semester_klasses(:sk_math_2), status: "in")
      KlassStudent.create!(semester_klass: klass, student: student, status: status)
    end
end
