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

  test "contact status filters and card counts reflect sales communication notes in the current campus" do
    contacted = students(:student_7_2)
    other_campus_noted = students(:student_7_3)
    CommunicationNote.create!(
      student: contacted, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: Time.utc(2026, 12, 1, 9, 0), channel: "phone",
      note_type: "sales", student_issue: "电话回访", parent_feedback: "", school_plan: "", intention: "high"
    )
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(name: "其他学期", seq: 1, current: true)
    CommunicationNote.create!(
      student: other_campus_noted, campuse: other_campuse, semester: other_semester,
      author: users(:one), happened_at: Time.utc(2026, 12, 1, 9, 0), channel: "phone",
      note_type: "sales", student_issue: "外校区记录", parent_feedback: "", school_plan: "", intention: "low"
    )

    get admin_student_follow_ups_path

    assert_response :success
    assert_select "tr#student-row-#{contacted.id} span", text: "高意向"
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

  test "home_school notes do not mark follow up students as contacted or fill latest communication" do
    student = students(:student_7_2)
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: Time.utc(2026, 12, 1, 9, 0), channel: "phone",
      student_issue: "家校沟通", parent_feedback: "", school_plan: "", score: 1
    )

    get admin_student_follow_ups_path

    assert_response :success
    assert_select "tr#student-row-#{student.id} span", text: "未联系"
    assert_select "tr#student-row-#{student.id} span", text: /#{CommunicationNote::SCORES[1]}/, count: 0
    assert_equal 0, stat_counts["已联系"]
    assert_equal 29, stat_counts["未联系"]

    get admin_student_follow_ups_path(contact_status: "contacted")

    assert_select "tr#student-row-#{student.id}", count: 0
  end

  test "index filters by latest sales intention and ignores invalid values" do
    target = students(:student_7_2)
    normal = students(:student_7_3)
    CommunicationNote.create!(
      student: target, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "高意向", parent_feedback: "", school_plan: "", intention: "high"
    )
    CommunicationNote.create!(
      student: normal, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "最新", parent_feedback: "", school_plan: "", intention: "low"
    )
    CommunicationNote.create!(
      student: normal, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 2.days.ago, channel: "phone",
      note_type: "sales", student_issue: "旧意向", parent_feedback: "", school_plan: "", intention: "high"
    )

    get admin_student_follow_ups_path(intention: "high")

    assert_response :success
    assert_select "tr#student-row-#{target.id}"
    assert_select "tr#student-row-#{normal.id}", count: 0
    assert_select "input#intention_high[checked]"

    get admin_student_follow_ups_path(intention: "bogus")

    assert_response :success
    assert_select "tr#student-row-#{target.id}"
    assert_select "tr#student-row-#{normal.id}"
    assert_select "input#intention_all[checked]"
  end

  test "index intention filter does not match in-progress sales notes or home_school scores" do
    in_progress = students(:student_7_2)
    home_school = students(:student_7_3)
    CommunicationNote.create!(
      student: in_progress, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "进行中", parent_feedback: "", school_plan: "", intention: nil
    )
    CommunicationNote.create!(
      student: home_school, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "家校沟通", parent_feedback: "", school_plan: "", score: 4
    )

    get admin_student_follow_ups_path(intention: "pending")

    assert_response :success
    assert_select "tr#student-row-#{in_progress.id}", count: 0
    assert_select "tr#student-row-#{home_school.id}", count: 0

    get admin_student_follow_ups_path(intention: "high")

    assert_response :success
    assert_select "tr#student-row-#{in_progress.id}", count: 0
    assert_select "tr#student-row-#{home_school.id}", count: 0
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
    second = Student.create!(name: "跟进重名", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    other_grade = Student.create!(name: "跟进重名", campuse: campuses(:campuse_1), grade: grades(:grade_8))

    get admin_student_follow_ups_path(duplicate: "1")

    assert_select "tr#student-row-#{first.id}"
    assert_select "tr#student-row-#{first.id}", text: /序号 1/
    assert_select "tr#student-row-#{second.id}"
    assert_select "tr#student-row-#{second.id}", text: /序号 2/
    assert_select "tr#student-row-#{other_grade.id}", count: 0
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
      note_type: "sales", student_issue: "微信沟通", parent_feedback: "", school_plan: "", intention: "pending"
    )

    get admin_student_follow_ups_path

    assert_response :success
    assert_select "tr#student-row-#{student.id}", text: /三中/
    assert_select "tr#student-row-#{student.id}", text: /初三\(1\)班/
    assert_select "tr#student-row-#{student.id} td", text: director.name
    assert_select "tr#student-row-#{student.id} td", text: "user2"
    assert_select "tr#student-row-#{student.id} span", text: "待定"
    assert_select "tr#student-row-#{student.id} span[title='最近一次沟通意向：待定'][style*='color']"
    assert_select "tr#student-row-#{student.id}", text: /2026-12-02/
    assert_select "tr#student-row-#{student.id}", text: /微信/
    assert_select "tr#student-row-#{student.id} td", text: student.phone, count: 0
    assert_select "tr#student-row-#{student.id}", text: /跟进家长/, count: 0
  end

  test "index lists latest sales intention with date channel and name color" do
    student = students(:student_7_2)
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 2.days.ago, channel: "phone",
      note_type: "sales", student_issue: "旧意向", parent_feedback: "", school_plan: "", intention: "low"
    )
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "meeting",
      note_type: "sales", student_issue: "最新意向", parent_feedback: "", school_plan: "", intention: "high"
    )

    get admin_student_follow_ups_path

    assert_response :success
    assert_select "tr#student-row-#{student.id} span", text: "高意向"
    assert_select "tr#student-row-#{student.id}", text: /面谈/
    assert_select "tr#student-row-#{student.id} span[title='最近一次沟通意向：高意向'][style*='color']"
  end

  test "list rows expose the detail drawer and sales communication trigger from follow up" do
    student = students(:student_7_2)

    get admin_student_follow_ups_path

    assert_response :success
    assert_select "tr#student-row-#{student.id} div[data-drawer-lazy-src-value='#{drawer_admin_student_path(student, from: "follow_up")}']"
    assert_select "tr#student-row-#{student.id} div[data-drawer-lazy-src-value='#{edit_admin_student_path(student, from: "follow_up")}']"
    assert_select "tr#student-row-#{student.id} label.drawer-button", count: 2
    assert_select "tr#student-row-#{student.id} label.drawer-button", text: "详情"
    assert_select "tr#student-row-#{student.id} label.drawer-button", text: "编辑"
    assert_select "tr#student-row-#{student.id} button[data-controller='communication-drawer-trigger']", text: "登记沟通"
    assert_select "tr#student-row-#{student.id} button[data-communication-drawer-trigger-url-value='#{admin_communication_timeline_path(student, embedded: 1, note_type: "sales")}']"
    assert_select "tr#student-row-#{student.id} button[data-communication-drawer-trigger-url-value*='note_type=sales']"
    assert_select "form[action='#{admin_student_path(student)}'] input[name='from'][value='follow_up']"

    delete admin_student_path(student), params: { from: "follow_up", contact_status: "uncontacted", intention: "high" }

    assert_redirected_to admin_student_follow_ups_path(contact_status: "uncontacted", intention: "high")
    assert student.reload.deleted?
  end

  test "filter form offers sales intentions instead of scores" do
    get admin_student_follow_ups_path

    assert_response :success
    assert_select "legend", text: "最近沟通意向"
    assert_select "div.filter[aria-label='最近沟通意向筛选'] input#intention_all[checked]"
    CommunicationNote::SALES_INTENTIONS.each do |value, label|
      assert_select "div.filter[aria-label='最近沟通意向筛选'] input#intention_#{value}[aria-label='#{label}']"
    end
    assert_select "input[name='communication_score']", count: 0
  end

  test "status cards filter and pagination links keep the selected intention" do
    students(:student_7_2)
    get admin_student_follow_ups_path(intention: "high", contact_status: "contacted")

    assert_response :success
    assert_select "a[href*='contact_status=uncontacted'][href*='intention=high']", minimum: 1
    assert_select "input#intention_high[checked]"
  end

  test "page actions offer add and import drawers with the follow up marker" do
    get admin_student_follow_ups_path

    assert_response :success
    assert_select "form[action='/admin/students'] input[name='from'][value='follow_up']"
    assert_select "label.drawer-button", text: "添加学员"
    assert_select "label.drawer-button", text: "批量导入"
    assert_select "dialog#quick-day-school-modal"
  end

  test "pagination keeps contact search and intention filters" do
    31.times do |i|
      student = Student.create!(name: "学生分页#{i}", campuse: campuses(:campuse_1), grade: grades(:grade_7))
      CommunicationNote.create!(
        student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
        author: users(:one), happened_at: 1.day.ago, channel: "phone",
        note_type: "sales", student_issue: "分页", parent_feedback: "", school_plan: "", intention: "high"
      )
    end

    get admin_student_follow_ups_path(contact_status: "contacted", intention: "high", q: { name_cont: "学生" })

    assert_response :success
    assert_select "a[href*='page=2'][href*='contact_status=contacted']", minimum: 1
    assert_select "a[href*='page=2'][href*='intention=high']", minimum: 1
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
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "回访", parent_feedback: "", school_plan: "", intention: "medium"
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

  test "duplicate filter shows merge link back to follow up list" do
    target = Student.create!(name: "跟进重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))
    source = Student.create!(name: "跟进重名测试", campuse: campuses(:campuse_1), grade: grades(:grade_7))

    get admin_student_follow_ups_path

    assert_response :success
    assert_select "tr#student-row-#{target.id} a", text: "合并", count: 0

    get admin_student_follow_ups_path(duplicate: "1")

    assert_response :success
    assert_select "tr#student-row-#{target.id} a[href=?]",
      new_admin_student_merge_path(target_student_id: target.id, duplicate: "1", from: "follow_up"), text: "合并"
    assert_select "tr#student-row-#{source.id} a", text: "合并"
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
