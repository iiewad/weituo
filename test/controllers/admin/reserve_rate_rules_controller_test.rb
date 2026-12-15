require "test_helper"

class Admin::ReserveRateRulesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index renders rules of the selected semester" do
    ReserveRateRule.create!(campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_7), subject: subjects(:math), genre: "TG", threshold: 75)

    get admin_reserve_rate_rules_path

    assert_response :success
    assert_select "h1", text: "预留率阈值规则"
    assert_select "td", text: "75%"
    # 当前学期未配置规则的其它组合不显示
    assert_select "td", text: "还没有维度规则", count: 0

    get admin_reserve_rate_rules_path(semester_id: semesters(:semester_previous).id)
    assert_response :success
    assert_select "td", text: /还没有维度规则/
  end

  test "create stores wildcard and dimensioned rules" do
    post admin_reserve_rate_rules_path(semester_id: semesters(:semester_current).id),
      params: { reserve_rate_rule: { grade_id: "", subject_id: "", genre: "", threshold: "55" } }
    assert_redirected_to admin_reserve_rate_rules_path(semester_id: semesters(:semester_current).id)
    wildcard = ReserveRateRule.sole
    assert_equal [ nil, nil, nil, 55 ], [ wildcard.grade_id, wildcard.subject_id, wildcard.genre, wildcard.threshold ]

    post admin_reserve_rate_rules_path(semester_id: semesters(:semester_current).id),
      params: { reserve_rate_rule: { grade_id: grades(:grade_7).id, subject_id: subjects(:math).id, genre: "JY", threshold: "80" } }
    assert_equal 2, ReserveRateRule.count
    dim = ReserveRateRule.order(:id).last
    assert_equal [ grades(:grade_7).id, subjects(:math).id, "JY", 80 ],
      [ dim.grade_id, dim.subject_id, dim.genre, dim.threshold ]
  end

  test "create rejects invalid threshold and duplicate combination" do
    post admin_reserve_rate_rules_path(semester_id: semesters(:semester_current).id),
      params: { reserve_rate_rule: { threshold: "120" } }
    assert_equal 0, ReserveRateRule.count

    ReserveRateRule.create!(campuse: campuses(:campuse_1), semester: semesters(:semester_current), threshold: 50)
    post admin_reserve_rate_rules_path(semester_id: semesters(:semester_current).id),
      params: { reserve_rate_rule: { threshold: "60" } }
    assert_equal 1, ReserveRateRule.count
    follow_redirect!
    assert_match "添加失败", response.body
  end

  test "update and destroy scoped to campus and semester" do
    rule = ReserveRateRule.create!(campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_7), threshold: 60)

    patch admin_reserve_rate_rule_path(rule),
      params: { semester_id: semesters(:semester_current).id, reserve_rate_rule: { threshold: "70" } }
    assert_equal 70, rule.reload.threshold

    delete admin_reserve_rate_rule_path(rule), params: { semester_id: semesters(:semester_current).id }
    assert_nil ReserveRateRule.find_by(id: rule.id)
  end

  test "rules of another campus are not reachable" do
    other_campuse = Campuse.create!(school: schools(:school_1), name: "阈值越权测试校区")
    other_semester = other_campuse.semesters.create!(name: "外校区学期", seq: 1, current: true)
    other_grade = other_campuse.grades.create!(level: 7, name: "七年级")
    rule = ReserveRateRule.create!(campuse: other_campuse, semester: other_semester,
      grade: other_grade, threshold: 66)

    get admin_reserve_rate_rules_path(semester_id: semesters(:semester_current).id)
    assert_response :success
    assert_select "td", text: "66%", count: 0

    patch admin_reserve_rate_rule_path(rule),
      params: { semester_id: semesters(:semester_current).id, reserve_rate_rule: { threshold: "99" } }
    assert_response :not_found
    assert_equal 66, rule.reload.threshold
  end

  test "grade director without manage_reserve_setting is rejected" do
    user = User.create!(name: "阈值年级主任", password: "password")
    UserCampuse.create!(user: user, campuse: campuses(:campuse_1), school: schools(:school_1),
      role: "grade_director", grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ])
    sign_in_as user

    get admin_reserve_rate_rules_path
    assert_redirected_to root_path
    post admin_reserve_rate_rules_path(semester_id: semesters(:semester_current).id),
      params: { reserve_rate_rule: { threshold: "60" } }
    assert_redirected_to root_path
    assert_equal 0, ReserveRateRule.count
  end
end
