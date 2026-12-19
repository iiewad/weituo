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

  test "index checks warning filter by default and keeps all five score levels" do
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

  test "warning filter drops students whose latest note is unevaluated" do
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
    assert_select "dd", text: /电话回访/, minimum: 1
    # 沟通方式带图标（微信 / 电话 / 面谈 / 其他）
    assert_select "span.badge svg[aria-hidden='true']", minimum: 1
    assert_select "ul.timeline li#note-#{note.id}"
    assert_select "label.drawer-button", text: "编辑"
    assert_select "label.drawer-button", text: "添加沟通记录"
    assert_select "span.badge", text: /3 · 固定后进生/
    assert_select "span.badge", text: "关联成绩"
    assert_match "期中考试", response.body
    assert_match "178.5", response.body
  end

  test "new renders the registration form for the modal" do
    get new_admin_communication_path, params: { student_id: @student.id, embedded: "1" }

    assert_response :success
    assert_select "turbo-frame#communication-modal-frame"
    assert_select "form[action='#{admin_communications_path}'][data-turbo-frame='student-communication-frame-#{@student.id}']"
    assert_select "input[name='communication_note[student_id]'][value='#{@student.id}']"
    assert_select "input[name='from'][value='drawer']"
    assert_select "input[name='embedded'][value='1']"
    assert_select "textarea[name='communication_note[student_issue]']"
    assert_select "button[data-action='communication-modal#close']", text: "取消"
    assert_select "select[name='communication_note[guardian_id]'] option", text: guardians(:g_1).name
  end

  test "new preselects the exam record and omits the embedded marker outside the detail drawer" do
    record = exam_records(:record_1)

    get new_admin_communication_path, params: { student_id: @student.id, exam_record_id: record.id }

    assert_response :success
    assert_select "select[name='communication_note[exam_record_id]'] option[selected][value='#{record.id}']"
    assert_select "input[name='embedded']", count: 0
  end

  test "new rejects students outside authorized grades" do
    director = create_director(grade_ids: [ grades(:grade_7).id ])
    sign_in_as director

    get new_admin_communication_path, params: { student_id: students(:student_8_1).id }

    assert_response :not_found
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
    assert_redirected_to admin_communication_timeline_path(@student)
    note = CommunicationNote.last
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

  test "create from the communication drawer returns to the drawer" do
    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        from: "drawer",
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          student_issue: "抽屉登记", parent_feedback: "", school_plan: "", score: 3
        }
      }
    end

    assert_redirected_to communication_history_admin_student_path(@student)
    assert_equal "抽屉登记", CommunicationNote.last.student_issue
  end

  test "create from the embedded communication section returns to the embedded section" do
    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        from: "drawer", embedded: "1",
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          student_issue: "合并抽屉登记", parent_feedback: "", school_plan: "", score: 3
        }
      }
    end

    assert_redirected_to communication_history_admin_student_path(@student, embedded: 1)
    assert_equal "合并抽屉登记", CommunicationNote.last.student_issue
  end

  test "create accepts one section and no evaluation" do
    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601, channel: "phone",
          student_issue: "只记录学生问题", parent_feedback: "", school_plan: "", score: ""
        }
      }
    end

    note = CommunicationNote.last
    assert_equal "只记录学生问题", note.student_issue
    assert_equal "", note.parent_feedback
    assert_equal "", note.school_plan
    assert_nil note.score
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
    assert_redirected_to admin_communication_timeline_path(@student)
    assert_not_nil flash[:alert]
  end

  test "destroy removes own note" do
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
    assert_select "turbo-frame#communication-edit-frame-#{note.id}"
    assert_select "textarea[name='communication_note[student_issue]']", text: /原问题/
    assert_select "input[type='radio'][name='communication_note[score]']", count: 5
    assert_select "input[type='radio'][name='communication_note[score]'][value='3'][checked]", count: 1
    assert_select "select[name='communication_note[exam_record_id]'] option", text: /期中考试/
    assert_select "a", text: "取消"
  end

  test "edit leaves all evaluation options unchecked when score is blank" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone",
      student_issue: "未评价", parent_feedback: "", school_plan: "", score: nil
    )

    get edit_admin_communication_path(note)

    assert_response :success
    assert_select "input[type='radio'][name='communication_note[score]'][checked]", count: 0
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
    assert_select "turbo-frame#communication-edit-frame-#{note.id}"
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

  test "grade director cannot delete a note written by someone else" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone", student_issue: "他人记录", parent_feedback: "家长反馈：他人记录", school_plan: "学校方案：他人记录", score: 3
    )
    director = create_director(grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ])
    sign_in_as director

    assert_no_difference "CommunicationNote.count" do
      delete admin_communication_path(note)
    end
    assert_response :not_found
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
    assert_redirected_to admin_communication_timeline_path(not_enrolled)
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
