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

  test "grade director dashboard shows four overviews and keeps quick actions" do
    sign_in_as create_grade_director

    get root_path

    assert_response :success
    assert_select "h1", text: "首页概览"
    assert_select "h2", text: "快捷操作"
    assert_select "#grade-director-overview [data-overview-section]", count: 4
    assert_select "#grade-director-overview-absence_makeup h2", text: "缺课/补课学员概览"
    assert_select "#grade-director-overview-warning h2", text: "预警学员概览"
    assert_select "#grade-director-overview-transfer h2", text: "换班（转出）学员概览"
    assert_select "#grade-director-overview-new_students h2", text: "纯新学员（前三次课）概览"
    assert_select "#grade-director-overview [data-overview-section] div.rounded-box", text: "当前没有符合条件的学员。", count: 4

    assert_select "a[href='#{admin_semester_klasses_path}']"
    assert_select "a[href='#{admin_semester_klasses_path}']", text: /班级管理/
    assert_select "a[href='#{admin_students_path}']", text: /在班学员管理/
    assert_select "a[href='#{admin_student_follow_ups_path}']", text: /未入班学员跟进/
    assert_select "a[href='#{admin_guide_path}']"
    # 年级主任不再提供统计报表入口（侧边栏与快捷操作都没有）
    assert_select ".wt-sidebar a[href='#{admin_statistics_reports_path}']", count: 0
    assert_select "a[href='#{admin_statistics_reports_path}']", count: 0

    # 年级主任首页不展示管理员的全校概览卡、课次进度和最近班级/学员
    assert_no_match "学员总数", response.body
    assert_no_match "本学期课次进度", response.body
    assert_select "h2", text: "最近班级", count: 0
    assert_select "h2", text: "最近学员", count: 0

    assert_select "dialog#guide-wizard", count: 0
    assert_select "a[href='#{admin_teachers_path}']", count: 0
    assert_select "a[href='#{root_path(guide: 1)}']", count: 0
    assert_select "#grade-director-genres", text: /提高班/
    assert_match "授权班型 提高班", response.body
  end

  test "grade director overview renders absence warning and new student details" do
    sign_in_as create_grade_director
    klass_a = semester_klasses(:sk_math_2)
    klass_b = semester_klasses(:sk_math_3)
    student = students(:student_7_2)
    student.join_klass(klass_a)
    enrollment = KlassStudent.find_by!(semester_klass: klass_a, student: student)
    first_course = klass_a.courses.find_by!(seq: 1)
    second_course = klass_a.courses.find_by!(seq: 2)
    first_course.update!(start_date: Date.new(2026, 9, 5))
    second_course.update!(start_date: Date.new(2026, 9, 12))
    Attendance.create!(course: first_course, klass_student: enrollment, status: "absent")
    Attendance.create!(course: second_course, klass_student: enrollment, status: "normal")

    pending_student = students(:student_7_3)
    pending_student.join_klass(klass_a)
    pending_enrollment = KlassStudent.find_by!(semester_klass: klass_a, student: pending_student)
    Attendance.find_by!(course: first_course, klass_student: pending_enrollment).update!(status: "absent")
    no_start_student = students(:student_7_4)
    KlassStudent.create!(semester_klass: semester_klasses(:sk_eng_c1), student: no_start_student, status: "in")

    target_course = klass_b.courses.find_by!(seq: 1)
    target_course.update!(start_date: Date.new(2026, 9, 6))
    MakeupAttendance.create!(
      semester_klass: klass_b, course: target_course, student: student, source_course: first_course
    )
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      happened_at: Time.utc(2026, 12, 10, 9), channel: "phone", note_type: "home_school",
      student_issue: "上课注意力不集中", parent_feedback: "", school_plan: "", score: 1
    )

    get root_path

    assert_response :success
    assert_select "#grade-director-overview-absence_makeup", text: /#{Regexp.escape(student.identity_label)}/
    assert_select "#grade-director-overview-absence_makeup", text: /待补课 1 · 已补课 1/
    assert_select "#grade-director-overview-absence_makeup .badge", text: "待补课 1"
    assert_select "#grade-director-overview-absence_makeup .badge", text: "已补课"
    assert_select "#grade-director-overview-absence_makeup", text: /跨班补课：#{Regexp.escape(klass_b.name)} 第1课/
    assert_select "#grade-director-overview-absence_makeup a[href='#{admin_semester_klass_path(klass_a)}']"

    assert_select "#grade-director-overview-warning", text: /#{Regexp.escape(student.identity_label)}/
    assert_select "#grade-director-overview-warning .badge", text: "1 · 整体问题大"
    assert_select "#grade-director-overview-warning", text: /2026-12-10 09:00/
    assert_select "#grade-director-overview-warning p.line-clamp-2", text: "上课注意力不集中"

    assert_select "#grade-director-overview-new_students", text: /#{Regexp.escape(student.identity_label)}/
    assert_select "#grade-director-overview-new_students .badge", text: "前三次有缺勤"
    assert_select "#grade-director-overview-new_students .badge", text: "第1课 · 缺课"
    assert_select "#grade-director-overview-new_students .badge", text: "第2课 · 正常"
    assert_select "#grade-director-overview-new_students .badge", text: "另 1 课未开"
    assert_select "#grade-director-overview-new_students", text: /#{Regexp.escape(no_start_student.identity_label)}/
    assert_select "#grade-director-overview-new_students", text: /尚未开课/
    %w[absence_makeup warning new_students].each do |section_key|
      drawer_id = "gd-overview-#{section_key}-student-#{student.id}"
      frame_id = "gd-overview-#{section_key}-frame-#{student.id}"
      src = drawer_admin_student_path(student, drawer_id: drawer_id, drawer_frame_id: frame_id)
      assert_select "input##{drawer_id}"
      assert_select "div[data-drawer-lazy-src-value='#{src}']"
    end
  end

  test "grade director overview shows all records in fixed height scrollable cards" do
    sign_in_as create_grade_director
    klass = semester_klasses(:sk_math_2)
    (1..7).each do |index|
      student = students(:"student_7_#{index}")
      student.join_klass(klass) unless student == students(:student_7_1)
      CommunicationNote.create!(
        student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
        happened_at: Time.utc(2026, 12, index, 9), channel: "phone", note_type: "home_school",
        student_issue: "沟通#{index}", parent_feedback: "", school_plan: "", score: 1
      )
    end

    get root_path

    assert_response :success
    assert_select "#grade-director-overview [data-overview-section]", count: 4
    assert_select "#grade-director-overview-warning ul.wt-scroll.overflow-y-auto > li", count: 7
    assert_no_match "仅显示前", response.body
  end

  test "grade director overview renders transfer source and target classes" do
    sign_in_as create_grade_director
    source = semester_klasses(:sk_math_2)
    target = semester_klasses(:sk_math_3)
    course = source.courses.find_by!(seq: 1)
    course.update!(start_date: Date.new(2026, 9, 5))
    enrollment = klass_students(:ks_2)
    attendance = Attendance.create!(course: course, klass_student: enrollment, status: "normal")
    KlassTransfer.new(source_sk: source, attendance: attendance, target: target, actor: users(:one)).call

    get root_path

    assert_response :success
    assert_select "#grade-director-overview-transfer", text: /#{Regexp.escape(students(:student_7_1).identity_label)}/
    assert_select "#grade-director-overview-transfer .badge", text: "转出"
    assert_select "#grade-director-overview-transfer", text: /2026-09-05/
    assert_select "#grade-director-overview-transfer a[href='#{admin_semester_klass_path(source)}']", text: source.name
    assert_select "#grade-director-overview-transfer a[href='#{admin_semester_klass_path(target)}']", text: target.name
  end

  test "grade director dashboard keeps quick actions when there is no current semester" do
    sign_in_as create_grade_director
    remove_semesters(campuses(:campuse_1))

    get root_path

    assert_response :success
    assert_select "#grade-director-overview", count: 0
    assert_select ".wt-surface", text: "当前校区还没有设置当前学期，暂无可展示的概览数据。"
    assert_select "h2", text: "快捷操作"
    assert_select "a[href='#{admin_semester_klasses_path}']"
    assert_select "a[href='#{admin_students_path}']", text: /在班学员管理/
    assert_select "a[href='#{admin_student_follow_ups_path}']", text: /未入班学员跟进/
  end

  test "grade director overview student drawer uses section specific lazy frame and close target" do
    sign_in_as create_grade_director
    student = students(:student_7_1)
    drawer_id = "gd-overview-absence_makeup-student-#{student.id}"
    frame_id = "gd-overview-absence_makeup-frame-#{student.id}"

    get drawer_admin_student_path(student, drawer_id: drawer_id, drawer_frame_id: frame_id)

    assert_response :success
    assert_select "turbo-frame##{frame_id}"
    assert_select "label[for='#{drawer_id}']"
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
