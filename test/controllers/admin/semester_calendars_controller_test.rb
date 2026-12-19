require "test_helper"

class Admin::SemesterCalendarsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:two) }

  test "manager sees the calendar grid with existing entries" do
    get admin_semester_calendar_path(semester_id: semesters(:semester_current).id)

    assert_response :success
    assert_select "input[name='entries[1][saturday_date]'][value='2026-09-05']"
    assert_select "input[name='entries[2][sunday_date]'][value='2026-09-20']"
  end

  test "falls back to the smallest seq semester when none is marked current" do
    Semester.update_all(current: false)

    get admin_semester_calendar_path

    assert_response :success
    assert_select "select#semester_calendar_semester_id option[selected][value='#{semesters(:semester_previous).id}']"
  end

  test "manager saves saturday, sunday exception and notes" do
    semester = semesters(:semester_current)

    assert_difference -> { Ahoy::Event.where(name: "保存校历").count }, 1 do
      patch admin_semester_calendar_path,
        params: { semester_id: semester.id, rows: 5,
                  entries: {
                    "2" => { saturday_date: "2026-09-12", sunday_date: "2026-09-27", note: "中秋调课" },
                    "4" => { saturday_date: "2026-10-01", note: "国庆" },
                    "5" => { saturday_date: "", sunday_date: "" }
                  } }
    end

    assert_redirected_to admin_semester_calendar_path(semester_id: semester.id, rows: 5)
    assert_match "校历已保存（更新 3 条，清除 0 条）", flash[:notice]
    assert_equal Date.new(2026, 9, 27),
      semester.semester_calendar_entries.find_by!(seq: 2, day_type: "sunday").date
    assert_equal "中秋调课",
      semester.semester_calendar_entries.find_by!(seq: 2, day_type: "saturday").note
    assert_equal Date.new(2026, 10, 1),
      semester.semester_calendar_entries.find_by!(seq: 4, day_type: "saturday").date
  end

  test "clearing the sunday date restores the default next day" do
    semester = semesters(:semester_current)

    patch admin_semester_calendar_path,
      params: { semester_id: semester.id, rows: 3,
                entries: { "2" => { saturday_date: "2026-09-12", sunday_date: "", note: "" } } }

    assert_redirected_to admin_semester_calendar_path(semester_id: semester.id, rows: 3)
    assert_nil semester.semester_calendar_entries.find_by(seq: 2, day_type: "sunday")
    assert_equal Date.new(2026, 9, 13), semester.calendar_date_for(2, "sunday")
  end

  test "blanking both weekend dates deletes the entries" do
    semester = semesters(:semester_current)

    patch admin_semester_calendar_path,
      params: { semester_id: semester.id, rows: 5,
                entries: { "1" => { saturday_date: "", sunday_date: "" } } }

    assert_redirected_to admin_semester_calendar_path(semester_id: semester.id, rows: 5)
    assert_match "清除 1 条", flash[:notice]
    assert_equal 0, semester.semester_calendar_entries.where(seq: 1).count
  end

  test "an invalid date rolls back the whole batch" do
    semester = semesters(:semester_current)
    before = semester.semester_calendar_entries.order(:seq, :day_type).pluck(:seq, :day_type, :date)

    patch admin_semester_calendar_path,
      params: { semester_id: semester.id, rows: 5,
                entries: {
                  "4" => { saturday_date: "2026-10-01" },
                  "5" => { saturday_date: "2026-13-01" }
                } }

    assert_redirected_to admin_semester_calendar_path(semester_id: semester.id, rows: 5)
    assert_match "第 5 次周六班日期无效", flash[:alert]
    assert_equal before, semester.semester_calendar_entries.order(:seq, :day_type).pluck(:seq, :day_type, :date)
  end

  test "note is attached to the dated row" do
    semester = semesters(:semester_current)

    patch admin_semester_calendar_path,
      params: { semester_id: semester.id, rows: 5,
                entries: { "4" => { saturday_date: "", sunday_date: "2026-10-04", note: "周日独有" } } }

    assert_redirected_to admin_semester_calendar_path(semester_id: semester.id, rows: 5)
    assert_equal "周日独有",
      semester.semester_calendar_entries.find_by!(seq: 4, day_type: "sunday").note
    assert_nil semester.semester_calendar_entries.find_by(seq: 4, day_type: "saturday")
  end

  test "saves phase dates for a daily semester" do
    semester = Semester.create!(
      campuse: campuses(:campuse_1), name: "2027 寒假学期", seq: 9, calendar_type: "daily"
    )

    patch admin_semester_calendar_path,
      params: { semester_id: semester.id, rows: 3,
                entries: {
                  "1" => { phase1_date: "2027-01-20", phase2_date: "2027-02-20", note: "开课" },
                  "2" => { phase1_date: "2027-01-21" },
                  "3" => { phase1_date: "", phase2_date: "" }
                } }

    assert_redirected_to admin_semester_calendar_path(semester_id: semester.id, rows: 3)
    phase1 = semester.semester_calendar_entries.find_by!(seq: 1, day_type: "phase1")
    assert_equal Date.new(2027, 1, 20), phase1.date
    assert_equal "开课", phase1.note
    assert_equal Date.new(2027, 2, 20),
      semester.semester_calendar_entries.find_by!(seq: 1, day_type: "phase2").date
    assert_nil semester.semester_calendar_entries.find_by(seq: 2, day_type: "phase2")
    assert_equal 0, semester.semester_calendar_entries.where(seq: 3).count
  end

  test "blanking both phase dates deletes the daily entries" do
    semester = Semester.create!(
      campuse: campuses(:campuse_1), name: "2027 寒假学期", seq: 9, calendar_type: "daily"
    )
    semester.semester_calendar_entries.create!(seq: 1, day_type: "phase1", date: Date.new(2027, 1, 20))
    semester.semester_calendar_entries.create!(seq: 1, day_type: "phase2", date: Date.new(2027, 2, 20))

    patch admin_semester_calendar_path,
      params: { semester_id: semester.id, rows: 3,
                entries: { "1" => { phase1_date: "", phase2_date: "" } } }

    assert_redirected_to admin_semester_calendar_path(semester_id: semester.id, rows: 3)
    assert_match "清除 2 条", flash[:notice]
    assert_equal 0, semester.semester_calendar_entries.where(seq: 1).count
  end

  test "saving fewer rows keeps entries outside the submitted range" do
    semester = semesters(:semester_current)

    patch admin_semester_calendar_path,
      params: { semester_id: semester.id, rows: 1,
                entries: { "1" => { saturday_date: "2026-09-05" } } }

    assert_redirected_to admin_semester_calendar_path(semester_id: semester.id, rows: 1)
    assert semester.semester_calendar_entries.where(seq: 2).exists?
    assert semester.semester_calendar_entries.where(seq: 3).exists?
  end

  test "cannot update the calendar of another campus semester" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(name: "其他学期", seq: 1)

    patch admin_semester_calendar_path,
      params: { semester_id: other_semester.id, rows: 1, entries: {} }

    assert_response :not_found
  end

  test "grade director cannot access the calendar" do
    user = User.create!(name: "校历主任#{User.count}", password: "password")
    UserCampuse.create!(
      user:, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    sign_in_as user

    get admin_semester_calendar_path
    assert_redirected_to root_path
    assert_match "无权限执行此操作", flash[:alert]
  end
end
