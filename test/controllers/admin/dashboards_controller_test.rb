require "test_helper"

class Admin::DashboardsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index renders the overview" do
    get root_path

    assert_response :success
    assert_select "h1", text: "首页概览"
    assert_select "h2", text: "快捷操作"
    assert_select "h2", text: "最近班级"
    assert_select "h2", text: "最近学员"
    assert_select "a[href='#{admin_students_path}']"
    assert_select "a[href='#{admin_student_follow_ups_path}']"
    assert_select "#grade-director-genres", count: 0
    assert_select "a[href='#{admin_semester_klasses_path}']"
    assert_select "a[href='#{admin_statistics_reports_path}']"
  end

  test "shows the guide wizard on the first visit" do
    users(:one).update!(guide_completed_at: nil)

    get root_path

    assert_response :success
    assert_select "dialog#guide-wizard[data-guide-wizard-auto-open-value='true']"
    assert_select "dialog#guide-wizard [data-guide-wizard-target='step']", minimum: 5
    assert_select "dialog#guide-wizard", text: /确认校区与学期/
    assert_select "dialog#guide-wizard a[href='#{admin_grade_subjects_path}']", text: "年级科目管理"
    assert_select "dialog#guide-wizard [data-guide-wizard-target='progress']"
  end

  test "does not auto open the guide once completed" do
    get root_path

    assert_select "dialog#guide-wizard[data-guide-wizard-auto-open-value='false']"
  end

  test "reopens the guide with the query flag" do
    get root_path(guide: 1)

    assert_select "dialog#guide-wizard[data-guide-wizard-auto-open-value='true']"
  end

  test "managers see the curriculum step" do
    sign_in_as users(:two)
    users(:two).update!(guide_completed_at: nil)

    get root_path

    assert_response :success
    assert_select "dialog#guide-wizard", text: /准备教师与学员/
    assert_select "dialog#guide-wizard", text: /配置年级科目与课次/
    assert_select "dialog#guide-wizard a[href='#{admin_grade_subjects_path}']", text: "年级科目管理"
  end

  test "unplaced count includes dropped students consistent with follow up list" do
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_2), student: students(:student_7_2), status: "out")

    get root_path

    assert_response :success
    assert_select "p", text: "未入班 29 人"
  end

  test "recent classes link to the current semester class" do
    get root_path

    assert_response :success
    assert_select "a[href='#{admin_semester_klass_path(semester_klasses(:sk_math_2))}']"
  end

  test "grade director dashboard only keeps quick actions" do
    sign_in_as create_grade_director

    get root_path

    assert_response :success
    assert_select "h1", text: "首页概览"
    assert_select "h2", text: "快捷操作"
    assert_select "a[href='#{admin_semester_klasses_path}']"
    assert_select "a[href='#{admin_students_path}']", text: /在班学员管理/
    assert_select "a[href='#{admin_student_follow_ups_path}']", text: /未入班学员跟进/
    assert_select "a[href='#{admin_guide_path}']"
    # 年级主任不再提供统计报表入口（侧边栏与快捷操作都没有）
    assert_select ".wt-sidebar a[href='#{admin_statistics_reports_path}']", count: 0
    assert_select "a[href='#{admin_statistics_reports_path}']", count: 0

    # 精简版不再展示概览卡、课次进度和最近班级/学员
    assert_no_match "学员总数", response.body
    assert_no_match "本学期课次进度", response.body
    assert_select "h2", text: "最近班级", count: 0
    assert_select "h2", text: "最近学员", count: 0

    assert_select "dialog#guide-wizard", count: 0
    assert_select "a[href='#{admin_teachers_path}']", count: 0
    # 复制入口在班级详情页，不再放在首页快捷操作
    assert_select "a[href='#{admin_semester_klasses_path}']", text: /班级管理/
    assert_select "a[href='#{root_path(guide: 1)}']", count: 0
    assert_select "#grade-director-genres", text: /提高班/
    assert_match "授权班型 提高班", response.body
  end

  private
    def create_grade_director
      user = User.create!(name: "年级主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
      )
      user
    end
end
