require "test_helper"

class Admin::UsersControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup { sign_in_as users(:one) }

  test "index lists accounts with their campus authorizations" do
    get admin_users_path

    assert_response :success
    assert_select "table tbody tr", count: User.count
    assert_select "td", text: /user1/
    assert_select "td", text: /超级管理员/
  end

  test "index lists users without any campus assignment" do
    User.create!(name: "未分配校区用户", password: "password")

    get admin_users_path

    assert_response :success
    assert_select "td", text: /未分配校区用户/
    assert_select "tr", text: /未分配校区用户/ do
      assert_select ".badge", text: "未授权"
    end
  end

  test "index lists users with a campus but no grade assignment" do
    grade_less = User.create!(name: "未分配年级用户", password: "password")
    UserCampuse.create!(user: grade_less, campuse: campuses(:campuse_1), role: "manager", grade_ids: [])

    get admin_users_path

    assert_response :success
    assert_select "tr", text: /未分配年级用户/ do
      assert_select "td", text: /未授权年级/
    end
    assert_select "button[data-action='user-campuses#fillGrades']", minimum: 1
  end

  test "index shows a permission preview with role, modules and data scope" do
    get admin_users_path

    assert_response :success
    drawer = Nokogiri::HTML(response.body).at_css("#drawer-user-permissions-#{users(:one).id}").parent

    assert_includes drawer.text, "超级管理员"
    assert_includes drawer.text, "系统设置"
    assert_includes drawer.text, "可见班级"
    assert_includes drawer.text, "可见学员"
  end

  test "permission preview counts the students managed by a grade director" do
    director = create_grade_director

    get admin_users_path

    assert_response :success
    drawer = Nokogiri::HTML(response.body).at_css("#drawer-user-permissions-#{director.id}").parent

    assert_includes drawer.text, "年级主任"
    assert_includes drawer.text, "班级管理"
    managed_label = drawer.css("p").find { |paragraph| paragraph.text.include?("管理学员（按最高班型归属）") }
    assert_equal "1", managed_label.next_element.text.strip
  end

  test "permission preview counts the students managed by a manager" do
    manager = User.create!(name: "管理学员的管理员", password: "password")
    UserCampuse.create!(
      user: manager, campuse: campuses(:campuse_1), role: "manager",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    get admin_users_path

    assert_response :success
    drawer = Nokogiri::HTML(response.body).at_css("#drawer-user-permissions-#{manager.id}").parent
    assert_includes drawer.text, "管理员"
    managed_label = drawer.css("p").find { |paragraph| paragraph.text.include?("管理学员（按最高班型归属）") }
    assert_equal "1", managed_label.next_element.text.strip
  end

  test "index hides users assigned only to another school" do
    other_campus = School.create!(name: "其他学校").campuses.create!(name: "其他校区")
    other_user = User.create!(name: "其他学校用户", password: "password")
    UserCampuse.create!(user: other_user, campuse: other_campus, role: "manager", grade_ids: [])

    get admin_users_path

    assert_response :success
    assert_select "td", text: /其他学校用户/, count: 0
  end

  test "archive hides the account, clears its sessions and blocks login" do
    user = users(:two)
    user.sessions.create!

    patch archive_admin_user_path(user)

    assert_redirected_to admin_users_path
    assert user.reload.archived?
    assert_equal 0, user.sessions.count

    get admin_users_path
    assert_response :success
    assert_select "td", text: /user2/, count: 0

    get admin_users_path(status: "archived")
    assert_response :success
    assert_select "td", text: /user2/

    post session_path, params: { name: user.name, password: "password" }
    assert_redirected_to new_session_path
    assert_match "登录失败", flash[:alert]
  end

  test "restore brings an archived account back to the active list" do
    user = users(:two)
    user.archive!

    patch restore_admin_user_path(user)

    assert_redirected_to admin_users_path
    assert_not user.reload.archived?

    get admin_users_path
    assert_select "td", text: /user2/
  end

  test "cannot archive the signed-in account" do
    patch archive_admin_user_path(users(:one))

    assert_redirected_to admin_users_path
    assert_match "不能存档当前登录的账号", flash[:alert]
    assert_not users(:one).reload.archived?
  end

  test "an archived user's existing session is rejected" do
    sign_in_as users(:two)
    users(:two).archive!

    get admin_students_path

    assert_redirected_to new_session_path
  end

  test "grants a campus to an unassigned user" do
    stray = User.create!(name: "待授权用户", password: "password")

    put admin_user_path(stray), params: { user: {
      name: "待授权用户",
      user_campuses_attributes: { "0" => {
        campuse_id: campuses(:campuse_1).id, role: "manager", grade_ids: [ grades(:grade_8).id ]
      } }
    } }

    assert_redirected_to admin_users_path
    user_campuse = stray.reload.user_campuses.sole
    assert_equal schools(:school_1), user_campuse.school
    assert_equal "manager", user_campuse.role
    assert_equal [ grades(:grade_8).id ], user_campuse.grade_ids
  end

  test "index renders authorization rows wired for campus and grade filtering" do
    get admin_users_path

    assert_response :success
    assert_select "form[data-controller='user-campuses']", minimum: 1
    assert_select "select[data-user-campuses-target='campuse'] option[value='#{campuses(:campuse_1).id}']"
    assert_select "input[type='checkbox'][name$='[grade_ids][]'][data-campuse-id]", minimum: 1
  end

  test "create" do
    assert_difference -> { User.count }, 1 do
      post admin_users_path, params: { user: { name: "new_user", password: "password" } }
    end
    assert_redirected_to admin_users_path
  end

  test "create with campus authorizations" do
    assert_difference -> { User.count }, 1 do
      assert_difference -> { UserCampuse.count }, 1 do
        post admin_users_path, params: { user: {
          name: "authorized_user", password: "password",
          user_campuses_attributes: { "0" => {
            campuse_id: campuses(:campuse_1).id, role: "manager", grade_ids: [ "", "7", "8" ]
          } }
        } }
      end
    end

    user_campuse = User.find_by!(name: "authorized_user").user_campuses.sole
    assert_equal schools(:school_1), user_campuse.school
    assert_equal [ 7, 8 ], user_campuse.grade_ids
    assert_equal "manager", user_campuse.role
  end

  test "create filters out grade ids from another campus" do
    other = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_grade = other.grades.create!(level: 7, name: "其他七年级")

    post admin_users_path, params: { user: {
      name: "cross_grade_user", password: "password",
      user_campuses_attributes: { "0" => {
        campuse_id: campuses(:campuse_1).id, role: "manager",
        grade_ids: [ "", grades(:grade_7).id.to_s, other_grade.id.to_s ]
      } }
    } }

    user_campuse = User.find_by!(name: "cross_grade_user").user_campuses.sole
    assert_equal [ grades(:grade_7).id ], user_campuse.grade_ids
  end

  test "create ignores authorization rows without a campus" do
    assert_difference -> { User.count }, 1 do
      assert_no_difference -> { UserCampuse.count } do
        post admin_users_path, params: { user: {
          name: "plain_user", password: "password",
          user_campuses_attributes: { "0" => { campuse_id: "", role: "manager" } }
        } }
      end
    end
  end

  test "update changes the name and password" do
    user = users(:two)

    put admin_user_path(user), params: { user: { name: "改名", password: "newpassword" } }

    assert_redirected_to admin_users_path
    assert_equal "改名", user.reload.name
    assert user.authenticate("newpassword")
  end

  test "cannot change another super admin's password" do
    other_admin = User.create!(name: "admin2", password: "password")
    UserCampuse.create!(user: other_admin, campuse: campuses(:campuse_1), role: "admin", grade_ids: [])
    assert other_admin.super_admin?

    put admin_user_path(other_admin), params: { user: { name: "admin2", password: "newpassword" } }

    assert_redirected_to admin_users_path
    assert_match "不能修改其他超级管理员的密码", flash[:alert]
    assert other_admin.reload.authenticate("password")
    assert_not other_admin.authenticate("newpassword")
  end

  test "can still edit another super admin's name without the password" do
    other_admin = User.create!(name: "admin2", password: "password")
    UserCampuse.create!(user: other_admin, campuse: campuses(:campuse_1), role: "admin", grade_ids: [])

    put admin_user_path(other_admin), params: { user: { name: "改过的超管" } }

    assert_redirected_to admin_users_path
    assert_equal "改过的超管", other_admin.reload.name
  end

  test "can change own password from user management" do
    put admin_user_path(users(:one)), params: { user: { password: "newpassword" } }

    assert_redirected_to admin_users_path
    assert users(:one).reload.authenticate("newpassword")
  end

  test "hides the password field when editing another super admin" do
    other_admin = User.create!(name: "admin2", password: "password")
    UserCampuse.create!(user: other_admin, campuse: campuses(:campuse_1), role: "admin", grade_ids: [])

    get admin_users_path

    assert_response :success
    assert_select "form[action='#{admin_user_path(other_admin)}'] input[name='user[password]']", count: 0
    assert_select "form[action='#{admin_user_path(users(:two))}'] input[name='user[password]']", count: 1
  end

  test "update lets the password stay unchanged when blank" do
    user = users(:two)

    put admin_user_path(user), params: { user: { name: "改名", password: "" } }

    assert_redirected_to admin_users_path
    assert user.reload.authenticate("password")
  end

  test "update adds and revokes campus authorizations" do
    user = users(:two)
    other_campus = schools(:school_1).campuses.create!(name: "区2")
    other_grade = other_campus.grades.create!(level: 9, name: "九年级")

    assert_difference -> { user.user_campuses.count }, 1 do
      put admin_user_path(user), params: { user: {
        user_campuses_attributes: { "0" => { campuse_id: other_campus.id, role: "admin", grade_ids: [ other_grade.id.to_s ] } }
      } }
    end

    added = user.user_campuses.find_by!(campuse: other_campus)
    assert_equal schools(:school_1).id, added.school_id
    assert_equal [ other_grade.id ], added.grade_ids

    assert_difference -> { user.user_campuses.count }, -1 do
      put admin_user_path(user), params: { user: {
        user_campuses_attributes: { "0" => { id: added.id, _destroy: "1" } }
      } }
    end

    assert_not UserCampuse.exists?(added.id)
  end

  test "cannot grant a campus from another school" do
    other_school = School.create!(name: "其他学校")
    other_campus = other_school.campuses.create!(name: "其他校区")
    user = users(:two)

    assert_no_difference -> { user.user_campuses.count } do
      put admin_user_path(user), params: { user: {
        user_campuses_attributes: { "0" => { campuse_id: other_campus.id, role: "admin" } }
      } }
    end

    assert_redirected_to admin_users_path
    assert_match "其他学校", flash[:alert]
  end

  test "managers can manage users" do
    sign_in_as users(:two)

    get admin_users_path

    assert_response :success
  end

  test "managers cannot grant or modify the admin role" do
    sign_in_as users(:two)

    assert_no_difference -> { UserCampuse.where(role: "admin").count } do
      post admin_users_path, params: {
        user: {
          name: "提权测试#{User.count}", password: "password",
          user_campuses_attributes: { "0" => { campuse_id: campuses(:campuse_1).id, role: "admin" } }
        }
      }
    end
    assert_match "条超级管理员授权已忽略", flash[:notice]

    admin_grant = users(:one).user_campuses.find_by!(campuse_id: campuses(:campuse_1).id, role: "admin")
    patch admin_user_path(users(:one)), params: {
      user: { user_campuses_attributes: { "0" => { id: admin_grant.id, role: "manager", _destroy: "1" } } }
    }
    assert admin_grant.reload.role == "admin"
  end

  test "managers cannot archive or restore super admins" do
    sign_in_as users(:two)

    patch archive_admin_user_path(users(:one))

    assert_redirected_to admin_users_path
    assert_match "不能存档超级管理员", flash[:alert]
    assert_nil users(:one).reload.archived_at
  end

  test "users routes are limited to the actions the page uses" do
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path("/admin/users/new", method: :get)
    end
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path("/admin/users/1", method: :delete)
    end
  end

  test "create without a password does not create a user" do
    assert_no_difference -> { User.count } do
      post admin_users_path, params: { user: { name: "no_password", password: "" } }
    end

    assert_redirected_to admin_users_path
    assert_match "失败", flash[:alert]
  end

  test "create stores genre authorization for a grade director" do
    post admin_users_path, params: { user: {
      name: "年级主任用户", password: "password",
      user_campuses_attributes: { "0" => {
        campuse_id: campuses(:campuse_1).id, role: "grade_director",
        grade_ids: [ grades(:grade_7).id.to_s ], genre_ids: [ "TG", "JY" ]
      } }
    } }

    assert_redirected_to admin_users_path
    user_campuse = User.find_by!(name: "年级主任用户").user_campuses.sole
    assert_equal [ "TG", "JY" ], user_campuse.genre_ids
    assert_equal "年级主任", user_campuse.role_label
  end

  test "create assigns current semester classes for a manager with genre authorization" do
    assert_enqueued_with(job: GradeDirectorClassAssignmentJob) do
      post admin_users_path, params: { user: {
        name: "带班型的管理员", password: "password",
        user_campuses_attributes: { "0" => {
          campuse_id: campuses(:campuse_1).id, role: "manager",
          grade_ids: [ grades(:grade_7).id.to_s ], genre_ids: [ "TG" ]
        } }
      } }
    end

    assert_redirected_to admin_users_path
    assert_match "正在后台自动分配当前学期班级", flash[:notice]
    user_campuse = User.find_by!(name: "带班型的管理员").user_campuses.sole
    assert_equal "manager", user_campuse.role
    assert_equal [ "TG" ], user_campuse.genre_ids
    assert user_campuse.student_manager?

    perform_enqueued_jobs only: GradeDirectorClassAssignmentJob
    assert_equal user_campuse.user_id, semester_klasses(:sk_math_2).reload.grade_director_id
    assert_equal user_campuse.user_id, semester_klasses(:sk_math_3).reload.grade_director_id
  end

  test "create rejects a grade director whose grade and genre are already taken" do
    existing = User.create!(name: "已有主任", password: "password")
    UserCampuse.create!(
      user: existing, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    assert_no_difference -> { User.count } do
      post admin_users_path, params: { user: {
        name: "新主任", password: "password",
        user_campuses_attributes: { "0" => {
          campuse_id: campuses(:campuse_1).id, role: "grade_director",
          grade_ids: [ grades(:grade_7).id.to_s ], genre_ids: [ "TG" ]
        } }
      } }
    end

    assert_redirected_to admin_users_path
    assert_match "失败", flash[:alert]
  end

  test "archiving a grade director releases the director slot" do
    director = create_grade_director
    semester_klasses(:sk_math_2).update!(grade_director: director)
    assert_equal 1, director.user_campuses.grade_directors.count

    patch archive_admin_user_path(director)

    assert_redirected_to admin_users_path
    assert_match "正在后台移除班级归属", flash[:notice]
    assert director.reload.archived?
    assert_empty director.user_campuses.grade_directors
    assert_enqueued_with(job: GradeDirectorClassCleanupJob)
    run = GradeDirectorSyncRun.find_by!(user: director, job_type: "cleanup")
    assert_equal [ {
      "campuse_id" => campuses(:campuse_1).id,
      "grade_id" => grades(:grade_7).id,
      "genre" => "TG"
    } ], run.params["removed_pairs"]
    perform_enqueued_jobs only: GradeDirectorClassCleanupJob
    assert_equal "succeeded", run.reload.status
    assert_nil semester_klasses(:sk_math_2).reload.grade_director_id

    replacement = User.create!(name: "新主任", password: "password")
    replacement_grant = UserCampuse.new(
      user: replacement, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    assert replacement_grant.valid?
  end

  test "manual sync enqueues grade director class assignment" do
    director = create_grade_director

    assert_enqueued_with(job: GradeDirectorClassAssignmentJob) do
      post sync_grade_director_admin_user_path(director)
    end

    assert_redirected_to admin_users_path
    assert_match "已提交", flash[:notice]
    run = GradeDirectorSyncRun.find_by!(user: director, job_type: "assignment")
    assert_equal({ "school_id" => schools(:school_1).id }, run.params)
    assert_equal "pending", run.status
    assert_equal users(:one), run.actor
  end

  test "user index offers manual sync for grade director and manager accounts" do
    director = create_grade_director
    manager = User.create!(name: "带班型的管理员", password: "password")
    UserCampuse.create!(
      user: manager, campuse: campuses(:campuse_1), role: "manager",
      grade_ids: [ grades(:grade_8).id ], genre_ids: [ "JY" ]
    )

    get admin_users_path

    assert_response :success
    assert_select "form[action='#{sync_grade_director_admin_user_path(director)}']"
    assert_select "form[action='#{sync_grade_director_admin_user_path(manager)}']"
  end

  test "manual sync assigns current semester classes to a manager" do
    manager = User.create!(name: "带班型的管理员", password: "password")
    UserCampuse.create!(
      user: manager, campuse: campuses(:campuse_1), role: "manager",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    post sync_grade_director_admin_user_path(manager)

    assert_redirected_to admin_users_path
    assert_match "已提交", flash[:notice]
    perform_enqueued_jobs only: GradeDirectorClassAssignmentJob
    assert_equal manager.id, semester_klasses(:sk_math_2).reload.grade_director_id
    assert_equal manager.id, semester_klasses(:sk_math_3).reload.grade_director_id
  end

  test "user index lists recent sync runs and offers retry only for failures" do
    director = create_grade_director
    failed = GradeDirectorSyncRun.create!(
      user: director, job_type: "assignment", status: "failed",
      params: { "school_id" => schools(:school_1).id },
      error_message: "ActiveRecord::Deadlocked: boom"
    )
    GradeDirectorSyncRun.create!(
      user: director, job_type: "cleanup", status: "succeeded", params: {}
    )

    get admin_users_path

    assert_response :success
    assert_select "#recent-sync-runs table tbody tr", count: 2
    assert_select "#recent-sync-runs tr", text: /ActiveRecord::Deadlocked: boom/ do
      assert_select "form[action='#{retry_sync_admin_users_path(run_id: failed.id)}']"
    end
    assert_select "#recent-sync-runs tr", text: /已完成/ do
      assert_select "form[action*='retry_sync']", count: 0
    end
  end

  test "retry sync enqueues a copy of a failed run" do
    director = create_grade_director
    failed = GradeDirectorSyncRun.create!(
      user: director, job_type: "assignment", status: "failed",
      params: { "school_id" => schools(:school_1).id }, error_message: "boom"
    )

    assert_difference -> { GradeDirectorSyncRun.where(user: director, job_type: "assignment").count }, 1 do
      assert_enqueued_with(job: GradeDirectorClassAssignmentJob) do
        post retry_sync_admin_users_path, params: { run_id: failed.id }
      end
    end

    copied = GradeDirectorSyncRun.where(user: director, job_type: "assignment").order(:id).last
    assert_not_equal failed.id, copied.id
    assert_equal "pending", copied.status
    assert_equal failed.params, copied.params
    assert_equal "failed", failed.reload.status
    assert_redirected_to admin_users_path
  end

  test "retry sync rejects a run that is not failed" do
    director = create_grade_director
    run = GradeDirectorSyncRun.create!(
      user: director, job_type: "assignment", status: "succeeded", params: {}
    )

    assert_no_enqueued_jobs only: GradeDirectorClassAssignmentJob do
      post retry_sync_admin_users_path, params: { run_id: run.id }
    end

    assert_redirected_to admin_users_path
    assert_match "只有失败的任务可以重试", flash[:alert]
  end

  test "create assigns current semester classes matching a grade director grant" do
    non_matching = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", phase: 1, seq: 40, times: 1
    )
    semester_klasses(:sk_math_2).update!(created_by: users(:two))

    post admin_users_path, params: { user: {
      name: "自动分配主任", password: "password",
      user_campuses_attributes: { "0" => {
        campuse_id: campuses(:campuse_1).id, role: "grade_director",
        grade_ids: [ grades(:grade_7).id.to_s ], genre_ids: [ "TG" ]
      } }
    } }

    assert_redirected_to admin_users_path
    assert_match "正在后台自动分配当前学期班级", flash[:notice]

    user = User.find_by!(name: "自动分配主任")
    assert_enqueued_with(job: GradeDirectorClassAssignmentJob)
    run = GradeDirectorSyncRun.find_by!(user:, job_type: "assignment")
    assert_equal({ "school_id" => schools(:school_1).id }, run.params)
    perform_enqueued_jobs only: GradeDirectorClassAssignmentJob
    assert_equal "succeeded", run.reload.status

    assert_equal user.id, semester_klasses(:sk_math_2).reload.grade_director_id
    assert_equal users(:two).id, semester_klasses(:sk_math_2).reload.created_by_id
    assert_equal user.id, semester_klasses(:sk_math_3).reload.grade_director_id
    assert_nil semester_klasses(:sk_math_1).reload.grade_director_id
    assert_nil non_matching.reload.grade_director_id
  end

  test "update assigns current semester classes when a grant becomes grade director" do
    user = User.create!(name: "升级为主任", password: "password")
    grant = UserCampuse.create!(
      user:, campuse: campuses(:campuse_1), role: "manager", grade_ids: [ grades(:grade_7).id ]
    )

    put admin_user_path(user), params: { user: {
      user_campuses_attributes: { "0" => {
        id: grant.id, campuse_id: campuses(:campuse_1).id, role: "grade_director",
        grade_ids: [ grades(:grade_7).id.to_s ], genre_ids: [ "TG" ]
      } }
    } }

    assert_redirected_to admin_users_path
    assert_match "正在后台更新班级归属", flash[:notice]
    assert_enqueued_with(job: GradeDirectorClassAssignmentJob)
    run = GradeDirectorSyncRun.find_by!(user:, job_type: "assignment")
    assert_equal({ "school_id" => schools(:school_1).id }, run.params)
    perform_enqueued_jobs only: GradeDirectorClassAssignmentJob
    assert_equal "succeeded", run.reload.status

    assert_equal user.id, semester_klasses(:sk_math_2).reload.grade_director_id
    assert_equal user.id, semester_klasses(:sk_math_3).reload.grade_director_id
  end

  test "editing only the name does not enqueue class assignment" do
    director = create_grade_director

    assert_no_enqueued_jobs only: GradeDirectorClassAssignmentJob do
      put admin_user_path(director), params: { user: { name: "改名后的主任" } }
    end
    assert_no_enqueued_jobs only: GradeDirectorClassCleanupJob

    assert_redirected_to admin_users_path
  end

  test "changing a grade director's grade enqueues class assignment" do
    director = create_grade_director
    grant = director.user_campuses.sole

    assert_enqueued_with(job: GradeDirectorClassAssignmentJob) do
      put admin_user_path(director), params: { user: {
        user_campuses_attributes: { "0" => {
          id: grant.id, campuse_id: campuses(:campuse_1).id, role: "grade_director",
          grade_ids: [ grades(:grade_8).id.to_s ], genre_ids: [ "TG" ]
        } }
      } }
    end

    assert_redirected_to admin_users_path
  end

  test "changing a grade director's genre enqueues class assignment" do
    director = create_grade_director
    grant = director.user_campuses.sole

    assert_enqueued_with(job: GradeDirectorClassAssignmentJob) do
      put admin_user_path(director), params: { user: {
        user_campuses_attributes: { "0" => {
          id: grant.id, campuse_id: campuses(:campuse_1).id, role: "grade_director",
          grade_ids: [ grades(:grade_7).id.to_s ], genre_ids: [ "JY" ]
        } }
      } }
    end

    assert_redirected_to admin_users_path
  end

  test "removing a grade director grant clears class and manager ownership" do
    director = create_grade_director
    grant = director.user_campuses.sole
    semester_klasses(:sk_math_2).update!(grade_director: director)
    semester_klasses(:sk_math_3).update!(grade_director: director)
    other_genre = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", phase: 1, seq: 41, times: 1, grade_director: director
    )

    put admin_user_path(director), params: { user: {
      user_campuses_attributes: { "0" => {
        id: grant.id, campuse_id: campuses(:campuse_1).id, role: "manager",
        grade_ids: [ grades(:grade_7).id.to_s ]
      } }
    } }

    assert_redirected_to admin_users_path
    assert_match "正在后台更新班级归属", flash[:notice]
    assert_no_enqueued_jobs only: GradeDirectorClassAssignmentJob
    assert_enqueued_with(job: GradeDirectorClassCleanupJob)
    run = GradeDirectorSyncRun.find_by!(user: director, job_type: "cleanup")
    assert_equal [ {
      "campuse_id" => campuses(:campuse_1).id,
      "grade_id" => grades(:grade_7).id,
      "genre" => "TG"
    } ], run.params["removed_pairs"]

    perform_enqueued_jobs only: GradeDirectorClassCleanupJob
    assert_equal "succeeded", run.reload.status

    assert_nil semester_klasses(:sk_math_2).reload.grade_director_id
    assert_nil semester_klasses(:sk_math_3).reload.grade_director_id
    assert_equal director.id, other_genre.reload.grade_director_id
    assert_empty GradeDirectorAssignment.for_students(
      [ students(:student_7_1).id ],
      campuse: campuses(:campuse_1), semester: semesters(:semester_current)
    )
  end

  private
    def create_grade_director
      user = User.create!(name: "待存档主任", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
      )
      user
    end
end
