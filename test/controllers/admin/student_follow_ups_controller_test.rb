require "test_helper"

class Admin::StudentFollowUpsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index lists students not in class this semester" do
    get admin_student_follow_ups_path

    assert_response :success
    assert_select "h1", text: "未入班学员跟进"
    assert_select "tr#student-row-#{students(:student_7_2).id}"
    assert_select "tr#student-row-#{students(:student_7_1).id}", count: 0
    assert_select "th", text: "最近沟通"
    assert_select "th", text: "日校"
    assert_select "th", text: "管理人"
    assert_select "th", text: "录入人"
    assert_select "div.wt-surface.overflow-x-auto > table > thead th", text: "电话", count: 0
    assert_select "div.wt-surface.overflow-x-auto > table > thead th", text: "监护人", count: 0
    assert_select "p", text: "全部未入班"
    assert_select "p", text: "未联系"
    assert_select "p", text: "已联系"
    assert_match "共 29 名未入班学员", response.body
  end

  test "index marks approved and pending exclusions" do
    approved = students(:student_7_2)
    pending = students(:student_7_10)
    StudentExclusion.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current), student: approved,
      status: "approved", reason: "特殊学员",
      requested_by: users(:one), reviewed_by: users(:one), reviewed_at: Time.current
    )

    get admin_student_follow_ups_path

    assert_response :success
    assert_select "tr#student-row-#{approved.id} span[aria-label='已排除'][title*='不计入统计报表']", text: "❗"
    assert_select "tr#student-row-#{pending.id} span[aria-label='排除审批中']", text: "❗"
  end

  test "scope includes out transfer archived and previous-semester students but excludes deleted and in-class" do
    out = students(:student_7_2)
    transferred = students(:student_7_3)
    archived = students(:student_7_4)
    previous = students(:student_7_5)
    deleted = students(:student_7_6)
    deleted.soft_delete!
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_3), student: out, status: "out")
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_3), student: transferred, status: "transfer")
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_3), student: archived, status: "in").archive!
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_1), student: previous, status: "in")

    get admin_student_follow_ups_path

    assert_response :success
    assert_select "tr#student-row-#{out.id} span.badge", text: "曾退课", count: 1
    assert_select "tr#student-row-#{transferred.id} span.badge", text: "曾退课", count: 1
    assert_select "tr#student-row-#{archived.id} span.badge", text: "曾退课", count: 1
    assert_select "tr#student-row-#{previous.id}"
    assert_select "tr#student-row-#{previous.id} span.badge", text: "曾退课", count: 0
    assert_select "tr#student-row-#{students(:student_7_1).id}", count: 0
    assert_select "tr#student-row-#{deleted.id}", count: 0
  end

  test "contact status filters and card counts reflect communication notes in the current campus" do
    contacted = students(:student_7_2)
    other_campus_noted = students(:student_7_3)
    CommunicationNote.create!(
      student: contacted, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: Time.utc(2026, 12, 1, 9, 0), channel: "phone",
      student_issue: "电话回访", parent_feedback: "", school_plan: "", score: 4
    )
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(name: "其他学期", seq: 1, current: true)
    CommunicationNote.create!(
      student: other_campus_noted, campuse: other_campuse, semester: other_semester,
      author: users(:one), happened_at: Time.utc(2026, 12, 1, 9, 0), channel: "phone",
      student_issue: "外校区记录", parent_feedback: "", school_plan: "", score: 2
    )

    get admin_student_follow_ups_path

    assert_response :success
    assert_select "tr#student-row-#{contacted.id} span", text: "4 · #{CommunicationNote::SCORES[4]}"
    assert_select "tr#student-row-#{contacted.id}", text: /2026-12-01/
    assert_select "tr#student-row-#{contacted.id}", text: /电话/
    assert_select "tr#student-row-#{contacted.id} span", text: "未联系", count: 0
    assert_select "tr#student-row-#{other_campus_noted.id} span", text: "未联系"
    assert_equal 1, stat_counts["已联系"]
    assert_equal 28, stat_counts["未联系"]
    assert_equal 29, stat_counts["全部未入班"]

    get admin_student_follow_ups_path(contact_status: "contacted")

    assert_select "tr#student-row-#{contacted.id}"
    assert_select "tr#student-row-#{other_campus_noted.id}", count: 0
    assert_select "input[name='contact_status'][value='contacted']"
    assert_equal 29, stat_counts["全部未入班"]

    get admin_student_follow_ups_path(contact_status: "uncontacted")

    assert_select "tr#student-row-#{contacted.id}", count: 0
    assert_select "tr#student-row-#{other_campus_noted.id}"

    get admin_student_follow_ups_path(contact_status: "bogus")

    assert_select "tr#student-row-#{contacted.id}"
    assert_select "tr#student-row-#{other_campus_noted.id}"
    assert_select "input[name='contact_status']", count: 0
  end

  test "index filters by latest communication score and ignores invalid values" do
    warning = students(:student_7_2)
    normal = students(:student_7_3)
    CommunicationNote.create!(
      student: warning, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone", student_issue: "预警", parent_feedback: "", school_plan: "", score: 2
    )
    CommunicationNote.create!(
      student: normal, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone", student_issue: "最新", parent_feedback: "", school_plan: "", score: 4
    )
    CommunicationNote.create!(
      student: normal, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 2.days.ago, channel: "phone", student_issue: "旧评价", parent_feedback: "", school_plan: "", score: 2
    )

    get admin_student_follow_ups_path(communication_score: 2)

    assert_response :success
    assert_select "tr#student-row-#{warning.id}"
    assert_select "tr#student-row-#{normal.id}", count: 0
    assert_select "input#communication_score_2[checked]"

    get admin_student_follow_ups_path(communication_score: "9")

    assert_response :success
    assert_select "tr#student-row-#{warning.id}"
    assert_select "tr#student-row-#{normal.id}"
    assert_select "input#communication_score_all[checked]"
  end

  test "index filters by latest communication score 0 (不需要预警)" do
    default_score = students(:student_7_2)
    evaluated = students(:student_7_3)
    CommunicationNote.create!(
      student: default_score, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "不需要预警", parent_feedback: "", school_plan: "", score: 0
    )
    CommunicationNote.create!(
      student: evaluated, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "需要关注", parent_feedback: "", school_plan: "", score: 4
    )

    get admin_student_follow_ups_path(communication_score: 0)

    assert_response :success
    assert_select "tr#student-row-#{default_score.id}", text: /0 · 不需要预警/
    assert_select "tr#student-row-#{evaluated.id}", count: 0
    assert_select "input#communication_score_0[checked]"
  end

  test "index filters by grade manager duplicate and keeps state on status cards" do
    director = User.create!(name: "跟进归属主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    assigned = students(:student_7_2)
    unassigned = students(:student_7_3)
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_2), student: assigned, status: "out")

    get admin_student_follow_ups_path(q: { grade_id_in: [ grades(:grade_8).id ] })

    assert_response :success
    assert_select "tr#student-row-#{students(:student_8_1).id}"
    assert_select "tr#student-row-#{assigned.id}", count: 0
    assert_select "input[name='q[grade_id_in][]'][value='#{grades(:grade_8).id}'][checked]"

    get admin_student_follow_ups_path(manager: director.id)

    assert_select "tr#student-row-#{assigned.id}"
    assert_select "tr#student-row-#{unassigned.id}", count: 0
    assert_select "a[href*='manager%5B%5D=#{director.id}'][href*='contact_status=uncontacted']", minimum: 1

    get admin_student_follow_ups_path(manager: "unassigned")

    assert_select "tr#student-row-#{assigned.id}", count: 0
    assert_select "tr#student-row-#{unassigned.id}"

    first = Student.create!(name: "跟进重名", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    second = Student.create!(name: "跟进重名", campuse: campuses(:campuse_1), grade: grades(:grade_8))

    get admin_student_follow_ups_path(duplicate: "1")

    assert_select "tr#student-row-#{first.id}"
    assert_select "tr#student-row-#{second.id}"
    assert_select "tr#student-row-#{unassigned.id}", count: 0
    assert_select "button[aria-pressed='true']", text: "重名检查"
    assert_select "a[href*='duplicate=1']", minimum: 1
  end

  test "grade director sees no counts, grade filter, or delete controls and only authorized grades" do
    director = User.create!(name: "跟进主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    sign_in_as director

    get admin_student_follow_ups_path

    assert_response :success
    assert_select "h1", text: "未入班学员跟进"
    assert_no_match "名学员", response.body
    assert_select "p.text-2xl", count: 0
    assert_select "tr#student-row-#{students(:student_7_2).id}"
    assert_select "tr#student-row-#{students(:student_8_1).id}", count: 0
    assert_select "div.filter[aria-label='年级筛选']", count: 0
    assert_select "div.filter[aria-label='管理人筛选'] input[type='checkbox']", count: 1
    assert_select "input[name='manager[]'][value='mine'][aria-label='只看我管理的']"
    assert_select "a", text: "全部未入班"
    assert_select "a", text: "未联系"
    assert_select "a", text: "已联系"
    assert_select "form[action='#{admin_student_path(students(:student_7_2))}']", count: 0
  end

  test "index shows day school manager creator and latest communication without phone or guardians" do
    student = students(:student_7_2)
    student.update!(created_by: users(:two), day_school: day_schools(:one), day_school_class_name: "初三(1)班")
    student.guardians.create!(name: "跟进家长", phone: "13911112222", relationship: "母亲")
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_2), student: student, status: "out")
    director = User.create!(name: "归属主任甲", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: Time.utc(2026, 12, 2, 10, 0), channel: "wechat",
      student_issue: "微信沟通", parent_feedback: "", school_plan: "", score: 3
    )

    get admin_student_follow_ups_path

    assert_response :success
    assert_select "tr#student-row-#{student.id}", text: /三中/
    assert_select "tr#student-row-#{student.id}", text: /初三\(1\)班/
    assert_select "tr#student-row-#{student.id} td", text: director.name
    assert_select "tr#student-row-#{student.id} td", text: "user2"
    assert_select "tr#student-row-#{student.id} span", text: "3 · #{CommunicationNote::SCORES[3]}"
    assert_select "tr#student-row-#{student.id}", text: /2026-12-02/
    assert_select "tr#student-row-#{student.id}", text: /微信/
    assert_select "tr#student-row-#{student.id} td", text: student.phone, count: 0
    assert_select "tr#student-row-#{student.id}", text: /跟进家长/, count: 0
  end

  test "list rows expose the detail drawer from follow up and delete returns to the follow up list" do
    student = students(:student_7_2)

    get admin_student_follow_ups_path

    assert_response :success
    assert_select "tr#student-row-#{student.id} div[data-drawer-lazy-src-value='#{drawer_admin_student_path(student)}']"
    assert_select "tr#student-row-#{student.id} div[data-drawer-lazy-src-value='#{edit_admin_student_path(student, from: "follow_up")}']"
    assert_select "tr#student-row-#{student.id} label.drawer-button", count: 2
    assert_select "tr#student-row-#{student.id} label.drawer-button", text: "详情"
    assert_select "tr#student-row-#{student.id} label.drawer-button", text: "编辑"
    assert_select "form[action='#{admin_student_path(student)}'] input[name='from'][value='follow_up']"

    delete admin_student_path(student), params: { from: "follow_up", contact_status: "uncontacted" }

    assert_redirected_to admin_student_follow_ups_path(contact_status: "uncontacted")
    assert student.reload.deleted?
  end

  test "page actions offer add and import drawers with the follow up marker" do
    get admin_student_follow_ups_path

    assert_response :success
    assert_select "form[action='/admin/students'] input[name='from'][value='follow_up']"
    assert_select "label.drawer-button", text: "添加学员"
    assert_select "label.drawer-button", text: "批量导入"
    assert_select "dialog#quick-day-school-modal"
  end

  test "pagination keeps contact and search filters" do
    5.times { |i| Student.create!(name: "学生分页#{i}", campuse: campuses(:campuse_1), grade: grades(:grade_7)) }

    get admin_student_follow_ups_path(contact_status: "uncontacted", q: { name_cont: "学生" })

    assert_response :success
    assert_select "a[href*='page=2'][href*='contact_status=uncontacted']", minimum: 1
    assert_select "a[href*='page=2'][href*='q%5Bname_cont%5D']", minimum: 1
  end

  test "index query count does not grow with the number of students" do
    baseline = count_queries { get admin_student_follow_ups_path }
    assert_response :success

    60.times do |i|
      Student.create!(
        name: "跟进压测#{i}", campuse: campuses(:campuse_1), grade: grades(:grade_7),
        day_school_id: day_schools(:one).id, created_by: users(:one)
      )
    end
    noted = students(:student_7_2)
    CommunicationNote.create!(
      student: noted, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone", student_issue: "回访", parent_feedback: "", school_plan: "", score: 3
    )

    expanded = count_queries { get admin_student_follow_ups_path }
    assert_response :success
    assert_operator expanded - baseline, :<=, 2
  end

  test "manager only sees follow up students in authorized grades" do
    sign_in_as users(:two)

    get admin_student_follow_ups_path

    assert_response :success
    assert_select "tr#student-row-#{students(:student_8_1).id}"
    assert_select "tr#student-row-#{students(:student_7_2).id}", count: 0
  end

  test "index renders the shared communication workspace drawer" do
    get admin_student_follow_ups_path

    assert_response :success
    assert_select "div[data-controller='communication-drawer'] input#communication-workspace-toggle.drawer-toggle"
    assert_select "div[data-controller='communication-drawer'] turbo-frame#communication-workspace-frame"
    assert_select "dialog#communication-modal", count: 0
  end

  test "index opts out of Turbo cache" do
    get admin_student_follow_ups_path

    assert_select "meta[name='turbo-cache-control'][content='no-cache']"
  end

  private
    def stat_counts
      doc = Nokogiri::HTML(response.body)
      %w[全部未入班 未联系 已联系].to_h do |label|
        card = doc.at_xpath("//p[normalize-space(text())='#{label}']/..")
        [ label, card.at_css("p.mt-1").text.to_i ]
      end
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
end
