require "test_helper"

class Mobile::StudentsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index searches by name and filters by grade" do
    get mobile_students_path(q: { name_cont: "7_学生1" })

    assert_response :success
    assert_select "a[href='#{mobile_student_path(students(:student_7_1))}']"
    assert_select "a[href='#{mobile_student_path(students(:student_7_2))}']", count: 0

    get mobile_students_path(q: { grade_id_eq: grades(:grade_8).id })

    assert_select "a[href='#{mobile_student_path(students(:student_8_1))}']"
    assert_select "a[href='#{mobile_student_path(students(:student_7_1))}']", count: 0
  end

  test "grade director does not see the student count" do
    director = User.create!(name: "手机主任#{User.count}", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    sign_in_as director

    get mobile_students_path

    assert_response :success
    assert_select ".m-topbar__extra", count: 0
  end

  test "index filters students by enrollment status" do
    sk = semester_klasses(:sk_math_2)
    KlassStudent.create!(semester_klass: sk, student: students(:student_7_2), status: "out")

    get mobile_students_path(filter: "in_class")
    assert_select "a[href='#{mobile_student_path(students(:student_7_1))}']"
    assert_select "a[href='#{mobile_student_path(students(:student_7_2))}']", count: 0
    assert_select "a[href='#{mobile_student_path(students(:student_7_3))}']", count: 0

    get mobile_students_path(filter: "out_class")
    assert_select "a[href='#{mobile_student_path(students(:student_7_2))}']"
    assert_select "a[href='#{mobile_student_path(students(:student_7_1))}']", count: 0

    get mobile_students_path(filter: "not_in_class")
    assert_select "a[href='#{mobile_student_path(students(:student_7_3))}']"
    assert_select "a[href='#{mobile_student_path(students(:student_7_1))}']", count: 0
    assert_select "a[href='#{mobile_student_path(students(:student_7_2))}']", count: 0
  end

  test "shows the student's manager on the list and detail" do
    director = User.create!(name: "手机归属主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    get mobile_students_path(q: { name_cont: "7_学生1" })
    assert_response :success
    assert_includes response.body, "管理人 手机归属主任"

    get mobile_student_path(students(:student_7_1))
    assert_response :success
    assert_select ".weui-cell__bd", text: "管理人"
    assert_includes response.body, "手机归属主任"
  end

  test "shows a manager-role manager as the student's manager" do
    manager = User.create!(name: "手机归属管理员", password: "password")
    UserCampuse.create!(
      user: manager, campuse: campuses(:campuse_1), role: "manager",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    get mobile_students_path(q: { name_cont: "7_学生1" })

    assert_response :success
    assert_includes response.body, "管理人 手机归属管理员"
  end

  test "unknown student filter is ignored" do
    get mobile_students_path(filter: "deleted")

    assert_response :success
    assert_select "a[href='#{mobile_student_path(students(:student_7_1))}']"
  end

  test "new renders a blank form with an authorized grade preselected" do
    get new_mobile_student_path

    assert_response :success
    assert_select ".m-topbar__title", text: "新增学员"
    assert_select "form[action='#{mobile_students_path}']"
    assert_select "select[name='student[grade_id]'] option[selected]"
    # 默认给出一个监护人空行，且手机号码必填
    assert_select "form[action='#{mobile_students_path}'] input[name='student[guardians_attributes][0][phone]'][required]"
  end

  test "create adds a student with a guardian in the current campus" do
    assert_difference -> { Student.active.count }, 1 do
      post mobile_students_path, params: { student: {
        name: "新学员", grade_id: grades(:grade_7).id, phone: "13900000001",
        day_school_id: day_schools(:one).id,
        guardians_attributes: { "0" => { name: "妈妈", phone: "13900000002", relationship: "母亲" } }
      } }
    end

    student = Student.order(:id).last
    assert_redirected_to mobile_student_path(student)
    assert_equal campuses(:campuse_1), student.campuse
    assert_equal users(:one), student.created_by
    assert_equal "13900000001", student.phone
    assert_equal [ "妈妈" ], student.guardians.map(&:name)
  end

  test "create refuses grades outside the account scope" do
    sign_in_as users(:two)

    assert_no_difference -> { Student.count } do
      post mobile_students_path, params: { student: { name: "越权学员", grade_id: grades(:grade_7).id } }
    end

    assert_redirected_to new_mobile_student_path
    assert_match "授权范围", flash[:alert]
  end

  test "create with a blank name re-renders the form" do
    assert_no_difference -> { Student.count } do
      post mobile_students_path, params: { student: { name: "", grade_id: grades(:grade_7).id } }
    end

    assert_response :unprocessable_entity
    assert_select ".m-form-errors"
  end

  test "index paginates and keeps the search keyword" do
    get mobile_students_path

    assert_response :success
    assert_select "a[href*='page=2']"
  end

  test "show renders contact details with a call link" do
    get mobile_student_path(students(:student_7_1))

    assert_response :success
    assert_select ".m-topbar__title", text: "7_学生1"
    assert_select "a[href^='tel:']"
  end

  test "show displays exclusion records across semesters" do
    student = students(:student_7_1)
    StudentExclusion.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current), student: student,
      status: "approved", reason: "<div>本学期手机排除</div>",
      requested_by: users(:one), reviewed_by: users(:one), reviewed_at: Time.current
    )
    StudentExclusion.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_previous), student: student,
      status: "revoked", reason: "<div>上学期手机排除</div>",
      requested_by: users(:one), revoked_by: users(:one), revoked_at: Time.current
    )

    get mobile_student_path(student)

    assert_response :success
    assert_select ".m-section-title", text: "排除记录"
    assert_includes response.body, "本学期手机排除"
    assert_includes response.body, "上学期手机排除"
    assert_includes response.body, semesters(:semester_current).name
    assert_includes response.body, semesters(:semester_previous).name
  end

  test "deleted students and other grades are not reachable" do
    students(:student_7_1).soft_delete!
    get mobile_student_path(students(:student_7_1))
    assert_response :not_found

    sign_in_as users(:two)
    get mobile_student_path(students(:student_7_2))
    assert_response :not_found
  end

  test "update saves editable profile fields" do
    student = students(:student_7_2)

    put mobile_student_path(student), params: { student: {
      phone: "13900000000", remark: "手机端修改",
      guardians_attributes: { "0" => { phone: "13900000001", relationship: "母亲" } }
    } }

    assert_redirected_to mobile_student_path(student)
    assert_equal "13900000000", student.reload.phone
    assert_equal "手机端修改", student.remark
  end

  # 阶段3：手机端入学学期口径与桌面一致：保持原值可存，改历史 / 更远未来拒绝，改下学期允许
  test "update can keep a historical in_semester and allows switching to next semester" do
    student = students(:student_7_2)
    student.guardians.create!(name: "手机端家长", phone: "13900007002", relationship: "母亲")
    student.update!(in_semester: semesters(:semester_previous))

    put mobile_student_path(student), params: { student: { remark: "手机端保持历史入学学期", in_semester_id: semesters(:semester_previous).id } }
    assert_redirected_to mobile_student_path(student)
    assert_equal "手机端保持历史入学学期", student.reload.remark

    put mobile_student_path(student), params: { student: { in_semester_id: semesters(:semester_next).id } }
    assert_redirected_to mobile_student_path(student)
    assert_equal semesters(:semester_next), student.reload.in_semester
  end

  test "update refuses switching in_semester to a beyond-next semester" do
    student = students(:student_7_2)
    student.guardians.create!(name: "手机端家长", phone: "13900007003", relationship: "母亲")
    beyond = campuses(:campuse_1).semesters.create!(name: "下下学期", seq: 4, calendar_type: "weekend")

    put mobile_student_path(student), params: { student: { in_semester_id: beyond.id } }

    assert_redirected_to edit_mobile_student_path(student)
    assert_match "年级、日校或入学学期不在当前授权范围内", flash[:alert]
    assert_not_equal beyond.id, student.reload.in_semester_id
  end

  test "update refuses grades outside the account's scope" do
    student = students(:student_8_1)

    sign_in_as users(:two)
    put mobile_student_path(student), params: { student: { grade_id: grades(:grade_7).id } }

    assert_redirected_to edit_mobile_student_path(student)
    assert_match "授权范围", flash[:alert]
    assert_equal grades(:grade_8), student.reload.grade
  end

  test "update creates a guardian through nested attributes" do
    student = students(:student_7_2)

    assert_difference -> { student.guardians.count }, 1 do
      put mobile_student_path(student), params: { student: { guardians_attributes: {
        "0" => { name: "妈妈", phone: "13900000000", relationship: "母亲" }
      } } }
    end

    assert_redirected_to mobile_student_path(student)
    guardian = student.guardians.order(:id).last
    assert_equal "妈妈", guardian.name
    assert_equal "母亲", guardian.relationship
  end

  test "update edits an existing guardian" do
    student = students(:student_7_1)
    guardian = guardians(:g_1)

    put mobile_student_path(student), params: { student: { guardians_attributes: {
      "0" => { id: guardian.id, name: "父亲", phone: "13700000000" }
    } } }

    assert_redirected_to mobile_student_path(student)
    assert_equal "父亲", guardian.reload.name
    assert_equal "13700000000", guardian.phone
  end

  test "blank guardian rows do not satisfy the guardian requirement" do
    student = students(:student_7_2)

    assert_no_difference -> { Guardian.count } do
      put mobile_student_path(student), params: { student: { guardians_attributes: {
        "0" => { name: "", phone: "", relationship: "", occupation: "" }
      } } }
    end

    assert_response :unprocessable_entity
    assert_select ".m-form-errors", text: /请至少填写一位监护人/
  end

  test "invalid updates re-render the form" do
    student = students(:student_7_2)

    put mobile_student_path(student), params: { student: { name: "" } }

    assert_response :unprocessable_entity
    assert_select ".m-form-errors"
    assert_equal "7_学生2", student.reload.name
  end

  test "notes saves a communication note with the current context" do
    student = students(:student_7_1)

    assert_difference -> { CommunicationNote.count }, 1 do
      post notes_mobile_student_path(student), params: { communication_note: {
        happened_at: Time.current.iso8601, channel: "phone",
        student_issue: "电话回访", parent_feedback: "家长反馈：电话回访", school_plan: "学校方案：电话回访",
        score: 3, exam_record_id: exam_records(:record_1).id
      } }
    end

    assert_redirected_to mobile_student_path(student)
    note = CommunicationNote.order(:id).last
    assert_equal "电话回访", note.student_issue
    assert_equal 3, note.score
    assert_equal exam_records(:record_1), note.exam_record
    assert_equal student, note.student
    assert_equal users(:one), note.author
    assert_equal semesters(:semester_current).id, note.semester_id
    assert_equal campuses(:campuse_1).id, note.campuse_id
  end

  test "notes leaves score blank when the evaluation is omitted" do
    student = students(:student_7_1)

    assert_difference -> { CommunicationNote.count }, 1 do
      post notes_mobile_student_path(student), params: { communication_note: {
        happened_at: Time.current.iso8601, channel: "phone",
        student_issue: "沟通进行中", parent_feedback: "家长反馈：沟通进行中", school_plan: "学校方案：沟通进行中"
      } }
    end

    note = CommunicationNote.order(:id).last
    assert_nil note.score
    assert_equal "进行中", note.score_label
    assert_not note.locked?
  end

  test "notes rejects blank content" do
    student = students(:student_7_1)

    assert_no_difference -> { CommunicationNote.count } do
      post notes_mobile_student_path(student), params: { communication_note: {
        happened_at: Time.current.iso8601, channel: "phone", student_issue: "", parent_feedback: "", school_plan: "", score: 3
      } }
    end

    assert_redirected_to mobile_student_path(student)
    assert_match "保存失败", flash[:alert]
  end

  test "notes is not reachable for students outside the account's grades" do
    sign_in_as users(:two)

    assert_no_difference -> { CommunicationNote.count } do
      post notes_mobile_student_path(students(:student_7_1)), params: { communication_note: {
        happened_at: Time.current.iso8601, channel: "phone", student_issue: "越权记录", parent_feedback: "家长反馈：越权记录", school_plan: "学校方案：越权记录", score: 3
      } }
    end

    assert_response :not_found
  end

  test "show selects and displays guardians by relationship instead of name" do
    student = students(:student_7_1)
    guardian = Guardian.create!(student: student, name: "手机家长姓名不展示", phone: "13800002222", relationship: "父亲")
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), guardian: guardian, happened_at: 1.day.ago, channel: "phone",
      student_issue: "父亲来电", parent_feedback: "", school_plan: "", score: 4
    )

    get mobile_student_path(student)

    assert_response :success
    assert_select "select[name='communication_note[guardian_id]'] option[value='#{guardian.id}']", text: "父亲"
    assert_select "select[name='communication_note[guardian_id]'] option", text: "手机家长姓名不展示", count: 0
    assert_includes response.body, "· 父亲"
    assert_not_includes response.body, "· 手机家长姓名不展示"
  end

  test "show lists recent communication notes" do
    student = students(:student_7_1)
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "meeting",
      student_issue: "面谈家长", parent_feedback: "家长反馈：面谈家长", school_plan: "学校方案：面谈家长",
      score: 3, exam_record: exam_records(:record_1)
    )

    get mobile_student_path(student)

    assert_response :success
    assert_select ".m-section-title", text: "沟通记录"
    assert_select ".m-section-title", text: "登记沟通"
    assert_includes response.body, "面谈家长"
    assert_includes response.body, "关联成绩"
    assert_select "input[type='radio'][name='communication_note[score]']", count: 6
    assert_select "input[type='radio'][name='communication_note[score]'][checked]", count: 0
  end

  test "mobile show ignores sales notes and notes always create home_school records" do
    student = students(:student_7_1)
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "手机家校记录", parent_feedback: "", school_plan: "", score: 4
    )
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.hour.ago, channel: "phone",
      note_type: "sales", student_issue: "手机销售记录", parent_feedback: "", school_plan: "", intention: "interested"
    )

    get mobile_student_path(student)

    assert_response :success
    assert_includes response.body, "手机家校记录"
    assert_not_includes response.body, "手机销售记录"
    assert_not_includes response.body, "有意向"
    assert_select "input[type='radio'][name='communication_note[score]']", count: 6

    assert_difference -> { CommunicationNote.count }, 1 do
      post notes_mobile_student_path(student), params: { communication_note: {
        happened_at: Time.current.iso8601, channel: "phone", note_type: "sales", intention: "interested",
        student_issue: "手机提交", parent_feedback: "", school_plan: "", score: 3
      } }
    end
    note = CommunicationNote.order(:id).last
    assert note.home_school?
    assert_equal 3, note.score
    assert_nil note.intention
  end

  test "show displays a blank score as 进行中" do
    student = students(:student_7_1)
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "沟通进行中", parent_feedback: "", school_plan: "", score: nil
    )

    get mobile_student_path(student)

    assert_response :success
    assert_includes response.body, "进行中"
    assert_select "span.m-channel-label", text: "预警", count: 0
  end

  test "show displays a score 0 evaluation as 不需要预警" do
    student = students(:student_7_1)
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "常规回访", parent_feedback: "", school_plan: "", score: 0
    )

    get mobile_student_path(student)

    assert_response :success
    assert_includes response.body, "0 · 不需要预警"
    assert_select "span.m-channel-label", text: "预警", count: 0
  end
end
