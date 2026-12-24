require "test_helper"

class Admin::StudentsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index" do
    get admin_students_path
    assert_response :success
  end

  test "index shows the enrollment semester instead of guardians" do
    student = students(:student_7_1)
    student.update!(in_semester: semesters(:semester_current))

    get admin_students_path

    assert_response :success
    assert_select "th", text: "入学学期"
    assert_select "th", text: "监护人", count: 0
    assert_select "tr#student-row-#{student.id} td", text: semesters(:semester_current).name
  end

  test "index shows the day school class under the day school" do
    student = students(:student_7_1)
    student.update!(day_school_class_name: "三中 1 班")

    get admin_students_path

    assert_response :success
    assert_select "tr#student-row-#{student.id} td", text: /三中 1 班/
  end

  test "index marks approved and pending exclusions" do
    approved = students(:student_7_1)
    pending = students(:student_7_10)
    enroll_in_current_semester!(pending)
    StudentExclusion.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current), student: approved,
      status: "approved", reason: "特殊学员",
      requested_by: users(:one), reviewed_by: users(:one), reviewed_at: Time.current
    )

    get admin_students_path

    assert_response :success
    assert_select "tr#student-row-#{approved.id} span[aria-label='已排除'][title*='不计入统计报表']", text: "❗"
    assert_select "tr#student-row-#{pending.id} span[aria-label='排除审批中']", text: "❗"
  end

  test "index ignores exclusions from other semesters" do
    student = students(:student_7_3)
    enroll_in_current_semester!(student)
    StudentExclusion.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_previous), student: student,
      status: "approved", reason: "历史排除",
      requested_by: users(:one), reviewed_by: users(:one), reviewed_at: Time.current
    )

    get admin_students_path

    assert_response :success
    assert_select "tr#student-row-#{student.id}"
    assert_select "tr#student-row-#{student.id} span[aria-label='已排除']", count: 0
  end

  test "index filters students by the selected latest communication score" do
    warning = students(:student_7_1)
    normal = students(:student_7_2)
    no_note = students(:student_7_3)
    enroll_in_current_semester!(normal)
    enroll_in_current_semester!(no_note)
    CommunicationNote.create!(
      student: warning, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "需要预警", parent_feedback: "", school_plan: "", score: 2
    )
    CommunicationNote.create!(
      student: normal, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "成绩波动", parent_feedback: "", school_plan: "", score: 4
    )

    get admin_students_path(communication_score: 2)

    assert_response :success
    assert_select "tr#student-row-#{warning.id}"
    assert_select "tr#student-row-#{normal.id}", count: 0
    assert_select "tr#student-row-#{no_note.id}", count: 0
    assert_select "input#communication_score_2[checked]"
    assert_select "input#communication_score_4:not([checked])"
  end

  test "index ignores an invalid communication score and keeps 全部 checked" do
    student = students(:student_7_1)

    get admin_students_path(communication_score: "9")

    assert_response :success
    assert_select "tr#student-row-#{student.id}"
    assert_select "input#communication_score_all[checked]"
  end

  test "evaluation filter excludes students whose latest communication is score 0" do
    cleared = students(:student_7_1)
    normal = students(:student_7_2)
    in_progress = students(:student_7_3)
    enroll_in_current_semester!(normal)
    enroll_in_current_semester!(in_progress)
    CommunicationNote.create!(
      student: cleared, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 2.days.ago, channel: "phone",
      student_issue: "旧预警", parent_feedback: "", school_plan: "", score: 2
    )
    CommunicationNote.create!(
      student: cleared, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "已解除", parent_feedback: "", school_plan: "", score: 0
    )
    CommunicationNote.create!(
      student: normal, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "成绩波动", parent_feedback: "", school_plan: "", score: 4
    )
    CommunicationNote.create!(
      student: in_progress, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 2.days.ago, channel: "phone",
      student_issue: "进行中", parent_feedback: "", school_plan: "", score: nil
    )

    get admin_students_path(communication_score: 4)

    assert_response :success
    assert_select "tr#student-row-#{cleared.id}", count: 0
    assert_select "tr#student-row-#{normal.id}"
    assert_select "tr#student-row-#{in_progress.id}", count: 0

    get admin_students_path(communication_score: 0)

    assert_response :success
    assert_select "tr#student-row-#{cleared.id}"
    assert_select "tr#student-row-#{normal.id}", count: 0
    assert_select "tr#student-row-#{in_progress.id}", count: 0
    assert_select "input#communication_score_0[checked]"
  end

  test "index filters students by current semester attendance status" do
    absent_student = students(:student_7_1)
    sick_student = students(:student_7_2)
    personal_leave_student = students(:student_7_4)
    normal_student = students(:student_7_5)
    other_semester_student = students(:student_7_3)
    enroll_in_current_semester!(normal_student, klass: semester_klasses(:sk_math_3))

    Attendance.create!(
      course: courses(:sk_2_course_1), klass_student: klass_students(:ks_2), status: "absent"
    )
    sick_ks = KlassStudent.create!(
      semester_klass: semester_klasses(:sk_math_3), student: sick_student, status: "in"
    )
    Attendance.create!(
      course: courses(:sk_3_course_1), klass_student: sick_ks, status: "sick_leave"
    )
    personal_leave_ks = KlassStudent.create!(
      semester_klass: semester_klasses(:sk_math_3), student: personal_leave_student, status: "in"
    )
    Attendance.create!(
      course: courses(:sk_3_course_1), klass_student: personal_leave_ks, status: "personal_leave"
    )
    old_ks = KlassStudent.create!(
      semester_klass: semester_klasses(:sk_math_1), student: other_semester_student, status: "in"
    )
    Attendance.create!(
      course: courses(:sk_1_course_1), klass_student: old_ks, status: "absent"
    )

    get admin_students_path(attendance_status: "absent")

    assert_response :success
    assert_select "tr#student-row-#{absent_student.id}"
    assert_select "tr#student-row-#{sick_student.id}", count: 0
    assert_select "tr#student-row-#{personal_leave_student.id}", count: 0
    assert_select "tr#student-row-#{other_semester_student.id}", count: 0
    assert_select "input#attendance_status_absent[checked]"
    assert_select "input#attendance_status_all:not([checked])"

    get admin_students_path(attendance_status: "sick_leave")

    assert_response :success
    assert_select "tr#student-row-#{sick_student.id}"
    assert_select "tr#student-row-#{absent_student.id}", count: 0
    assert_select "input#attendance_status_sick_leave[checked]"

    get admin_students_path(attendance_status: "absence")

    assert_response :success
    assert_select "tr#student-row-#{absent_student.id}"
    assert_select "tr#student-row-#{sick_student.id}"
    assert_select "tr#student-row-#{personal_leave_student.id}"
    assert_select "tr#student-row-#{normal_student.id}", count: 0
    assert_select "tr#student-row-#{other_semester_student.id}", count: 0
    assert_select "input#attendance_status_absence[checked]"
    assert_select "input#attendance_status_all:not([checked])"
  end

  test "index ignores an invalid attendance status and keeps 全部 checked" do
    get admin_students_path(attendance_status: "quit")

    assert_response :success
    assert_select "tr#student-row-#{students(:student_7_1).id}"
    assert_select "input#attendance_status_all[checked]"
  end

  test "student names use the latest communication evaluation color" do
    student = students(:student_7_1)
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 2.days.ago, channel: "phone",
      student_issue: "旧评价", parent_feedback: "", school_plan: "", score: 1
    )
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "新评价", parent_feedback: "", school_plan: "", score: 4
    )

    get admin_students_path

    assert_response :success
    assert_select "span[style*='#166534']", text: student.name
    assert_select "span[style*='#991b1b']", text: student.name, count: 0
  end

  test "in-class list filter and name color ignore sales notes" do
    student = students(:student_7_1)
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 2.days.ago, channel: "phone",
      student_issue: "家校评价", parent_feedback: "", school_plan: "", score: 2
    )
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "销售高意向", parent_feedback: "", school_plan: "", intention: "high"
    )

    get admin_students_path(communication_score: 2)

    assert_response :success
    assert_select "tr#student-row-#{student.id}"
    assert_select "tr#student-row-#{student.id} span[style*='#6b21a8']", text: student.name
    assert_select "tr#student-row-#{student.id} span[style*='#166534']", text: student.name, count: 0

    get admin_students_path(communication_score: 4)

    assert_response :success
    assert_select "tr#student-row-#{student.id}", count: 0
  end

  test "student rows expose detail and edit drawers" do
    student = students(:student_7_1)

    get admin_students_path

    assert_response :success
    assert_select "tr#student-row-#{student.id} input#drawer-student-#{student.id}"
    assert_select "tr#student-row-#{student.id} input#drawer-student-edit-#{student.id}"
    assert_select "tr#student-row-#{student.id} label.drawer-button", count: 2
    assert_select "tr#student-row-#{student.id} label.drawer-button", text: "详情"
    assert_select "tr#student-row-#{student.id} label.drawer-button", text: "编辑"
    assert_select "tr#student-row-#{student.id} div[data-drawer-lazy-src-value='#{drawer_admin_student_path(student)}']"
    assert_select "tr#student-row-#{student.id} div[data-drawer-lazy-src-value='#{edit_admin_student_path(student)}']"
    assert_select "tr#student-row-#{student.id} button[data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{admin_communication_timeline_path(student, embedded: 1)}']", text: "登记沟通"
  end

  test "deleted student rows do not expose an edit drawer" do
    student = students(:student_7_1)
    student.soft_delete!

    get admin_students_path(filter: "deleted")

    assert_response :success
    assert_select "tr#student-row-#{student.id} input#drawer-student-edit-#{student.id}", count: 0
    assert_select "tr#student-row-#{student.id} label.drawer-button", count: 1
    assert_select "tr#student-row-#{student.id} label.drawer-button", text: "详情"
    assert_select "tr#student-row-#{student.id} button[data-controller='communication-drawer-trigger']", text: "登记沟通"
  end

  test "index renders the shared communication workspace drawer outside the detail drawer" do
    student = students(:student_7_1)

    get admin_students_path

    assert_response :success
    assert_select "div[data-controller='communication-drawer'] input#communication-workspace-toggle.drawer-toggle"
    assert_select "div[data-controller='communication-drawer'] turbo-frame#communication-workspace-frame"
    assert_select "dialog#communication-modal", count: 0
    assert_select "tr#student-row-#{student.id} textarea[name='communication_note[student_issue]']", count: 0
  end

  test "index keeps filters in pagination links" do
    get admin_students_path(q: { name_cont: "7_学生1" }, filter: "in_class", page: 1)

    assert_response :success
    assert_select "a[href*='filter=in_class']", minimum: 1
  end

  test "index keeps the filter and quick filter state after searching" do
    get admin_students_path(q: { name_cont: "7_学生1", grade_id_in: [ grades(:grade_7).id ] }, filter: "in_class")

    assert_response :success
    assert_select "form[data-controller='filter-form']"
    assert_select "input[type='search'][name='q[name_cont]'][value='7_学生1']"
    assert_select "input[type='search'][name='q[name_cont]'][data-action*='submitIfEmpty']"
    assert_select "input[name='q[grade_id_in][]'][value='#{grades(:grade_7).id}'][checked]"
    assert_select "div.filter[aria-label='年级筛选'] button.filter-reset[data-action='click->filter-form#clearGroup']", text: "×"
    assert_select "input[name='filter'][value='in_class']"
  end

  test "index filters students by manager" do
    director = User.create!(name: "学员归属主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    assigned = students(:student_7_1)
    unassigned = students(:student_7_2)
    enroll_in_current_semester!(unassigned, klass: unassigned_current_klass)

    get admin_students_path(manager: "unassigned")

    assert_response :success
    assert_select "tr#student-row-#{assigned.id}", count: 0
    assert_select "tr#student-row-#{unassigned.id}"

    get admin_students_path(manager: director.id)

    assert_response :success
    assert_select "tr#student-row-#{assigned.id}"
    assert_select "tr#student-row-#{unassigned.id}", count: 0
    assert_select "input[name='manager[]'][value='#{director.id}'][checked]"
    assert_select "div.filter[aria-label='管理人筛选'] button.filter-reset"
    # 切换顶部状态卡时保留管理人条件
    assert_select "a[href*='manager%5B%5D=#{director.id}'][href*='filter=in_class']", minimum: 1
  end

  test "grade director can filter to their own students" do
    director = User.create!(name: "本人归属主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    enroll_in_current_semester!(students(:student_7_2), klass: unassigned_current_klass)
    sign_in_as director

    get admin_students_path(manager: "mine")

    assert_response :success
    assert_select "tr#student-row-#{students(:student_7_1).id}"
    assert_select "tr#student-row-#{students(:student_7_2).id}", count: 0
    assert_select "input[name='manager[]'][value='mine'][checked][aria-label='只看我管理的']"
    assert_select "div.filter[aria-label='年级筛选']", count: 0
    assert_select "div.filter[aria-label='管理人筛选'] input[type='checkbox']", count: 1
    assert_select "div.filter[aria-label='管理人筛选'] button.filter-reset", count: 0
  end

  test "grade director has no grade filter and a single manager toggle" do
    director = User.create!(name: "两选项主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    enroll_in_current_semester!(students(:student_7_2), klass: unassigned_current_klass)
    sign_in_as director

    get admin_students_path

    assert_response :success
    assert_select "tr#student-row-#{students(:student_7_1).id}"
    assert_select "tr#student-row-#{students(:student_7_2).id}"
    assert_select "div.filter[aria-label='年级筛选']", count: 0
    assert_select "div.filter[aria-label='管理人筛选'] input[type='checkbox']", count: 1
    assert_select "input[name='manager[]'][value='mine'][aria-label='只看我管理的']"
    assert_select "div.filter[aria-label='管理人筛选'] input[type='checkbox'][checked]", count: 0
    assert_select "input[name='manager[]'][value='unassigned']", count: 0
    assert_select "fieldset legend", text: "沟通预警"
    assert_select "div.filter[aria-label='沟通预警筛选'] input[name='communication_score']", count: 7
    assert_select "div.filter[aria-label='沟通预警筛选'] input#communication_score_0"
    assert_select "div.filter[aria-label='沟通预警筛选'] input#communication_score_all[checked]"
  end

  test "grade director manager filter ignores unassigned and manager ids" do
    director = User.create!(name: "忽略越权主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    enroll_in_current_semester!(students(:student_7_2), klass: unassigned_current_klass)
    sign_in_as director

    get admin_students_path(manager: "unassigned")

    assert_response :success
    assert_select "tr#student-row-#{students(:student_7_1).id}"
    assert_select "tr#student-row-#{students(:student_7_2).id}"
    assert_select "div.filter[aria-label='管理人筛选'] input[type='checkbox'][checked]", count: 0
  end

  test "manager can be selected in the manager filter" do
    manager = create_manager
    assigned = students(:student_7_1)
    unassigned = students(:student_7_2)
    enroll_in_current_semester!(unassigned, klass: unassigned_current_klass)

    get admin_students_path(manager: manager.id)

    assert_response :success
    assert_select "tr#student-row-#{assigned.id}"
    assert_select "tr#student-row-#{unassigned.id}", count: 0
    assert_select "input[name='manager[]'][value='#{manager.id}'][checked]"
  end

  test "manager can filter to their own students" do
    manager = create_manager
    enroll_in_current_semester!(students(:student_7_2), klass: unassigned_current_klass)
    sign_in_as manager

    get admin_students_path(manager: "mine")

    assert_response :success
    assert_select "tr#student-row-#{students(:student_7_1).id}"
    assert_select "tr#student-row-#{students(:student_7_2).id}", count: 0
    assert_select "input[name='manager[]'][value='mine'][checked][aria-label='我为管理人']"
    assert_select "input[name='manager[]'][value='#{manager.id}']", count: 0
  end

  test "student index shows the manager as manager" do
    manager = create_manager

    get admin_students_path

    assert_response :success
    assert_select "tr#student-row-#{students(:student_7_1).id}", text: /#{manager.name}/
  end

  test "index accepts multiple grade checkboxes" do
    get admin_students_path(q: { grade_id_in: [ grades(:grade_7).id, grades(:grade_8).id ] })

    assert_response :success
    assert_select "input[name='q[grade_id_in][]'][value='#{grades(:grade_7).id}'][checked]"
    assert_select "input[name='q[grade_id_in][]'][value='#{grades(:grade_8).id}'][checked]"
  end

  test "filter checkboxes keep other filters in the form" do
    director = User.create!(name: "芯片归属主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    sign_in_as director

    get admin_students_path(filter: "in_class", manager: "mine")

    assert_response :success
    assert_select "input[name='manager[]'][value='mine'][checked][aria-label='只看我管理的']"
    assert_select "form input[name='filter'][value='in_class']"
    assert_select "div.filter[aria-label='年级筛选']", count: 0
    assert_select "div.filter[aria-label='管理人筛选'] input[type='checkbox']", count: 1
    assert_select "div.filter button.filter-reset", count: 0
  end

  test "index ignores an unknown manager filter" do
    get admin_students_path(manager: "999999")

    assert_response :success
    assert_select "tr#student-row-#{students(:student_7_1).id}"
  end

  test "index duplicate button lists every student in a same-name group and keeps the state" do
    first = Student.create!(name: "重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    second = Student.create!(name: "重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    other_grade = Student.create!(name: "重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_8))
    unique = Student.create!(name: "不重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    [ first, second, other_grade, unique ].each { |student| enroll_in_current_semester!(student) }

    get admin_students_path(duplicate: "1")

    assert_response :success
    assert_select "tr#student-row-#{first.id}"
    assert_select "tr#student-row-#{first.id}", text: /序号 1/
    assert_select "tr#student-row-#{second.id}"
    assert_select "tr#student-row-#{second.id}", text: /序号 2/
    assert_select "tr#student-row-#{other_grade.id}", count: 0
    assert_select "tr#student-row-#{unique.id}", count: 0
    assert_select "button[aria-pressed='true']", text: "重名检查"
    assert_select "input#duplicate-hidden[name='duplicate'][value='1']"
    assert_select "a[href*='duplicate=1']", minimum: 1
  end

  test "index duplicate button ignores soft-deleted students" do
    active = Student.create!(name: "半重名", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    deleted = Student.create!(name: "半重名", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    enroll_in_current_semester!(active)
    enroll_in_current_semester!(deleted)
    deleted.soft_delete!

    get admin_students_path(duplicate: "1")

    assert_response :success
    assert_select "tr#student-row-#{active.id}", count: 0
    assert_select "tr#student-row-#{deleted.id}", count: 0
  end

  test "detail drawer combines profile with lazy class, exam and communication sections" do
    student = students(:student_7_1)
    student.update!(remark: "家长要求每节课反馈")
    klass_student = klass_students(:ks_1)
    Attendance.create!(
      course: semester_klasses(:sk_math_1).courses.first,
      klass_student:,
      status: "normal"
    )
    get drawer_admin_student_path(student)

    assert_response :success
    assert_select "turbo-frame#student-drawer-frame-#{student.id}"
    drawer = Nokogiri::HTML(response.body)
    assert_includes drawer.text, "监护人"
    assert_includes drawer.text, "家长要求每节课反馈"
    assert_includes drawer.text, "本学期在班"
    assert_not_includes drawer.text, "班级信息"
    assert_includes drawer.to_html, "9_学生1"
    assert_includes drawer.text, student.phone
    assert_select "dt", text: "日校班级", count: 0
    assert_nil drawer.at_css("form input[name='student[name]']")
    assert_nil drawer.at_css("input[name='student[address]']")
    assert_select "a[href='#student-section-profile'][data-turbo='false']", text: "学员信息"
    assert_select "a[href='#student-section-klasses'][data-turbo='false']", text: /班级 \d+/
    assert_select "a[href='#student-section-exams'][data-turbo='false']", text: /成绩 \d+/
    assert_select "a[href='#student-section-communications'][data-turbo='false']", text: /沟通 \d+/
    assert_select "turbo-frame#student-klass-history-frame-#{student.id}[src='#{klass_history_admin_student_path(student, embedded: 1)}']"
    assert_select "turbo-frame#student-exam-history-frame-#{student.id}[src='#{exam_history_admin_student_path(student, embedded: 1)}']"
    assert_select "turbo-frame#student-communication-frame-#{student.id}[src='#{communication_history_admin_student_path(student, embedded: 1)}']"
  end

  test "detail drawer overview summarizes communication, exam, classes and exclusion" do
    student = students(:student_7_1)
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "最近一次沟通", parent_feedback: "", school_plan: "", score: 4
    )
    StudentExclusion.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current), student: student,
      status: "approved", reason: "<div>本学期排除原因</div>",
      requested_by: users(:one), reviewed_by: users(:two), reviewed_at: Time.current
    )

    get drawer_admin_student_path(student)

    assert_response :success
    text = Nokogiri::HTML(response.body).text
    assert_includes text, "最近沟通"
    assert_includes text, "4 · #{CommunicationNote::SCORES[4]}"
    assert_includes text, "最近总分 178.5"
    assert_includes text, "最好第 #{exam_records(:record_1).grade_rank} 名"
    assert_includes text, "本学期在班"
    assert_includes text, "1 个班"
    assert_includes text, "已排除（不计入报表）"
  end

  test "class history drawer lists classes and attendance by semester" do
    student = students(:student_7_1)
    Attendance.create!(
      course: semester_klasses(:sk_math_1).courses.first,
      klass_student: klass_students(:ks_1),
      status: "normal"
    )
    Attendance.create!(
      course: courses(:sk_2_course_2),
      klass_student: klass_students(:ks_2),
      status: "absent"
    )

    get klass_history_admin_student_path(student)

    assert_response :success
    assert_select "turbo-frame#student-klass-history-frame-#{student.id}"
    assert_select "a[href='#{admin_semester_klass_path(semester_klasses(:sk_math_2))}'][data-turbo-frame='_top']",
      text: semester_klasses(:sk_math_2).name
    drawer = Nokogiri::HTML(response.body).text
    assert_includes drawer, "班级信息"
    assert_includes drawer, semester_klasses(:sk_math_1).name
    assert_includes drawer, semester_klasses(:sk_math_2).name
    assert_includes drawer, "在班"
    assert_includes drawer, "当前学期"
    assert_includes drawer, "考勤 1 次 · 出勤 1"
    assert_includes drawer, "缺课课次：第 2 课"
  end

  test "grade directors cannot open class history for students outside their grades" do
    sign_in_as create_grade_director

    get klass_history_admin_student_path(students(:student_8_1))

    assert_response :not_found
  end

  test "exam history drawer shows total trend and subject scores" do
    student = students(:student_7_1)

    get exam_history_admin_student_path(student)

    assert_response :success
    assert_select "turbo-frame#student-exam-history-frame-#{student.id}"
    text = Nokogiri::HTML(response.body).text
    assert_includes text, "成绩历史"
    assert_includes text, "期中考试"
    assert_includes text, "88 / 100"
    assert_includes text, "第 12 名"
    assert_select "svg" # 总分与单科的折线图
  end

  test "embedded exam section keeps the stats without the student header" do
    student = students(:student_7_1)

    get exam_history_admin_student_path(student, embedded: 1)

    assert_response :success
    assert_select "turbo-frame#student-exam-history-frame-#{student.id}"
    text = Nokogiri::HTML(response.body).text
    assert_includes text, "成绩历史"
    assert_includes text, "参加考试"
    assert_not_includes text, student.name
  end

  test "grade directors cannot open exam history for students outside their grades" do
    sign_in_as create_grade_director

    get exam_history_admin_student_path(students(:student_8_1))

    assert_response :not_found
  end

  test "communication history drawer lists the student's notes and opens the workspace drawer" do
    student = students(:student_7_1)
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone", student_issue: "电话回访", parent_feedback: "家长反馈：电话回访", school_plan: "学校方案：电话回访", score: 3
    )

    get communication_history_admin_student_path(student)

    assert_response :success
    assert_select "turbo-frame#student-communication-frame-#{student.id}"
    text = Nokogiri::HTML(response.body).text
    assert_includes text, "沟通记录"
    assert_includes text, "电话回访"
    assert_includes text, "共 1 条"
    workspace_url = admin_communication_timeline_path(student, embedded: 1)
    timeline_url = admin_communication_timeline_path(student, embedded: 1, focus: "timeline")
    assert_select "form[action='#{admin_communication_path(CommunicationNote.last)}']", count: 0
    assert_select "form[action='#{admin_communications_path}']", count: 0
    assert_select "textarea[name='communication_note[student_issue]']", count: 0
    assert_select "details", count: 0
    assert_select "button[data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{workspace_url}']", text: "登记沟通"
    assert_select "a[href='#{timeline_url}'][data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{timeline_url}']", text: "编辑 / 删除记录"
    assert_select "ol li#note-#{CommunicationNote.last.id}"
  end

  test "communication history and drawer overview only include home_school notes" do
    student = students(:student_7_1)
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 2.days.ago, channel: "phone",
      student_issue: "家校内容", parent_feedback: "", school_plan: "", score: 4
    )
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "销售内容", parent_feedback: "", school_plan: "", intention: "high"
    )

    get drawer_admin_student_path(student)

    assert_response :success
    text = Nokogiri::HTML(response.body).text
    assert_includes text, "4 · #{CommunicationNote::SCORES[4]}"
    assert_not_includes text, "销售内容"
    assert_not_includes text, "高意向"

    get communication_history_admin_student_path(student)

    assert_response :success
    text = Nokogiri::HTML(response.body).text
    assert_includes text, "共 1 条"
    assert_includes text, "家校内容"
    assert_not_includes text, "销售内容"
  end

  test "communication workspace opened from follow up defaults to sales context" do
    student = students(:student_7_2)

    get drawer_admin_student_path(student, from: "follow_up")

    assert_response :success
    assert_select "turbo-frame#student-communication-frame-#{student.id}[src='#{communication_history_admin_student_path(student, embedded: 1, from: "follow_up")}']"

    get communication_history_admin_student_path(student, from: "follow_up", embedded: 1)

    assert_response :success
    workspace_url = admin_communication_timeline_path(student, embedded: 1, note_type: "sales")
    timeline_url = admin_communication_timeline_path(student, embedded: 1, focus: "timeline", note_type: "sales")
    assert_select "button[data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{workspace_url}']", text: "登记沟通"
    assert_select "a[href='#{timeline_url}'][data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{timeline_url}']", text: "编辑 / 删除记录"
  end

  test "communication history without follow up keeps the home_school workspace default" do
    student = students(:student_7_1)

    get communication_history_admin_student_path(student, embedded: 1)

    assert_response :success
    workspace_url = admin_communication_timeline_path(student, embedded: 1)
    timeline_url = admin_communication_timeline_path(student, embedded: 1, focus: "timeline")
    assert_select "button[data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{workspace_url}']", text: "登记沟通"
    assert_select "a[href='#{timeline_url}'][data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{timeline_url}']", text: "编辑 / 删除记录"
  end

  test "embedded communication section omits the student header and points the drawer at embedded mode" do
    student = students(:student_7_1)

    get communication_history_admin_student_path(student, embedded: 1)

    assert_response :success
    assert_select "turbo-frame#student-communication-frame-#{student.id}"
    assert_select "form[action='#{admin_communications_path}']", count: 0
    workspace_url = admin_communication_timeline_path(student, embedded: 1)
    timeline_url = admin_communication_timeline_path(student, embedded: 1, focus: "timeline")
    assert_select "button[data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{workspace_url}']", text: "登记沟通"
    assert_select "a[href='#{timeline_url}'][data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{timeline_url}']", text: "编辑 / 删除记录"
    assert_select "h3", text: "沟通记录"
    assert_not_includes Nokogiri::HTML(response.body).text, "最近评价"
  end

  test "communication drawer passes the exam record from the scores page to the workspace drawer" do
    student = students(:student_7_1)
    record = exam_records(:record_1)

    get communication_history_admin_student_path(student, exam_record_id: record.id)

    assert_response :success
    workspace_url = admin_communication_timeline_path(student, embedded: 1, exam_record_id: record.id)
    timeline_url = admin_communication_timeline_path(student, embedded: 1, exam_record_id: record.id, focus: "timeline")
    assert_select "button[data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{workspace_url}']", text: "登记沟通"
    assert_select "a[href='#{admin_communication_timeline_path(student, embedded: 1, focus: "timeline")}'][data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{timeline_url}']", text: "编辑 / 删除记录"
  end

  test "grade directors cannot open communication history for students outside their grades" do
    sign_in_as create_grade_director

    get communication_history_admin_student_path(students(:student_8_1))

    assert_response :not_found
  end

  test "detail drawer shows exclusion history for every semester" do
    student = students(:student_7_1)
    StudentExclusion.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current), student: student,
      status: "approved", reason: "<div>本学期排除原因</div>",
      requested_by: users(:one), reviewed_by: users(:two), reviewed_at: Time.current
    )
    StudentExclusion.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_previous), student: student,
      status: "revoked", reason: "<div>上学期排除原因</div>",
      requested_by: users(:one), revoked_by: users(:two), revoked_at: Time.current
    )

    get drawer_admin_student_path(student)

    assert_response :success
    drawer = Nokogiri::HTML(response.body)
    assert_includes drawer.text, "排除记录"
    assert_includes drawer.text, semesters(:semester_current).name
    assert_includes drawer.text, semesters(:semester_previous).name
    assert_includes drawer.text, "本学期排除原因"
    assert_includes drawer.text, "上学期排除原因"
    assert_includes drawer.text, "已通过"
    assert_includes drawer.text, "已撤销"
  end

  test "class history drawer shows every semester's classes" do
    student = students(:student_7_1)

    # 学员班级历史不随当前学期过滤，更早 / 更晚学期都要看到
    get klass_history_admin_student_path(student)

    assert_response :success
    drawer = Nokogiri::HTML(response.body)
    assert_includes drawer.text, semester_klasses(:sk_math_1).name
    assert_includes drawer.text, semester_klasses(:sk_math_2).name
  end

  test "class history drawer shows a class newer than the flagged current semester" do
    student = students(:student_7_1)
    next_klass = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_next),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 1, times: 1
    )
    KlassStudent.create!(semester_klass: next_klass, student: student, status: "in")

    # 班级比 current 标记（semester_current, seq=2）更新（semester_next, seq=3）也要展示
    get klass_history_admin_student_path(student)

    assert_response :success
    drawer = Nokogiri::HTML(response.body)
    assert_includes drawer.text, next_klass.name
    assert_includes drawer.text, "当前学期"
  end

  %w[in_class not_in_class out_class].each do |filter|
    test "index with #{filter} filter" do
      get admin_students_path(filter: filter)
      assert_response :success
    end
  end

  test "create" do
    assert_difference -> { Student.count }, 1 do
      post admin_students_path, params: { student: {
        name: "新学员", campuse_id: campuses(:campuse_1).id, grade_id: grades(:grade_7).id,
        in_semester_id: semesters(:semester_current).id, day_school_class_name: "初一(3)班", remark: "需要关注",
        guardians_attributes: { "0" => { name: "新家长", phone: "13900000000", relationship: "母亲" } }
      } }
    end
    assert_redirected_to admin_student_follow_ups_path
    student = Student.find_by!(name: "新学员")
    assert_equal "需要关注", student.remark
    assert_equal "初一(3)班", student.day_school_class_name
    assert_equal semesters(:semester_current), student.in_semester
    assert_equal users(:one), student.created_by
    assert_equal [ "13900000000" ], student.guardians.map(&:phone)
  end

  test "create requires at least one guardian" do
    assert_no_difference -> { Student.count } do
      post admin_students_path, params: { student: { name: "无监护人", grade_id: grades(:grade_7).id } }
    end

    assert_redirected_to admin_student_follow_ups_path
    assert_match "请至少填写一位监护人", flash[:alert]
  end

  test "create requires a guardian phone" do
    assert_no_difference -> { Student.count } do
      post admin_students_path, params: { student: {
        name: "缺电话", grade_id: grades(:grade_7).id,
        guardians_attributes: { "0" => { name: "无电话家长", phone: "" } }
      } }
    end

    assert_redirected_to admin_student_follow_ups_path
    assert_match "监护人手机号码不能为空", flash[:alert]
  end

  test "manager cannot create a student in an unauthorized grade" do
    sign_in_as users(:two)

    assert_no_difference -> { Student.count } do
      post admin_students_path, params: { student: {
        name: "越权学员", grade_id: grades(:grade_7).id, day_school_id: day_schools(:one).id
      } }
    end

    assert_redirected_to admin_student_follow_ups_path
    assert_match "授权范围", flash[:alert]
  end

  test "cannot assign a day school from another campus" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_day_school = other_campuse.day_schools.create!(name: "其他日校")

    assert_no_difference -> { Student.count } do
      post admin_students_path, params: { student: {
        name: "越权日校", grade_id: grades(:grade_7).id, day_school_id: other_day_school.id
      } }
    end

    assert_redirected_to admin_student_follow_ups_path
    assert_match "授权范围", flash[:alert]
  end

  test "cannot assign a semester from another campus" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(name: "其他学期", seq: 1)

    assert_no_difference -> { Student.count } do
      post admin_students_path, params: { student: {
        name: "跨校区学员", grade_id: grades(:grade_7).id, in_semester_id: other_semester.id
      } }
    end

    assert_redirected_to admin_student_follow_ups_path
    assert_match "授权范围", flash[:alert]
  end

  test "create saves the referrer" do
    referrer = students(:student_9_2)

    assert_difference -> { StudentReferral.count }, 1 do
      post admin_students_path, params: { student: {
        name: "推荐新生", grade_id: grades(:grade_7).id, referrer_id: referrer.id,
        guardians_attributes: { "0" => { phone: "13900000000" } }
      } }
    end

    assert_equal referrer, Student.find_by!(name: "推荐新生").referrer
  end

  test "options returns matching students and excludes the given id" do
    excluded = students(:student_8_1)

    get options_admin_students_path(q: "8_学生1", exclude_id: excluded.id)

    assert_response :success
    payload = JSON.parse(response.body)
    assert payload.any?
    assert_not_includes payload.map { |student| student["id"] }, excluded.id
    assert payload.all? { |student| student["name"].include?("8_学生1") }
    assert payload.all? { |student| student["detail"].present? }
  end

  test "options requires a search query" do
    get options_admin_students_path

    assert_response :success
    assert_equal [], JSON.parse(response.body)
  end

  test "options limits managers to authorized grades" do
    sign_in_as users(:two)

    get options_admin_students_path(q: "7_学生1")

    assert_response :success
    assert_empty JSON.parse(response.body)

    get options_admin_students_path(q: "8_学生1")

    assert_includes JSON.parse(response.body).map { |student| student["name"] }, "8_学生1"
  end

  test "create always uses the current campus" do
    other = Campuse.create!(name: "第二校区", school: schools(:school_1))

    assert_difference -> { Student.count }, 1 do
      post admin_students_path, params: { student: {
        name: "新学员", grade_id: grades(:grade_7).id, campuse_id: other.id,
        guardians_attributes: { "0" => { phone: "13900000000" } }
      } }
    end

    assert_equal campuses(:campuse_1).id, Student.find_by!(name: "新学员").campuse_id
  end

  test "import creates students from an uploaded file" do
    rows = [
      [ "导入甲", "男", "2000-01-01", 7, 1, "2026-01-01", "三中", "初三(2)班", "", "家长甲", "13800000001", "父亲" ],
      [ "导入乙", "女", "2000-01-01", 7, 1, "2026-01-01", "三中" ],
      [ "坏日校", "男", "2000-01-01", 7, 1, "2026-01-01", "不存在" ]
    ]

    with_memory_cache do
      assert_difference -> { Student.count }, 2 do
        assert_difference -> { Guardian.count }, 1 do
          post import_admin_students_path, params: { students_file: xlsx_upload(rows) }
        end
      end

      assert_equal [ "第 3 行 坏日校：日校「不存在」在本校区不存在" ], FlashDetails.load(flash[:details_token])
    end

    assert_redirected_to admin_student_follow_ups_path
    assert_match "新增 2 名学员", flash[:notice]
    assert_match "1 行未导入", flash[:notice]
    assert_equal "初三(2)班", Student.find_by!(name: "导入甲").day_school_class_name
    assert_equal "家长甲", Student.find_by!(name: "导入甲").guardians.sole.name
    assert_equal users(:one), Student.find_by!(name: "导入甲").created_by
    assert_equal users(:one), Student.find_by!(name: "导入乙").created_by
  end

  test "import without a file redirects with an alert" do
    assert_no_difference -> { Student.count } do
      post import_admin_students_path
    end

    assert_redirected_to admin_student_follow_ups_path
    assert_match "请选择要导入的 Excel 文件", flash[:alert]
  end

  test "import rejects non-xlsx uploads" do
    file = Tempfile.new([ "students", ".csv" ])
    file.write("姓名,性别")
    file.rewind

    assert_no_difference -> { Student.count } do
      post import_admin_students_path, params: {
        students_file: Rack::Test::UploadedFile.new(file.path, "text/csv", original_filename: "students.csv")
      }
    end

    assert_redirected_to admin_student_follow_ups_path
    assert_match "请上传 .xlsx 格式的 Excel 文件", flash[:alert]
  end

  test "import creates students and guardians from an xlsx file" do
    rows = [
      [ "姓名", "性别", "生日", "年级", "层级", "入学学期", "日校", "日校班级", "家庭住址", "监护人1姓名", "监护人1电话", "监护人1关系", "监护人1职业" ],
      [ "表格甲", "男", Date.new(2000, 1, 1), 7, "提高", "current", "三中", "初三(2)班", "", "家长甲", "13800000001", "父亲" ],
      [ "表格乙", "女", Date.new(2000, 1, 1), 7, 1, "current", "三中" ]
    ]

    assert_difference -> { Student.count }, 2 do
      assert_difference -> { Guardian.count }, 1 do
        post import_admin_students_path, params: { students_file: xlsx_upload(rows) }
      end
    end

    assert_redirected_to admin_student_follow_ups_path
    assert_match "新增 2 名学员", flash[:notice]
    student = Student.find_by!(name: "表格甲")
    assert_equal "male", student.gender
    assert_equal Date.new(2000, 1, 1), student.birthday
    assert_equal semesters(:semester_current), student.in_semester
    assert_equal "提高", student.layer
    assert_equal "初三(2)班", student.day_school_class_name
    assert_equal "1", Student.find_by!(name: "表格乙").layer
    assert_equal "家长甲", student.guardians.sole.name
  end

  test "import lists skipped students with reasons in the flash" do
    rows = [
      [ "重复学员", "男", "2000-01-01", 7, 1, "2026-01-01", "三中" ],
      [ "重复学员", "男", "2000-01-01", 7, 1, "2026-01-01", "三中" ],
      [ "坏年级", "男", "2000-01-01", 99, 1, "2026-01-01", "三中" ]
    ]

    with_memory_cache do
      post import_admin_students_path, params: { students_file: xlsx_upload(rows) }

      assert_redirected_to admin_student_follow_ups_path
      assert_equal "新增 1 名学员，更新 1 名学员，1 行未导入", flash[:notice]
      assert_equal [
        "第 3 行 坏年级：年级 99 在本校区不存在"
      ], FlashDetails.load(flash[:details_token])

      get admin_student_follow_ups_path
      assert_select "li", text: "第 3 行 坏年级：年级 99 在本校区不存在"
      assert_select "button[data-clipboard-target='button']", text: "复制明细"
    end
  end

  test "import updates an existing student instead of creating a duplicate" do
    with_memory_cache do
      post import_admin_students_path, params: {
        students_file: xlsx_upload([ [ "更新学员", "男", "2000-01-01", 7, "基础", "", "三中", "初三(1)班", "旧地址" ] ])
      }
      assert_match "新增 1 名学员", flash[:notice]

      assert_no_difference -> { Student.count } do
        post import_admin_students_path, params: {
          students_file: xlsx_upload([ [ "更新学员", "女", "2000-01-01", 7, "", "", "三中", "", "新地址" ] ])
        }
      end

      assert_redirected_to admin_student_follow_ups_path
      assert_equal "新增 0 名学员，更新 1 名学员", flash[:notice]
    end

    student = Student.find_by!(name: "更新学员")
    assert_equal "female", student.gender
    assert_equal "基础", student.layer
    assert_equal "初三(1)班", student.day_school_class_name
    assert_equal "新地址", student.address
  end

  test "import with many skipped rows keeps the session cookie small" do
    rows = (1..300).map { |index| [ "坏学员#{index}", "男", "2000-01-01", 99, 1, "2026-01-01", "不存在" ] }

    with_memory_cache do
      post import_admin_students_path, params: { students_file: xlsx_upload(rows) }

      assert_redirected_to admin_student_follow_ups_path
      assert_equal "新增 0 名学员，300 行未导入", flash[:alert]
      assert_equal 300, FlashDetails.load(flash[:details_token]).size
      assert_operator flash.to_session_value.to_s.bytesize, :<, 1000

      get admin_student_follow_ups_path
    assert_select "[role=alert] li", count: 300
    end
  end

  test "expired flash details show an expired note" do
    with_memory_cache do
      post import_admin_students_path, params: { students_file: xlsx_upload([ [ "坏年级", "男", "2000-01-01", 99, 1, "2026-01-01", "三中" ] ]) }
      Rails.cache.clear

      get admin_student_follow_ups_path
      assert_select "[role=alert] li", count: 0
      assert_select "[role=alert] span", text: "明细已过期，请重新操作查看"
    end
  end

  test "import with only skipped rows alerts with the failure details" do
    with_memory_cache do
      post import_admin_students_path, params: { students_file: xlsx_upload([ [ "坏年级", "男", "2000-01-01", 99, 1, "2026-01-01", "三中" ] ]) }

      assert_equal [ "第 1 行 坏年级：年级 99 在本校区不存在" ], FlashDetails.load(flash[:details_token])
    end

    assert_redirected_to admin_student_follow_ups_path
    assert_equal "新增 0 名学员，1 行未导入", flash[:alert]
  end

  test "downloads the xlsx import template" do
    get template_admin_students_path

    assert_response :success
    assert_equal "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", response.media_type
    assert_match(/attachment/, response.headers["Content-Disposition"])
    assert response.body.start_with?("PK")

    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    strings = workbook.read("xl/sharedStrings.xml").force_encoding("UTF-8")
    assert_includes strings, "姓名"
    assert_includes strings, "日校班级"
    assert_includes strings, "监护人1姓名"
    assert_includes strings, "监护人2电话"
    assert_includes strings, "职业"
    assert_includes strings, "家庭住址"
    assert_includes strings, "学员批量导入填写说明"

    sheets = workbook.read("xl/workbook.xml").force_encoding("UTF-8")
    assert_includes sheets, "学员导入"
    assert_includes sheets, "填写说明"
  end

  test "import rejects non-xlsx files" do
    file = Tempfile.new([ "students", ".csv" ])
    file.write("姓名,性别\n")
    file.rewind
    upload = Rack::Test::UploadedFile.new(file.path, "text/csv", true, original_filename: "students.csv")

    assert_no_difference -> { Student.count } do
      post import_admin_students_path, params: { students_file: upload }
    end

    assert_redirected_to admin_student_follow_ups_path
    assert_match "请上传 .xlsx", flash[:alert]
  end

  test "destroy soft deletes the student and the deleted filter lists it" do
    student = students(:student_7_1)

    delete admin_student_path(student)

    assert_redirected_to admin_students_path
    assert student.reload.deleted?

    get admin_students_path
    assert_select "tr#student-row-#{student.id}", count: 0

    get admin_students_path(filter: "deleted")
    assert_select "tr#student-row-#{student.id}"
    assert_select "tr#student-row-#{student.id} span.badge", text: "已删除"

    patch restore_admin_student_path(student)

    assert_redirected_to admin_students_path(filter: "deleted")
    assert_not student.reload.deleted?
  end

  test "index renders the batch delete toolbar and row checkboxes" do
    get admin_students_path

    assert_response :success
    assert_select "button[data-student-batch-target='deleteButton'][disabled]", text: "批量删除"
    assert_select "input[data-student-batch-target='selectAll']"
    assert_select "input[data-student-batch-target='rowCheckbox']", minimum: 1
  end

  test "delete_batch soft deletes the selected students and keeps the list filters" do
    first = students(:student_7_1)
    second = students(:student_7_2)

    delete delete_batch_admin_students_path(filter: "in_class", q: { name_cont: "学生" }),
      params: { ids: [ first.id, second.id ] }

    assert_redirected_to admin_students_path(filter: "in_class", q: { name_cont: "学生" })
    assert first.reload.deleted?
    assert second.reload.deleted?
    assert_match "已删除 2 名学员", flash[:notice]
  end

  test "delete_batch only touches students in the authorized grades" do
    sign_in_as create_manager
    outside = students(:student_8_1)

    delete delete_batch_admin_students_path, params: { ids: [ outside.id ] }

    assert_redirected_to admin_students_path
    assert_not outside.reload.deleted?
    assert_match "请选择要删除的学员", flash[:alert]
  end

  test "grade director cannot delete a student" do
    sign_in_as create_grade_director
    student = students(:student_7_1)

    delete admin_student_path(student)

    assert_redirected_to root_path
    assert_match "无权限删除学员", flash[:alert]
    assert_not student.reload.deleted?
  end

  test "grade director cannot batch delete students" do
    sign_in_as create_grade_director
    student = students(:student_7_1)

    delete delete_batch_admin_students_path, params: { ids: [ student.id ] }

    assert_redirected_to root_path
    assert_match "无权限删除学员", flash[:alert]
    assert_not student.reload.deleted?
  end

  test "grade director cannot restore a deleted student" do
    student = students(:student_7_1)
    student.soft_delete!
    sign_in_as create_grade_director

    patch restore_admin_student_path(student)

    assert_redirected_to root_path
    assert_match "无权限恢复学员", flash[:alert]
    assert student.reload.deleted?
  end

  test "grade director index hides delete, restore and batch delete controls" do
    deleted = students(:student_7_2)
    deleted.soft_delete!
    sign_in_as create_grade_director
    active = students(:student_7_1)

    get admin_students_path

    assert_response :success
    assert_select "button[data-student-batch-target='deleteButton']", count: 0
    assert_select "input[data-student-batch-target='selectAll']", count: 0
    assert_select "input[data-student-batch-target='rowCheckbox']", count: 0
    assert_select "[data-controller='student-batch']", count: 0
    assert_select "form[action='#{admin_student_path(active)}'] button", count: 0

    get admin_students_path(filter: "deleted")

    assert_response :success
    assert_select "tr#student-row-#{deleted.id}"
    assert_select "form[action='#{restore_admin_student_path(deleted)}'] button", count: 0
  end

  test "options excludes deleted students" do
    student = students(:student_7_1)
    student.soft_delete!

    get options_admin_students_path(q: student.name)

    payload = JSON.parse(response.body)
    assert_not_includes payload.map { |item| item["id"] }, student.id
  end

  test "update" do
    student = students(:student_7_1)
    referrer = students(:student_9_2)
    put admin_student_path(student), params: { student: { name: "改名", remark: "已更新备注", referrer_id: referrer.id } }
    assert_redirected_to admin_students_path
    assert_equal "改名", student.reload.name
    assert_equal "已更新备注", student.remark
    assert_equal referrer, student.referrer
  end

  # 阶段3：入学学期新值仅限当前学期与下学期；保持原值（含历史 / 空）仍可保存
  test "update can keep a locked historical in_semester while editing other fields" do
    student = students(:student_7_1)
    student.update!(in_semester: semesters(:semester_previous))

    put admin_student_path(student), params: { student: { remark: "保持历史入学学期", in_semester_id: semesters(:semester_previous).id } }

    assert_redirected_to admin_students_path
    assert_equal "保持历史入学学期", student.reload.remark
    assert_equal semesters(:semester_previous), student.in_semester
  end

  test "update refuses switching in_semester to a historical semester" do
    student = students(:student_7_1)

    put admin_student_path(student), params: { student: { in_semester_id: semesters(:semester_previous).id } }

    assert_redirected_to admin_students_path
    assert_match "年级、日校或入学学期不在当前授权范围内", flash[:alert]
    assert_not_equal semesters(:semester_previous).id, student.reload.in_semester_id
  end

  test "update refuses switching in_semester to a beyond-next semester" do
    student = students(:student_7_1)
    beyond = campuses(:campuse_1).semesters.create!(name: "下下学期", seq: 4, calendar_type: "weekend")

    put admin_student_path(student), params: { student: { in_semester_id: beyond.id } }

    assert_redirected_to admin_students_path
    assert_match "年级、日校或入学学期不在当前授权范围内", flash[:alert]
    assert_not_equal beyond.id, student.reload.in_semester_id
  end

  test "update allows switching in_semester to the preparing next semester" do
    student = students(:student_7_1)

    put admin_student_path(student), params: { student: { in_semester_id: semesters(:semester_next).id } }

    assert_redirected_to admin_students_path
    assert_equal semesters(:semester_next), student.reload.in_semester
  end

  test "update changes the name sequence when it is free" do
    student = Student.create!(name: "手改序号", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    student.guardians.create!(phone: "13900000000")

    put admin_student_path(student), params: { student: { name: student.name, name_seq: 7, grade_id: grades(:grade_7).id } }

    assert_redirected_to admin_students_path
    assert_equal 7, student.reload.name_seq
    assert_equal "序号 7", student.identity_suffix
  end

  test "update rejects a name sequence taken by a same-name student" do
    student = Student.create!(name: "占序号", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    student.guardians.create!(phone: "13900000000")
    Student.create!(name: "占序号", campuse: campuses(:campuse_1), grade: grades(:grade_7))

    put admin_student_path(student), params: { student: { name: student.name, name_seq: 2, grade_id: grades(:grade_7).id } }

    assert_redirected_to admin_students_path
    assert_match "已被同名的其他学员使用", flash[:alert]
    assert_equal 1, student.reload.name_seq
  end

  test "edit form exposes name_seq but the new form does not" do
    get admin_students_path

    assert_response :success
    # 新建表单不出现序号输入框
    assert_select "form[action='/admin/students'][method='post'] input[name='student[name_seq]']", count: 0

    student = students(:student_7_1)
    get edit_admin_student_path(student)
    assert_response :success
    assert_select "turbo-frame#student-edit-frame-#{student.id}"
    assert_select "form input[type='number'][name='student[name_seq]'][value='#{student.name_seq}']"
  end

  test "update saves the address and a guardian without a name" do
    student = students(:student_7_1)

    put admin_student_path(student), params: { student: {
      name: student.name,
      address: "幸福路 1 号",
      guardians_attributes: {
        "0" => { name: "", phone: "13900000000", relationship: "母亲", occupation: "医生" }
      }
    } }

    assert_redirected_to admin_students_path
    assert_equal "幸福路 1 号", student.reload.address

    guardian = student.guardians.find_by!(phone: "13900000000")
    assert guardian.name.blank?
    assert_equal "医生", guardian.occupation
  end

  test "detail drawer shows the address and guardian occupation while edit drawer keeps inputs" do
    student = students(:student_7_1)
    student.update!(address: "幸福路 1 号")
    student.guardians.create!(phone: "13900000000", relationship: "母亲", occupation: "医生")

    get drawer_admin_student_path(student)

    assert_response :success
    drawer = Nokogiri::HTML(response.body)
    assert_includes drawer.text, "幸福路 1 号"
    assert_includes drawer.to_html, "母亲"
    assert_includes drawer.to_html, "医生"
    assert_nil drawer.at_css("input[name='student[address]']")

    get edit_admin_student_path(student)

    assert_response :success
    edit_drawer = Nokogiri::HTML(response.body)
    assert_equal "幸福路 1 号", edit_drawer.at_css("input[name='student[address]']")["value"]
    assert_includes edit_drawer.to_html, "母亲"
    assert_includes edit_drawer.to_html, "医生"
  end

  test "import rolls back the whole batch and reports the failure" do
    rows = [
      [ "正常导入", "男", "2000-01-01", 7, 1, "2026-01-01", "三中" ],
      [ "超长" * 200, "男", "2000-01-02", 7, 1, "2026-01-01", "三中" ]
    ]

    assert_no_difference -> { Student.count } do
      post import_admin_students_path, params: { students_file: xlsx_upload(rows) }
    end

    assert_redirected_to admin_student_follow_ups_path
    assert_match "已全部回滚", flash[:alert]
  end

  test "student form offers a quick day school entry for admins" do
    get admin_students_path

    assert_response :success
    assert_select "[data-controller='quick-day-school-trigger'][data-quick-day-school-trigger-select-value='#student_new_student_day_school_id']"
    assert_select "dialog#quick-day-school-modal"
  end

  test "managers see the quick day school entry" do
    sign_in_as users(:two)

    get admin_students_path

    assert_response :success
    assert_select "[data-controller='quick-day-school-trigger']"
    assert_select "dialog#quick-day-school-modal"
  end

  test "quick_create returns the new student as json" do
    assert_difference -> { Student.count }, 1 do
      post quick_create_admin_students_path,
        params: { student: { name: "快速学员", grade_id: grades(:grade_7).id } }, as: :json
    end

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal "快速学员", body["name"]
    assert_equal grades(:grade_7).id, body["grade_id"]
    assert_equal grades(:grade_7).name, body["grade_name"]
    assert Student.exists?(id: body["id"], campuse: campuses(:campuse_1), grade: grades(:grade_7))
    assert_equal users(:one), Student.find(body["id"]).created_by
  end

  test "quick_create rejects a grade outside the current campus" do
    assert_no_difference -> { Student.count } do
      post quick_create_admin_students_path,
        params: { student: { name: "越权学员", grade_id: 999_999 } }, as: :json
    end

    assert_response :unprocessable_entity
    assert_includes JSON.parse(response.body)["errors"].first, "年级"
  end

  test "quick_create requires a name" do
    assert_no_difference -> { Student.count } do
      post quick_create_admin_students_path,
        params: { student: { name: "", grade_id: grades(:grade_7).id } }, as: :json
    end

    assert_response :unprocessable_entity
    assert JSON.parse(response.body)["errors"].any?
  end

  test "grade director sees all students in their grades, not other grades" do
    director = create_grade_director
    sign_in_as director

    get admin_students_path

    assert_response :success
    assert_select "tr#student-row-#{students(:student_7_1).id}"
    assert_select "tr#student-row-#{students(:student_8_1).id}", count: 0
  end

  test "grade director does not see student counts on the index" do
    sign_in_as create_grade_director

    get admin_students_path

    assert_response :success
    assert_no_match "名学员", response.body
    assert_select "p.text-2xl", count: 0
    assert_select "a", text: "在班学员"
    assert_select "a", text: "已删除"
  end

  test "student index shows the grade director as manager" do
    director = create_grade_director
    semester_klasses(:sk_math_2).update!(grade_director: director)
    sign_in_as director

    get admin_students_path

    assert_response :success
    assert_select "tr#student-row-#{students(:student_7_1).id}", text: /#{director.name}/
  end

  test "grade director cannot edit a student outside their grades" do
    director = create_grade_director
    sign_in_as director

    patch admin_student_path(students(:student_8_1)), params: { student: { name: "越权改名" } }

    assert_response :not_found
    assert_not_equal "越权改名", students(:student_8_1).reload.name
  end

  test "grade director can import students in authorized grades" do
    director = create_grade_director
    sign_in_as director
    rows = [
      [ "主任导入", "男", "2000-01-01", 7, 1, "", "三中" ],
      [ "越权导入", "男", "2000-01-01", 8, 1, "", "三中" ]
    ]

    with_memory_cache do
      assert_difference -> { Student.count }, 1 do
        post import_admin_students_path, params: { students_file: xlsx_upload(rows) }
      end

      assert_redirected_to admin_student_follow_ups_path
      assert_equal "新增 1 名学员，1 行未导入", flash[:notice]
      assert_equal [ "第 2 行 越权导入：年级 8 不在当前账号授权范围内" ], FlashDetails.load(flash[:details_token])
    end

    assert_equal director, Student.find_by!(name: "主任导入").created_by
    assert_nil Student.find_by(name: "越权导入")
  end

  test "student index opts out of Turbo cache so the manager column refreshes" do
    get admin_students_path

    assert_select "meta[name='turbo-cache-control'][content='no-cache']"
  end

  test "grade director cannot open a drawer for a student outside their grades" do
    director = create_grade_director
    sign_in_as director

    get drawer_admin_student_path(students(:student_8_1))

    assert_response :not_found
  end

  test "grade director cannot open the edit drawer for a student outside their grades" do
    director = create_grade_director
    sign_in_as director

    get edit_admin_student_path(students(:student_8_1))

    assert_response :not_found
  end

  test "drawer renders the detail partial for a deleted student" do
    student = students(:student_7_1)
    student.soft_delete!

    get drawer_admin_student_path(student)

    assert_response :success
    assert_select "turbo-frame#student-drawer-frame-#{student.id}"
    assert_includes response.body, "入学"
  end

  test "status counts count a student with both in and out enrollments once as in class and track deletions" do
    get admin_students_path
    baseline = stat_counts

    student = students(:student_8_1)
    extra = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_8), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 99, times: 1
    )
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_2), student: student, status: "in")
    KlassStudent.create!(semester_klass: extra, student: student, status: "out")
    students(:student_7_2).soft_delete!

    get admin_students_path
    counts = stat_counts

    assert_equal baseline["在班学员"] + 1, counts["在班学员"]
    assert_equal baseline["已删除"] + 1, counts["已删除"]
  end

  test "index query count does not grow with the number of students" do
    baseline = count_queries { get admin_students_path }
    assert_response :success

    80.times do |i|
      student = Student.create!(name: "压测#{i}", campuse: campuses(:campuse_1), grade: grades(:grade_7))
      enroll_in_current_semester!(student)
    end

    expanded = count_queries { get admin_students_path }
    assert_response :success
    assert_operator expanded - baseline, :<=, 2
  end

  test "index treats legacy non-deleted filters as in class" do
    get admin_students_path(filter: "not_in_class")

    assert_response :success
    assert_select "tr#student-row-#{students(:student_7_1).id}"
    assert_select "tr#student-row-#{students(:student_7_2).id}", count: 0
  end

  test "update returns to the follow up list when opened from the follow up page" do
    student = students(:student_7_1)

    put admin_student_path(student), params: { from: "follow_up", student: { remark: "跟进备注" } }

    assert_redirected_to admin_student_follow_ups_path
    assert_equal "跟进备注", student.reload.remark
  end

  test "destroy from the follow up page returns with the follow up filters" do
    student = students(:student_7_2)

    delete admin_student_path(student), params: {
      from: "follow_up", contact_status: "uncontacted", manager: [ "unassigned" ], q: { name_cont: "7_学生" }
    }

    assert_redirected_to admin_student_follow_ups_path(
      contact_status: "uncontacted", manager: [ "unassigned" ], q: { name_cont: "7_学生" }
    )
    assert student.reload.deleted?
  end

  test "edit drawer opened from follow up keeps the from parameter in the edit form" do
    student = students(:student_7_2)

    get edit_admin_student_path(student, from: "follow_up")

    assert_response :success
    assert_select "turbo-frame#student-edit-frame-#{student.id}"
    assert_select "form input[type='hidden'][name='from'][value='follow_up']"
  end

  test "edit drawer opened from the in-class list has no follow up marker" do
    student = students(:student_7_1)

    get edit_admin_student_path(student)

    assert_response :success
    assert_select "form input[type='hidden'][name='from']", count: 0
  end

  test "duplicate filter shows merge entry for active students" do
    target = Student.create!(name: "列表重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    source = Student.create!(name: "列表重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    deleted = Student.create!(name: "列表重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    enroll_in_current_semester!(target)
    enroll_in_current_semester!(source)
    deleted.soft_delete!

    get admin_students_path(duplicate: "1")

    assert_response :success
    assert_select "tr#student-row-#{target.id} a[href=?]",
      new_admin_student_merge_path(target_student_id: target.id, duplicate: "1"), text: "合并"
    assert_select "tr#student-row-#{source.id} a[href=?]",
      new_admin_student_merge_path(target_student_id: source.id, duplicate: "1"), text: "合并"

    get admin_students_path(filter: "deleted", duplicate: "1")

    assert_response :success
    assert_select "tr#student-row-#{deleted.id}"
    assert_select "tr#student-row-#{deleted.id} a", text: "合并", count: 0
  end

  test "deleted merged source shows destination and cannot be restored" do
    target = Student.create!(name: "合并列表测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    source = Student.create!(name: "合并列表测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    assert StudentMergeService.merge!(source: source, target: target, actor: users(:one)).ok?

    get admin_students_path(filter: "deleted")

    assert_response :success
    assert_select "tr#student-row-#{source.id}", text: /已合并/
    assert_select "tr#student-row-#{source.id}", text: /→ #{Regexp.escape(target.identity_label)}/
    assert_select "tr#student-row-#{source.id} form[action='#{restore_admin_student_path(source)}']", count: 0

    patch restore_admin_student_path(source)

    assert_redirected_to admin_students_path(filter: "deleted")
    assert_match "不能恢复", flash[:alert]
    assert source.reload.deleted?
  end

  test "detail drawer offers merge when duplicate candidates exist and shows merged source info" do
    target = Student.create!(name: "抽屉合并测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    source = Student.create!(name: "抽屉合并测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))

    get drawer_admin_student_path(target)

    assert_response :success
    assert_select "a[href='#{new_admin_student_merge_path(target_student_id: target.id)}']", text: "合并重名档案"

    assert StudentMergeService.merge!(source: source, target: target, actor: users(:one)).ok?

    get drawer_admin_student_path(source)

    assert_response :success
    assert_select "a", text: "合并重名档案", count: 0
    assert_includes response.body, "已合并"
    assert_includes response.body, "不能恢复或编辑"
    assert_includes response.body, target.identity_label

    get drawer_admin_student_path(target)

    assert_response :success
    assert_includes response.body, "已并入的来源档案"
    assert_includes response.body, source.identity_label
  end

  test "merged source cannot be edited or updated" do
    target = Student.create!(name: "合并编辑测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    source = Student.create!(name: "合并编辑测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    assert StudentMergeService.merge!(source: source, target: target, actor: users(:one)).ok?

    get edit_admin_student_path(source)

    assert_redirected_to admin_students_path
    assert_match "不能编辑", flash[:alert]

    patch admin_student_path(source), params: { student: { remark: "不应写入" } }

    assert_redirected_to admin_students_path
    assert_match "不能编辑", flash[:alert]
    assert_nil source.reload.remark
  end

  private
    def stat_counts
      doc = Nokogiri::HTML(response.body)
      %w[在班学员 已删除].to_h do |label|
        card = doc.at_xpath("//p[normalize-space(text())='#{label}']/..")
        [ label, card.at_css("p.mt-1").text.to_i ]
      end
    end

    def enroll_in_current_semester!(student, klass: semester_klasses(:sk_math_2), status: "in")
      KlassStudent.create!(semester_klass: klass, student: student, status: status)
    end

    # 班型 JY 不在年级主任的 TG 授权范围内，入班后仍归属「未分配管理人」
    def unassigned_current_klass
      @unassigned_current_klass ||= SemesterKlass.create!(
        campuse: campuses(:campuse_1), semester: semesters(:semester_current),
        grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
        genre: "JY", seq: 90, times: 1
      )
    end

    def count_queries
      queries = 0
      test_thread = Thread.current
      callback = ->(_name, _start, _finish, _id, payload) {
        if Thread.current == test_thread && !payload[:name].in?([ "SCHEMA", "TRANSACTION" ])
          queries += 1
        end
      }

      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
      queries
    end

    def create_grade_director(genres: [ "TG" ])
      user = User.create!(name: "年级主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: genres
      )
      user
    end

    def create_manager(genres: [ "TG" ])
      user = User.create!(name: "管理员#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "manager",
        grade_ids: [ grades(:grade_7).id ], genre_ids: genres
      )
      user
    end

    # 测试环境默认 null_store，明细存不进缓存；涉及 flash 明细的用例临时换成内存缓存
    def with_memory_cache
      original_cache = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      yield
    ensure
      Rails.cache = original_cache
    end

    def xlsx_upload(rows)
      package = Axlsx::Package.new
      package.workbook.add_worksheet(name: "学员") do |sheet|
        rows.each { |row| sheet.add_row(row) }
      end

      file = Tempfile.new([ "students", ".xlsx" ])
      file.binmode
      package.serialize(file.path)
      file.rewind

      Rack::Test::UploadedFile.new(
        file.path,
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        true,
        original_filename: "students.xlsx"
      )
    end
end
