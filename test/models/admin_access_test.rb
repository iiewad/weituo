require "test_helper"

class AdminAccessTest < ActiveSupport::TestCase
  def access_for(user)
    AdminAccess.new(user:, campuse: campuses(:campuse_1), semester: semesters(:semester_current))
  end

  def create_director(genres: [ "TG" ])
    user = User.create!(name: "权限主任#{User.count}", password: "password")
    UserCampuse.create!(
      user:, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: genres
    )
    user
  end

  test "admin has system and data capabilities" do
    access = access_for(users(:one))

    assert access.admin?
    assert access.can?(:manage_system_settings)
    assert access.can?(:manage_users)
    assert access.can?(:manage_teachers)
    assert access.can?(:export_reports)
    assert access.can?(:search_all_students)
    assert access.can?(:delete_students)
  end

  test "manager can manage school affairs but not system settings" do
    access = access_for(users(:two))

    assert access.manager?
    assert access.can?(:manage_teachers)
    assert access.can?(:manage_referrals)
    assert access.can?(:manage_semesters)
    assert access.can?(:manage_grade_subjects)
    assert access.can?(:manage_day_schools)
    assert access.can?(:manage_users)
    assert access.can?(:export_reports)
    assert_not access.can?(:manage_system_settings)
    assert_not access.can?(:manage_school)
    assert_not access.can?(:search_all_students)
    assert access.can?(:delete_students)
  end

  test "grade director shares same-grade classes across genres and other owners" do
    director = create_director
    access = access_for(director)
    own = semester_klasses(:sk_math_2)
    other = semester_klasses(:sk_math_3)
    other_genre = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", phase: 1, seq: 10, times: 16
    )
    other_grade = SemesterKlass.new(campuse_id: campuses(:campuse_1).id, grade_id: grades(:grade_8).id)
    other_campuse = Campuse.create!(school: schools(:school_1), name: "其他权限校区")
    foreign = SemesterKlass.new(campuse_id: other_campuse.id, grade_id: grades(:grade_7).id)
    own.update!(grade_director: director)
    other.update!(grade_director: create_director(genres: [ "JY" ]))

    assert access.grade_director?
    assert_equal [ grades(:grade_7).id ], access.allowed_grade_ids
    # 班型授权保留为元数据（唯一归属槽位与展示），不再是同年级操作门槛
    assert_equal [ "TG" ], access.allowed_genre_codes
    assert access.can?(:manage_students)
    assert_not access.can?(:delete_students)
    assert access.can?(:edit_exam_scores)
    assert_not access.can?(:view_reports)
    assert_not access.can?(:manage_teachers)
    assert_not access.can?(:export_reports)
    assert access.can?(:copy_klass)
    assert access.can?(:import_students)
    assert_not access.can?(:search_all_students)

    # 同年级班级共享：可见性与操作都不看归属标签或班型
    visible_ids = access.visible_klasses(SemesterKlass.where(id: [ own.id, other.id, other_genre.id ])).ids
    assert_equal [ own.id, other.id, other_genre.id ].sort, visible_ids.sort
    assert access.manageable_grade?(grades(:grade_7).id)
    assert_not access.manageable_grade?(grades(:grade_8).id)
    assert access.can_manage_klass?(own)
    assert access.can_manage_klass?(other)
    assert access.can_manage_klass?(other_genre)
    assert_not access.can_manage_klass?(other_grade)
    assert_not access.can_manage_klass?(foreign)
    assert_not access.can_manage_klass?(nil)
    assert_not access.owns_klass?(other)
    assert_not access.owns_klass?(other_genre)
    assert access.owns_klass?(own)
  end

  test "admin and manager class management follows authorized grades and campus" do
    admin_access = access_for(users(:one))
    assert admin_access.manageable_grade?(grades(:grade_7).id)
    assert admin_access.can_manage_klass?(SemesterKlass.new(campuse_id: campuses(:campuse_1).id, grade_id: grades(:grade_7).id))

    manager_access = access_for(users(:two))
    assert_equal [ grades(:grade_8).id, grades(:grade_9).id ], manager_access.allowed_grade_ids.sort
    assert manager_access.manageable_grade?(grades(:grade_8).id)
    assert_not manager_access.manageable_grade?(grades(:grade_7).id)
    assert manager_access.can_manage_klass?(SemesterKlass.new(campuse_id: campuses(:campuse_1).id, grade_id: grades(:grade_8).id))
    assert_not manager_access.can_manage_klass?(SemesterKlass.new(campuse_id: campuses(:campuse_1).id, grade_id: grades(:grade_7).id))
    assert_not manager_access.can_manage_klass?(SemesterKlass.new(campuse_id: 999_999, grade_id: grades(:grade_8).id))
  end

  test "blank or invalid role exposes no capabilities or grade data" do
    user = User.create!(name: "空角色权限#{User.count}", password: "password")
    UserCampuse.new(
      user:, school: schools(:school_1), campuse: campuses(:campuse_1), role: "",
      grade_ids: [ grades(:grade_7).id ]
    ).save!(validate: false)

    access = access_for(user)

    assert_nil access.role
    assert_empty access.allowed_grade_ids
    assert_not access.can?(:manage_students)
    assert_empty access.editable_students(Student)
  end

  test "student exclusion capabilities follow role" do
    admin = access_for(users(:one))
    assert admin.can?(:view_student_exclusions)
    assert admin.can?(:request_student_exclusion)
    assert admin.can?(:review_student_exclusion)

    manager = access_for(users(:two))
    assert manager.can?(:view_student_exclusions)
    assert manager.can?(:request_student_exclusion)
    assert manager.can?(:review_student_exclusion)

    director = access_for(create_director)
    assert director.can?(:view_student_exclusions)
    assert director.can?(:request_student_exclusion)
    assert_not director.can?(:review_student_exclusion)
  end
end
