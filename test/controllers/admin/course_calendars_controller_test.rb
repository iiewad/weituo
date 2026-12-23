require "test_helper"

class Admin::CourseCalendarsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "requires login" do
    sign_out

    get admin_course_calendar_path

    assert_redirected_to new_session_path
  end

  test "day view renders a room-by-slot matrix" do
    semester_klasses(:sk_math_2).update!(time_slot: time_slots(:one), classroom: classrooms(:two))

    get admin_course_calendar_path(date: "2026-09-05")

    assert_response :success
    assert_select "h1", text: "课程日历"
    assert_select "[data-course-calendar-matrix]"
    assert_select "[data-course-calendar-entry]", count: 1
    assert_select "[data-course-calendar-entry][data-date='2026-09-05'][data-planned='true']"
    assert_select "[data-course-calendar-entry]", text: /#{Regexp.escape(semester_klasses(:sk_math_2).name)}/
    assert_select "[data-course-calendar-entry]", text: /计划/
    assert_select "[data-course-calendar-entry]", text: /张/
    assert_select "[data-course-calendar-entry]", text: /七年级|数学|未设置教室|第 \d+ 课|老师/, count: 0
    assert_select "table th", text: "B202"
    assert_select "table th", text: "08:00-09:30"
    assert_select "table th", text: "未设置时段", count: 0
    assert_select "table th", text: "未设置教室", count: 0
  end

  test "day view falls back to labels for entries without slot or room" do
    get admin_course_calendar_path(date: "2026-09-05")

    assert_response :success
    assert_select "[data-course-calendar-entry]", count: 1
    assert_select "[data-course-calendar-entry]", text: /计划/
    assert_select "table th", text: "未设置时段"
    assert_select "table th", text: "未设置教室"
  end

  test "calendar cards link to the class attendance page" do
    %w[day week].each do |view|
      get admin_course_calendar_path(view: view, date: "2026-09-05")

      assert_response :success
      assert_select "a[data-course-calendar-entry][href='#{admin_semester_klass_path(semester_klasses(:sk_math_2))}']", count: 1
    end
  end

  test "empty day shows the empty state" do
    get admin_course_calendar_path(date: "2026-09-06")

    assert_response :success
    assert_select "[data-course-calendar-entry]", count: 0
    assert_select "p", text: "这一天没有课程安排"
  end

  test "started course moves to its actual date" do
    courses(:sk_2_course_1).update!(start_date: Date.new(2026, 9, 8))

    get admin_course_calendar_path(date: "2026-09-05")
    assert_select "[data-course-calendar-entry]", count: 0

    get admin_course_calendar_path(date: "2026-09-08")
    assert_response :success
    assert_select "[data-course-calendar-entry][data-planned='false']", count: 1
  end

  test "in-progress course is highlighted across calendar views" do
    semester_klasses(:sk_math_2).update!(time_slot: time_slots(:one))
    courses(:sk_2_course_1).update!(start_date: Date.new(2026, 9, 5))

    travel_to Time.utc(2026, 9, 5, 8, 30, 0) do
      %w[day week].each do |view|
        get admin_course_calendar_path(view: view, date: "2026-09-05")

        assert_response :success
        assert_select "[data-course-calendar-entry][data-in-progress='true']", count: 1
        assert_select "[data-course-calendar-entry][data-in-progress='true']", text: /上课中/
      end
    end
  end

  test "course outside its time slot is not highlighted" do
    semester_klasses(:sk_math_2).update!(time_slot: time_slots(:one))
    courses(:sk_2_course_1).update!(start_date: Date.new(2026, 9, 5))

    travel_to Time.utc(2026, 9, 5, 9, 30, 0) do
      get admin_course_calendar_path(date: "2026-09-05")

      assert_select "[data-course-calendar-entry][data-in-progress='true']", count: 0
      assert_select "[data-course-calendar-entry]", text: /上课中/, count: 0
    end
  end

  test "week view groups entries across monday to sunday" do
    get admin_course_calendar_path(view: "week", date: "2026-09-12")

    assert_response :success
    assert_select "[data-calendar-day]", count: 7
    assert_select "[data-calendar-day='2026-09-07']"
    assert_select "[data-calendar-day='2026-09-13']"
    assert_select "[data-course-calendar-entry][data-date='2026-09-12'][data-planned='true']", count: 1
    assert_select "[data-course-calendar-entry]", text: /#{Regexp.escape(semester_klasses(:sk_math_2).name)}/
    assert_select "[data-course-calendar-entry]", text: /张/
  end

  test "invalid date and view fall back to today and day view" do
    get admin_course_calendar_path(date: "not-a-date", view: "month")

    assert_response :success
    assert_select "h1", text: "课程日历"
    assert_match Date.current.strftime("%Y-%m-%d"), response.body
    assert_select "[data-course-calendar-matrix]"
    assert_select "[data-calendar-day]", count: 0
  end

  test "view toggle and date navigation preserve the selected date" do
    travel_to Time.utc(2026, 9, 10, 10, 0, 0) do
      get admin_course_calendar_path(view: "week", date: "2026-09-12",
                                    semester_id: semesters(:semester_current).id)

      assert_select "a[href*='view=day'][href*='date=2026-09-12']"
      assert_select "a[href*='view=classroom']", count: 0
      assert_select "a[href*='view=week'][href*='date=2026-09-05']", count: 1
      assert_select "a[href*='view=week'][href*='date=2026-09-19']"
      assert_select "a[href*='date=2026-09-10']", text: "今日"
    end
  end

  test "date picker jumps to the selected date keeping view and filters" do
    get admin_course_calendar_path(view: "week", date: "2026-09-12",
                                  semester_id: semesters(:semester_current).id,
                                  phase: 1, klass_id: semester_klasses(:sk_math_2).id)

    assert_response :success
    assert_select "input[type='date'][name='date'][value='2026-09-12']"
    assert_select "form[action='#{admin_course_calendar_path}'] input[type='hidden'][name='view'][value='week']"
    assert_select "form[action='#{admin_course_calendar_path}'] input[type='hidden'][name='semester_id'][value='#{semesters(:semester_current).id}']"
    assert_select "form[action='#{admin_course_calendar_path}'] input[type='hidden'][name='phase'][value='1']"
    assert_select "form[action='#{admin_course_calendar_path}'] input[type='hidden'][name='klass_id'][value='#{semester_klasses(:sk_math_2).id}']"
  end

  test "weekend semester shows quick buttons for saturday and sunday" do
    get admin_course_calendar_path(date: "2026-09-09")

    assert_response :success
    assert_select "a[href*='view=day'][href*='date=2026-09-12']", text: "周六"
    assert_select "a[href*='view=day'][href*='date=2026-09-13']", text: "周日"
  end

  test "today button is disabled on weekends for weekend semesters" do
    travel_to Time.utc(2026, 9, 5, 10, 0, 0) do
      get admin_course_calendar_path(date: "2026-09-09")

      assert_response :success
      assert_select "span.btn-disabled[aria-disabled='true']", text: "今日"
      assert_select "a", text: "今日", count: 0
    end
  end

  test "daily semester hides weekend quick buttons" do
    semesters(:semester_next).update!(calendar_type: "daily")

    travel_to Time.utc(2026, 9, 5, 10, 0, 0) do
      get admin_course_calendar_path(date: "2026-09-09", semester_id: semesters(:semester_next).id)

      assert_response :success
      assert_select "a", text: "周六", count: 0
      assert_select "a", text: "周日", count: 0
      assert_select "a", text: "今日"
    end
  end

  test "semester filter switches to another semester" do
    get admin_course_calendar_path(date: "2026-09-05", semester_id: semesters(:semester_previous).id)

    assert_response :success
    assert_select "select[name='semester_id'] option[value='#{semesters(:semester_previous).id}'][selected]"
    assert_select "[data-course-calendar-entry]", count: 0
    # 上学期有 2 个班级，班级下拉为「全部班级」+ 2 个选项
    assert_select "select[name='klass_id'] option", count: 3
  end

  test "phase and class filters narrow the calendar" do
    semester_klasses(:sk_math_3).update!(phase: 2)

    get admin_course_calendar_path(date: "2026-09-05", phase: 2)
    assert_select "[data-course-calendar-entry]", count: 0
    assert_select "select[name='klass_id'] option[value='#{semester_klasses(:sk_math_3).id}']"
    assert_select "select[name='klass_id'] option[value='#{semester_klasses(:sk_math_2).id}']", count: 0

    get admin_course_calendar_path(date: "2026-09-05", klass_id: semester_klasses(:sk_math_2).id)
    assert_select "[data-course-calendar-entry]", count: 1
    assert_select "select[name='klass_id'] option[value='#{semester_klasses(:sk_math_2).id}'][selected]"
  end

  test "manager only sees classes in authorized grades" do
    sign_in_as users(:two)

    get admin_course_calendar_path(date: "2026-09-05")

    assert_response :success
    assert_select "[data-course-calendar-entry]", count: 0
    assert_select "select[name='klass_id'] option[value='#{semester_klasses(:sk_math_2).id}']", count: 0
  end

  test "grade director sees whole school classes with only authorized classes linked" do
    other_klass = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      subject: subjects(:math), teacher: teachers(:math_teacher_1),
      grade: grades(:grade_8), seq: 1, genre: "TG", phase: 1, times: 3, day_type: "saturday"
    )

    sign_in_as create_grade_director(genre_ids: [ "JY" ])

    %w[day week].each do |view|
      get admin_course_calendar_path(view:, date: "2026-09-05")

      assert_response :success
      assert_select "[data-course-calendar-entry]", count: 2
      assert_select "[data-course-calendar-entry]", text: /#{Regexp.escape(semester_klasses(:sk_math_2).name)}/
      assert_select "[data-course-calendar-entry]", text: /#{Regexp.escape(other_klass.name)}/
      assert_select "a[data-course-calendar-entry][href='#{admin_semester_klass_path(semester_klasses(:sk_math_2))}']", count: 1
      assert_select "a[data-course-calendar-entry][href='#{admin_semester_klass_path(other_klass)}']", count: 0
      assert_select "select[name='klass_id'] option[value='#{other_klass.id}']"
    end

    get admin_course_calendar_path(date: "2026-09-05", klass_id: other_klass.id)
    assert_select "[data-course-calendar-entry]", count: 1
    assert_select "[data-course-calendar-entry]", text: /#{Regexp.escape(other_klass.name)}/
  end

  test "campus without semester shows an empty state" do
    campuse = Campuse.create!(school: schools(:school_1), name: "新校区")
    user = User.create!(name: "新校区管理员#{User.count}", password: "password")
    UserCampuse.create!(user: user, campuse: campuse, school: schools(:school_1), role: "admin", grade_ids: [])
    sign_in_as user

    get admin_course_calendar_path

    assert_response :success
    assert_select "p", text: "当前校区还没有学期"
  end

  test "sidebar and dashboard expose the calendar entry" do
    get root_path

    assert_select ".wt-sidebar a[href='#{admin_course_calendar_path}']", text: /课程日历/
    assert_select "[href='#{admin_course_calendar_path}']", text: /课程日历/
  end

  private
    def create_grade_director(genre_ids: [ "TG" ])
      user = User.create!(name: "年级主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: genre_ids
      )
      user
    end
end
