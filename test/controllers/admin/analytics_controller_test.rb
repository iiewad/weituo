require "test_helper"

class Admin::AnalyticsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index shows visits and business events for the current school" do
    visit = Ahoy::Visit.create!(
      visit_token: "v-test-1", visitor_token: "visitor-test-1",
      user: users(:one), started_at: 1.hour.ago
    )
    Ahoy::Event.create!(
      visit: visit, user: users(:one), name: "创建班级",
      properties: { klass_id: 1 }, time: 30.minutes.ago
    )

    get admin_analytics_path

    assert_response :success
    assert_includes response.body, "创建班级"
    assert_includes response.body, users(:one).name
  end

  test "hides records of accounts from another school" do
    school = School.create!(name: "统计他校")
    campus = school.campuses.create!(name: "统计他校校区")
    user = User.create!(name: "外校账号", password: "password")
    UserCampuse.create!(user: user, campuse: campus, role: "admin", grade_ids: [])
    visit = Ahoy::Visit.create!(
      visit_token: "v-test-2", visitor_token: "visitor-test-2",
      user: user, started_at: 1.hour.ago
    )
    Ahoy::Event.create!(visit: visit, user: user, name: "创建班级", properties: {}, time: 30.minutes.ago)

    get admin_analytics_path

    assert_response :success
    assert_not_includes response.body, "外校账号"
  end

  test "shows visit and event times in Beijing time" do
    travel_to Time.utc(2026, 1, 2, 3, 0) do
      visit = Ahoy::Visit.create!(
        visit_token: "v-test-3", visitor_token: "visitor-test-3",
        user: users(:one), started_at: Time.utc(2026, 1, 1, 20, 30)
      )
      Ahoy::Event.create!(
        visit: visit, user: users(:one), name: "创建班级",
        properties: {}, time: Time.utc(2026, 1, 1, 21, 5)
      )

      get admin_analytics_path

      assert_response :success
      assert_includes response.body, "2026-01-02 04:30"
      assert_includes response.body, "2026-01-02 05:05"
    end
  end

  test "manager cannot view analytics" do
    sign_in_as users(:two)

    get admin_analytics_path

    assert_redirected_to root_path
  end
end
