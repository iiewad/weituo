require "test_helper"

class Admin::CommunicationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @campuse = campuses(:campuse_1)
    @semester = semesters(:semester_current)
    @student = students(:student_7_1)
    enroll_in_current_semester(@student)
    @admin = users(:one)
  end

  test "index lists in-class students within authorized grades" do
    get admin_communications_path, params: { only_warning: "" }
    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/
  end

  test "index renders the shared workspace drawer and row triggers" do
    get admin_communications_path, params: { only_warning: "" }

    assert_response :success
    assert_select "div[data-controller='communication-drawer'] input#communication-workspace-toggle.drawer-toggle"
    assert_select "div[data-controller='communication-drawer'] turbo-frame#communication-workspace-frame"
    assert_select "button[data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{admin_communication_timeline_path(@student, embedded: 1)}']", text: "沟通登记"
    assert_select "dialog#communication-modal", count: 0
  end

  test "index checks warning filter by default and keeps all score levels" do
    other = students(:student_7_3)
    enroll_in_current_semester(other)
    create_note(@student, score: 1)
    create_note(other, score: 5)

    get admin_communications_path

    assert_response :success
    assert_select "input[type='checkbox'][name='only_warning'][checked]", count: 1
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{other.identity_label}/
  end

  test "warning filter drops students whose latest note is score 0" do
    create_note(@student, score: 2)
    create_note(@student, score: 0, happened_at: 1.hour.ago)

    get admin_communications_path

    assert_select "td", text: /#{@student.identity_label}/, count: 0
  end

  test "warning filter drops students whose latest note has a blank score" do
    create_note(@student, score: 2)
    create_note(@student, score: nil, happened_at: 1.hour.ago)

    get admin_communications_path

    assert_select "td", text: /#{@student.identity_label}/, count: 0
  end

  test "grade director sees rates instead of in-class student counts" do
    director = User.create!(name: "沟通年级主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: @campuse, role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    sign_in_as director

    get admin_communications_path

    assert_response :success
    assert_match "近 30 天沟通覆盖率", response.body
    assert_match "近 30 天未沟通占比", response.body
    assert_select "p", text: "在班学员", count: 0
    assert_no_match "近 30 天有沟通", response.body
    assert_no_match "名学员", response.body
  end

  test "index excludes students not enrolled in any class" do
    not_enrolled = students(:student_7_2)
    get admin_communications_path, params: { only_warning: "" }
    assert_response :success
    assert_select "td", text: /#{not_enrolled.identity_label}/, count: 0
  end

  test "index roster is not limited to the current semester but klass dropdown is" do
    past = students(:student_7_2)
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_1), student: past, status: "in")
    create_note(past, score: 3)

    get admin_communications_path

    assert_select "td", text: /#{past.identity_label}/
    assert_select "select[name='klass_id'] option", text: /#{semester_klasses(:sk_math_2).name}/
    assert_select "select[name='klass_id'] option", text: /#{semester_klasses(:sk_math_1).name}/, count: 0
  end

  test "only_enrolled filter keeps students enrolled in the current semester" do
    past = students(:student_7_2)
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_1), student: past, status: "in")

    get admin_communications_path, params: { only_warning: "" }
    assert_select "td", text: /#{past.identity_label}/
    assert_select "input[type='checkbox'][name='only_enrolled'][checked]", count: 0

    get admin_communications_path, params: { only_warning: "", only_enrolled: "1" }
    assert_select "td", text: /#{past.identity_label}/, count: 0
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "input[type='checkbox'][name='only_enrolled'][checked]", count: 1
  end

  test "timeline shows student notes and creation form" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "电话回访", parent_feedback: "家长反馈：电话回访", school_plan: "学校方案：电话回访",
      score: 3, exam_record: exam_records(:record_1)
    )
    get admin_communication_timeline_path(@student)
    assert_response :success
    assert_select "turbo-frame#communication-workspace-frame"
    assert_select "section#communication-form form[action='#{admin_communications_path}'][data-turbo-frame='_top']"
    assert_select "section#communication-form input[name='communication_note[student_id]'][value='#{@student.id}']"
    assert_select "section#communication-form textarea[name='communication_note[student_issue]']"
    assert_select "section#communication-form select[name='communication_note[guardian_id]'] option", text: guardians(:g_1).display_label
    assert_select "dd", text: /电话回访/, minimum: 1
    # 沟通方式带图标（微信 / 电话 / 面谈 / 其他）
    assert_select "span.badge svg[aria-hidden='true']", minimum: 1
    assert_select "ol li#note-#{note.id}"
    assert_select "a[href='#{edit_admin_communication_path(note)}'][data-turbo-frame='communication-form-frame']", text: "编辑"
    assert_select "div[data-drawer-lazy-src-value='#{edit_admin_communication_path(note)}']", count: 0
    assert_select "label.drawer-button", text: "添加沟通记录", count: 0
    assert_select "span.badge", text: /3 · 固定后进生/
    assert_select "span.badge", text: "关联成绩"
    assert_match "期中考试", response.body
    assert_match "178.5", response.body
  end

  test "timeline places evaluation last and leaves new notes unscored" do
    get admin_communication_timeline_path(@student)

    assert_response :success
    assert_select "input[type='radio'][name='communication_note[score]']", count: 7
    assert_select "input[type='radio'][name='communication_note[score]'][checked]", count: 1
    assert_select "input[type='radio'][name='communication_note[score]'][value=''][checked]"
    assert_select "input[type='radio'][name='communication_note[score]'][value='1']:not([checked])"
    assert_select "input[type='radio'][name='communication_note[channel]']", count: 4
    assert_select "input[type='radio'][name='communication_note[channel]'][value='wechat'][checked]"
    assert_select "select[name='communication_note[channel]']", count: 0
    assert_select "div.sticky.bottom-0", text: /Ctrl\/⌘ \+ Enter 快速保存/
    form_html = Nokogiri::HTML(response.body).at_css("section#communication-form form").to_html
    assert_operator form_html.index("communication_note[school_plan]"), :<,
      form_html.index("communication_note[score]")
    assert_operator form_html.index("communication_note[score]"), :<,
      form_html.index("type=\"submit\"")
  end

  test "timeline displays guardian relationship instead of name in the select and note badge" do
    guardian = Guardian.create!(student: @student, name: "家长姓名不应展示", phone: "13800001111", relationship: "母亲")
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester, author: @admin, guardian: guardian,
      happened_at: 1.day.ago, channel: "phone",
      student_issue: "母亲来电", parent_feedback: "家长反馈：母亲来电", school_plan: "学校方案：母亲来电", score: 3
    )

    get admin_communication_timeline_path(@student)
    assert_response :success

    option = css_select("section#communication-form select[name='communication_note[guardian_id]'] option[value='#{guardian.id}']").sole
    assert_equal "母亲", option.text.strip
    assert_select "ol li#note-#{note.id} span.badge", text: "母亲"
    assert_select "ol li#note-#{note.id} span.badge", text: /家长姓名不应展示/, count: 0
  end

  test "timeline lazy loads profile and exam panes on demand" do
    @student.update!(remark: "课堂反馈需要及时", in_semester: @semester)
    courses(:sk_2_course_1).update!(start_date: Date.new(2026, 12, 1))
    Attendance.create!(course: courses(:sk_2_course_1), klass_student: klass_students(:ks_2), status: "absent")
    host = semester_klasses(:sk_math_3)
    host_course = courses(:sk_3_course_1)
    host_course.update!(start_date: Date.new(2026, 12, 2))
    MakeupAttendance.create!(semester_klass: host, course: host_course, student: @student)
    StudentExclusion.create!(
      campuse: @campuse, semester: @semester, student: @student,
      status: "approved", reason: "<div>本学期不计入统计</div>",
      requested_by: @admin, reviewed_by: @admin, reviewed_at: Time.current
    )

    get admin_communication_timeline_path(@student)

    assert_response :success
    assert_select "section#communication-timeline"
    assert_select "section#communication-profile-pane", count: 0
    assert_select "section#communication-exam-pane", count: 0
    assert_select "nav[role='tablist'] a[role='tab'][aria-selected='true']", text: "沟通记录"
    assert_select "h3", text: "学员信息", count: 0
    assert_select "h3", text: "成绩历史", count: 0

    get admin_communication_timeline_path(@student, pane: "profile")

    assert_response :success
    assert_select "section#communication-profile-pane"
    assert_select "section#communication-timeline", count: 0
    assert_select "section#communication-exam-pane", count: 0
    assert_select "nav[role='tablist'] a[role='tab'][aria-selected='true']", text: "档案与考勤"
    assert_select "h3", text: "学员信息"
    assert_select "h3", text: "班级信息"
    assert_select "h3", text: "最近缺勤 / 请假"
    assert_select "h3", text: "成绩历史", count: 0
    assert_select "a[href='#{admin_semester_klass_path(semester_klasses(:sk_math_2))}'][data-turbo-frame='_top']",
      text: semester_klasses(:sk_math_2).name, minimum: 1
    text = Nokogiri::HTML(response.body).text
    assert_includes text, @student.phone
    assert_includes text, @student.remark
    assert_includes text, guardians(:g_1).phone
    assert_includes text, "本学期不计入统计"
    assert_includes text, "缺课课次：第 1 课"
    assert_includes text, "已补课：#{host.name} · 第 1 课"
    assert_includes text, "缺课"

    get admin_communication_timeline_path(@student, pane: "exam")

    assert_response :success
    assert_select "section#communication-exam-pane"
    assert_select "section#communication-profile-pane", count: 0
    assert_select "section#communication-timeline", count: 0
    assert_select "nav[role='tablist'] a[role='tab'][aria-selected='true']", text: "成绩"
    assert_select "div#exam-score-history-#{@student.id}", text: /成绩历史/
    assert_select "h3", text: "学员信息", count: 0
    exam_text = Nokogiri::HTML(response.body).text
    assert_includes exam_text, "成绩历史"
    assert_includes exam_text, "参加考试"
    assert_includes exam_text, "期中考试"
    assert_includes exam_text, "178.5"
  end

  test "workspace pane tabs preserve context and switch through turbo streams" do
    exam = exams(:exam_current)
    record = exam_records(:record_1)

    get admin_communication_timeline_path(
      @student, embedded: 1, note_type: "sales", record_type: "all", exam_id: exam.id, exam_record_id: record.id
    )

    assert_response :success
    assert_select "nav[role='tablist'] a[role='tab'][data-turbo-stream='true']", count: 3
    tabs = Nokogiri::HTML(response.body).css("nav[role='tablist'] a[role='tab']").to_h { |link| [ link.text.strip, link ] }
    timeline_tab = tabs.fetch("沟通记录")
    exam_tab = tabs.fetch("成绩")
    profile_tab = tabs.fetch("档案与考勤")
    assert_equal "true", timeline_tab["aria-selected"]
    assert_equal "false", exam_tab["aria-selected"]

    timeline_query = Rack::Utils.parse_query(timeline_tab["href"].split("?", 2).last)
    assert_equal({ "embedded" => "1", "note_type" => "sales", "record_type" => "all",
                   "exam_id" => exam.id.to_s, "exam_record_id" => record.id.to_s }, timeline_query)
    [ [ exam_tab, "exam" ], [ profile_tab, "profile" ] ].each do |link, pane|
      query = Rack::Utils.parse_query(link["href"].split("?", 2).last)
      assert_equal pane, query["pane"]
      assert_equal "1", query["embedded"]
      assert_equal "sales", query["note_type"]
      assert_equal "all", query["record_type"]
      assert_equal exam.id.to_s, query["exam_id"]
      assert_equal record.id.to_s, query["exam_record_id"]
    end

    get admin_communication_timeline_path(
      @student, embedded: 1, note_type: "sales", record_type: "all", exam_id: exam.id, pane: "exam"
    ), headers: { "Accept" => "text/vnd.turbo-stream.html" }

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream", count: 3
    assert_select "turbo-stream[action='replace'][target='communication-main-pane']"
    assert_select "turbo-stream[action='replace'][target='communication-overview-summary']"
    assert_select "turbo-stream[action='update'][target='communication-record-type-field']"
    assert_includes response.body, "communication-exam-pane"
    assert_includes response.body, "exam-score-history-#{@student.id}"
    assert_includes response.body, 'value="all"'
    assert_no_match(/communication-form-frame/, response.body)
    assert_no_match(/exam-score-entry/, response.body)

    get admin_communication_timeline_path(
      @student, embedded: 1, note_type: "sales", record_type: "sales"
    ), headers: { "Accept" => "text/vnd.turbo-stream.html" }

    assert_response :success
    assert_select "turbo-stream", count: 3
    assert_select "turbo-stream[action='replace'][target='communication-main-pane']"
    assert_select "turbo-stream[action='replace'][target='communication-overview-summary']"
    assert_select "turbo-stream[action='update'][target='communication-record-type-field']"
    assert_includes response.body, "communication-timeline"
    assert_includes response.body, 'value="sales"'
    assert_no_match(/communication-form-frame/, response.body)
    assert_no_match(/textarea/, response.body)
  end

  test "timeline overview aligns with the student detail drawer" do
    CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "最近一次沟通", parent_feedback: "", school_plan: "", score: 4
    )
    StudentExclusion.create!(
      campuse: @campuse, semester: @semester, student: @student,
      status: "approved", reason: "<div>本学期不计入统计</div>",
      requested_by: @admin, reviewed_by: @admin, reviewed_at: Time.current
    )

    get drawer_admin_student_path(@student)
    assert_response :success
    drawer_overview = Nokogiri::HTML(response.body).at_css("[data-student-overview-chips]").text.squish

    get admin_communication_timeline_path(@student)
    assert_response :success
    timeline_text = Nokogiri::HTML(response.body).text
    timeline_overview = Nokogiri::HTML(response.body).at_css("[data-student-overview-chips]").text.squish

    assert_equal drawer_overview, timeline_overview
    assert_includes timeline_text, "最近沟通"
    assert_includes timeline_text, "4 · #{CommunicationNote::SCORES[4]}"
    assert_includes timeline_text, "最近总分 178.5"
    assert_includes timeline_text, "最好第 #{exam_records(:record_1).grade_rank} 名"
    assert_includes timeline_text, "本学期在班"
    assert_includes timeline_text, "1 个班"
    assert_includes timeline_text, "已排除（不计入报表）"
    assert_includes timeline_text, "沟通记录 1 条"
    assert_includes timeline_text, "参加考试 1 场"
  end

  test "timeline preselects the requested exam record and ignores foreign or invalid ids" do
    record = exam_records(:record_1)

    get admin_communication_timeline_path(@student, exam_record_id: record.id)

    assert_response :success
    assert_select "select[name='communication_note[exam_record_id]'] option[selected][value='#{record.id}']"

    other = students(:student_7_3)
    other_record = ExamRecord.create!(
      exam: exams(:exam_current), student: other, grade: grades(:grade_7), total_score: 90
    )

    get admin_communication_timeline_path(@student, exam_record_id: other_record.id)

    assert_response :success
    assert_select "select[name='communication_note[exam_record_id]'] option[value='#{other_record.id}']", count: 0
    assert_select "select[name='communication_note[exam_record_id]'] option[selected]", text: /期中考试/, count: 0

    get admin_communication_timeline_path(@student, exam_record_id: 999_999)

    assert_response :success
    assert_select "select[name='communication_note[exam_record_id]'] option[selected]", text: /期中考试/, count: 0
  end

  test "timeline with exam_id shows the score form and lazy loads exam history" do
    exam = exams(:exam_current)
    record = exam_records(:record_1)

    get admin_communication_timeline_path(@student, embedded: 1, exam_id: exam.id)

    assert_response :success
    assert_select "section#exam-score-entry", text: /本场成绩登记/
    assert_select "section#exam-score-entry [aria-label='第 1 步']", text: "1"
    assert_select "section#communication-form [aria-label='第 2 步']", text: "2"
    assert_operator response.body.index('id="exam-score-entry"'), :<, response.body.index('id="communication-form"')
    assert_select "section#communication-exam-pane", count: 0
    assert_no_match(/id="exam-score-history-#{@student.id}"/, response.body)
    assert_select "turbo-frame#exam-score-drawer-frame-#{@student.id}[src='#{drawer_admin_exam_score_path(exam, @student, workspace: 1, embedded: 1)}']"
    assert_select "select[name='communication_note[exam_record_id]'] option[selected][value='#{record.id}']"
    assert_select "section#communication-form input[name='exam_id'][value='#{exam.id}']"
    assert_select "nav[aria-label='沟通记录类型'] a", count: 3
    css_select("nav[aria-label='沟通记录类型'] a").each do |link|
      assert_equal exam.id.to_s, Rack::Utils.parse_query(link["href"].split("?", 2).last)["exam_id"]
    end

    get admin_communication_timeline_path(@student, embedded: 1, exam_id: exam.id, pane: "exam")

    assert_response :success
    assert_select "section#exam-score-entry", text: /本场成绩登记/
    assert_select "section#communication-exam-pane"
    assert_select "div#exam-score-history-#{@student.id}", text: /成绩历史/
    assert_select "section#communication-timeline", count: 0
  end

  test "timeline ignores an inaccessible exam_id" do
    exam = exams(:exam_current)
    director = create_director(grade_ids: [ grades(:grade_7).id ])
    sign_in_as director
    # 把考试改成只覆盖未授权年级，工作台不应展示成绩登记区
    exam.update!(grade_ids: [ grades(:grade_8).id ])

    get admin_communication_timeline_path(@student, embedded: 1, exam_id: exam.id, pane: "exam")

    assert_response :success
    assert_select "section#exam-score-entry", count: 0
    assert_select "section#communication-exam-pane"
    assert_select "div#exam-score-history-#{@student.id}"
    assert_select "section#communication-form input[name='exam_id']", count: 0
  end

  test "exam workspace context is preserved through edit and note actions" do
    exam = exams(:exam_current)
    note = create_note(@student, score: 4)

    get admin_communication_timeline_path(@student, embedded: 1, exam_id: exam.id)
    assert_response :success
    assert_select "a[href='#{edit_admin_communication_path(note, embedded: 1, exam_id: exam.id)}']", text: "编辑"
    assert_select "form[action='#{admin_communication_path(note, embedded: "1", exam_id: exam.id)}'] button", text: "删除"

    get edit_admin_communication_path(note, embedded: 1, exam_id: exam.id),
      headers: { "Turbo-Frame" => "communication-form-frame" }
    assert_response :success
    assert_select "input[name='exam_id'][value='#{exam.id}']"

    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        embedded: "1", exam_id: exam.id,
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          student_issue: "工作台沟通", parent_feedback: "", school_plan: "", score: 3
        }
      }
    end
    created = CommunicationNote.last
    assert_redirected_to admin_communication_timeline_path(
      @student, embedded: 1, exam_id: exam.id, anchor: "note-#{created.id}"
    )

    follow_redirect!
    assert_response :success
    assert_select "section#exam-score-entry"
    assert_select "section#communication-form input[name='exam_id'][value='#{exam.id}']"
  end

  test "embedded timeline renders only the workspace frame with embedded form and note actions" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "抽屉内记录", parent_feedback: "", school_plan: "", score: 3
    )

    get admin_communication_timeline_path(@student, embedded: 1)

    assert_response :success
    assert_no_match(/<html[\s>]/i, response.body)
    assert_select "turbo-frame#communication-workspace-frame"
    assert_select "section#communication-form form[action='#{admin_communications_path}'][data-turbo-stream='true']"
    assert_select "section#communication-form form[data-turbo-frame]", count: 0
    assert_select "section#communication-form [aria-label='第 2 步']", count: 0
    assert_select "section#communication-form input[name='embedded'][value='1']"
    assert_select "input[name='communication_note[student_id]'][value='#{@student.id}']"
    assert_select "a[href='#{edit_admin_communication_path(note, embedded: 1)}'][data-turbo-frame='communication-form-frame']", text: "编辑"
    assert_select "turbo-frame#communication-form-frame"
    assert_select "form[action='#{admin_communication_path(note, embedded: "1")}'][data-turbo-stream='true'] button", text: "删除"
  end

  test "create adds a note and redirects to timeline" do
    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601,
          channel: "wechat", student_issue: "微信沟通", parent_feedback: "家长反馈：微信沟通", school_plan: "学校方案：微信沟通", score: 3
        }
      }
    end
    note = CommunicationNote.last
    assert_redirected_to admin_communication_timeline_path(@student, anchor: "note-#{note.id}")
    assert_equal "微信沟通", note.student_issue
    assert_equal "家长反馈：微信沟通", note.parent_feedback
    assert_equal "学校方案：微信沟通", note.school_plan
    assert_equal 3, note.score
    assert_equal users(:one), note.author
    assert_equal @semester.id, note.semester_id
    assert_equal @campuse.id, note.campuse_id
  end

  test "create optionally associates an exam record" do
    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          student_issue: "关联成绩", parent_feedback: "", school_plan: "", score: 3,
          exam_record_id: exam_records(:record_1).id
        }
      }
    end

    assert_equal exam_records(:record_1), CommunicationNote.last.exam_record
  end

  test "create from the embedded workspace refreshes the workspace frame with flash and new note" do
    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        embedded: "1",
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          student_issue: "抽屉登记", parent_feedback: "", school_plan: "", score: 3
        }
      }
    end

    note = CommunicationNote.last
    assert_equal "抽屉登记", note.student_issue
    assert_redirected_to admin_communication_timeline_path(@student, embedded: 1, anchor: "note-#{note.id}")

    follow_redirect!

    assert_response :success
    assert_no_match(/<html[\s>]/i, response.body)
    assert_select "turbo-frame#communication-workspace-frame"
    assert_select ".alert-success", text: "已添加沟通记录"
    assert_select "li#note-#{note.id}", text: /抽屉登记/
    assert_select "section#communication-form input[name='embedded'][value='1']"
  end

  test "embedded create failure re-renders the workspace frame with errors and input" do
    assert_no_difference "CommunicationNote.count" do
      post admin_communications_path, params: {
        embedded: "1",
        communication_note: {
          student_id: @student.id, happened_at: 2.days.from_now.iso8601, channel: "phone",
          student_issue: "保留的学生问题", parent_feedback: "", school_plan: "", score: 3
        }
      }
    end

    assert_response :unprocessable_entity
    assert_no_match(/<html[\s>]/i, response.body)
    assert_select "turbo-frame#communication-workspace-frame"
    assert_select ".alert-error"
    assert_select "textarea[name='communication_note[student_issue]']", text: "保留的学生问题"
  end

  test "create leaves evaluation blank when no score is selected" do
    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          student_issue: "只记录学生问题", parent_feedback: "", school_plan: ""
        }
      }
    end

    note = CommunicationNote.last
    assert_equal "只记录学生问题", note.student_issue
    assert_equal "", note.parent_feedback
    assert_equal "", note.school_plan
    assert_nil note.score
    assert_equal "进行中", note.score_label
    assert_not note.locked?
  end

  test "timeline only renders the filled sections" do
    CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "", parent_feedback: "只有家长反馈", school_plan: "", score: 4
    )

    get admin_communication_timeline_path(@student)

    assert_response :success
    assert_select "dt", text: "家长的反馈"
    assert_select "dt", text: "学生存在的问题", count: 0
    assert_select "dt", text: "学校处理方案", count: 0
  end

  test "create rejects blank content without saving" do
    assert_no_difference "CommunicationNote.count" do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601,
          channel: "wechat", student_issue: "", parent_feedback: "", school_plan: "", score: 3
        }
      }
    end
    assert_response :unprocessable_entity
    assert_select ".alert-error", text: /至少填写一项/
    assert_select "section#communication-form form[action='#{admin_communications_path}']"
  end

  test "super admin destroys a note" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone", student_issue: "待删除", parent_feedback: "家长反馈：待删除", school_plan: "学校方案：待删除", score: 3
    )
    assert_difference "CommunicationNote.count", -1 do
      delete admin_communication_path(note)
    end
    assert_redirected_to admin_communication_timeline_path(note.student_id)
  end

  test "edit renders the note form for the author" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "原问题", parent_feedback: "原反馈", school_plan: "原方案", score: 3
    )

    get edit_admin_communication_path(note)

    assert_response :success
    assert_select "turbo-frame#communication-form-frame"
    assert_select "h3", text: "编辑沟通"
    assert_select "textarea[name='communication_note[student_issue]']", text: /原问题/
    assert_select "input[type='radio'][name='communication_note[score]']", count: 7
    assert_select "input[type='radio'][name='communication_note[score]'][value='3'][checked]", count: 1
    assert_select "select[name='communication_note[exam_record_id]'] option", text: /期中考试/
    assert_select "a", text: "取消"
    assert_select "div[data-editing-note-id='#{note.id}']"
    assert_select "[data-editing-banner]", text: /正在编辑 #{note.happened_at.strftime("%Y-%m-%d")} 的记录/
  end

  test "edit selects the blank evaluation option for a note with a blank score" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "进行中的沟通", parent_feedback: "", school_plan: "", score: nil
    )

    get edit_admin_communication_path(note)

    assert_response :success
    assert_nil note.score
    assert_select "input[type='radio'][name='communication_note[score]']", count: 7
    assert_select "input[type='radio'][name='communication_note[score]'][checked]", count: 1
    assert_select "input[type='radio'][name='communication_note[score]'][value=''][checked]"
  end

  test "embedded edit renders in the workspace form frame targeting the workspace frame" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "原问题", parent_feedback: "原反馈", school_plan: "原方案", score: 3
    )

    get edit_admin_communication_path(note, embedded: 1)

    assert_response :success
    assert_no_match(/<html[\s>]/i, response.body)
    assert_select "turbo-frame#communication-form-frame"
    assert_select "turbo-frame#communication-edit-frame-#{note.id}", count: 0
    assert_select "h3", text: "编辑沟通"
    assert_select "form[action='#{admin_communication_path(note)}'][data-turbo-stream='true']"
    assert_select "form[action='#{admin_communication_path(note)}'][data-turbo-frame]", count: 0
    assert_select "form[action='#{admin_communication_path(note)}'] input[name='embedded'][value='1']"
    assert_select "a[href='#{admin_communication_timeline_path(@student, embedded: 1, anchor: "note-#{note.id}")}']", text: "取消"
  end

  test "embedded update redirects back to the embedded workspace anchored at the note" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "原问题", parent_feedback: "原反馈", school_plan: "原方案", score: 3
    )

    patch admin_communication_path(note, embedded: 1), params: {
      embedded: "1",
      communication_note: { student_issue: "抽屉内修改", parent_feedback: "原反馈", school_plan: "原方案", score: 4 }
    }

    assert_redirected_to admin_communication_timeline_path(@student, embedded: 1, anchor: "note-#{note.id}")
    assert_equal "抽屉内修改", note.reload.student_issue
    assert_equal 4, note.score

    follow_redirect!

    assert_response :success
    assert_no_match(/<html[\s>]/i, response.body)
    assert_select "turbo-frame#communication-workspace-frame"
    assert_select ".alert-success", text: "已更新沟通记录"
    assert_select "li#note-#{note.id}", text: /抽屉内修改/
  end

  test "embedded update failure keeps the workspace frame target and shows errors" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "原问题", parent_feedback: "原反馈", school_plan: "原方案", score: 3
    )

    patch admin_communication_path(note, embedded: 1), params: {
      embedded: "1",
      communication_note: { student_issue: "", parent_feedback: "", school_plan: "", score: 3 }
    }

    assert_response :unprocessable_entity
    assert_no_match(/<html[\s>]/i, response.body)
    assert_select "turbo-frame#communication-workspace-frame"
    assert_select "section#communication-timeline"
    assert_select "h3", text: "编辑沟通"
    assert_select ".alert-error", text: /至少填写一项/
    assert_select "form[action='#{admin_communication_path(note)}'][data-turbo-stream='true']"
    assert_equal "原问题", note.reload.student_issue
  end

  test "embedded destroy redirects back to the embedded workspace" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "待删除", parent_feedback: "", school_plan: "", score: 3
    )

    assert_difference "CommunicationNote.count", -1 do
      delete admin_communication_path(note, embedded: 1)
    end

    assert_redirected_to admin_communication_timeline_path(@student, embedded: 1)
  end

  test "update edits the note and keeps its author and student" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "原问题", parent_feedback: "原反馈", school_plan: "原方案", score: 3
    )
    other = students(:student_7_3)

    patch admin_communication_path(note), params: {
      communication_note: {
        student_id: other.id, channel: "meeting",
        student_issue: "新问题", parent_feedback: "新反馈", school_plan: "新方案", score: 5
      }
    }

    assert_redirected_to admin_communication_timeline_path(@student, anchor: "note-#{note.id}")
    note.reload
    assert_equal "新问题", note.student_issue
    assert_equal "新反馈", note.parent_feedback
    assert_equal "新方案", note.school_plan
    assert_equal 5, note.score
    assert_equal "meeting", note.channel
    assert_equal @admin, note.author
    assert_equal @student, note.student
  end

  test "update and destroy refuse notes from a historical semester" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: semesters(:semester_previous),
      author: @admin, happened_at: 2.years.ago, channel: "phone",
      student_issue: "历史回访", parent_feedback: "原反馈", school_plan: "原方案", score: 3
    )

    patch admin_communication_path(note), params: { communication_note: { student_issue: "改写历史" } }

    assert_redirected_to admin_communication_timeline_path(@student)
    assert_match "只能修改或删除当前学期的沟通记录", flash[:alert]
    assert_match "已锁定只读", flash[:alert]
    assert_equal "历史回访", note.reload.student_issue

    assert_no_difference "CommunicationNote.count" do
      delete admin_communication_path(note)
    end
    assert_redirected_to admin_communication_timeline_path(@student)
    assert_match "只能修改或删除当前学期的沟通记录", flash[:alert]

    get admin_communication_timeline_path(@student)
    assert_response :success
    assert_select "a", text: "编辑", count: 0
    assert_select "button", text: "删除", count: 0
  end

  test "update rejects blank content and re-renders the edit form" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "原问题", parent_feedback: "原反馈", school_plan: "原方案", score: 3
    )

    patch admin_communication_path(note), params: {
      communication_note: {
        student_issue: "", parent_feedback: "", school_plan: "", score: 3
      }
    }

    assert_response :unprocessable_entity
    assert_select "turbo-frame#communication-form-frame"
    assert_select "h3", text: "编辑沟通"
    assert_select ".alert-error", text: /至少填写一项/
    assert_select "form[action='#{admin_communication_path(note)}'][data-turbo-frame='_top']"
    assert_equal "原问题", note.reload.student_issue
  end

  test "grade director cannot edit a note written by someone else" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "原问题", parent_feedback: "原反馈", school_plan: "原方案", score: 3
    )
    director = create_director(grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ])
    sign_in_as director

    get edit_admin_communication_path(note)
    assert_response :not_found

    patch admin_communication_path(note), params: { communication_note: { student_issue: "越权修改" } }
    assert_response :not_found
  end

  test "admin can edit a note written by another user" do
    author = User.create!(name: "记录老师", password: "password")
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: author, happened_at: 1.day.ago, channel: "phone",
      student_issue: "原问题", parent_feedback: "原反馈", school_plan: "原方案", score: 3
    )

    get edit_admin_communication_path(note)
    assert_response :success

    patch admin_communication_path(note), params: {
      communication_note: { student_issue: "管理员修正", parent_feedback: "原反馈", school_plan: "原方案", score: 4 }
    }
    assert_redirected_to admin_communication_timeline_path(@student, anchor: "note-#{note.id}")
    assert_equal "管理员修正", note.reload.student_issue
    assert_equal author, note.author
  end

  test "manager cannot delete a communication note" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone", student_issue: "管理记录", parent_feedback: "", school_plan: "", score: 3
    )
    manager = User.create!(name: "沟通经理#{User.count}", password: "password")
    UserCampuse.create!(
      user: manager, campuse: @campuse, role: "manager",
      grade_ids: [ grades(:grade_7).id ]
    )
    sign_in_as manager

    assert_no_difference "CommunicationNote.count" do
      delete admin_communication_path(note)
    end
    assert_redirected_to admin_communication_timeline_path(@student)
    assert_match "只有超级管理员可以删除沟通记录", flash[:alert]

    get admin_communication_timeline_path(@student)
    assert_response :success
    assert_select "a", text: "编辑", count: 0
    assert_select "button", text: "删除", count: 0
  end

  test "grade director cannot delete their own communication note" do
    director = create_director(grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ])
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: director, happened_at: 1.day.ago, channel: "phone", student_issue: "本人记录", parent_feedback: "", school_plan: "", score: 3
    )
    sign_in_as director

    assert_no_difference "CommunicationNote.count" do
      delete admin_communication_path(note)
    end
    assert_redirected_to admin_communication_timeline_path(@student)
    assert_match "只有超级管理员可以删除沟通记录", flash[:alert]

    get admin_communication_timeline_path(@student)
    assert_response :success
    assert_select "a", text: "编辑", count: 0
    assert_select "button", text: "删除", count: 0
  end

  test "grade director cannot delete a note written by someone else" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "他人记录", parent_feedback: "家长反馈：他人记录", school_plan: "学校方案：他人记录", score: 3
    )
    director = create_director(grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ])
    sign_in_as director

    assert_no_difference "CommunicationNote.count" do
      delete admin_communication_path(note)
    end
    assert_redirected_to admin_communication_timeline_path(@student)
    assert_match "只有超级管理员可以删除沟通记录", flash[:alert]
  end

  test "non super admins cannot edit or delete scored notes" do
    manager = User.create!(name: "锁定经理#{User.count}", password: "password")
    UserCampuse.create!(
      user: manager, campuse: @campuse, role: "manager",
      grade_ids: [ grades(:grade_7).id ]
    )
    locked_note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: manager, happened_at: 1.day.ago, channel: "phone",
      student_issue: "已评价锁定", parent_feedback: "", school_plan: "", score: 3
    )
    locked_zero_note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: manager, happened_at: 1.day.ago, channel: "phone",
      student_issue: "零分锁定", parent_feedback: "", school_plan: "", score: 0
    )
    unlocked_note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: manager, happened_at: 2.days.ago, channel: "phone",
      student_issue: "进行中可编辑", parent_feedback: "", school_plan: "", score: nil
    )
    sign_in_as manager

    get admin_communication_timeline_path(@student)
    assert_response :success
    assert_select "li#note-#{locked_note.id} a", text: "编辑", count: 0
    assert_select "li#note-#{locked_note.id} button", text: "删除", count: 0
    assert_select "li#note-#{locked_zero_note.id} a", text: "编辑", count: 0
    assert_select "li#note-#{locked_zero_note.id} button", text: "删除", count: 0
    assert_select "li#note-#{unlocked_note.id} a", text: "编辑", count: 1
    assert_select "li#note-#{unlocked_note.id} button", text: "删除", count: 0

    get edit_admin_communication_path(locked_note)
    assert_response :not_found

    patch admin_communication_path(locked_note), params: {
      communication_note: { student_issue: "越权修改", score: 0 }
    }
    assert_response :not_found
    assert_equal "已评价锁定", locked_note.reload.student_issue
    assert_equal 3, locked_note.score

    get edit_admin_communication_path(locked_zero_note)
    assert_response :not_found

    patch admin_communication_path(locked_zero_note), params: {
      communication_note: { student_issue: "越权修改" }
    }
    assert_response :not_found
    assert_equal "零分锁定", locked_zero_note.reload.student_issue
    assert_equal 0, locked_zero_note.score

    delete admin_communication_path(locked_note)
    assert_redirected_to admin_communication_timeline_path(@student)
    assert_match "只有超级管理员可以删除沟通记录", flash[:alert]
    assert CommunicationNote.exists?(locked_note.id)
  end

  test "manager can edit an in-progress note until a score is filled" do
    manager = User.create!(name: "进行中经理#{User.count}", password: "password")
    UserCampuse.create!(
      user: manager, campuse: @campuse, role: "manager",
      grade_ids: [ grades(:grade_7).id ]
    )
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: manager, happened_at: 1.day.ago, channel: "phone",
      student_issue: "待补充", parent_feedback: "", school_plan: "", score: nil
    )
    sign_in_as manager

    get edit_admin_communication_path(note)
    assert_response :success
    assert_select "input[type='radio'][name='communication_note[score]'][checked]", count: 1
    assert_select "input[type='radio'][name='communication_note[score]'][value=''][checked]"

    patch admin_communication_path(note), params: {
      communication_note: { student_issue: "补充进行中", parent_feedback: "", school_plan: "" }
    }
    assert_redirected_to admin_communication_timeline_path(@student, anchor: "note-#{note.id}")
    assert_equal "补充进行中", note.reload.student_issue
    assert_nil note.score

    get edit_admin_communication_path(note)
    assert_response :success

    patch admin_communication_path(note), params: {
      communication_note: { student_issue: "补充完成", parent_feedback: "", school_plan: "", score: 0 }
    }
    assert_redirected_to admin_communication_timeline_path(@student, anchor: "note-#{note.id}")
    assert_equal "补充完成", note.reload.student_issue
    assert_equal 0, note.score

    get edit_admin_communication_path(note)
    assert_response :not_found
  end

  test "super admin can still edit and delete evaluated notes" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: User.create!(name: "他人#{User.count}", password: "password"),
      happened_at: 1.day.ago, channel: "phone",
      student_issue: "已评价", parent_feedback: "", school_plan: "", score: 4
    )

    get edit_admin_communication_path(note)
    assert_response :success

    patch admin_communication_path(note), params: {
      communication_note: { student_issue: "超管修正", parent_feedback: "", school_plan: "", score: 4 }
    }
    assert_redirected_to admin_communication_timeline_path(@student, anchor: "note-#{note.id}")
    assert_equal "超管修正", note.reload.student_issue

    assert_difference "CommunicationNote.count", -1 do
      delete admin_communication_path(note)
    end
  end

  test "index counts only the last 30 days and shows the latest note" do
    CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 60.days.ago, channel: "phone", student_issue: "很久以前", parent_feedback: "家长反馈：很久以前", school_plan: "学校方案：很久以前", score: 3
    )
    CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "wechat", student_issue: "最近一次", parent_feedback: "家长反馈：最近一次", school_plan: "学校方案：最近一次", score: 3
    )

    get admin_communications_path
    assert_response :success
    assert_select "td", text: "1"
    assert_includes response.body, "最近一次"
  end

  test "only_no_contact filter hides students contacted within 30 days" do
    CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 60.days.ago, channel: "phone", student_issue: "很久以前", parent_feedback: "家长反馈：很久以前", school_plan: "学校方案：很久以前", score: 3
    )

    get admin_communications_path, params: { only_no_contact: "1" }
    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/
  end

  test "timeline is reachable for students outside the current-semester roster" do
    not_enrolled = students(:student_7_2)

    get admin_communication_timeline_path(not_enrolled)
    assert_response :success
  end

  test "timeline is reachable for deleted students" do
    @student.soft_delete!

    get admin_communication_timeline_path(@student)
    assert_response :success
  end

  test "create adds a note for a student outside the current-semester roster" do
    not_enrolled = students(:student_7_2)

    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        communication_note: {
          student_id: not_enrolled.id, happened_at: Time.current.iso8601,
          channel: "phone", student_issue: "退课学员回访", parent_feedback: "家长反馈：退课学员回访", school_plan: "学校方案：退课学员回访", score: 3
        }
      }
    end
    assert_redirected_to admin_communication_timeline_path(not_enrolled, anchor: "note-#{CommunicationNote.last.id}")
  end

  test "keyword filter matches student names" do
    get admin_communications_path, params: { keyword: @student.name, only_warning: "" }
    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{students(:student_8_1).identity_label}/, count: 0
  end

  test "keyword filter matches note content" do
    other = students(:student_7_3)
    enroll_in_current_semester(other)
    CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone", student_issue: "约定周末补课", parent_feedback: "家长反馈：约定周末补课", school_plan: "学校方案：约定周末补课", score: 3
    )
    CommunicationNote.create!(
      student: other, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "wechat", student_issue: "反馈课堂表现", parent_feedback: "家长反馈：反馈课堂表现", school_plan: "学校方案：反馈课堂表现", score: 3
    )

    get admin_communications_path, params: { keyword: "补课" }
    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{other.identity_label}/, count: 0
  end

  test "grade director cannot view students outside authorized grades" do
    director = create_director(grade_ids: [ grades(:grade_8).id ])
    sign_in_as director

    get admin_communication_timeline_path(@student)
    assert_response :not_found
  end

  test "grade director can view and record managed grade students" do
    director = create_director(grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ])
    sign_in_as director

    get admin_communication_timeline_path(@student)
    assert_response :success

    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601,
          channel: "meeting", student_issue: "面谈家长", parent_feedback: "家长反馈：面谈家长", school_plan: "学校方案：面谈家长", score: 3
        }
      }
    end
    assert_equal director, CommunicationNote.last.author
  end

  test "cross-campus student timeline 404s" do
    other_campuse = Campuse.create!(school: @campuse.school, name: "其他校区")
    other_student = Student.create!(
      campuse: other_campuse, name: "外校学员", grade: grades(:grade_7),
      in_semester: @semester
    )

    get admin_communication_timeline_path(other_student)
    assert_response :not_found
  end

  test "warning filter follows the latest note including levels three to five" do
    other = students(:student_7_3)
    enroll_in_current_semester(other)
    create_note(@student, score: 2)
    # 第 5 档也算预警学员
    create_note(other, score: 1, happened_at: 2.days.ago)
    create_note(other, score: 5, happened_at: 1.hour.ago)

    get admin_communications_path, params: { only_warning: "1" }

    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{other.identity_label}/
    assert_select "span.badge.badge-error", text: "预警"
  end

  test "director filter narrows list to that director's managed students" do
    director = create_director(grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ])

    get admin_communications_path, params: { director_id: director.id, only_warning: "" }
    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{students(:student_8_1).identity_label}/, count: 0
  end

  test "sales timeline renders sales sections and intention radios without scores" do
    get admin_communication_timeline_path(@student, note_type: "sales")

    assert_response :success
    assert_select "h2", text: /销售沟通登记/
    assert_select "span.badge", text: "销售沟通"
    assert_select "section#communication-form input[name='communication_note[note_type]'][value='sales']"
    assert_select "label[for='communication_note_student_issue']", text: "学员情况"
    assert_select "label[for='communication_note_parent_feedback']", text: "家长需求与顾虑"
    assert_select "label[for='communication_note_school_plan']", text: "跟进计划"
    assert_select "input[type='radio'][name='communication_note[intention]']", count: 3
    assert_select "input[type='radio'][name='communication_note[intention]'][checked]", count: 1
    assert_select "input[type='radio'][name='communication_note[intention]'][value='pending'][checked]"
    assert_select "input[type='radio'][name='communication_note[score]']", count: 0
    assert_select "textarea[name='communication_note[student_issue]'][placeholder*='初一在读']"
    assert_select "label[for='communication_note_feedback']", text: "意见反馈"
    assert_select "div[data-intention-feedback].hidden textarea[name='communication_note[feedback]']"
    assert_select "textarea[name='communication_note[feedback]'][required]", count: 0
    assert_select "h3", text: "登记销售沟通"
  end

  test "not interested sales note requires feedback" do
    assert_no_difference "CommunicationNote.count" do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          note_type: "sales", student_issue: "明确无意向", parent_feedback: "", school_plan: "",
          intention: "not_interested", feedback: ""
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select ".alert-error", text: /选择无意向时，意见反馈不能为空/
    assert_select "input[type='radio'][name='communication_note[intention]'][value='not_interested'][checked]"
    assert_select "div[data-intention-feedback]:not(.hidden) textarea[name='communication_note[feedback]'][required]"
  end

  test "not interested sales note stores and displays feedback" do
    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          note_type: "sales", student_issue: "暂时不考虑", parent_feedback: "", school_plan: "",
          intention: "not_interested", feedback: "家长觉得价格偏高"
        }
      }
    end

    note = CommunicationNote.last
    assert_equal "家长觉得价格偏高", note.feedback
    follow_redirect!
    assert_response :success
    assert_select "li#note-#{note.id} dt", text: "意见反馈"
    assert_select "li#note-#{note.id} dd", text: "家长觉得价格偏高"
  end

  test "sales and home_school timelines keep their notes isolated" do
    home_note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 2.days.ago, channel: "phone",
      student_issue: "家校内容", parent_feedback: "", school_plan: "", score: 4
    )
    sales_note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "wechat",
      note_type: "sales", student_issue: "销售内容", parent_feedback: "", school_plan: "", intention: "interested"
    )

    get admin_communication_timeline_path(@student, note_type: "sales")

    assert_response :success
    assert_select "li#note-#{sales_note.id}", text: /销售内容/
    assert_select "li#note-#{sales_note.id} span.badge", text: "有意向"
    assert_select "li#note-#{home_note.id}", count: 0
    assert_select "dt", text: "学员情况"
    assert_includes response.body, "销售内容"
    assert_no_match(/家校内容/, response.body)

    get admin_communication_timeline_path(@student)

    assert_response :success
    assert_select "li#note-#{home_note.id}", text: /家校内容/
    assert_select "li#note-#{sales_note.id}", count: 0
    assert_select "dt", text: "学生存在的问题"
    assert_no_match(/销售内容/, response.body)
  end

  test "timeline record tabs switch between all home_school and sales records" do
    home_note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 2.days.ago, channel: "phone",
      student_issue: "家校内容", parent_feedback: "", school_plan: "", score: 4
    )
    sales_note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "wechat",
      note_type: "sales", student_issue: "销售内容", parent_feedback: "", school_plan: "", intention: "interested"
    )

    get admin_communication_timeline_path(@student)
    assert_response :success
    assert_select "nav[aria-label='沟通记录类型'] a[aria-current='page']", text: "家校沟通"
    assert_select "nav[aria-label='沟通记录类型'] a[href='#{admin_communication_timeline_path(@student, record_type: "all")}']", text: "全部"
    assert_select "nav[aria-label='沟通记录类型'] a[href='#{admin_communication_timeline_path(@student, record_type: "home_school")}']", text: "家校沟通"
    assert_select "nav[aria-label='沟通记录类型'] a[href='#{admin_communication_timeline_path(@student, record_type: "sales")}']", text: "销售沟通"
    assert_select "li#note-#{home_note.id}", text: /家校内容/
    assert_select "li#note-#{sales_note.id}", count: 0
    assert_select "section#communication-form input[name='communication_note[note_type]'][value='home_school']"

    get admin_communication_timeline_path(@student, record_type: "all")
    assert_response :success
    assert_select "nav[aria-label='沟通记录类型'] a[aria-current='page']", text: "全部"
    assert_select "li#note-#{home_note.id}", text: /家校内容/
    assert_select "li#note-#{sales_note.id}", text: /销售内容/
    assert_select "section#communication-form input[name='communication_note[note_type]'][value='home_school']"

    get admin_communication_timeline_path(@student, record_type: "sales")
    assert_response :success
    assert_select "nav[aria-label='沟通记录类型'] a[aria-current='page']", text: "销售沟通"
    assert_select "li#note-#{sales_note.id}", text: /销售内容/
    assert_select "li#note-#{home_note.id}", count: 0
    assert_select "section#communication-form input[name='communication_note[note_type]'][value='home_school']"

    get admin_communication_timeline_path(@student, note_type: "sales")
    assert_response :success
    assert_select "nav[aria-label='沟通记录类型'] a[aria-current='page']", text: "销售沟通"
    assert_select "nav[aria-label='沟通记录类型'] a[href*='note_type=sales'][href*='record_type=all']", text: "全部"
    assert_select "li#note-#{sales_note.id}", text: /销售内容/
    assert_select "li#note-#{home_note.id}", count: 0
    assert_select "section#communication-form input[name='communication_note[note_type]'][value='sales']"

    get admin_communication_timeline_path(@student, note_type: "sales", record_type: "all")
    assert_response :success
    assert_select "nav[aria-label='沟通记录类型'] a[aria-current='page']", text: "全部"
    assert_select "li#note-#{home_note.id}", text: /家校内容/
    assert_select "li#note-#{sales_note.id}", text: /销售内容/
    assert_select "section#communication-form input[name='communication_note[note_type]'][value='sales']"

    get admin_communication_timeline_path(@student, note_type: "sales", record_type: "home_school")
    assert_response :success
    assert_select "nav[aria-label='沟通记录类型'] a[aria-current='page']", text: "家校沟通"
    assert_select "li#note-#{home_note.id}", text: /家校内容/
    assert_select "li#note-#{sales_note.id}", count: 0
    assert_select "section#communication-form input[name='communication_note[note_type]'][value='sales']"

    get admin_communication_timeline_path(@student, record_type: "unknown")
    assert_response :success
    assert_select "nav[aria-label='沟通记录类型'] a[aria-current='page']", text: "家校沟通"
    assert_select "li#note-#{home_note.id}"
    assert_select "li#note-#{sales_note.id}", count: 0
  end

  test "record tabs preserve embedded context exam record and explicit filter through actions" do
    note = create_note(@student, score: 4)
    record = exam_records(:record_1)

    get admin_communication_timeline_path(@student, embedded: 1, exam_record_id: record.id)
    assert_response :success
    tabs = Nokogiri::HTML(response.body).css("nav[aria-label='沟通记录类型'] a").to_h { |link| [ link.text.strip, link["href"] ] }
    { "all" => "全部", "home_school" => "家校沟通", "sales" => "销售沟通" }.each do |type, label|
      query = Rack::Utils.parse_query(tabs.fetch(label).split("?", 2).last)
      assert_equal "1", query["embedded"]
      assert_equal record.id.to_s, query["exam_record_id"]
      assert_equal type, query["record_type"]
    end

    get admin_communication_timeline_path(@student, embedded: 1, record_type: "all")
    assert_select "a[href='#{edit_admin_communication_path(note, embedded: 1, record_type: "all")}']", text: "编辑"
    assert_select "form[action='#{admin_communication_path(note, embedded: "1", record_type: "all")}'] button", text: "删除"

    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        embedded: "1", record_type: "all",
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          student_issue: "保留筛选", parent_feedback: "", school_plan: "", score: 5
        }
      }
    end
    created = CommunicationNote.last
    assert_redirected_to admin_communication_timeline_path(
      @student, embedded: 1, record_type: "all", anchor: "note-#{created.id}"
    )

    sales_note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "销售内容", parent_feedback: "", school_plan: "", intention: "interested"
    )
    patch admin_communication_path(sales_note), params: {
      embedded: "1", record_type: "home_school",
      communication_note: { student_issue: "更新销售内容" }
    }
    assert_redirected_to admin_communication_timeline_path(
      @student, embedded: 1, note_type: "sales", record_type: "home_school", anchor: "note-#{sales_note.id}"
    )

    delete admin_communication_path(created), params: { embedded: "1", record_type: "all" }
    assert_redirected_to admin_communication_timeline_path(@student, embedded: 1, record_type: "all")
  end

  test "create sales note stores intention and redirects to the sales timeline" do
    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          note_type: "sales", student_issue: "学员情况说明", parent_feedback: "家长希望先试听",
          school_plan: "周五电话确认", intention: "interested"
        }
      }
    end
    note = CommunicationNote.last
    assert_equal "sales", note.note_type
    assert_equal "interested", note.intention
    assert_nil note.score
    assert_redirected_to admin_communication_timeline_path(@student, note_type: "sales", anchor: "note-#{note.id}")
  end

  test "create sales note from embedded workspace keeps embedded and sales context" do
    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        embedded: "1",
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "meeting",
          note_type: "sales", student_issue: "抽屉销售登记", parent_feedback: "", school_plan: "",
          intention: "not_interested", feedback: "家长希望再考虑"
        }
      }
    end

    note = CommunicationNote.last
    assert note.sales?
    assert_equal "家长希望再考虑", note.feedback
    assert_redirected_to admin_communication_timeline_path(
      @student, embedded: 1, note_type: "sales", anchor: "note-#{note.id}"
    )

    follow_redirect!

    assert_response :success
    assert_no_match(/<html[\s>]/i, response.body)
    assert_select "turbo-frame#communication-workspace-frame"
    assert_select ".alert-success", text: "已添加沟通记录"
    assert_select "li#note-#{note.id}", text: /抽屉销售登记/
    assert_select "input[name='communication_note[note_type]'][value='sales']"
  end

  test "sales note create failure re-renders the sales context with sales section error" do
    assert_no_difference "CommunicationNote.count" do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          note_type: "sales", student_issue: "", parent_feedback: "", school_plan: "", intention: "interested"
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select ".alert-error", text: /学员情况、家长需求与顾虑、跟进计划至少填写一项/
    assert_select "h2", text: /销售沟通登记/
    assert_select "input[type='radio'][name='communication_note[intention]'][value='interested'][checked]"
    assert_select "input[name='communication_note[note_type]'][value='sales']"
  end

  test "create sales note rejects a score and home_school note rejects an intention" do
    assert_no_difference "CommunicationNote.count" do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          note_type: "sales", student_issue: "带评分", parent_feedback: "", school_plan: "", score: 3
        }
      }
    end
    assert_response :unprocessable_entity
    assert_select ".alert-error", text: /不适用于销售沟通/

    assert_no_difference "CommunicationNote.count" do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          student_issue: "家校带意向", parent_feedback: "", school_plan: "", intention: "interested"
        }
      }
    end
    assert_response :unprocessable_entity
    assert_select ".alert-error", text: /不适用于家校沟通/
  end

  test "edit sales note renders intention radios and keeps sales cancel path" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "原学员情况", parent_feedback: "", school_plan: "", intention: "interested"
    )

    get edit_admin_communication_path(note, embedded: 1)

    assert_response :success
    assert_select "h3", text: "编辑销售沟通"
    assert_select "input[type='radio'][name='communication_note[score]']", count: 0
    assert_select "input[type='radio'][name='communication_note[intention]']", count: 3
    assert_select "input[type='radio'][name='communication_note[intention]'][value='interested'][checked]"
    assert_select "input[name='communication_note[note_type]'][value='sales']"
    assert_select "a[href='#{admin_communication_timeline_path(@student, embedded: 1, note_type: "sales", anchor: "note-#{note.id}")}']", text: "取消"
  end

  test "update sales note ignores note_type tampering and keeps sales context" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "原学员情况", parent_feedback: "", school_plan: "", intention: "interested"
    )

    patch admin_communication_path(note, embedded: 1), params: {
      embedded: "1",
      communication_note: {
        note_type: "home_school", channel: "wechat",
        student_issue: "修改后的学员情况", parent_feedback: "家长顾虑", school_plan: "跟进计划",
        intention: "interested"
      }
    }

    assert_redirected_to admin_communication_timeline_path(
      @student, embedded: 1, note_type: "sales", anchor: "note-#{note.id}"
    )
    note.reload
    assert_equal "sales", note.note_type
    assert_equal "interested", note.intention
    assert_nil note.score
    assert_equal "修改后的学员情况", note.student_issue
  end

  test "create sales note without intention defaults to pending" do
    post admin_communications_path, params: {
      communication_note: {
        student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
        note_type: "sales", student_issue: "待定跟进", parent_feedback: "", school_plan: ""
      }
    }

    note = CommunicationNote.last
    assert_equal "sales", note.note_type
    assert_equal "pending", note.intention
    assert note.locked?
    assert_redirected_to admin_communication_timeline_path(@student, note_type: "sales", anchor: "note-#{note.id}")
  end

  test "non super admins cannot edit or delete locked sales notes" do
    manager = User.create!(name: "锁定销售经理#{User.count}", password: "password")
    UserCampuse.create!(
      user: manager, campuse: @campuse, role: "manager",
      grade_ids: [ grades(:grade_7).id ]
    )
    locked_note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: manager, happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "已定意向", parent_feedback: "", school_plan: "", intention: "pending"
    )
    sign_in_as manager

    get admin_communication_timeline_path(@student, note_type: "sales")
    assert_response :success
    assert_select "li#note-#{locked_note.id} a", text: "编辑", count: 0
    assert_select "li#note-#{locked_note.id} button", text: "删除", count: 0

    get edit_admin_communication_path(locked_note)
    assert_response :not_found

    patch admin_communication_path(locked_note), params: {
      communication_note: { student_issue: "越权修改", intention: "interested" }
    }
    assert_response :not_found
    assert_equal "pending", locked_note.reload.intention

    assert_no_difference "CommunicationNote.count" do
      delete admin_communication_path(locked_note)
    end
    assert_redirected_to admin_communication_timeline_path(@student, note_type: "sales")
    assert_match "只有超级管理员可以删除沟通记录", flash[:alert]
  end

  test "destroy sales note redirects back to the sales workspace" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "待删除销售记录", parent_feedback: "", school_plan: "", intention: "interested"
    )

    assert_difference "CommunicationNote.count", -1 do
      delete admin_communication_path(note, embedded: 1)
    end

    assert_redirected_to admin_communication_timeline_path(@student, embedded: 1, note_type: "sales")
  end

  test "ledger keyword contact and warning stats ignore sales notes" do
    other = students(:student_7_3)
    enroll_in_current_semester(other)
    CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "销售专属关键词", parent_feedback: "家长顾虑", school_plan: "跟进计划",
      intention: "not_interested", feedback: "暂不考虑"
    )

    get admin_communications_path, params: { keyword: "销售专属关键词", only_warning: "" }
    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/, count: 0

    get admin_communications_path, params: { only_no_contact: "1", only_warning: "" }
    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/

    get admin_communications_path, params: { only_warning: "1", keyword: @student.name }
    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/, count: 0

    get admin_communications_path, params: { keyword: @student.name, only_warning: "" }
    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/
    assert_no_match(/销售专属关键词/, response.body)
  end

  test "sales timeline overview shows the latest sales intention while home_school shows latest score" do
    CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 2.days.ago, channel: "phone",
      student_issue: "家校最近", parent_feedback: "", school_plan: "", score: 4
    )
    CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "销售最近", parent_feedback: "", school_plan: "",
      intention: "not_interested", feedback: "暂无需求"
    )

    get admin_communication_timeline_path(@student, note_type: "sales")
    assert_response :success
    overview_text = Nokogiri::HTML(response.body).at_css("[data-student-overview-chips]").text.squish
    assert_includes overview_text, "无意向"
    assert_not_includes overview_text, "4 · #{CommunicationNote::SCORES[4]}"

    get admin_communication_timeline_path(@student)
    assert_response :success
    overview_text = Nokogiri::HTML(response.body).at_css("[data-student-overview-chips]").text.squish
    assert_includes overview_text, "4 · #{CommunicationNote::SCORES[4]}"
    assert_not_includes overview_text, "无意向"
  end

  test "embedded create stream refreshes workspace without touching the exam score entry" do
    exam = exams(:exam_current)

    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path,
        params: {
          embedded: "1", exam_id: exam.id,
          communication_note: {
            student_id: @student.id, happened_at: Time.current.iso8601, channel: "wechat",
            student_issue: "流式新增沟通", parent_feedback: "", school_plan: "", score: 3
          }
        },
        headers: { "Accept" => "text/vnd.turbo-stream.html" }
    end

    note = CommunicationNote.last
    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream", count: 4
    %w[communication-workspace-flash communication-overview-summary communication-main-pane communication-form-frame].each do |target|
      assert_select "turbo-stream[action='replace'][target='#{target}']"
    end
    assert_includes response.body, "已添加沟通记录"
    assert_includes response.body, "流式新增沟通"
    assert_includes response.body, "data-focus-note"
    assert_includes response.body, "id=\"note-#{note.id}\""
    assert_includes response.body, "登记沟通"
    assert_no_match(/id="exam-score-entry"/, response.body)
    assert_no_match(/exam-score-drawer-frame/, response.body)
  end

  test "embedded update stream refreshes workspace and focuses the updated note" do
    note = create_note(@student, score: 3)

    patch admin_communication_path(note, embedded: 1),
      params: {
        embedded: "1",
        communication_note: {
          student_issue: "流式更新沟通", parent_feedback: "家长反馈：流式更新", school_plan: "学校方案：流式更新"
        }
      },
      headers: { "Accept" => "text/vnd.turbo-stream.html" }

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_equal "流式更新沟通", note.reload.student_issue
    assert_select "turbo-stream", count: 4
    %w[communication-workspace-flash communication-overview-summary communication-main-pane communication-form-frame].each do |target|
      assert_select "turbo-stream[action='replace'][target='#{target}']"
    end
    assert_includes response.body, "已更新沟通记录"
    assert_includes response.body, "data-focus-note"
    assert_includes response.body, "id=\"note-#{note.id}\""
    assert_no_match(/data-editing-note-id/, response.body)
    assert_no_match(/exam-score-entry/, response.body)
  end

  test "embedded create failure stream replaces only the form frame" do
    assert_no_difference "CommunicationNote.count" do
      post admin_communications_path,
        params: {
          embedded: "1",
          communication_note: {
            student_id: @student.id, happened_at: 2.days.from_now.iso8601, channel: "phone",
            student_issue: "保留的表单内容", parent_feedback: "", school_plan: "", score: 3
          }
        },
        headers: { "Accept" => "text/vnd.turbo-stream.html" }
    end

    assert_response :unprocessable_entity
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream", count: 1
    assert_select "turbo-stream[action='replace'][target='communication-form-frame']"
    assert_includes response.body, "alert-error"
    assert_includes response.body, "保留的表单内容"
    assert_no_match(/communication-main-pane/, response.body)
    assert_no_match(/communication-overview-summary/, response.body)
    assert_no_match(/communication-workspace-flash/, response.body)
  end

  test "embedded update failure stream replaces the editing form frame" do
    note = create_note(@student, score: 3)

    patch admin_communication_path(note, embedded: 1),
      params: {
        embedded: "1",
        communication_note: { student_issue: "", parent_feedback: "", school_plan: "", score: 3 }
      },
      headers: { "Accept" => "text/vnd.turbo-stream.html" }

    assert_response :unprocessable_entity
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream", count: 1
    assert_select "turbo-stream[action='replace'][target='communication-form-frame']"
    assert_includes response.body, "data-editing-note-id=\"#{note.id}\""
    assert_includes response.body, "正在编辑"
    assert_includes response.body, "至少填写一项"
    assert_no_match(/communication-main-pane/, response.body)
  end

  test "embedded destroy stream refreshes workspace without touching the exam score entry" do
    exam = exams(:exam_current)
    note = create_note(@student, score: 3)

    assert_difference "CommunicationNote.count", -1 do
      delete admin_communication_path(note, embedded: 1, exam_id: exam.id),
        headers: { "Accept" => "text/vnd.turbo-stream.html" }
    end

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream", count: 4
    %w[communication-workspace-flash communication-overview-summary communication-main-pane communication-form-frame].each do |target|
      assert_select "turbo-stream[action='replace'][target='#{target}']"
    end
    assert_includes response.body, "已删除沟通记录"
    assert_no_match(/data-focus-note/, response.body)
    assert_no_match(/id="exam-score-entry"/, response.body)
    assert_no_match(/exam-score-drawer-frame/, response.body)
  end

  private
    def create_note(student, score:, happened_at: 1.day.ago)
      CommunicationNote.create!(
        student: student, campuse: @campuse, semester: @semester,
        author: @admin, happened_at: happened_at, channel: "phone",
        student_issue: "沟通内容", parent_feedback: "家长反馈：沟通内容", school_plan: "学校方案：沟通内容",
        score: score
      )
    end

    def enroll_in_current_semester(student)
      KlassStudent.find_or_create_by!(
        semester_klass: semester_klasses(:sk_math_2), student: student
      ) { |ks| ks.status = "in" }
    end

    def create_director(grade_ids:, genre_ids: [ "TG" ])
      user = User.create!(name: "沟通主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: @campuse, role: "grade_director",
        grade_ids:, genre_ids:
      )
      user
    end
end
