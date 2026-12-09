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

  test "index lists current-semester in-class students within authorized grades" do
    get admin_communications_path
    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/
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
    assert_no_match "在班学员", response.body
    assert_no_match "近 30 天有沟通", response.body
    assert_no_match "名学员", response.body
  end

  test "index excludes students not in current semester" do
    not_enrolled = students(:student_7_2)
    get admin_communications_path
    assert_response :success
    assert_select "td", text: /#{not_enrolled.identity_label}/, count: 0
  end

  test "timeline shows student notes and creation form" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone", summary: "电话回访"
    )
    get admin_communication_timeline_path(@student)
    assert_response :success
    assert_select "p", text: /电话回访/
    # 沟通方式带图标（微信 / 电话 / 面谈 / 其他）
    assert_select "span.badge svg[aria-hidden='true']", minimum: 1
  end

  test "create adds a note and redirects to timeline" do
    assert_difference "CommunicationNote.count", 1 do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601,
          channel: "wechat", summary: "微信沟通"
        }
      }
    end
    assert_redirected_to admin_communication_timeline_path(@student)
    note = CommunicationNote.last
    assert_equal "微信沟通", note.summary
    assert_equal users(:one), note.author
    assert_equal @semester.id, note.semester_id
    assert_equal @campuse.id, note.campuse_id
  end

  test "create rejects blank summary without saving" do
    assert_no_difference "CommunicationNote.count" do
      post admin_communications_path, params: {
        communication_note: {
          student_id: @student.id, happened_at: Time.current.iso8601,
          channel: "wechat", summary: ""
        }
      }
    end
    assert_redirected_to admin_communication_timeline_path(@student)
    assert_not_nil flash[:alert]
  end

  test "destroy removes own note" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone", summary: "待删除"
    )
    assert_difference "CommunicationNote.count", -1 do
      delete admin_communication_path(note)
    end
    assert_redirected_to admin_communication_timeline_path(note.student_id)
  end

  test "grade director cannot delete a note written by someone else" do
    note = CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone", summary: "他人记录"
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
      author: @admin, happened_at: 60.days.ago, channel: "phone", summary: "很久以前"
    )
    CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "wechat", summary: "最近一次"
    )

    get admin_communications_path
    assert_response :success
    assert_select "td", text: "1"
    assert_includes response.body, "最近一次"
  end

  test "only_no_contact filter hides students contacted within 30 days" do
    CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 60.days.ago, channel: "phone", summary: "很久以前"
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
          channel: "phone", summary: "退课学员回访"
        }
      }
    end
    assert_redirected_to admin_communication_timeline_path(not_enrolled)
  end

  test "keyword filter matches student names" do
    get admin_communications_path, params: { keyword: @student.name }
    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{students(:student_8_1).identity_label}/, count: 0
  end

  test "keyword filter matches note summaries" do
    other = students(:student_7_3)
    enroll_in_current_semester(other)
    CommunicationNote.create!(
      student: @student, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "phone", summary: "约定周末补课"
    )
    CommunicationNote.create!(
      student: other, campuse: @campuse, semester: @semester,
      author: @admin, happened_at: 1.day.ago, channel: "wechat", summary: "反馈课堂表现"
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
          channel: "meeting", summary: "面谈家长"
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

  test "director filter narrows list to that director's managed students" do
    director = create_director(grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ])

    get admin_communications_path, params: { director_id: director.id }
    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{students(:student_8_1).identity_label}/, count: 0
  end

  private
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
