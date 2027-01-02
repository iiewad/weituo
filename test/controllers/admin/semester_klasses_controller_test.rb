require "test_helper"
require "stringio"
require "zip"

class Admin::SemesterKlassesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  # 考勤格的操作卡按需加载：直接请求格子接口拿到浮层内容
  def attendance_card(sk, course, klass_student)
    attendance = course.attendances.find_by!(klass_student: klass_student)
    get card_admin_semester_klass_course_attendance_path(sk, course, attendance)
    assert_response :success
    Nokogiri::HTML(response.body)
  end


  test "index lists current semester classes grouped by grade" do
    get admin_semester_klasses_path

    assert_response :success
    assert_select "h1", text: "班级管理"
    assert_select "h2", text: "七年级"
    assert_select "a[href='#{admin_semester_klass_path(semester_klasses(:sk_math_2))}']", count: 1
    assert_select "a[href='#{export_attendances_admin_semester_klasses_path(semester_id: semesters(:semester_current).id)}']", text: /导出考勤/
    assert_select "a[href='#{admin_semester_klass_path(semester_klasses(:sk_math_1))}']", count: 0
  end

  test "index lists every authorized grade in the grade filter even without classes" do
    get admin_semester_klasses_path

    assert_response :success
    options = Nokogiri::HTML(response.body).css("div.filter[aria-label='年级筛选'] input[name='q[grade_id_in][]']")
    assert_equal [ grades(:grade_7).id, grades(:grade_8).id, grades(:grade_9).id ], options.map { |input| input["value"].to_i }
  end

  test "index empty semester offers 开班" do
    empty = campuses(:campuse_1).semesters.create!(name: "空学期", seq: 99)
    empty.update!(current: true)

    get admin_semester_klasses_path

    assert_response :success
    assert_select "p", text: "当前学期还没有班级"
    # 顶部操作区与空状态各一个「开班」入口，打开同一个开班抽屉
    assert_select "label[for='drawer-klass-new']", count: 2, text: "开班"
  end

  # 非法 / 跨校区学期 id：报错并清掉筛选回列表，不再静默回落到当前学期
  test "invalid or cross-campus semester filter is rejected without fallback" do
    other = Campuse.create!(name: "其他学期校区", school: schools(:school_1))
    other_semester = other.semesters.create!(name: "其他学期", seq: 1)

    get admin_semester_klasses_path(q: { semester_id_eq: other_semester.id })
    assert_redirected_to admin_semester_klasses_path
    assert_match "所选学期不存在或不属于当前校区", flash[:alert]

    get admin_semester_klasses_path(q: { semester_id_eq: 999_999 })
    assert_redirected_to admin_semester_klasses_path
    assert_match "所选学期不存在或不属于当前校区", flash[:alert]

    get admin_semester_klasses_path(semester_id: 999_999)
    assert_redirected_to admin_semester_klasses_path
    assert_match "所选学期不存在或不属于当前校区", flash[:alert]
  end

  test "empty other semester explains that the semester has no classes" do
    empty = campuses(:campuse_1).semesters.create!(name: "空其它学期", seq: 98)

    get admin_semester_klasses_path(q: { semester_id_eq: empty.id })

    assert_response :success
    assert_select "p", text: "该学期还没有班级"
    assert_select "p", text: "没有符合条件的班级", count: 0
    assert_select "label[for='drawer-klass-new']", count: 0
  end

  test "index offers a clear button for the teacher filter" do
    get admin_semester_klasses_path

    assert_response :success
    assert_select "select[name='q[teacher_id_eq]'][data-search-select-target='select']"
    assert_select "button[data-search-select-target='clear'][data-action='click->search-select#clear']", text: "×"
  end

  test "index links to the overview view" do
    get admin_semester_klasses_path

    assert_response :success
    assert_select "a[href='#{admin_semester_klasses_path(edit: "overview")}']", text: "总览视图"
  end

  test "overview groups classes by subject and genre ordered by seq with teacher time slot and active students" do
    subjects(:math).update!(position: 1)
    subjects(:eng).update!(position: 2)
    sk = semester_klasses(:sk_math_2)
    sk.update!(time_slot: time_slots(:one))
    KlassStudent.create!(semester_klass: sk, student: students(:student_7_2), status: "in")
    KlassStudent.create!(semester_klass: sk, student: students(:student_7_3), status: "out")

    get admin_semester_klasses_path(edit: "overview")

    assert_response :success
    assert_select "h1", text: "班级管理"
    sections = Nokogiri::HTML(response.body).css("section[data-overview-subject]")
    assert_equal [ "数学", "英语" ], sections.map { |section| section.at_css("h2").text.strip }
    math_genre = sections.first.at_css("div[data-overview-genre='TG']")
    cards = math_genre.css("article[data-overview-klass]")
    assert_equal [ sk.id, semester_klasses(:sk_math_3).id ], cards.map { |card| card["data-overview-klass"].to_i }
    card_text = cards.first.text
    assert_includes card_text, "一期7数提2"
    assert_includes card_text, "张 老师"
    assert_includes card_text, "周六班 08:00-09:30"
    assert_includes card_text, "总人数 2 人"
    assert_includes card_text, "7_学生1"
    assert_includes card_text, "7_学生2"
    assert_not_includes card_text, "7_学生3"
  end

  test "overview renders selectable class cards for client-side duplicate comparison" do
    math_klass = semester_klasses(:sk_math_2)
    eng_klass = semester_klasses(:sk_eng_c1)
    student = students(:student_7_2)
    out_student = students(:student_7_5)

    KlassStudent.create!(semester_klass: math_klass, student: student, status: "in")
    KlassStudent.create!(semester_klass: eng_klass, student: student, status: "in")
    KlassStudent.create!(semester_klass: math_klass, student: out_student, status: "out")

    get admin_semester_klasses_path(edit: "overview")

    assert_response :success
    document = Nokogiri::HTML(response.body)
    assert_select "[data-overview-duplicate-count]", text: "0"
    assert_select "[data-overview-duplicate-summary]", text: /至少选择 2 个班/
    assert_select "li[data-overview-duplicate='true']", count: 0
    assert_select "li.is-duplicate", count: 0

    card_count = document.css("article[data-overview-klass]").size
    assert_select "article[data-overview-klass] input[data-overview-duplicates-target='selector']", count: card_count
    assert_select "article[data-overview-klass='#{math_klass.id}'][data-overview-klass-name='#{math_klass.name}'][data-overview-highlight='on']" do
      assert_select "input[data-overview-duplicates-target='selector'][data-overview-klass-id='#{math_klass.id}']", count: 1
      assert_select "label[data-overview-highlight-toggle].hidden", count: 1
      assert_select "li[data-overview-student='#{student.id}'][data-overview-student-label='#{student.identity_label}']", count: 1
      assert_select "li[data-overview-student='#{out_student.id}']", count: 0
      assert_select "li[data-overview-duplicate='true']", count: 0
    end
    row = document.at_css("li[data-overview-student='#{student.id}'][data-overview-student-label='#{student.identity_label}']")
    assert_equal student.identity_label, row["title"]
  end

  test "overview orders genres as 超常 / 兴趣 / 创新 / 精英 / 提高" do
    base = semester_klasses(:sk_math_2)
    %w[CC XQ XZ JY].each_with_index do |genre, index|
      SemesterKlass.create!(
        campuse: base.campuse,
        semester: base.semester,
        subject: base.subject,
        teacher: base.teacher,
        grade: base.grade,
        phase: base.phase,
        genre: genre,
        seq: index + 10,
        times: 16,
        day_type: base.day_type
      )
    end

    get admin_semester_klasses_path(edit: "overview")

    assert_response :success
    math_section = Nokogiri::HTML(response.body).css("section[data-overview-subject]").find { |section| section.at_css("h2").text.strip == "数学" }
    genres = math_section.css("div[data-overview-genre]").map { |node| node["data-overview-genre"] }
    assert_equal %w[CC XQ XZ JY TG], genres
  end

  test "overview applies filters and defaults to own classes for grade directors" do
    get admin_semester_klasses_path(edit: "overview", q: { subject_id_in: [ subjects(:eng).id ] })
    assert_response :success
    assert_select "form[action='#{admin_semester_klasses_path}'] input[name='edit'][value='overview']", visible: false
    assert_select "section[data-overview-subject]", count: 1
    assert_select "section[data-overview-subject] h2", text: "英语"

    director = create_grade_director
    own = semester_klasses(:sk_math_2)
    other = semester_klasses(:sk_math_3)
    own.update!(grade_director: director)
    sign_in_as director

    get admin_semester_klasses_path(edit: "overview")

    assert_response :success
    assert_select "article[data-overview-klass='#{own.id}']", count: 1
    assert_select "article[data-overview-klass='#{other.id}']", count: 0
  end

  test "index filters classes by student name" do
    get admin_semester_klasses_path(q: { students_name_cont: "7_学生1" })

    assert_response :success
    assert_select "a[href='#{admin_semester_klass_path(semester_klasses(:sk_math_2))}']", count: 1
    assert_select "a[href='#{admin_semester_klass_path(semester_klasses(:sk_math_3))}']", count: 0
  end

  test "index lists a class once when several of its students match the name" do
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_2), student: students(:student_7_2), status: "in")

    get admin_semester_klasses_path(q: { students_name_cont: "7_学生" })

    assert_response :success
    assert_select "a[href='#{admin_semester_klass_path(semester_klasses(:sk_math_2))}']", count: 1
  end

  test "index shows the reserve rate on class cards from reservation records" do
    sk = semester_klasses(:sk_math_2)
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_8), genre: "JY", paid: true, source_semester: sk.semester, source_semester_klass: sk,
      semester_klass: semester_klasses(:sk_math_n1)
    )
    unpaid_student = students(:student_7_2)
    KlassStudent.create!(semester_klass: sk, student: unpaid_student, status: "in")
    Reservation.create!(
      student: unpaid_student, semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_8), genre: "JY", paid: false, source_semester: sk.semester, source_semester_klass: sk
    )
    paid_unplaced_student = students(:student_7_3)
    KlassStudent.create!(semester_klass: sk, student: paid_unplaced_student, status: "in")
    Reservation.create!(
      student: paid_unplaced_student, semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_8), genre: "JY", paid: true, source_semester: sk.semester, source_semester_klass: sk
    )

    get admin_semester_klasses_path

    assert_response :success
    # 卡片上的预留下学期 = 已缴费 / 已入班 / 在班人数（待分班、未缴费不计入已入班 / 已缴费）
    assert_select "a[href='#{admin_semester_klass_path(sk)}']", text: /预留下学期\s*2\/1\/3/
    # 来源行老生人数：student_7_1 上学期也在数学班 → 1 人
    assert_select "a[href='#{admin_semester_klass_path(sk)}']", text: /老生\s*1\s*人/
  end

  test "class card old student count follows previous semester same subject enrollment" do
    sk = semester_klasses(:sk_math_2)
    card = "a[href='#{admin_semester_klass_path(sk)}']"
    # 上学期读其他科目不计入老生
    other_subject_student = students(:student_7_2)
    KlassStudent.create!(semester_klass: semester_klasses(:sk_eng_1), student: other_subject_student, status: "in")
    KlassStudent.create!(semester_klass: sk, student: other_subject_student, status: "in")

    get admin_semester_klasses_path
    assert_select card, text: /老生\s*1\s*人/

    same_subject_student = students(:student_7_3)
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_1), student: same_subject_student, status: "in")
    KlassStudent.create!(semester_klass: sk, student: same_subject_student, status: "in")

    get admin_semester_klasses_path
    assert_select card, text: /老生\s*2\s*人/
  end

  test "index shows new expand and return counts on class cards" do
    sk = semester_klasses(:sk_math_2)
    # student_7_1 上学期也读数学 → 延续
    new_student = students(:student_7_2)
    expand_student = students(:student_7_3)
    return_student = students(:student_7_4)
    [ new_student, expand_student, return_student ].each do |student|
      KlassStudent.create!(semester_klass: sk, student: student, status: "in")
    end

    # 拓科：上学期读数学，本学期新增英语
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_1), student: expand_student, status: "in")
    eng_klass = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:eng), teacher: teachers(:eng_teacher_1),
      genre: "TG", seq: 9, times: 16
    )
    KlassStudent.create!(semester_klass: eng_klass, student: expand_student, status: "in")

    # 回流：更早学期读过、上学期缺席、本学期回归
    # 学期 seq 必须 ≥ 1：测试内把三个学期整体后移，为「最早学期」腾出 seq 1
    semesters(:semester_next).update_column(:seq, 4)
    semesters(:semester_current).update_column(:seq, 3)
    semesters(:semester_previous).update_column(:seq, 2)
    earliest_semester = campuses(:campuse_1).semesters.create!(name: "最早学期", seq: 1)
    earliest_klass = SemesterKlass.create!(
      semester: earliest_semester, campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 9, times: 16
    )
    KlassStudent.create!(semester_klass: earliest_klass, student: return_student, status: "in")

    get admin_semester_klasses_path

    assert_response :success
    card = "a[href='#{admin_semester_klass_path(sk)}']"
    assert_select card, text: /纯新\s*1\s*人/
    # 数学班：拓科生上学期也在数学班，归类为老生，不计入本班拓科
    assert_select card, text: /拓科\s*0\s*人/
    assert_select card, text: /回流\s*1\s*人/
    assert_select card, text: /老生\s*2\s*人/
    # 英语班：上学期读数学、本学期新报英语，本班科目属于新报 → 拓科
    eng_card = "a[href='#{admin_semester_klass_path(eng_klass)}']"
    assert_select eng_card, text: /拓科\s*1\s*人/
    assert_select eng_card, text: /老生\s*0\s*人/
    # 汇总卡按学员去重，拓科按班级科目判定
    assert_select "div[data-filter-summary='expand']", text: /1\s*人.*25\.00%/m
  end

  test "attendance table student column shows new expand return and old tags" do
    sk = semester_klasses(:sk_math_2)
    new_student = students(:student_7_2)
    expand_student = students(:student_7_3)
    return_student = students(:student_7_4)
    enrollments = [ new_student, expand_student, return_student ].to_h do |student|
      [ student, KlassStudent.create!(semester_klass: sk, student: student, status: "in") ]
    end

    # 拓科：上学期读数学，本学期新增英语
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_1), student: expand_student, status: "in")
    eng_klass = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:eng), teacher: teachers(:eng_teacher_1),
      genre: "TG", seq: 9, times: 16
    )
    KlassStudent.create!(semester_klass: eng_klass, student: expand_student, status: "in")
    eng_enrollment = KlassStudent.find_by!(semester_klass: eng_klass, student: expand_student)

    # 回流：更早学期读过、上学期缺席、本学期回归
    semesters(:semester_next).update_column(:seq, 4)
    semesters(:semester_current).update_column(:seq, 3)
    semesters(:semester_previous).update_column(:seq, 2)
    earliest_semester = campuses(:campuse_1).semesters.create!(name: "最早学期", seq: 1)
    earliest_klass = SemesterKlass.create!(
      semester: earliest_semester, campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 9, times: 16
    )
    KlassStudent.create!(semester_klass: earliest_klass, student: return_student, status: "in")

    get admin_semester_klass_path(sk)

    assert_response :success
    row_tags = ->(ks) { css_select("tr#klass_student_#{ks.id} span.badge").map(&:text) }

    tags = row_tags.call(klass_students(:ks_2))
    assert_includes tags, "老生"
    assert_not_includes tags, "纯新"
    ks = klass_students(:ks_2)
    assert_select "tr#klass_student_#{ks.id} [data-student-tag-group='category'] span.badge.badge-soft.badge-xs", text: "老生"
    assert_select "tr#klass_student_#{ks.id} [data-student-tag-group='reservation'] span.badge.badge-outline.badge-xs[aria-label='未预留']"

    tags = row_tags.call(enrollments.fetch(new_student))
    assert_includes tags, "纯新"
    assert_not_includes tags, "老生"

    tags = row_tags.call(enrollments.fetch(expand_student))
    # 数学班：上学期也读数学 → 只显示老生，不再同时显示拓科
    assert_includes tags, "老生"
    assert_not_includes tags, "拓科"
    assert_not_includes tags, "纯新"

    tags = row_tags.call(enrollments.fetch(return_student))
    assert_includes tags, "回流"
    assert_not_includes tags, "老生"

    # 英语班：本班科目是这学期新报的 → 只显示拓科
    get admin_semester_klass_path(eng_klass)
    assert_response :success
    tags = row_tags.call(eng_enrollment)
    assert_includes tags, "拓科"
    assert_not_includes tags, "老生"
  end

  test "index summary cards aggregate the filtered classes" do
    sk = semester_klasses(:sk_math_2)
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_8), genre: "JY", source_semester: sk.semester, source_semester_klass: sk
    )
    KlassStudent.create!(semester_klass: sk, student: students(:student_7_2), status: "in")
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_3), student: students(:student_7_3), status: "in")

    get admin_semester_klasses_path(q: { students_name_cont: "7_学生2" })

    assert_response :success
    # 只汇总筛选后的班级：在班 2 人，预留 1 人，纯新 1 人
    assert_select "div[data-filter-summary='reserved']", text: /1\s*人.*50\.00%/m
    assert_select "div[data-filter-summary='paid']", text: /0\s*人.*0\.00%/m
    assert_select "div[data-filter-summary='new']", text: /1\s*人.*50\.00%/m
    assert_select "div[data-filter-summary='expand']", text: /0\s*人.*0\.00%/m
    assert_select "div[data-filter-summary='return']", text: /0\s*人.*0\.00%/m
  end

  test "update_reserve_setting updates the campus threshold" do
    patch update_reserve_setting_admin_semester_klasses_path, params: { reserve_min_attendances: 6 }

    assert_redirected_to admin_statistics_reports_path(tab: "class", semester_id: semesters(:semester_current).id)
    assert_equal 6, campuses(:campuse_1).reload.reserve_min_attendances
    assert_match "6 次", flash[:notice]
  end

  test "update_reserve_setting returns to the tab it was opened from" do
    patch update_reserve_setting_admin_semester_klasses_path,
      params: { reserve_min_attendances: 5, tab: "overview", semester_id: semesters(:semester_current).id }

    assert_redirected_to admin_statistics_reports_path(tab: "overview", semester_id: semesters(:semester_current).id)
    assert_equal 5, campuses(:campuse_1).reload.reserve_min_attendances
  end

  test "update_reserve_setting returns to the sub-section it was opened from" do
    patch update_reserve_setting_admin_semester_klasses_path,
      params: { reserve_min_attendances: 5, tab: "overview", section: "detail", semester_id: semesters(:semester_current).id }

    assert_redirected_to admin_statistics_reports_path(
      tab: "overview", section: "detail", semester_id: semesters(:semester_current).id
    )
    assert_equal 5, campuses(:campuse_1).reload.reserve_min_attendances
  end

  test "update_reserve_setting ignores an invalid sub-section" do
    patch update_reserve_setting_admin_semester_klasses_path,
      params: { reserve_min_attendances: 5, tab: "overview", section: "bogus", semester_id: semesters(:semester_current).id }

    assert_redirected_to admin_statistics_reports_path(tab: "overview", semester_id: semesters(:semester_current).id)
  end

  test "update_reserve_setting keeps the grade filter" do
    patch update_reserve_setting_admin_semester_klasses_path,
      params: {
        reserve_min_attendances: 3,
        tab: "class",
        semester_id: semesters(:semester_current).id,
        q: { grade_id_eq: grades(:grade_7).id }
      }

    assert_redirected_to admin_statistics_reports_path(
      tab: "class",
      semester_id: semesters(:semester_current).id,
      q: { grade_id_eq: grades(:grade_7).id }
    )
  end

  test "update_reserve_setting rejects a negative value" do
    patch update_reserve_setting_admin_semester_klasses_path, params: { reserve_min_attendances: -1 }

    assert_redirected_to admin_statistics_reports_path(tab: "class", semester_id: semesters(:semester_current).id)
    assert_equal 4, campuses(:campuse_1).reserve_min_attendances
    assert_match "不小于 0", flash[:alert]
  end

  # ---- 批量编辑表格：逐格即时保存 ----
  test "index renders the batch edit table when edit is on" do
    sk = semester_klasses(:sk_math_2) # 已有在班学员
    empty = semester_klasses(:sk_math_3)

    get admin_semester_klasses_path(edit: 1)

    assert_response :success
    assert_select "div#klass_batch_flash"
    assert_select "a", text: "卡片视图"
    assert_select "tr#klass_row_#{sk.id} form[action='#{update_field_admin_semester_klass_path(sk)}']"
    # 当前学期非空班锁定全部结构字段，排课字段仍可修改
    assert_select "tr#klass_row_#{sk.id} select[name='semester_klass[grade_id]'][disabled]", count: 1
    assert_select "tr#klass_row_#{sk.id} select[name='semester_klass[phase]'][disabled]", count: 1
    assert_select "tr#klass_row_#{sk.id} select[name='semester_klass[subject_id]'][disabled]", count: 1
    assert_select "tr#klass_row_#{sk.id} select[name='semester_klass[genre]'][disabled]", count: 1
    assert_select "tr#klass_row_#{sk.id} input[name='semester_klass[times]'][disabled]", count: 1
    assert_select "tr#klass_row_#{sk.id} select[name='semester_klass[teacher_id]']:not([disabled])", count: 1
    # 空班可完整编辑班级信息
    assert_select "tr#klass_row_#{empty.id} select[name='semester_klass[grade_id]']:not([disabled])", count: 1
    assert_select "tr#klass_row_#{empty.id} select[name='semester_klass[phase]']:not([disabled])", count: 1
    assert_select "tr#klass_row_#{empty.id} select[name='semester_klass[subject_id]']:not([disabled])", count: 1
    assert_select "tr#klass_row_#{empty.id} select[name='semester_klass[genre]']:not([disabled])", count: 1
    assert_select "tr#klass_row_#{empty.id} input[name='semester_klass[times]']:not([disabled])", count: 1
  end

  # Turbo 回显后会按当前焦点元素的 id 找回焦点：整表 id 重复时会命中第一行并把页面滚上去
  test "batch edit cells carry unique ids" do
    get admin_semester_klasses_path(edit: 1)

    ids = response.body.scan(/<tr id="klass_row_\d+".*?<\/tr>/m)
      .flat_map { |row| row.scan(/\sid="([^"]+)"/).flatten }
    assert_operator ids.size, :>, 10
    assert_equal ids.uniq, ids, "批量编辑表格的控件 id 必须整表唯一"
  end

  # 复制视图的预留率列只展示比例，不设达标门槛
  test "copy view shows reserve rate and allows copying with reservations regardless of rate" do
    sk = semester_klasses(:sk_math_2)
    # student_7_1 已由 fixture 在班，再补 3 人使预留率为 25%
    [ students(:student_7_2), students(:student_7_3), students(:student_7_4) ].each do |student|
      KlassStudent.create!(semester_klass: sk, student: student, status: "in")
    end
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_7), genre: "TG", paid: false,
      source_semester: semesters(:semester_current), source_semester_klass: sk
    )

    get admin_semester_klasses_path(edit: "copy")
    assert_response :success
    assert_select "form[action='#{preview_batch_copy_admin_semester_klasses_path}']"
    assert_select "dialog#batch_copy_modal" # 学员范围 modal
    assert_select "turbo-frame#copy_preview_frame" # drawer 预览容器
    assert_select "tr#copy_row_#{sk.id} span[title='下学期预留 1 人 / 在班 4 人']", text: "25.0%"
    assert_no_match(/达标/, css_select("tr#copy_row_#{sk.id}").to_html)
    assert_select "tr#copy_row_#{sk.id} input#copy_pick_#{sk.id}[name='source_klass_ids[]']", count: 1
    assert_select "tr#copy_row_#{sk.id} input#copy_pick_#{sk.id}[disabled]", count: 0
    assert_select "tr#copy_row_#{sk.id} input#klass-#{sk.id}-copy", count: 1
    # 行内抽屉嵌在 table-sm / text-center / whitespace-nowrap 单元格里，面板需重置为与详情页抽屉一致的排版
    assert_select "tr#copy_row_#{sk.id} .drawer-side > div.text-left.whitespace-normal.text-base", count: 1
    assert_select "tr#copy_row_#{sk.id} th a", text: sk.name
  end

  # 复制视图的复制按钮与批量勾选都不要求预留登记
  test "copy view offers copy button and checkbox without next semester reservations" do
    sk = semester_klasses(:sk_math_2)

    get admin_semester_klasses_path(edit: "copy")

    assert_response :success
    assert_select "tr#copy_row_#{sk.id} input#klass-#{sk.id}-copy", count: 1
    assert_select "tr#copy_row_#{sk.id} input#copy_pick_#{sk.id}[name='source_klass_ids[]']", count: 1
    assert_select "tr#copy_row_#{sk.id} input#copy_pick_#{sk.id}[disabled]", count: 0
  end

  # 批量复制预览：turbo-frame 响应进本页 drawer，带执行表单与所选班级回传
  test "preview_batch_copy answers the drawer frame with plan and execute form" do
    sk = semester_klasses(:sk_math_2)
    KlassStudent.create!(semester_klass: sk, student: students(:student_7_2), status: "in")
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_7), genre: "TG", paid: false,
      source_semester: semesters(:semester_current), source_semester_klass: sk
    )

    post preview_batch_copy_admin_semester_klasses_path, params: { source_klass_ids: [ sk.id ], student_scope: "all" }

    assert_response :success
    assert_select "turbo-frame#copy_preview_frame"
    assert_match "复制预览", response.body
    assert_select "form[action='#{batch_copy_admin_semester_klasses_path}']"
    assert_select "input[name='source_klass_ids[]'][value='#{sk.id}']", visible: false
    assert_select "input[name='student_scope'][value='all']", visible: false
  end

  # 未勾选班级时预览给出阻断原因，不出现执行按钮
  test "preview_batch_copy without selection shows blocking reason" do
    post preview_batch_copy_admin_semester_klasses_path, params: { source_klass_ids: [], student_scope: "all" }

    assert_response :success
    assert_select "turbo-frame#copy_preview_frame"
    assert_match "没有可执行的复制班级", response.body
    assert_select "form[action='#{batch_copy_admin_semester_klasses_path}']", count: 0
  end

  # 批量复制执行：下一学期新建班、预留标记为已进班，结果 drawer 内呈现不跳页
  test "batch_copy executes through the drawer and marks reservations" do
    sk = semester_klasses(:sk_math_2)
    reservation = Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_7), genre: "TG", paid: true,
      source_semester: semesters(:semester_current), source_semester_klass: sk
    )
    next_klass_count = SemesterKlass.where(semester_id: semesters(:semester_next).id).count

    assert_difference -> { SemesterKlass.where(semester_id: semesters(:semester_next).id).count }, 1 do
      post batch_copy_admin_semester_klasses_path, params: { source_klass_ids: [ sk.id ], student_scope: "paid" }
    end

    assert_response :success
    assert_select "turbo-frame#copy_preview_frame"
    assert_match "批量复制结果", response.body
    assert reservation.reload.generated?
    assert_equal semesters(:semester_next).id, reservation.semester_klass.semester_id
  end

  # 无预留时批量复制照常创建空班
  test "batch_copy creates an empty class without next semester reservations" do
    sk = semester_klasses(:sk_math_2)

    assert_difference -> { SemesterKlass.where(semester_id: semesters(:semester_next).id).count }, 1 do
      post batch_copy_admin_semester_klasses_path, params: { source_klass_ids: [ sk.id ], student_scope: "all" }
    end

    assert_response :success
    assert_match "批量复制结果", response.body
    copy = SemesterKlass.where(semester_id: semesters(:semester_next).id, source_semester_klass_id: sk.id).last
    refute_nil copy
    assert_empty copy.klass_students
  end

  test "copy view allows a grade director to batch copy a same-grade peer class and assigns slot owner" do
    director = create_grade_director(genres: [ "TG" ])
    peer = create_grade_director(genres: [ "JY" ])
    source = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", seq: 91, times: 2, grade_director: peer
    )
    KlassStudent.create!(semester_klass: source, student: students(:student_7_2), status: "in")
    sign_in_as director

    get admin_semester_klasses_path(edit: "copy")
    assert_response :success
    assert_select "tr#copy_row_#{source.id}", count: 0

    get admin_semester_klasses_path(edit: "copy", mine: "")
    assert_response :success
    assert_select "tr#copy_row_#{source.id} input#copy_pick_#{source.id}[name='source_klass_ids[]']", count: 1
    assert_select "tr#copy_row_#{source.id} input#copy_pick_#{source.id}[disabled]", count: 0
    assert_select "tr#copy_row_#{source.id} input#klass-#{source.id}-copy", count: 1

    assert_difference -> { SemesterKlass.where(semester_id: semesters(:semester_next).id).count }, 1 do
      post batch_copy_admin_semester_klasses_path, params: { source_klass_ids: [ source.id ], student_scope: "all" }
    end

    assert_response :success
    copy = SemesterKlass.find_by!(semester_id: semesters(:semester_next).id, source_semester_klass_id: source.id)
    assert_equal peer, copy.grade_director
  end

  # 来源班不在当前上下文（跨校区 / 跨学期 id）一律 404，不产生新班
  test "batch_copy refuses classes outside authorization without writing" do
    sk = semester_klasses(:sk_math_2)
    next_klass_count = SemesterKlass.where(semester_id: semesters(:semester_next).id).count

    assert_no_difference -> { SemesterKlass.where(semester_id: semesters(:semester_next).id).count } do
      post batch_copy_admin_semester_klasses_path, params: { source_klass_ids: [ sk.id + 9_999 ], student_scope: "all" }
    end

    assert_response :not_found # 来源班不存在（跨校区 / 跨学期 id 一律 404）
    assert_equal next_klass_count, SemesterKlass.where(semester_id: semesters(:semester_next).id).count
  end

  # 已复制到下一学期的班级：勾选框置灰、行尾换成「已复制」标记，复制抽屉入口关闭
  test "copy view blocks classes already copied to next semester" do
    sk = semester_klasses(:sk_math_2)
    copied = SemesterKlass.create!(campuse: campuses(:campuse_1), semester: semesters(:semester_next),
      grade: grades(:grade_7), subject: subjects(:math), genre: "TG", phase: sk.phase, teacher: sk.teacher,
      seq: 5, times: 16, source_semester_klass: sk)

    get admin_semester_klasses_path(edit: "copy")
    assert_response :success
    assert_select "tr#copy_row_#{sk.id} input#copy_pick_#{sk.id}[disabled][title*='已复制']", count: 1
    assert_select "tr#copy_row_#{sk.id} a[href='#{admin_semester_klass_path(copied)}']", text: "已复制"
    assert_select "tr#copy_row_#{sk.id} input#klass-#{sk.id}-copy", count: 0
  end

  # 批量复制提交里混入已复制班：自动剔除并在预览中说明，不再进入执行计划
  test "preview_batch_copy drops already copied classes with a note" do
    sk = semester_klasses(:sk_math_2)
    SemesterKlass.create!(campuse: campuses(:campuse_1), semester: semesters(:semester_next),
      grade: grades(:grade_7), subject: subjects(:math), genre: "TG", phase: sk.phase, teacher: sk.teacher,
      seq: 5, times: 16, source_semester_klass: sk)

    post preview_batch_copy_admin_semester_klasses_path, params: { source_klass_ids: [ sk.id ], student_scope: "all" }

    assert_response :success
    assert_match "已复制过的班级不再重复复制", response.body
    assert_match sk.name, response.body
    assert_select "form[action='#{batch_copy_admin_semester_klasses_path}']", count: 0
  end

  # 批量编辑视图不再包含预留率 / 复制列，结构列已恢复
  test "batch edit table only keeps editable columns" do
    get admin_semester_klasses_path(edit: 1)

    assert_response :success
    assert_select "thead th", text: "预留率", count: 0
    assert_select "thead th", text: "复制", count: 0
    assert_select "input[id^='klass-'][id$='-copy']", count: 0
    %w[年级 阶段 科目 班型 课次].each do |header|
      assert_select "thead th", text: /\A#{header}\z/, count: 1
    end
    assert_select "thead th", text: /\A班级\z/, count: 1
    assert_select "thead th", text: /\A序号\z/, count: 1
    assert_select "select[name='semester_klass[grade_id]']", minimum: 1
    assert_select "select[name='semester_klass[phase]']", minimum: 1
    assert_select "select[name='semester_klass[subject_id]']", minimum: 1
    assert_select "select[name='semester_klass[genre]']", minimum: 1
    assert_select "input[name='semester_klass[times]']", minimum: 1

    get admin_semester_klasses_path(edit: "copy")
    assert_select "thead th", text: "预留率", count: 1
  end

  test "update_field saves one column and answers with a turbo stream" do
    sk = semester_klasses(:sk_math_3)

    patch update_field_admin_semester_klass_path(sk), params: { field: "day_type", semester_klass: { day_type: "sunday" } }

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream[action='replace'][target='klass_row_#{sk.id}']"
    # 回显行的控件 id 与提交前一致，焦点才会落回同一格
    assert_select "turbo-stream[action='replace'] select#klass_#{sk.id}_day_type"
    assert_equal "sunday", sk.reload.day_type
  end

  test "update_field saves structural fields on an empty current class" do
    sk = semester_klasses(:sk_math_3)

    patch update_field_admin_semester_klass_path(sk), params: { field: "grade_id", semester_klass: { grade_id: grades(:grade_8).id } }
    assert_response :success
    assert_equal grades(:grade_8).id, sk.reload.grade_id

    patch update_field_admin_semester_klass_path(sk), params: { field: "phase", semester_klass: { phase: 2 } }
    assert_response :success
    assert_equal 2, sk.reload.phase

    patch update_field_admin_semester_klass_path(sk), params: { field: "genre", semester_klass: { genre: "JY" } }
    assert_response :success
    assert_equal "JY", sk.reload.genre

    patch update_field_admin_semester_klass_path(sk), params: { field: "times", semester_klass: { times: 20 } }
    assert_response :success
    assert_equal 20, sk.reload.times

    patch update_field_admin_semester_klass_path(sk), params: { field: "teacher_id", semester_klass: { teacher_id: "" } }
    assert_response :success
    assert_nil sk.reload.teacher_id

    patch update_field_admin_semester_klass_path(sk), params: { field: "subject_id", semester_klass: { subject_id: subjects(:eng).id } }
    assert_response :success
    assert_equal subjects(:eng).id, sk.reload.subject_id
  end

  test "update_field changing subject clears an incompatible teacher on an empty class" do
    sk = semester_klasses(:sk_math_3)

    patch update_field_admin_semester_klass_path(sk), params: { field: "subject_id", semester_klass: { subject_id: subjects(:eng).id } }

    assert_response :success
    assert_match "已更新", response.body
    sk.reload
    assert_equal subjects(:eng).id, sk.subject_id
    assert_nil sk.teacher_id
  end

  test "update_field keeps structural locks on a non-empty current class" do
    sk = semester_klasses(:sk_math_2)
    original = sk.attributes.slice("grade_id", "phase", "subject_id", "genre", "times")

    {
      "grade_id" => { grade_id: grades(:grade_8).id },
      "phase" => { phase: 2 },
      "subject_id" => { subject_id: subjects(:eng).id },
      "genre" => { genre: "JY" },
      "times" => { times: 20 }
    }.each do |field, attrs|
      patch update_field_admin_semester_klass_path(sk), params: { field: field, semester_klass: attrs }
      assert_response :success
      assert_match "班级已有学员，仅支持调整排课字段", response.body
    end

    assert_equal original, sk.reload.attributes.slice("grade_id", "phase", "subject_id", "genre", "times")
  end

  test "update_field saves structural fields on an empty preparing class" do
    sk = semester_klasses(:sk_math_n2)

    patch update_field_admin_semester_klass_path(sk), params: { field: "grade_id", semester_klass: { grade_id: grades(:grade_8).id } }
    assert_response :success
    assert_equal grades(:grade_8).id, sk.reload.grade_id

    patch update_field_admin_semester_klass_path(sk), params: { field: "phase", semester_klass: { phase: 2 } }
    assert_response :success
    assert_equal 2, sk.reload.phase

    patch update_field_admin_semester_klass_path(sk), params: { field: "genre", semester_klass: { genre: "JY" } }
    assert_response :success
    assert_equal "JY", sk.reload.genre

    patch update_field_admin_semester_klass_path(sk), params: { field: "times", semester_klass: { times: 20 } }
    assert_response :success
    assert_equal 20, sk.reload.times

    patch update_field_admin_semester_klass_path(sk), params: { field: "teacher_id", semester_klass: { teacher_id: "" } }
    assert_response :success
    assert_nil sk.reload.teacher_id

    patch update_field_admin_semester_klass_path(sk), params: { field: "subject_id", semester_klass: { subject_id: subjects(:eng).id } }
    assert_response :success
    assert_equal subjects(:eng).id, sk.reload.subject_id
  end

  test "update_field refuses structural fields on a preparing class with students" do
    sk = semester_klasses(:sk_math_n2)
    KlassStudent.create!(semester_klass: sk, student: students(:student_7_2), status: "in")
    original = sk.attributes.slice("grade_id", "phase", "subject_id", "genre", "times")

    [ [ "grade_id", { grade_id: grades(:grade_8).id } ],
      [ "phase", { phase: 2 } ],
      [ "subject_id", { subject_id: subjects(:eng).id } ],
      [ "genre", { genre: "JY" } ],
      [ "times", { times: 20 } ] ].each do |field, attrs|
      patch update_field_admin_semester_klass_path(sk), params: { field: field, semester_klass: attrs }
      assert_response :success
      assert_match "下学期班级当前仅支持排课与名单准备", response.body
    end

    assert_equal original, sk.reload.attributes.slice("grade_id", "phase", "subject_id", "genre", "times")
  end

  test "update_field rejects structural changes that break the current teacher's coverage" do
    sk = semester_klasses(:sk_math_3)
    sk.update!(teacher: teachers(:teacher_7_tg))

    patch update_field_admin_semester_klass_path(sk), params: { field: "grade_id", semester_klass: { grade_id: grades(:grade_8).id } }
    assert_match "该教师没有该年级 / 班型的带课权限", response.body
    assert_equal grades(:grade_7).id, sk.reload.grade_id

    patch update_field_admin_semester_klass_path(sk), params: { field: "genre", semester_klass: { genre: "JY" } }
    assert_match "该教师没有该年级 / 班型的带课权限", response.body
    assert_equal "TG", sk.reload.genre
  end

  test "update_field reassigns owner when grade or genre moves to another director's grant" do
    director_tg = create_grade_director(genres: [ "TG" ])
    director_jy = create_grade_director(genres: [ "JY" ])
    sk = semester_klasses(:sk_math_3)
    sk.update!(grade_director: director_tg)

    patch update_field_admin_semester_klass_path(sk), params: { field: "genre", semester_klass: { genre: "JY" } }

    assert_response :success
    assert_equal director_jy, sk.reload.grade_director
  end

  # 教师限定本科目：换教师不再联动科目，跨科目提交被拒绝
  test "update_field rejects a teacher of another subject" do
    sk = semester_klasses(:sk_math_3)

    patch update_field_admin_semester_klass_path(sk),
      params: { field: "teacher_id", semester_klass: { teacher_id: teachers(:eng_teacher_1).id } }

    assert_match "该教师不带本科目", response.body
    assert_equal teachers(:math_teacher_1).id, sk.reload.teacher_id
  end

  test "batch edit scopes teacher options to the row" do
    sk = semester_klasses(:sk_math_3) # 七年级 · 数学 · 提高班
    jy_only = Teacher.create!(name: "贾", campuse: campuses(:campuse_1), subject: subjects(:math),
      grade_ids: [], genre_ids: [ "JY" ])
    sk_math_2 = semester_klasses(:sk_math_2)
    sk_math_2.update!(teacher: jy_only) # 存量不匹配：教师不覆盖 TG 班型

    get admin_semester_klasses_path(edit: 1)

    assert_response :success
    assert_select "tr#klass_row_#{sk.id} select[name='semester_klass[genre]']:not([disabled])", count: 1
    assert_select "tr#klass_row_#{sk.id} select#klass_#{sk.id}_teacher_id option[value='']", text: "未指定", count: 1
    # sk_math_3 行：科目+年级+班型都匹配的教师出现，跨科目 / 班型不符的教师不出现
    assert_select "tr#klass_row_#{sk.id} select#klass_#{sk.id}_teacher_id option[value='#{teachers(:teacher_7_tg).id}']", count: 1
    assert_select "tr#klass_row_#{sk.id} select#klass_#{sk.id}_teacher_id option[value='#{teachers(:eng_teacher_1).id}']", count: 0
    assert_select "tr#klass_row_#{sk.id} select#klass_#{sk.id}_teacher_id option[value='#{jy_only.id}']", count: 0
    # 存量不匹配的当前教师仍保留，避免下拉丢值
    assert_select "tr#klass_row_#{sk_math_2.id} select#klass_#{sk_math_2.id}_teacher_id option[value='#{jy_only.id}'][selected]", count: 1
  end

  test "update_field rejects a teacher without grade or genre coverage" do
    sk = semester_klasses(:sk_math_3)
    sk.update!(genre: "JY")

    patch update_field_admin_semester_klass_path(sk), params: { field: "teacher_id", semester_klass: { teacher_id: teachers(:teacher_7_tg).id } }

    assert_match "该教师没有该年级 / 班型的带课权限", response.body
    assert_equal teachers(:math_teacher_1).id, sk.reload.teacher_id
  end

  test "update_field rolls back a conflicting seq with an error flash" do
    sk = semester_klasses(:sk_math_3)

    patch update_field_admin_semester_klass_path(sk), params: { field: "seq", semester_klass: { seq: 2 } }

    assert_match "班级更新失败", response.body
    assert_equal 3, sk.reload.seq
  end

  # 下学期（准备中）批量编辑放行排课字段；历史学期仍拒绝
  test "update_field saves scheduling fields on a preparing semester class" do
    sk = semester_klasses(:sk_math_n2)

    patch update_field_admin_semester_klass_path(sk), params: { field: "seq", semester_klass: { seq: 9 } }

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_equal 9, sk.reload.seq
  end

  test "update_field refuses classes in a historical semester" do
    sk = semester_klasses(:sk_math_1)

    patch update_field_admin_semester_klass_path(sk), params: { field: "seq", semester_klass: { seq: 9 } }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已锁定只读", flash[:alert]
    assert_equal 1, sk.reload.seq
  end

  # 下学期已有学员的班只放排课字段：年级 / 科目 / 班型 / 阶段 / 课次数结构改动被拒
  test "update preparing class with students refuses structural field changes" do
    sk = semester_klasses(:sk_math_n2)
    KlassStudent.create!(semester_klass: sk, student: students(:student_7_2), status: "in")
    original = sk.attributes.slice("genre", "subject_id", "grade_id", "phase", "times")

    put admin_semester_klass_path(sk), params: { semester_klass: { genre: "JY" } }
    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "下学期班级当前仅支持排课与名单准备", flash[:alert]

    put admin_semester_klass_path(sk), params: { semester_klass: { times: 20 } }
    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "下学期班级当前仅支持排课与名单准备", flash[:alert]

    assert_equal original, sk.reload.attributes.slice("genre", "subject_id", "grade_id", "phase", "times")
  end

  # 下学期空班尚无学员时开放完整班级信息编辑
  test "update empty preparing class allows structural field changes" do
    sk = semester_klasses(:sk_math_n2)

    put admin_semester_klass_path(sk), params: {
      semester_klass: {
        teacher_id: "", subject_id: subjects(:eng).id, genre: "JY",
        grade_id: grades(:grade_8).id, phase: 2, times: 20
      }
    }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal "班级更新成功", flash[:notice]
    sk.reload
    assert_equal subjects(:eng).id, sk.subject_id
    assert_nil sk.teacher_id
    assert_equal "JY", sk.genre
    assert_equal grades(:grade_8).id, sk.grade_id
    assert_equal 2, sk.phase
    assert_equal 20, sk.times
  end

  test "update empty class changing subject clears an incompatible teacher" do
    [ semester_klasses(:sk_math_3), semester_klasses(:sk_math_n2) ].each do |sk|
      put admin_semester_klass_path(sk), params: {
        semester_klass: { teacher_id: sk.teacher_id, subject_id: subjects(:eng).id }
      }

      assert_redirected_to admin_semester_klass_path(sk)
      assert_equal "班级更新成功", flash[:notice]
      sk.reload
      assert_equal subjects(:eng).id, sk.subject_id
      assert_nil sk.teacher_id
    end
  end

  test "update preparing class allows scheduling field changes" do
    sk = semester_klasses(:sk_math_n2)

    put admin_semester_klass_path(sk), params: {
      semester_klass: { teacher_id: sk.teacher_id, classroom_id: classrooms(:one).id, seq: sk.seq }
    }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal classrooms(:one).id, sk.reload.classroom_id
  end

  test "update_field ignores unknown fields" do
    patch update_field_admin_semester_klass_path(semester_klasses(:sk_math_3)),
      params: { field: "name", semester_klass: { name: "x" } }

    assert_response :bad_request
  end

  # 冲突照常保存，但红色 flash 报明细、回显行冲突格标红
  test "update_field saves a teacher conflict and answers with an error flash" do
    sk2 = semester_klasses(:sk_math_2) # teacher math_teacher_1
    sk3 = semester_klasses(:sk_math_3)
    sk3.update!(teacher: teachers(:math_teacher_2), time_slot: time_slots(:one), classroom: classrooms(:two))
    sk2.update!(time_slot: time_slots(:one), classroom: classrooms(:one))

    patch update_field_admin_semester_klass_path(sk3),
      params: { field: "teacher_id", semester_klass: { teacher_id: teachers(:math_teacher_1).id } }

    assert_response :success
    assert_equal teachers(:math_teacher_1).id, sk3.reload.teacher_id # 保存不被拦截
    assert_match "教师冲突", response.body
    assert_select "div.alert-error", text: /#{sk2.name}/
    assert_select "tr#klass_row_#{sk3.id} select[name='semester_klass[teacher_id]'][data-conflict='teacher'].select-error"
    assert_select "tr#klass_row_#{sk3.id} select[name='semester_klass[classroom_id]'][data-conflict]", count: 0
  end

  test "update_field saves a classroom conflict triggered by the time slot cell" do
    sk2 = semester_klasses(:sk_math_2)
    sk3 = semester_klasses(:sk_math_3)
    # sk2 / sk3 共用教室二但时段本来错开；sk3 教师不同，改时段后只撞教室
    sk3.update!(teacher: teachers(:math_teacher_2), time_slot: time_slots(:two), classroom: classrooms(:two))
    sk2.update!(time_slot: time_slots(:one), classroom: classrooms(:two))

    patch update_field_admin_semester_klass_path(sk3),
      params: { field: "time_slot_id", semester_klass: { time_slot_id: time_slots(:one).id } }

    assert_response :success
    assert_equal time_slots(:one).id, sk3.reload.time_slot_id
    assert_match "教室冲突", response.body
    assert_select "tr#klass_row_#{sk3.id} select[name='semester_klass[classroom_id]'][data-conflict='classroom'].select-error"
  end

  test "update_field keeps the success notice when no conflict is created" do
    sk = semester_klasses(:sk_math_3)

    patch update_field_admin_semester_klass_path(sk),
      params: { field: "classroom_id", semester_klass: { classroom_id: classrooms(:one).id } }

    assert_response :success
    assert_match "已更新", response.body
    assert_select "div.alert-error", count: 0
    assert_select "select[data-conflict]", count: 0
  end

  test "batch edit table marks existing conflicts red" do
    sk2 = semester_klasses(:sk_math_2)
    sk3 = semester_klasses(:sk_math_3)
    sk2.update!(time_slot: time_slots(:one), classroom: classrooms(:one))
    sk3.update!(time_slot: time_slots(:one), classroom: classrooms(:one)) # 同教师(1) 同教室 同时段

    get admin_semester_klasses_path(edit: 1)

    assert_response :success
    assert_select "tr#klass_row_#{sk3.id} select[name='semester_klass[teacher_id]'][data-conflict='teacher']", count: 1
    assert_select "tr#klass_row_#{sk3.id} select[name='semester_klass[classroom_id]'][data-conflict='classroom']", count: 1
    assert_select "tr#klass_row_#{sk3.id} th span.badge-error", text: /冲突/
    # 无冲突班级不受标记（sk_eng_c1 教师 3 无撞班）
    assert_select "tr#klass_row_#{semester_klasses(:sk_eng_c1).id} select[data-conflict]", count: 0
  end

  test "batch edit table marks conflicting students as n/m in the active column" do
    sk2 = semester_klasses(:sk_math_2) # 已有在班学员 student_7_1
    sk3 = semester_klasses(:sk_math_3)
    sk2.update!(time_slot: time_slots(:one), day_type: "saturday")
    sk3.update!(teacher: teachers(:math_teacher_2), time_slot: time_slots(:one), day_type: "saturday")
    KlassStudent.create!(semester_klass: sk2, student: students(:student_7_2), status: "in")
    KlassStudent.create!(semester_klass: sk3, student: students(:student_7_1), status: "in")

    get admin_semester_klasses_path(edit: 1)

    assert_response :success
    assert_select "tr#klass_row_#{sk2.id} td a[data-student-conflict='1'][href='#{admin_semester_klass_path(sk2)}']", text: "1/2", count: 1
    assert_select "tr#klass_row_#{sk3.id} td a[data-student-conflict='1'][href='#{admin_semester_klass_path(sk3)}']", text: "1/1", count: 1
    assert_select "tr#klass_row_#{semester_klasses(:sk_eng_c1).id} [data-student-conflict]", count: 0
  end

  test "show marks conflicting students with a badge and summary" do
    sk2 = semester_klasses(:sk_math_2) # 已有在班学员 student_7_1
    sk3 = semester_klasses(:sk_math_3)
    sk2.update!(time_slot: time_slots(:one), day_type: "saturday")
    sk3.update!(teacher: teachers(:math_teacher_2), time_slot: time_slots(:one), day_type: "saturday")
    clean_ks = KlassStudent.create!(semester_klass: sk2, student: students(:student_7_2), status: "in")
    conflict_ks = klass_students(:ks_2)
    KlassStudent.create!(semester_klass: sk3, student: students(:student_7_1), status: "in")

    get admin_semester_klass_path(sk2)

    assert_response :success
    assert_select "span[data-student-conflict-summary='1']", text: /冲突学员 1 人/
    assert_select "tr#klass_student_#{conflict_ks.id} [data-student-tag-group='status'] span.badge.badge-outline.badge-xs[data-student-conflict='#{sk3.name}']", text: "冲突"
    assert_select "tr#klass_student_#{clean_ks.id} [data-student-conflict]", count: 0
  end

  test "update_field row echoes the conflicting student count after a time slot change" do
    sk2 = semester_klasses(:sk_math_2)
    sk3 = semester_klasses(:sk_math_3)
    sk2.update!(time_slot: time_slots(:one), day_type: "saturday")
    sk3.update!(teacher: teachers(:math_teacher_2), time_slot: time_slots(:one), day_type: "saturday")
    KlassStudent.create!(semester_klass: sk2, student: students(:student_7_2), status: "in")
    KlassStudent.create!(semester_klass: sk3, student: students(:student_7_1), status: "in")

    patch update_field_admin_semester_klass_path(sk3),
      params: { field: "time_slot_id", semester_klass: { time_slot_id: time_slots(:two).id } }
    assert_select "tr#klass_row_#{sk3.id} [data-student-conflict]", count: 0
    assert_select "tr#klass_row_#{sk3.id} td:last-child", text: "1"

    patch update_field_admin_semester_klass_path(sk3),
      params: { field: "time_slot_id", semester_klass: { time_slot_id: time_slots(:one).id } }
    assert_select "tr#klass_row_#{sk3.id} td a[data-student-conflict='1'][href='#{admin_semester_klass_path(sk3)}']", text: "1/1"
  end

  # ---- 同年级共享：默认只看归属自己，取消后可操作同年级全部班级 ----
  test "batch edit lists only the director's own classes under the default mine filter" do
    director = create_grade_director
    own = semester_klasses(:sk_math_3)
    other = semester_klasses(:sk_math_2)
    own.update!(grade_director: director)

    sign_in_as director
    get admin_semester_klasses_path(edit: 1)

    assert_response :success
    assert_select "tr#klass_row_#{own.id}", count: 1
    assert_select "tr#klass_row_#{other.id}", count: 0
  end

  test "batch edit follows the filter and allows editing other directors' same-grade classes" do
    director = create_grade_director
    own = semester_klasses(:sk_math_3)
    other = semester_klasses(:sk_math_2)
    own.update!(grade_director: director)
    other.update!(grade_director: create_grade_director(genres: [ "JY" ]))

    sign_in_as director
    get admin_semester_klasses_path(edit: 1, mine: "")

    assert_response :success
    assert_select "tr#klass_row_#{own.id}", count: 1
    assert_select "tr#klass_row_#{other.id}", count: 1
    assert_select "tr#klass_row_#{other.id} select[name='semester_klass[teacher_id]']:not([disabled])", count: 1
    assert_select "tr#klass_row_#{other.id} input[name='semester_klass[seq]']:not([disabled])", count: 1
    assert_select "tr#klass_row_#{own.id} select[name='semester_klass[teacher_id]']:not([disabled])", count: 1
  end

  test "update_field allows editing a same-grade class owned by another director" do
    director = create_grade_director
    peer = create_grade_director(genres: [ "JY" ])
    sk = semester_klasses(:sk_math_3)
    sk.update!(grade_director: peer)
    sign_in_as director

    patch update_field_admin_semester_klass_path(sk), params: { field: "seq", semester_klass: { seq: 9 } }

    assert_response :success
    assert_match "已更新：", response.body
    assert_equal 9, sk.reload.seq
    assert_equal peer, sk.grade_director
  end

  test "batch edit limits grade options to grants but offers all genres" do
    director = create_grade_director(genres: [ "TG" ])
    sk = semester_klasses(:sk_math_3)
    sk.update!(grade_director: director)
    sign_in_as director

    get admin_semester_klasses_path(edit: 1)

    assert_response :success
    assert_select "tr#klass_row_#{sk.id} select[name='semester_klass[grade_id]'] option[value='#{grades(:grade_7).id}']", count: 1
    assert_select "tr#klass_row_#{sk.id} select[name='semester_klass[grade_id]'] option[value='#{grades(:grade_8).id}']", count: 0
    SemesterKlass::GENRE_MAP.each_value do |code|
      assert_select "tr#klass_row_#{sk.id} select[name='semester_klass[genre]'] option[value='#{code}']", count: 1
    end
  end

  test "update_field rejects grade changes outside grants but allows cross-genre changes" do
    director = create_grade_director(genres: [ "TG" ])
    sk = semester_klasses(:sk_math_3)
    sk.update!(grade_director: director)
    sign_in_as director

    patch update_field_admin_semester_klass_path(sk), params: { field: "grade_id", semester_klass: { grade_id: grades(:grade_8).id } }
    assert_match "无权操作该年级的班级", response.body
    assert_equal grades(:grade_7).id, sk.reload.grade_id

    patch update_field_admin_semester_klass_path(sk), params: { field: "genre", semester_klass: { genre: "JY" } }
    assert_response :success
    assert_equal "JY", sk.reload.genre
    assert_nil sk.grade_director
  end

  test "update allows editing a same-grade class owned by another director" do
    director = create_grade_director
    peer = create_grade_director(genres: [ "JY" ])
    sk = semester_klasses(:sk_math_3)
    sk.update!(grade_director: peer)
    sign_in_as director

    patch admin_semester_klass_path(sk), params: { semester_klass: { teacher_id: teachers(:math_teacher_2).id } }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "班级更新成功", flash[:notice]
    assert_equal teachers(:math_teacher_2).id, sk.reload.teacher_id
    assert_equal peer, sk.grade_director
  end

  test "edit drawer allows a same-grade class owned by another director" do
    director = create_grade_director
    peer = create_grade_director(genres: [ "JY" ])
    sk = semester_klasses(:sk_math_3)
    sk.update!(grade_director: peer)
    sign_in_as director

    get drawer_admin_semester_klasses_path(kind: "edit", id: sk.id)

    assert_response :success
    assert_select "form[action='#{admin_semester_klass_path(sk)}']"
  end

  test "show queries do not scale with students and courses" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    sk.klass_students.each { |klass_student| course.attendances.create!(klass_student: klass_student, status: "normal") }

    baseline = count_queries { get admin_semester_klass_path(sk) }
    assert_response :success

    [ students(:student_7_2), students(:student_7_3) ].each do |student|
      KlassStudent.create!(semester_klass: sk, student: student, status: "in")
    end

    3.times do |index|
      extra_course = sk.courses.create!(seq: index + 17, start_date: Date.current)
      sk.klass_students.reload.each do |klass_student|
        extra_course.attendances.create!(klass_student: klass_student, status: "normal")
      end
    end

    expanded = count_queries { get admin_semester_klass_path(sk) }
    assert_response :success
    assert_operator expanded - baseline, :<=, 4, "新增学员或课次不应带来按行查询"
  end

  test "show queries do not scale with next semester classes" do
    sk = semester_klasses(:sk_math_2)

    baseline = count_queries { get admin_semester_klass_path(sk) }
    assert_response :success

    [ 4, 5, 6, 7 ].each do |seq|
      SemesterKlass.create!(
        campuse: sk.campuse, semester: semesters(:semester_next), grade: sk.grade,
        subject: sk.subject, teacher: sk.teacher, genre: "TG", seq:, times: 2
      )
    end

    expanded = count_queries { get admin_semester_klass_path(sk) }
    assert_response :success
    assert_operator expanded - baseline, :<=, 4, "下学期班级数量不应带来按班级查询"
  end

  test "show queries do not scale with reservations from other source classes" do
    sk = semester_klasses(:sk_math_2)
    enrolled_students = (2..6).map { |index| students(:"student_7_#{index}") }
    enrolled_students.each { |student| KlassStudent.create!(semester_klass: sk, student:, status: "in") }
    reservation_attrs = {
      semester: semesters(:semester_next), subject: sk.subject, grade: grades(:grade_8),
      genre: "JY", source_semester: semesters(:semester_current), source_semester_klass: semester_klasses(:sk_math_1)
    }
    # 先放一条，让预加载查询在基线里就存在，只比较「新增预留行数」带来的查询
    Reservation.create!(student: enrolled_students.first, **reservation_attrs)

    baseline = count_queries { get admin_semester_klass_path(sk) }
    assert_response :success

    enrolled_students.drop(1).each do |student|
      Reservation.create!(student:, **reservation_attrs)
    end

    expanded = count_queries { get admin_semester_klass_path(sk) }
    assert_response :success
    assert_operator expanded - baseline, :<=, 4, "预留数量不应带来按行查询"
  end

  test "index queries do not scale with grade director grants" do
    baseline = count_queries { get admin_semester_klasses_path }
    assert_response :success

    [
      [ grades(:grade_7), "TG" ], [ grades(:grade_8), "JY" ], [ grades(:grade_9), "XZ" ],
      [ grades(:grade_7), "XQ" ], [ grades(:grade_8), "CC" ], [ grades(:grade_9), "TG" ]
    ].each do |grade, genre|
      user = User.create!(name: "主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), school: schools(:school_1), role: "grade_director",
        grade_ids: [ grade.id ], genre_ids: [ genre ]
      )
    end

    expanded = count_queries { get admin_semester_klasses_path }
    assert_response :success
    assert_operator expanded - baseline, :<=, 4, "年级主任数量不应带来按授权查询"
  end

  test "show renders the attendance status actions in a single row" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    course.attendances.create!(klass_student: klass_students(:ks_2), status: "normal")

    get admin_semester_klass_path(sk)

    assert_response :success
    # 格子只渲染状态徽标，操作卡整表共用一张、点击时才加载
    assert_select "[data-attendance-card-target='card']", count: 1
    assert_select "[data-attendance-card-target='card'] form", count: 0
    assert_select "button[data-attendance-card-target='trigger'][data-card-url]", minimum: 1
    assert_select ".join .join-item[data-attendance-select-target='removeButton']", text: "移出"
    assert_select ".join .join-item[data-attendance-select-target='transferButton']", text: "转出"
    assert_select ".join .join-item[data-attendance-select-target='quitButton']", text: "退课"
    assert_select "#transfer-modal"
    assert_select "input[type='radio'][name='target_semester_klass_id'][value='#{semester_klasses(:sk_math_3).id}']"
    assert_select "[data-controller~='attendance-search'] input[data-attendance-search-target='input'][placeholder='搜索学员姓名']"
    assert_select "tr[data-attendance-search-target='row'][data-search-text*='#{students(:student_7_1).name}']"
    assert_select "select#through_seq"
    assert_select "input[type='submit'][value='批量开课']"

    card = attendance_card(sk, course, klass_students(:ks_2))
    # 缺课 / 事假 / 病假 三项排在同一行；退课 / 转出已移到工具栏 btn-group
    assert_equal 1, card.css(".grid.grid-cols-3").size
    assert_equal 0, card.css(".grid.grid-cols-2").size
    assert_includes card.text, "正常"
    assert_includes card.text, "缺课"
    assert_includes card.text, "事假"
    assert_includes card.text, "病假"
    assert_not_includes card.text, "退课"
    assert_not_includes card.text, "转出"
  end

  test "quit modal defaults to the last started course" do
    sk = semester_klasses(:sk_math_3)
    courses = sk.courses.order(:seq).first(2)
    courses.each { |course| course.update!(start_date: Date.current) }

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "#quit-modal select[name='course_id'] option", count: 2
    assert_select "#quit-modal select[name='course_id'] option[selected][value='#{courses.last.id}']",
      text: "第 #{courses.last.seq} 课"
  end

  test "transfer modal defaults to the last started course" do
    sk = semester_klasses(:sk_math_2)
    courses = sk.courses.order(:seq).first(2)
    courses.each { |course| course.update!(start_date: Date.current) }

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "#transfer-modal select[name='course_id'] option", count: 2
    assert_select "#transfer-modal select[name='course_id'] option[selected][value='#{courses.last.id}']",
      text: "第 #{courses.last.seq} 课"
  end

  test "show renders attendance content without a wrapping frame" do
    sk = semester_klasses(:sk_math_2)

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "turbo-frame#klass_detail", count: 0
    # #flash 是考勤流式替换的落点，页面本身不重复渲染提示（布局已有一份）
    assert_select "#flash"
    assert_select "table"
    assert_select "tr#klass_student_#{klass_students(:ks_2).id}[data-attendance-search-target='row']"
    # 切班 / 批量开课 / 改课次日期都走整页导航，不需要 _top 绕行
    assert_select "a[data-turbo-frame='_top']", count: 0
    assert_select "form[action='#{start_through_admin_semester_klass_courses_path(sk)}']"
  end

  test "show toggles between attendance and score views" do
    sk = semester_klasses(:sk_math_2)
    scores_path = admin_semester_klass_path(sk, view: "scores")

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "a[href='#{admin_semester_klass_path(sk)}'][aria-current='page']", text: "考勤表"
    assert_select "a[href='#{scores_path}']", text: "成绩表"
    assert_select "[data-attendance-card-target='card']", count: 1

    get scores_path

    assert_response :success
    assert_select "a[href='#{scores_path}'][aria-current='page']", text: "成绩表"
    assert_select "a[href='#{admin_semester_klass_path(sk)}']:not([aria-current])", text: "考勤表"
    assert_select "[data-controller~='attendance-select']", count: 0
    assert_select "[data-controller~='attendance-card']", count: 0
    assert_select "[data-controller~='transfer-drawer']", count: 0
    assert_select "[data-attendance-card-target='card']", count: 0
    assert_select "#transfer-modal", count: 0
    assert_select "#quit-modal", count: 0
    assert_select "button[data-attendance-select-target]", count: 0
    assert_select "input[type='checkbox'][data-attendance-select-target='selectAll']", count: 0
    assert_select "input[type='submit'][value='批量开课']", count: 0
    assert_select "[data-controller~='attendance-search'] input[data-attendance-search-target='input']"
  end

  test "score view lists weekly exams configured for the class grade and subject" do
    sk = semester_klasses(:sk_math_2)
    weekly_math = create_exam_for_score_view("周测一", grade_ids: [ sk.grade_id ])
    weekly_math.exam_full_scores.create!(grade: sk.grade, subject: sk.subject, full_score: 100, converted_full_score: 90)

    monthly_math = create_exam_for_score_view("月考一", exam_type: "monthly", grade_ids: [ sk.grade_id ])
    monthly_math.exam_full_scores.create!(grade: sk.grade, subject: sk.subject, full_score: 100)

    other_grade_weekly = create_exam_for_score_view("八年级周测", grade_ids: [ grades(:grade_8).id ])
    other_grade_weekly.exam_full_scores.create!(grade: grades(:grade_8), subject: sk.subject, full_score: 100)

    other_subject_weekly = create_exam_for_score_view("英语周测", grade_ids: [ sk.grade_id ])
    other_subject_weekly.exam_full_scores.create!(grade: sk.grade, subject: subjects(:eng), full_score: 100)

    previous_semester_weekly = create_exam_for_score_view(
      "上学期周测", grade_ids: [ sk.grade_id ], semester: semesters(:semester_previous)
    )
    previous_semester_weekly.exam_full_scores.create!(grade: sk.grade, subject: sk.subject, full_score: 100)

    weekly_second = create_exam_for_score_view("周测二", grade_ids: [ sk.grade_id ])
    weekly_second.exam_full_scores.create!(grade: sk.grade, subject: sk.subject, full_score: 120)

    record = ExamRecord.create!(exam: weekly_math, student: students(:student_7_1), grade_id: sk.grade_id)
    record.exam_scores.create!(
      subject: sk.subject, score: 88.5, full_score: 100,
      converted_score: 79.65, converted_full_score: 90, subject_rank: 5
    )

    get admin_semester_klass_path(sk, view: "scores")

    assert_response :success
    exam_links = css_select("thead th a")
    assert_equal [ "周测一", "周测二" ], exam_links.map(&:text)
    assert_equal admin_exam_scores_path(weekly_math, klass_id: sk.id), exam_links.first["href"]
    assert_no_match "月考一", response.body
    assert_no_match "八年级周测", response.body
    assert_no_match "英语周测", response.body
    assert_no_match "上学期周测", response.body
    assert_select "tr#klass_student_#{klass_students(:ks_2).id} td", count: 2
    cells = css_select("tr#klass_student_#{klass_students(:ks_2).id} td")
    assert_equal "88.5", cells[0].text.strip
    badge = cells[0].at_css(".badge")
    assert_includes badge["title"], "满分 100"
    assert_includes badge["title"], "折算 79.65 / 90"
    assert_includes badge["title"], "日校第 5 名"
    assert_equal "—", cells[1].text.strip
  end

  test "score view shows an empty state when no weekly exams are configured for the class subject" do
    sk = semester_klasses(:sk_math_2)

    get admin_semester_klass_path(sk, view: "scores")

    assert_response :success
    assert_select "table", count: 0
    assert_select "div.p-10", text: "本学期还没有配置本班科目的周测"
  end

  test "score view queries do not scale with students and weekly exams" do
    sk = semester_klasses(:sk_math_2)
    first_exam = create_exam_for_score_view("周测一", grade_ids: [ sk.grade_id ])
    first_exam.exam_full_scores.create!(grade: sk.grade, subject: sk.subject, full_score: 100)
    ExamRecord.create!(exam: first_exam, student: students(:student_7_1), grade_id: sk.grade_id)
      .exam_scores.create!(subject: sk.subject, score: 90, full_score: 100)

    baseline = count_queries { get admin_semester_klass_path(sk, view: "scores") }
    assert_response :success

    new_students = [ students(:student_7_2), students(:student_7_3) ]
    new_students.each do |student|
      KlassStudent.create!(semester_klass: sk, student:, status: "in")
      ExamRecord.create!(exam: first_exam, student:, grade_id: sk.grade_id)
        .exam_scores.create!(subject: sk.subject, score: 80, full_score: 100)
    end

    second_exam = create_exam_for_score_view("周测二", grade_ids: [ sk.grade_id ])
    second_exam.exam_full_scores.create!(grade: sk.grade, subject: sk.subject, full_score: 100)
    ([ students(:student_7_1) ] + new_students).each do |student|
      ExamRecord.create!(exam: second_exam, student:, grade_id: sk.grade_id)
        .exam_scores.create!(subject: sk.subject, score: 85, full_score: 100)
    end

    expanded = count_queries { get admin_semester_klass_path(sk, view: "scores") }
    assert_response :success
    assert_operator expanded - baseline, :<=, 4, "新增学员或周测不应带来按行查询"
  end

  test "show renders the transfer-in cell detail for a transferred student" do
    source = semester_klasses(:sk_math_2)
    target = semester_klasses(:sk_math_3)
    student = students(:student_7_1)
    target_ks = KlassStudent.create!(
      semester_klass: target, student:, status: "in",
      transfer_source_klass: source, transfer_in_seq: 2
    )
    first = target.courses.find_by!(seq: 1)
    first.start!
    # 入班课次之前的课次开课时自动标记「转入」
    assert_equal "transfer_in", first.attendances.find_by!(klass_student_id: target_ks.id).status

    get admin_semester_klass_path(target)

    assert_response :success
    # 转入格的操作卡（按需加载）含来源班与入班课次
    get card_admin_semester_klass_course_attendance_path(target, first, first.attendances.find_by!(klass_student_id: target_ks.id))

    assert_response :success
    assert_match "由 #{source.name} 转入", response.body
    assert_match "第 2 课起在本班上课", response.body
  end

  test "reserve writes a reservation without enrolling the student in a next semester class" do
    sk = semester_klasses(:sk_math_2)
    student = students(:student_7_1)

    assert_difference -> { Reservation.count }, 1 do
      assert_no_difference -> { SemesterKlass.where(semester: semesters(:semester_next)).count } do
        assert_no_difference -> { KlassStudent.count } do
          post reserve_admin_semester_klass_path(sk), params: {
            student_ids: [ student.id ],
            new_grade_id: grades(:grade_8).id, new_genre: "JY",
            new_teacher_id: teachers(:math_teacher_1).id
          }
        end
      end
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已预留 1 名", flash[:notice]

    reservation = Reservation.find_by!(student: student, semester: semesters(:semester_next), subject: subjects(:math))
    assert_equal grades(:grade_8), reservation.grade
    assert_equal "JY", reservation.genre
    assert_equal teachers(:math_teacher_1), reservation.teacher
    assert_equal sk, reservation.source_semester_klass
    assert_equal sk.semester, reservation.source_semester
    assert_nil reservation.semester_klass
    # 预留不修改学员现年级
    assert_equal grades(:grade_7), student.reload.grade
  end

  test "reserve accepts a genre outside the director's grant" do
    director = create_grade_director(genres: [ "JY" ])
    sk = semester_klasses(:sk_math_2)
    sk.update!(grade_director: director)
    sign_in_as director

    assert_difference -> { Reservation.count }, 1 do
      post reserve_admin_semester_klass_path(sk), params: {
        student_ids: [ students(:student_7_1).id ],
        new_grade_id: grades(:grade_8).id, new_genre: "TG", new_teacher_id: ""
      }
    end

    assert_match "已预留 1 名", flash[:notice]
    assert_equal "TG", Reservation.find_by!(student: students(:student_7_1), semester: semesters(:semester_next)).genre
  end

  test "show selects students on the attendance table for reserving" do
    sk = semester_klasses(:sk_math_2)
    student = students(:student_7_1)
    KlassStudent.create!(semester_klass: sk, student: students(:student_7_2), status: "in")
    reservation = Reservation.create!(
      student: student, semester: semesters(:semester_next), subject: subjects(:math), grade: grades(:grade_8),
      teacher: teachers(:math_teacher_1), genre: "JY", source_semester: sk.semester, source_semester_klass: sk
    )

    get admin_semester_klass_path(sk)

    assert_response :success
    # 考勤表多选：所有学员可勾选（移出用），已预留学员不可预留
    assert_select "[data-controller~='attendance-select']"
    assert_select "input[data-attendance-select-target='selectAll']"
    assert_select "input[data-attendance-select-target='rowCheckbox'][value='#{students(:student_7_2).id}'][data-reserve-eligible='true']"
    assert_select "input[data-attendance-select-target='rowCheckbox'][value='#{student.id}'][data-reserve-eligible='false']"
    assert_select "button[data-attendance-select-target='reserveButton'][data-action='attendance-select#openReserve']", text: "预留"
    # 页头「已预留」可跳到预留表，并直接按本班筛选
    assert_select "a[href='#{admin_reservations_path(semester_id: semesters(:semester_next).id, q: { source_semester_klass_id_eq: sk.id })}']", text: /已预留/
    assert_select "button[data-attendance-select-target='removeButton'][data-action='attendance-select#openRemove']", text: "移出"
    assert_select "tbody tr th form[action*='reserve']", count: 0
    # 学员姓名列不再提供 hover 的预留卡片
    assert_select "tbody tr th button[aria-label='预留信息']", count: 0
    # 未预留的在班学员在姓名列直接标出，已登记预留的显示缴费状态（默认未缴）
    reserved_ks = sk.klass_students.find_by!(student: student)
    unreserved_ks = sk.klass_students.find_by!(student: students(:student_7_2))
    assert_select "tr#klass_student_#{reserved_ks.id} span[aria-label='预留未缴费']"
    assert_select "tr#klass_student_#{reserved_ks.id} span[aria-label='未预留']", count: 0
    assert_select "tr#klass_student_#{unreserved_ks.id} span[aria-label='未预留']"
  end

  test "show marks the reservation payment status next to the reservation state" do
    sk = semester_klasses(:sk_math_2)
    paid_student = students(:student_7_1)
    unpaid_student = students(:student_7_2)
    KlassStudent.create!(semester_klass: sk, student: unpaid_student, status: "in")
    Reservation.create!(
      student: paid_student, semester: semesters(:semester_next), subject: subjects(:math), grade: grades(:grade_8),
      teacher: teachers(:math_teacher_1), genre: "JY", paid: true,
      source_semester: sk.semester, source_semester_klass: sk
    )
    Reservation.create!(
      student: unpaid_student, semester: semesters(:semester_next), subject: subjects(:math), grade: grades(:grade_8),
      teacher: teachers(:math_teacher_1), genre: "JY", paid: false,
      source_semester: sk.semester, source_semester_klass: sk
    )

    get admin_semester_klass_path(sk)

    assert_response :success
    paid_ks = sk.klass_students.find_by!(student: paid_student)
    unpaid_ks = sk.klass_students.find_by!(student: unpaid_student)
    assert_select "tr#klass_student_#{paid_ks.id} span[aria-label='预留已缴费']", text: "预留已缴费"
    assert_select "tr#klass_student_#{paid_ks.id} span[aria-label='预留未缴费']", count: 0
    assert_select "tr#klass_student_#{unpaid_ks.id} span[aria-label='预留未缴费']", text: "预留未缴费"
  end

  test "show marks students scheduled into a next semester same subject class" do
    sk = semester_klasses(:sk_math_2)
    student = students(:student_7_2)
    KlassStudent.create!(semester_klass: sk, student: student, status: "in")
    target = SemesterKlass.create!(
      campuse: sk.campuse, semester: semesters(:semester_next), grade: grades(:grade_8),
      subject: sk.subject, teacher: sk.teacher, genre: "TG", phase: 1, seq: 1, times: 1
    )
    # 已排班以预留记录上的下学期班级 id 为准，不依赖下学期报名记录
    Reservation.create!(
      student: student, semester: semesters(:semester_next), subject: sk.subject, grade: grades(:grade_8),
      teacher: teachers(:math_teacher_1), genre: "JY", semester_klass: target,
      source_semester: sk.semester, source_semester_klass: sk
    )

    get admin_semester_klass_path(sk)

    assert_response :success
    klass_student = sk.klass_students.find_by!(student: student)
    assert_select "tr#klass_student_#{klass_student.id} span[aria-label='已排班']"
    assert_select "tr#klass_student_#{klass_student.id} span[aria-label='未预留']", count: 0
    # 已排班的预留记录不再显示缴费状态
    assert_select "tr#klass_student_#{klass_student.id} span[aria-label='预留已缴费']", count: 0
    assert_select "tr#klass_student_#{klass_student.id} span[aria-label='预留未缴费']", count: 0
  end

  test "reserve rejects a teacher from another subject" do
    sk = semester_klasses(:sk_math_2)

    assert_no_difference -> { Reservation.count } do
      post reserve_admin_semester_klass_path(sk), params: {
        student_ids: [ students(:student_7_1).id ], new_grade_id: grades(:grade_7).id,
        new_genre: "JY", new_teacher_id: teachers(:eng_teacher_1).id
      }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "所选教师不是本科目的在任教师", flash[:alert]
  end

  test "reserve works without a teacher" do
    sk = semester_klasses(:sk_math_2)

    post reserve_admin_semester_klass_path(sk), params: {
      student_ids: [ students(:student_7_1).id ], new_grade_id: grades(:grade_8).id,
      new_genre: "JY", new_teacher_id: ""
    }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_nil Reservation.find_by!(student: students(:student_7_1), semester: semesters(:semester_next)).teacher
  end

  test "reserve requires selected students" do
    sk = semester_klasses(:sk_math_2)

    assert_no_difference -> { Reservation.count } do
      post reserve_admin_semester_klass_path(sk), params: {
        student_ids: [ "" ],
        new_grade_id: grades(:grade_7).id, new_genre: "JY",
        new_teacher_id: teachers(:math_teacher_1).id
      }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "请选择要预留的学员", flash[:alert]
  end

  test "reserve requires a next semester" do
    semesters(:semester_next).update!(current: true)
    sk = SemesterKlass.create!(
      semester: semesters(:semester_next), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 7, times: 1
    )
    KlassStudent.create!(semester_klass: sk, student: students(:student_7_1), status: "in")

    post reserve_admin_semester_klass_path(sk), params: { student_ids: [ students(:student_7_1).id ] }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "下学期尚未创建", flash[:alert]
  end

  test "show renders the reserve drawer for next semester" do
    sk = semester_klasses(:sk_math_2)

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "input#drawer-reserve-batch[data-attendance-select-target='reserveToggle']"
    assert_select "#reserve-drawer" do
      assert_select "input[type='radio'][name='mode']", count: 3
      assert_select "select[name='target_klass_id'] option",
        text: /#{Regexp.escape(semester_klasses(:sk_math_n1).name)}/
      assert_select "form[action='#{reserve_admin_semester_klass_path(sk)}']" do
        assert_select "select[name='new_grade_id']"
        assert_select "select[name='new_genre']"
        assert_select "select[name='new_teacher_id'] option", text: "暂不指定"
        assert_select "select[name='new_phase']"
        assert_select "input[name='new_times']", count: 0
        assert_select "input[name='target_semester_klass_id']", count: 0
        assert_select "[data-attendance-select-target='reserveList']"
      end
    end
  end

  test "reserve join directly enrolls selected students into an existing next semester class" do
    sk = semester_klasses(:sk_math_2)
    target = semester_klasses(:sk_math_n1)
    student = students(:student_7_1)

    assert_difference -> { Reservation.count }, 1 do
      assert_difference -> { KlassStudent.count }, 1 do
        assert_no_difference -> { SemesterKlass.where(semester: semesters(:semester_next)).count } do
          post reserve_admin_semester_klass_path(sk), params: {
            mode: "join", student_ids: [ student.id ], target_klass_id: target.id
          }
        end
      end
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已将 1 名学员加入班级 #{target.name}", flash[:notice]
    assert_equal "in", KlassStudent.active.find_by!(semester_klass: target, student: student).status
    reservation = Reservation.find_by!(student: student, semester: semesters(:semester_next), subject: subjects(:math))
    assert_equal target, reservation.semester_klass
    assert_equal target.teacher, reservation.teacher
    assert_equal target.grade, reservation.grade
    assert_equal target.genre, reservation.genre

    get admin_reservations_path(status: "generated")
    assert_response :success
    assert_select "tr[data-reservation-section='generated'] td", text: /已进班/
    assert_select "tr[data-reservation-row]", text: /#{Regexp.escape(student.identity_label)}/
    assert_select "tr[data-reservation-row] td", text: /#{Regexp.escape(target.name)}/
  end

  test "reserve join rejects classes outside next semester or source subject" do
    sk = semester_klasses(:sk_math_2)
    student = students(:student_7_1)
    other_subject = SemesterKlass.create!(
      semester: semesters(:semester_next), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:eng), teacher: teachers(:eng_teacher_1),
      genre: "TG", seq: 1, times: 1
    )

    [ semester_klasses(:sk_math_3), other_subject ].each do |klass|
      assert_no_difference -> { KlassStudent.count } do
        post reserve_admin_semester_klass_path(sk), params: {
          mode: "join", student_ids: [ student.id ], target_klass_id: klass.id
        }
      end

      assert_redirected_to admin_semester_klass_path(sk)
      assert_match "请选择", flash[:alert]
    end
  end

  test "reserve join skips students whose grade does not match and keeps reservation pending" do
    sk = semester_klasses(:sk_math_2)
    student = students(:student_7_1)
    target = SemesterKlass.create!(
      semester: semesters(:semester_next), campuse: campuses(:campuse_1),
      grade: grades(:grade_8), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 1, times: 1
    )

    post reserve_admin_semester_klass_path(sk), params: {
      mode: "join", student_ids: [ student.id ], target_klass_id: target.id
    }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已将 0 名学员加入班级", flash[:notice]
    assert_match "年级与所选班级不符", flash[:notice]
    assert_not target.klass_students.exists?(student_id: student.id)
    reservation = Reservation.find_by!(student: student, semester: semesters(:semester_next), subject: subjects(:math))
    assert_nil reservation.semester_klass
    assert_equal grades(:grade_8), reservation.grade
  end

  test "reserve join skips students already placed in next semester" do
    sk = semester_klasses(:sk_math_2)
    target = semester_klasses(:sk_math_n1)
    student = students(:student_7_1)
    Reservation.create!(
      student: student, semester: semesters(:semester_next), subject: subjects(:math),
      grade: target.grade, genre: target.genre, teacher: target.teacher,
      source_semester: sk.semester, source_semester_klass: sk, semester_klass: target
    )

    assert_no_difference -> { KlassStudent.count } do
      post reserve_admin_semester_klass_path(sk), params: {
        mode: "join", student_ids: [ student.id ], target_klass_id: target.id
      }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "没有可加入", flash[:alert]
  end

  test "reserve create directly opens a new next semester class and enrolls selected students" do
    sk = semester_klasses(:sk_math_2)
    student = students(:student_7_1)

    assert_difference -> { Reservation.count }, 1 do
      assert_difference -> { SemesterKlass.where(semester: semesters(:semester_next)).count }, 1 do
        post reserve_admin_semester_klass_path(sk), params: {
          mode: "create", student_ids: [ student.id ],
          new_grade_id: grades(:grade_7).id, new_genre: "JY",
          new_teacher_id: teachers(:math_teacher_2).id, new_phase: 2
        }
      end
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "开设新班级", flash[:notice]
    klass = SemesterKlass.where(semester: semesters(:semester_next)).order(:id).last
    assert_equal grades(:grade_7), klass.grade
    assert_equal subjects(:math), klass.subject
    assert_equal "JY", klass.genre
    assert_equal teachers(:math_teacher_2), klass.teacher
    assert_equal 2, klass.phase
    assert_equal klass.times, klass.courses.count
    assert klass.klass_students.active.exists?(student_id: student.id, status: "in")
    reservation = Reservation.find_by!(student: student, semester: semesters(:semester_next), subject: subjects(:math))
    assert_equal klass, reservation.semester_klass
    assert_equal teachers(:math_teacher_2), reservation.teacher

    get admin_reservations_path(status: "generated")
    assert_response :success
    assert_select "tr[data-reservation-section='generated'] td", text: /已进班/
    assert_select "tr[data-reservation-row]", text: /#{Regexp.escape(student.identity_label)}/
    assert_select "tr[data-reservation-row] td", text: /#{Regexp.escape(klass.name)}/
  end

  test "reserve create does not open a class when selected students are not in the target grade" do
    sk = semester_klasses(:sk_math_2)
    student = students(:student_7_1)

    assert_no_difference -> { Reservation.count } do
      assert_no_difference -> { SemesterKlass.where(semester: semesters(:semester_next)).count } do
        post reserve_admin_semester_klass_path(sk), params: {
          mode: "create", student_ids: [ student.id ],
          new_grade_id: grades(:grade_8).id, new_genre: "JY", new_teacher_id: ""
        }
      end
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "尚未升级到目标年级", flash[:alert]
  end

  test "reserve create enforces grade permissions and teacher coverage while allowing all genres" do
    director = create_grade_director(genres: [ "JY" ])
    tg_director = create_grade_director(genres: [ "TG" ])
    sk = semester_klasses(:sk_math_2)
    sk.update!(grade_director: tg_director)
    student = students(:student_7_1)
    sign_in_as director

    assert_no_difference -> { SemesterKlass.where(semester: semesters(:semester_next)).count } do
      post reserve_admin_semester_klass_path(sk), params: {
        mode: "create", student_ids: [ student.id ],
        new_grade_id: grades(:grade_8).id, new_genre: "JY", new_teacher_id: ""
      }
    end
    assert_match "无权操作该年级的班级", flash[:alert]

    assert_no_difference -> { SemesterKlass.where(semester: semesters(:semester_next)).count } do
      post reserve_admin_semester_klass_path(sk), params: {
        mode: "create", student_ids: [ student.id ],
        new_grade_id: grades(:grade_7).id, new_genre: "JY",
        new_teacher_id: teachers(:teacher_7_tg).id
      }
    end
    assert_match "该教师没有该年级 / 班型的带课权限", flash[:alert]

    assert_difference -> { SemesterKlass.where(semester: semesters(:semester_next)).count }, 1 do
      post reserve_admin_semester_klass_path(sk), params: {
        mode: "create", student_ids: [ student.id ],
        new_grade_id: grades(:grade_7).id, new_genre: "TG",
        new_teacher_id: teachers(:teacher_7_tg).id
      }
    end
    assert_match "开设新班级", flash[:notice]
    created = SemesterKlass.where(semester: semesters(:semester_next)).order(:id).last
    assert_equal "TG", created.genre
    assert_equal tg_director, created.grade_director
  end

  test "show offers a copy button that lazily loads the copy drawer" do
    sk = semester_klasses(:sk_math_2)
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: sk.subject,
      grade: sk.grade, genre: sk.genre, source_semester: sk.semester, source_semester_klass: sk
    )

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "input#drawer-klass-copy"
    assert_select "label[for='drawer-klass-copy']", text: "复制班级"
    assert_select "[data-drawer-lazy-src-value='#{drawer_admin_semester_klasses_path(kind: "copy", id: sk.id)}']"
  end

  test "show hides the copy button for classes without a next semester" do
    next_klass_ids = SemesterKlass.where(semester_id: semesters(:semester_next).id).pluck(:id)
    next_course_ids = Course.where(semester_klass_id: next_klass_ids).pluck(:id)
    Attendance.where(course_id: next_course_ids).delete_all
    MakeupAttendance.where(semester_klass_id: next_klass_ids).delete_all
    KlassStudent.where(semester_klass_id: next_klass_ids).delete_all
    Course.where(id: next_course_ids).delete_all
    SemesterKlass.where(id: next_klass_ids).delete_all
    semesters(:semester_next).destroy!
    sk = semester_klasses(:sk_math_2)

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "input#drawer-klass-copy", count: 0
  end

  test "show offers the copy button even without next semester reservations" do
    sk = semester_klasses(:sk_math_2)

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "input#drawer-klass-copy"
  end

  test "copy drawer is available without next semester reservations" do
    sk = semester_klasses(:sk_math_2)

    get drawer_admin_semester_klasses_path(kind: "copy", id: sk.id)

    assert_response :success
    assert_match "复制后班级暂无学员", response.body
  end

  test "copy_create creates an empty class without next semester reservations" do
    source = semester_klasses(:sk_math_2)

    assert_difference -> { SemesterKlass.count }, 1 do
      post copy_create_admin_semester_klasses_path, params: {
        target_semester_id: semesters(:semester_next).id,
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 88, times: 2
        }
      }
    end

    copy = SemesterKlass.order(:id).last
    assert_equal source, copy.source_semester_klass
    assert_equal semesters(:semester_next), copy.semester
    assert_equal 1, copy.phase
    assert_equal "saturday", copy.day_type
    assert_empty copy.klass_students
    assert_redirected_to admin_semester_klass_path(copy)
    assert_match "复制成功", flash[:notice]
  end

  test "copy_create allows copying without a teacher using the selected subject" do
    source = semester_klasses(:sk_math_2)
    source.update!(teacher: nil)

    assert_difference -> { SemesterKlass.count }, 1 do
      post copy_create_admin_semester_klasses_path, params: {
        target_semester_id: semesters(:semester_next).id,
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: "", subject_id: subjects(:eng).id,
          genre: "JY", seq: 88, times: 2
        }
      }
    end

    copy = SemesterKlass.order(:id).last
    assert_nil copy.teacher
    assert_equal subjects(:eng), copy.subject
    assert_equal source, copy.source_semester_klass
    assert_redirected_to admin_semester_klass_path(copy)
  end

  test "copy_create saves the selected class phase" do
    source = semester_klasses(:sk_math_2)

    assert_difference -> { SemesterKlass.count }, 1 do
      post copy_create_admin_semester_klasses_path, params: {
        target_semester_id: semesters(:semester_next).id,
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 88, times: 2, phase: 2
        }
      }
    end

    copy = SemesterKlass.order(:id).last
    assert_equal 2, copy.phase
    assert_equal "sunday", copy.day_type
    assert_match "二期", copy.name
    assert_redirected_to admin_semester_klass_path(copy)
  end

  test "copy_create defaults a Sunday weekend class to second phase and sunday" do
    source = semester_klasses(:sk_math_2)
    source.update!(day_type: "sunday")

    assert_difference -> { SemesterKlass.count }, 1 do
      post copy_create_admin_semester_klasses_path, params: {
        target_semester_id: semesters(:semester_next).id,
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 88, times: 2
        }
      }
    end

    copy = SemesterKlass.order(:id).last
    assert_equal 2, copy.phase
    assert_equal "sunday", copy.day_type
    assert_match "二期", copy.name
    assert_redirected_to admin_semester_klass_path(copy)
  end

  test "copy drawer is available to grade directors for their own class" do
    sk = semester_klasses(:sk_math_2)
    director = create_grade_director
    sk.update!(grade_director: director)
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: sk.subject,
      grade: sk.grade, genre: sk.genre, source_semester: sk.semester, source_semester_klass: sk
    )
    sign_in_as(director)

    get drawer_admin_semester_klasses_path(kind: "copy", id: sk.id)

    assert_response :success
    assert_select "form[action='#{copy_create_admin_semester_klasses_path}'] input[name='return_klass_id'][value='#{sk.id}']"
  end

  test "copy drawer is available to grade directors for a same-grade peer class" do
    own = semester_klasses(:sk_math_2)
    peer = semester_klasses(:sk_math_3)
    director = create_grade_director
    own.update!(grade_director: director)
    peer.update!(grade_director: create_grade_director(genres: [ "JY" ]))
    sign_in_as(director)

    get drawer_admin_semester_klasses_path(kind: "copy", id: peer.id)

    assert_response :success
    assert_select "form[action='#{copy_create_admin_semester_klasses_path}'] input[name='return_klass_id'][value='#{peer.id}']"
  end

  test "show offers the copy button to grade directors on a same-grade peer class" do
    own = semester_klasses(:sk_math_2)
    peer = semester_klasses(:sk_math_3)
    director = create_grade_director
    own.update!(grade_director: director)
    peer.update!(grade_director: create_grade_director(genres: [ "JY" ]))
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: own.subject,
      grade: own.grade, genre: own.genre, source_semester: own.semester, source_semester_klass: own
    )
    sign_in_as(director)

    get admin_semester_klass_path(own)
    assert_response :success
    assert_select "input#drawer-klass-copy"

    get admin_semester_klass_path(peer)
    assert_response :success
    assert_select "input#drawer-klass-copy"
  end

  test "copy_create lets a grade director copy their own class" do
    source = semester_klasses(:sk_math_2)
    director = create_grade_director
    source.update!(grade_director: director)
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: source.subject,
      grade: source.grade, genre: source.genre, source_semester: source.semester, source_semester_klass: source
    )
    sign_in_as(director)

    assert_difference -> { SemesterKlass.count }, 1 do
      post copy_create_admin_semester_klasses_path, params: {
        target_semester_id: semesters(:semester_next).id,
        return_klass_id: source.id,
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "TG", seq: 88, times: 2
        }
      }
    end

    assert_redirected_to admin_semester_klass_path(source)
    copy = SemesterKlass.order(:id).last
    assert_equal source, copy.source_semester_klass
    assert copy.klass_students.exists?(student_id: students(:student_7_1).id)
  end

  test "copy_create allows a same-grade class owned by another director and assigns target slot owner" do
    source = semester_klasses(:sk_math_2)
    director = create_grade_director(genres: [ "TG" ])
    peer = create_grade_director(genres: [ "JY" ])
    source.update!(grade_director: peer)
    sign_in_as(director)

    assert_difference -> { SemesterKlass.count }, 1 do
      post copy_create_admin_semester_klasses_path, params: {
        target_semester_id: semesters(:semester_next).id,
        return_klass_id: source.id,
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 88, times: 2
        }
      }
    end

    assert_redirected_to admin_semester_klass_path(source)
    copy = SemesterKlass.order(:id).last
    assert_equal source, copy.source_semester_klass
    assert_equal peer, copy.grade_director
  end

  test "copy_create rejects copying into an unauthorized target grade" do
    source = semester_klasses(:sk_math_2)
    director = create_grade_director(genres: [ "TG" ])
    sign_in_as(director)

    assert_no_difference -> { SemesterKlass.count } do
      post copy_create_admin_semester_klasses_path, params: {
        target_semester_id: semesters(:semester_next).id,
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_8).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 88, times: 2
        }
      }
    end

    assert_redirected_to admin_semester_klasses_path
    assert_match "无权操作该年级的班级", flash[:alert]
  end

  test "copy drawer locks class info once the source has been copied" do
    sk = semester_klasses(:sk_math_2)
    copied = SemesterKlass.create!(
      campuse: sk.campuse, semester: semesters(:semester_next), grade: sk.grade,
      subject: sk.subject, teacher: sk.teacher, genre: sk.genre, seq: 1, times: 2,
      source_semester_klass: sk
    )
    student = students(:student_7_1)
    copied.klass_students.create!(student:, status: "in")
    Reservation.create!(
      student:, semester: semesters(:semester_next), subject: sk.subject,
      grade: sk.grade, genre: sk.genre, source_semester: sk.semester, source_semester_klass: sk
    )

    get drawer_admin_semester_klasses_path(kind: "copy", id: sk.id)

    assert_response :success
    assert_select "select[name='semester_klass[genre]']", count: 0
    assert_select "select[name='semester_klass[teacher_id]']", count: 0
    assert_select "input[name='semester_klass[seq]']", count: 0
    assert_select "input[type='radio'][name='semester_klass[phase]']", count: 0
    assert_select "input[type='submit'][value='补充学员到 #{semesters(:semester_next).name}']"
    assert_select "span", text: "全部登记预留学员（新增 0 人）"
    assert_select "span", text: copied.name
  end

  test "copy_create adds new reserved students to the existing copy instead of creating a class" do
    source = semester_klasses(:sk_math_2)
    copied = SemesterKlass.create!(
      campuse: source.campuse, semester: semesters(:semester_next), grade: source.grade,
      subject: source.subject, teacher: source.teacher, genre: source.genre, seq: 1, times: 2,
      source_semester_klass: source
    )
    existing = students(:student_7_1)
    newcomer = students(:student_7_2)
    copied.klass_students.create!(student: existing, status: "in")
    [ existing, newcomer ].each do |student|
      Reservation.create!(
        student:, semester: semesters(:semester_next), subject: source.subject,
        grade: source.grade, genre: source.genre, source_semester: source.semester, source_semester_klass: source
      )
    end

    assert_no_difference -> { SemesterKlass.count } do
      post copy_create_admin_semester_klasses_path, params: {
        target_semester_id: semesters(:semester_next).id,
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "TG", seq: 88, times: 2
        }
      }
    end

    assert_redirected_to admin_semester_klass_path(copied)
    assert copied.klass_students.exists?(student: newcomer)
    assert_equal 2, copied.klass_students.count
    assert_match "已补充 1 名", flash[:notice]
  end

  test "drawer endpoint renders the copy form targeting the next semester" do
    sk = semester_klasses(:sk_math_2)
    next_semester = semesters(:semester_next)
    Reservation.create!(
      student: students(:student_7_1), semester: next_semester, subject: sk.subject,
      grade: sk.grade, genre: sk.genre, source_semester: sk.semester, source_semester_klass: sk
    )

    get drawer_admin_semester_klasses_path(kind: "copy", id: sk.id)
    assert_response :success
    assert_select "turbo-frame#klass-drawer-frame-copy-#{sk.id}"
    assert_select "form[action='#{copy_create_admin_semester_klasses_path}'] input[name='target_semester_id'][value='#{next_semester.id}']"
    assert_select "form[action='#{copy_create_admin_semester_klasses_path}'] input[name='return_klass_id'][value='#{sk.id}']"
    assert_select "select[name='semester_klass[genre]'] option[selected][value='#{sk.genre}']"
    assert_select "select[name='semester_klass[subject_id]'] option[selected][value='#{sk.subject_id}']"
    assert_select "select[name='semester_klass[teacher_id]'][data-search-select-target='select'][data-copy-phase-target='teacher']"
    assert_select "select[name='semester_klass[teacher_id]'] option[value='']", text: "暂不指定"
    assert_select "select[name='semester_klass[teacher_id]'][required]", count: 0
    assert_select "input#klass_copy_#{sk.id}_teacher_search[data-search-select-target='input']"
    assert_select "form[data-controller='copy-phase'][data-action='change->copy-phase#refresh']"
    assert_operator response.body.index("semester_klass[subject_id]"), :<, response.body.index("semester_klass[teacher_id]")
    form = Nokogiri::HTML(response.body).at_css("form[data-controller='copy-phase'][action='#{copy_create_admin_semester_klasses_path}']")
    assert_equal subjects(:math).id, JSON.parse(form["data-copy-phase-teacher-subjects-value"])[teachers(:math_teacher_1).id.to_s]
    assert_equal({ "g" => [ grades(:grade_7).id ], "n" => [ "TG" ] },
      JSON.parse(form["data-copy-phase-teacher-scopes-value"])[teachers(:teacher_7_tg).id.to_s])
    assert_select "input[type='radio'][name='semester_klass[phase]']", count: 2
    assert_select "input[type='radio'][name='semester_klass[phase]'][value='1'][checked][aria-label='第一阶段']"
    assert_select "select[name='semester_klass[day_type]'] option[selected][value='saturday']"
    assert_select "input[name='source_klass_id'][value='#{sk.id}']"
    assert_select "input[type='radio'][name='student_scope'][value='all'][checked]"
    assert_select "span", text: "全部登记预留学员（1 人）"
  end

  test "copy drawer defaults a Sunday weekend class to second phase and sunday" do
    sk = semester_klasses(:sk_math_2)
    sk.update!(day_type: "sunday")

    get drawer_admin_semester_klasses_path(kind: "copy", id: sk.id)

    assert_response :success
    assert_select "input[type='radio'][name='semester_klass[phase]'][value='2'][checked][aria-label='第二阶段']"
    assert_select "input[type='radio'][name='semester_klass[phase]'][value='1'][checked]", count: 0
    assert_select "select[name='semester_klass[day_type]'] option[selected][value='sunday']"
  end

  test "copy drawer defaults a daily class to first phase and saturday with synced day type targets" do
    daily_semester = semesters(:semester_current)
    daily_semester.semester_calendar_entries.delete_all
    daily_semester.update!(calendar_type: "daily")
    source = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: daily_semester, grade: grades(:grade_7),
      subject: subjects(:math), teacher: teachers(:math_teacher_1), genre: "TG", phase: 2, seq: 1, times: 2
    )

    get drawer_admin_semester_klasses_path(kind: "copy", id: source.id)

    assert_response :success
    assert_select "form[data-controller='copy-phase']"
    assert_select "input[type='radio'][name='semester_klass[phase]'][value='1'][checked][data-copy-phase-target='phase']"
    assert_select "input[type='radio'][name='semester_klass[phase]'][data-copy-phase-target='phase']", count: 2
    assert_select "select[name='semester_klass[day_type]'][data-copy-phase-target='dayType'] option[selected][value='saturday']"
    assert_select "input[name='target_semester_id'][value='#{semesters(:semester_next).id}']"
  end

  test "copy drawer shows the daily day type note when the target semester is daily" do
    target_semester = semesters(:semester_next)
    target_semester.update!(calendar_type: "daily")
    source = semester_klasses(:sk_math_2)

    get drawer_admin_semester_klasses_path(kind: "copy", id: source.id)

    assert_response :success
    assert_select "span", text: "上课日"
    assert_select "p", text: "暑寒学期按班级期段（一期 / 二期）取校历日期，无需选择周六班 / 周日班。"
    assert_select "select[name='semester_klass[day_type]']", count: 0
  end

  test "copy form offers only the two reservation roster scopes" do
    sk = semester_klasses(:sk_math_2)
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: sk.subject,
      grade: sk.grade, genre: sk.genre, paid: true, source_semester: sk.semester, source_semester_klass: sk
    )
    Reservation.create!(
      student: students(:student_7_2), semester: semesters(:semester_next), subject: sk.subject,
      grade: sk.grade, genre: sk.genre, paid: false, source_semester: sk.semester, source_semester_klass: sk
    )

    get drawer_admin_semester_klasses_path(kind: "copy", id: sk.id)

    assert_response :success
    assert_select "input[type='radio'][name='student_scope']", count: 2
    assert_select "input[type='checkbox'][name='student_ids[]']", count: 0
    assert_select "span", text: "全部登记预留学员（2 人）"
    assert_select "span", text: "仅预留已缴费（1 人）"
  end

  test "copy_create only enrolls paid reservations when the paid scope is chosen" do
    source = semester_klasses(:sk_math_2)
    paid_student = students(:student_7_1)
    unpaid_student = students(:student_7_2)
    [ [ paid_student, true ], [ unpaid_student, false ] ].each do |student, paid|
      Reservation.create!(
        student:, semester: semesters(:semester_next), subject: source.subject,
        grade: source.grade, genre: source.genre, paid:,
        source_semester: source.semester, source_semester_klass: source
      )
    end

    assert_difference -> { SemesterKlass.count }, 1 do
      post copy_create_admin_semester_klasses_path, params: {
        source_klass_id: source.id,
        student_scope: "paid",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "TG", seq: 88, times: 2
        }
      }
    end

    copy = SemesterKlass.order(:id).last
    assert_equal source, copy.source_semester_klass
    assert copy.klass_students.exists?(student: paid_student)
    assert_not copy.klass_students.exists?(student: unpaid_student)
  end

  test "copy_create returns to the source class when requested" do
    source = semester_klasses(:sk_math_2)
    next_semester = semesters(:semester_next)
    Reservation.create!(
      student: students(:student_7_1), semester: next_semester, subject: source.subject,
      grade: source.grade, genre: source.genre, source_semester: source.semester, source_semester_klass: source
    )

    assert_difference -> { SemesterKlass.count }, 1 do
      post copy_create_admin_semester_klasses_path, params: {
        target_semester_id: next_semester.id,
        return_klass_id: source.id,
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 88, times: 2
        }
      }
    end

    assert_redirected_to admin_semester_klass_path(source)
  end

  test "copy_create points the reservations of copied students at the new class" do
    source = semester_klasses(:sk_math_2)
    next_semester = semesters(:semester_next)
    reservation = Reservation.create!(
      student: students(:student_7_1), semester: next_semester, subject: source.subject,
      grade: source.grade, genre: source.genre, source_semester: source.semester, source_semester_klass: source
    )

    assert_difference -> { SemesterKlass.count }, 1 do
      post copy_create_admin_semester_klasses_path, params: {
        target_semester_id: next_semester.id,
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 88, times: 2
        }
      }
    end

    copy = SemesterKlass.order(:id).last
    assert copy.klass_students.exists?(student: students(:student_7_1))
    reservation.reload
    assert_equal copy.id, reservation.semester_klass_id
    assert_equal copy.teacher_id, reservation.teacher_id
  end

  test "supplemental copy points the new reservations at the existing copy" do
    source = semester_klasses(:sk_math_2)
    copied = SemesterKlass.create!(
      campuse: source.campuse, semester: semesters(:semester_next), grade: source.grade,
      subject: source.subject, teacher: source.teacher, genre: source.genre, seq: 1, times: 2,
      source_semester_klass: source
    )
    existing = students(:student_7_1)
    newcomer = students(:student_7_2)
    copied.klass_students.create!(student: existing, status: "in")
    reservations = [ existing, newcomer ].map do |student|
      Reservation.create!(
        student:, semester: semesters(:semester_next), subject: source.subject,
        grade: source.grade, genre: source.genre, source_semester: source.semester, source_semester_klass: source
      )
    end

    post copy_create_admin_semester_klasses_path, params: {
      target_semester_id: semesters(:semester_next).id,
      source_klass_id: source.id,
      student_scope: "all",
      semester_klass: {
        grade_id: grades(:grade_7).id,
        teacher_id: teachers(:math_teacher_1).id,
        genre: "TG", seq: 88, times: 2
      }
    }

    reservations.each { |reservation| assert_equal copied.id, reservation.reload.semester_klass_id }
  end

  test "deleted students are not offered in the class form" do
    student = students(:student_7_2)
    student.soft_delete!

    get admin_semester_klasses_path

    assert_response :success
    assert_select "#klass_new_student_#{student.id}", count: 0
  end

  test "archived teachers are not offered for new classes" do
    teacher = teachers(:math_teacher_1)
    teacher.archive!

    get admin_semester_klasses_path

    assert_response :success
    assert_select "select[name='semester_klass[teacher_id]'] option[value='#{teacher.id}']", count: 0
  end

  test "archived current teacher stays selectable when editing the class" do
    sk = semester_klasses(:sk_math_2)
    sk.teacher.archive!

    get drawer_admin_semester_klasses_path(kind: "edit", id: sk.id)

    assert_response :success
    assert_select "turbo-frame#klass-drawer-frame-edit-#{sk.id}"
    assert_select "select[name='semester_klass[teacher_id]'] option[value='#{sk.teacher_id}'][selected]", minimum: 1
  end

  test "class form only lists teachers from the current campus" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_subject = other_campuse.subjects.create!(name: "数学", code: "MATH")
    other_teacher = Teacher.create!(name: "外校老师", campuse: other_campuse, subject: other_subject)

    get drawer_admin_semester_klasses_path(kind: "new")

    assert_response :success
    assert_select "select[data-klass-times-target='teacher'] option[value='#{other_teacher.id}']", count: 0
    assert_select "select[data-klass-times-target='teacher'] option[value='#{teachers(:math_teacher_1).id}']"
  end

  test "class form offers a clear button for the teacher search" do
    get drawer_admin_semester_klasses_path(kind: "new")

    assert_response :success
    assert_select "button[data-search-select-target='clear'][data-action='click->search-select#clear']", text: "×"
  end

  test "show removes students through the selection modal instead of per-row buttons" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "thead th", text: "操作", count: 0
    assert_select "tbody tr th form[action='#{admin_semester_klass_klass_student_path(sk, ks)}']", count: 0
    assert_select "dialog#remove-modal form[action='#{remove_batch_admin_semester_klass_klass_students_path(sk)}']" do
      assert_select "[data-attendance-select-target='removeList']"
      assert_select "input[type='submit'][value='确认移出']"
    end
  end

  test "class form lists managers with genre authorization as owners" do
    manager = User.create!(name: "带班型管理员", password: "password")
    UserCampuse.create!(
      user: manager, campuse: campuses(:campuse_1), role: "manager",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    get drawer_admin_semester_klasses_path(kind: "new")

    assert_response :success
    assert_select "select[name='semester_klass[grade_director_id]'] option[value='#{manager.id}']", text: /带班型管理员/
  end

  test "class form quick adds students inline without a modal" do
    get drawer_admin_semester_klasses_path(kind: "new")

    assert_response :success
    assert_select "[data-controller='student-multiselect'][data-student-multiselect-quick-add-url-value='#{quick_create_admin_students_path}']"
    assert_select "[data-student-multiselect-target='quickAdd']", text: "快速添加学员"
    assert_select "dialog#quick-student-modal", count: 0
  end

  test "class form exposes grade subject times for auto-fill" do
    GradeSubject.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_next),
      grade: grades(:grade_7), subject: subjects(:math), times: 20
    )

    get drawer_admin_semester_klasses_path(kind: "new")

    assert_response :success
    assert_select "form[data-controller='klass-times']"
    assert_select "form[data-controller='klass-times'][data-klass-times-teacher-locks-subject-value='true']"
    assert_select "input[type='radio'][data-klass-times-target='grade'][data-action='change->klass-times#apply']", 3
    assert_select "input[type='radio'][data-klass-times-target='grade'][checked][value='#{grades(:grade_7).id}']", 1
    assert_select "input[type='radio'][name='semester_klass[genre]'][checked][value='TG']"
    assert_select "input[type='radio'][name='semester_klass[genre]']", 5
    assert_select "input[type='radio'][name='semester_klass[phase]'][checked][aria-label='第一阶段']"
    assert_select "input[type='radio'][name='semester_klass[phase]']", 2
    assert_select "select[data-klass-times-target='teacher'][data-action='change->klass-times#apply']"
    assert_select "select[data-klass-times-target='teacher'] option[value='']", text: "暂不指定"
    assert_select "input#klass_new_teacher_search[required]", count: 0
    assert_select "select[name='semester_klass[subject_id]'][data-klass-times-target='subject'][required]"
    assert_select "select[name='semester_klass[subject_id]'] option[value='#{subjects(:math).id}']"
    assert_select "select[name='semester_klass[subject_id]'] option[value='#{subjects(:eng).id}']"
    assert_select "input[data-klass-times-target='times']"
    assert_operator response.body.index("semester_klass[subject_id]"), :<, response.body.index("semester_klass[teacher_id]")

    form = Nokogiri::HTML(response.body).at_css("form[data-controller='klass-times']")
    times = JSON.parse(form["data-klass-times-times-value"])
    assert_equal 16, times[semesters(:semester_current).id.to_s]["7-1"]
    assert_equal 20, times[semesters(:semester_next).id.to_s]["7-1"]
    scopes = JSON.parse(form["data-klass-times-teacher-scopes-value"])
    assert_equal({ "g" => [ grades(:grade_7).id ], "n" => [ "TG" ] }, scopes[teachers(:teacher_7_tg).id.to_s])
    teacher_subjects = JSON.parse(form["data-klass-times-subjects-value"])
    assert_equal subjects(:math).id, teacher_subjects[teachers(:teacher_7_tg).id.to_s]
    assert_equal subjects(:eng).id, teacher_subjects[teachers(:eng_teacher_1).id.to_s]
  end

  test "show offers batch start defaulting to the first unstarted course" do
    sk = semester_klasses(:sk_math_2)

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "form[action='#{start_through_admin_semester_klass_courses_path(sk)}']" do
      assert_select "select[name='through_seq'] option[selected]", text: "第 1 课"
      assert_select "input[name='start_date'][value='#{Date.today}']"
      assert_select "input[name='interval_days'][value='7']"
    end
    assert_select "button", text: /开第 \d+ 课/, count: 0
    assert_select "thead th", text: /未开课/, minimum: 1
  end

  test "transfer drawer exposes enrolled class ids and filters" do
    sk = semester_klasses(:sk_math_2)
    target = semester_klasses(:sk_math_3)
    KlassStudent.create!(semester_klass: target, student: students(:student_7_1), status: "in")
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    course.attendances.create!(klass_student: klass_students(:ks_2), status: "normal")

    get admin_semester_klass_path(sk)

    assert_response :success
    checkbox = Nokogiri::HTML(response.body).at_css("input[data-ks-id='#{klass_students(:ks_2).id}']")
    assert_includes checkbox["data-enrolled-target-ids"].split(","), target.id.to_s
    button = Nokogiri::HTML(response.body).at_css("button[data-attendance-select-target='transferButton']")
    assert_equal sk.subject_id.to_s, button["data-transfer-subject-id"]
    assert_select "select#transfer_subject_filter"
    assert_select "select#transfer_genre_filter"
    assert_select "label[data-transfer-drawer-target='option'][data-class-id='#{target.id}'][data-subject-id='#{target.subject_id}']"
  end

  test "show lists quit students with a reinstate action" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student: ks, status: "normal")
    attendance.mark_quit!

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "summary", text: /转出 \/ 退课学员 1 人/
    assert_select "li", text: /第 1 课起/
    assert_select "form[action='#{reinstate_admin_semester_klass_klass_student_path(sk, ks)}'] button", text: "撤销"
  end

  test "show does not offer undo for transferred students and names the target class" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    target = semester_klasses(:sk_math_3)
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student: ks, status: "normal")
    attendance.mark_transfer!
    attendance.update!(transfer_target_klass_id: target.id)

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "summary", text: /转出 \/ 退课学员 1 人/
    assert_select "form[action='#{reinstate_admin_semester_klass_klass_student_path(sk, ks)}']", count: 0
    assert_match "已转入 #{target.name}", response.body
  end

  test "show preserves source attendance after a real transfer and still names the target" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    target = semester_klasses(:sk_math_3)
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student: ks, status: "normal")
    target.courses.find_by!(seq: 1).update!(start_date: Date.current)

    put transfer_batch_admin_semester_klass_klass_students_path(sk),
      params: { ids: [ ks.id ], course_id: course.id, target_semester_klass_id: target.id }

    # 转出课次本身记为「转出」，转出目标记录在其中
    assert_equal "transfer", attendance.reload.status
    assert_equal target.id, attendance.transfer_target_klass_id

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_match "已转入 #{target.name}", response.body
    assert_select "li", text: /第 1 课起/
    ks = klass_students(:ks_2)
    assert_select "tr#klass_student_#{ks.id} [data-student-tag-group='status'] span.badge.badge-outline.badge-neutral.badge-xs", text: "转出"
  end

  test "show does not offer rejoin for a transferred attendance card" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student: ks, status: "normal")
    attendance.mark_transfer!

    card = attendance_card(sk, course, ks)
    assert_includes card.text, "已转出，不可撤销"
    assert_not_includes card.text, "重新加入"
    assert_equal 0, card.css("form[action*='status=rejoin']").size
  end

  test "show leaves a historical transfer card unannotated after the student returns" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student: ks, status: "normal")
    attendance.mark_transfer!
    ks.reload.update!(status: :in)

    card = attendance_card(sk, course, ks)
    assert_not_includes card.text, "已转出，不可撤销"
    assert_not_includes card.text, "重新加入"
  end

  test "show keeps leave corrections in the card and leave/transfer in the toolbar" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    course.attendances.create!(klass_student: klass_students(:ks_2), status: "personal_leave")

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select ".join .join-item[data-attendance-select-target='quitButton']", text: "退课"
    assert_select ".join .join-item[data-attendance-select-target='transferButton']", text: "转出"

    card = attendance_card(sk, course, klass_students(:ks_2))
    assert_includes card.text, "补课销假"
    assert_not_includes card.text, "退课"
    assert_not_includes card.text, "转出"
  end

  test "show does not offer filled for quit or transferred students" do
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student: ks, status: "normal")
    attendance.mark_quit!

    card = attendance_card(sk, course, ks)
    assert_includes card.text, "请在班级底部"
    assert_equal 0, card.css("form[action*='status=rejoin']").size
    assert_not_includes card.text, "补课销假"
  end

  test "show disables transfer when the class has no started course" do
    sk = semester_klasses(:sk_math_2)

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "button[data-attendance-select-target='transferButton'][data-transfer-available='false'][data-has-targets='true'][disabled]", text: "转出"
  end

  test "show disables transfer when the class has no target class" do
    sk = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_9), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 9, times: 1
    )
    ks = KlassStudent.create!(semester_klass: sk, student: students(:student_9_1), status: "in")
    course = sk.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    course.attendances.create!(klass_student: ks, status: "normal")

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "button[data-attendance-select-target='transferButton'][data-has-targets='false'][disabled]", text: "转出"
    assert_select "[data-action='transfer-drawer#open']", count: 0
  end

  test "show offers an open class entry next to the class actions" do
    sk = semester_klasses(:sk_math_2)

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "label[for='drawer-klass-new'].drawer-button", text: "开班"
    assert_select "label[for='drawer-klass-show'].drawer-button", text: "编辑班级"
    assert_select "#drawer-klass-new"
    assert_select "[data-drawer-lazy-src-value='#{drawer_admin_semester_klasses_path(kind: "new")}']"
    assert_select "form[action='#{admin_semester_klasses_path}']", count: 0

    get drawer_admin_semester_klasses_path(kind: "new")
    assert_response :success
    assert_select "form[action='#{admin_semester_klasses_path}'][method='post'] input[type='radio'][name='semester_klass[phase]']"
    assert_select "form[data-turbo-frame='_top']"
    assert_select "[data-controller='student-multiselect'] input[data-student-multiselect-target='input']", minimum: 1
  end

  test "show offers a delete button until the class starts courses" do
    sk = semester_klasses(:sk_math_3)

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "a[href='#{export_attendance_admin_semester_klass_path(sk)}']", text: /导出考勤/
    assert_select "form[action='#{admin_semester_klass_path(sk)}'] input[name='_method'][value='delete']"
    assert_select "button[data-turbo-confirm*='确定删除班级']", text: "删除班级"
  end

  test "show still offers delete after a course has started" do
    sk = semester_klasses(:sk_math_2)
    sk.courses.find_by!(seq: 1).start!

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "span.btn-disabled[title*='不能删除']", count: 0
    assert_select "button[data-turbo-confirm*='确定删除班级']", text: "删除班级"
  end

  test "destroy removes an unstarted class together with its enrollments" do
    sk = semester_klasses(:sk_math_2)
    assert sk.all_klass_students.exists?

    assert_difference -> { SemesterKlass.count }, -1 do
      assert_difference -> { KlassStudent.unscoped.count }, -1 do
        delete admin_semester_klass_path(sk)
      end
    end

    assert_redirected_to admin_semester_klasses_path
    assert_match "已删除班级", flash[:notice]
    assert_equal 0, Course.where(semester_klass_id: sk.id).count
  end

  test "destroy removes a class even after its courses have started" do
    sk = semester_klasses(:sk_math_2)
    sk.courses.find_by!(seq: 1).start!
    assert sk.courses.joins(:attendances).exists?

    assert_difference -> { SemesterKlass.count }, -1 do
      assert_difference -> { Course.count }, -sk.courses.count do
        assert_difference -> { Attendance.count }, -sk.courses.joins(:attendances).count do
          delete admin_semester_klass_path(sk)
        end
      end
    end

    assert_redirected_to admin_semester_klasses_path
    assert_match "已删除班级", flash[:notice]
  end

  # 下学期仅可删「无学员且未开课」的准备班（勿以有未开课课次拦删）；有学员拒删；历史拒删
  test "preparing semester empty class can be deleted" do
    sk = SemesterKlass.create!(
      semester: semesters(:semester_next), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 61, times: 1
    )

    assert_difference -> { SemesterKlass.count }, -1 do
      delete admin_semester_klass_path(sk)
    end
    assert_redirected_to admin_semester_klasses_path
    assert_match "已删除班级", flash[:notice]
  end

  test "preparing semester empty class can be deleted by another same-grade director" do
    director = create_grade_director(genres: [ "TG" ])
    peer = create_grade_director(genres: [ "JY" ])
    sk = SemesterKlass.create!(
      semester: semesters(:semester_next), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", seq: 61, times: 1, grade_director: peer
    )
    sign_in_as director

    assert_difference -> { SemesterKlass.count }, -1 do
      delete admin_semester_klass_path(sk)
    end
    assert_redirected_to admin_semester_klasses_path
    assert_match "已删除班级", flash[:notice]
  end

  test "grade director cannot delete a preparing class in an unauthorized grade" do
    director = create_grade_director(genres: [ "TG" ])
    sk = SemesterKlass.create!(
      semester: semesters(:semester_next), campuse: campuses(:campuse_1),
      grade: grades(:grade_8), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", seq: 61, times: 1
    )
    sign_in_as director

    assert_no_difference -> { SemesterKlass.count } do
      delete admin_semester_klass_path(sk)
    end
    assert_response :not_found
  end

  test "preparing semester class with students cannot be deleted" do
    sk = SemesterKlass.create!(
      semester: semesters(:semester_next), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 61, times: 1
    )
    KlassStudent.create!(semester_klass: sk, student: students(:student_7_1), status: "in")

    assert_no_difference -> { SemesterKlass.count } do
      delete admin_semester_klass_path(sk)
    end
    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "该班级已有学员或已开课，不能删除；请先移出预分班学员。", flash[:alert]
  end

  test "historical semester classes cannot be deleted" do
    sk = semester_klasses(:sk_math_1)

    assert_no_difference -> { SemesterKlass.count } do
      delete admin_semester_klass_path(sk)
    end
    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "历史学期已锁定，不能删除。", flash[:alert]
  end

  test "transfer drawer orders target classes by phase, genre and seq" do
    sk = semester_klasses(:sk_math_2)
    SemesterKlass.create!(
      semester: sk.semester, campuse: sk.campuse, grade: sk.grade, subject: sk.subject,
      teacher: sk.teacher, genre: "JY", seq: 1, times: 2, phase: 1
    )
    SemesterKlass.create!(
      semester: sk.semester, campuse: sk.campuse, grade: sk.grade, subject: sk.subject,
      teacher: sk.teacher, genre: "JY", seq: 1, times: 2, phase: 2
    )

    get admin_semester_klass_path(sk)

    assert_response :success
    names = Nokogiri::HTML(response.body)
      .css("label[data-transfer-drawer-target='option'] > span > span:first-child")
      .map { |span| span.text.strip }
    # 一期：提高班在前、精英班在后；二期整体排在一期之后
    assert_equal [ "一期7数提3", "一期7数精1", "二期7数精1" ], names.select { |name| name.match?(/\A(一期|二期)7数/) }
  end

  test "index colors the genre badge by genre" do
    sk = semester_klasses(:sk_math_2)
    SemesterKlass.create!(
      semester: sk.semester, campuse: sk.campuse, grade: sk.grade, subject: sk.subject,
      teacher: sk.teacher, genre: "JY", seq: 1, times: 2
    )

    get admin_semester_klasses_path

    assert_response :success
    assert_select "a.wt-surface span.badge.badge-primary", text: "提高班", minimum: 1
    assert_select "a.wt-surface span.badge.badge-secondary", text: "精英班", minimum: 1
  end

  test "index sorts class cards by phase, genre and seq" do
    sk = semester_klasses(:sk_math_2)
    SemesterKlass.create!(
      semester: sk.semester, campuse: sk.campuse, grade: sk.grade, subject: sk.subject,
      teacher: sk.teacher, genre: "JY", seq: 1, times: 2, phase: 1
    )
    SemesterKlass.create!(
      semester: sk.semester, campuse: sk.campuse, grade: sk.grade, subject: sk.subject,
      teacher: sk.teacher, genre: "JY", seq: 1, times: 2, phase: 2
    )

    get admin_semester_klasses_path

    assert_response :success
    names = Nokogiri::HTML(response.body).css("a.wt-surface p.text-base.font-semibold").map { |p| p.text.strip }
    assert_equal [ "一期7数提2", "一期7数提3", "一期7数精1", "二期7数精1" ],
      names.select { |name| name.match?(/\A(一期|二期)7数/) }
  end

  test "index filters class cards by phase and genre" do
    sk = semester_klasses(:sk_math_2)
    phase_two = SemesterKlass.create!(
      semester: sk.semester, campuse: sk.campuse, grade: sk.grade, subject: sk.subject,
      teacher: sk.teacher, genre: "JY", seq: 1, times: 2, phase: 2
    )

    get admin_semester_klasses_path(q: { phase_in: [ 2 ] })

    assert_response :success
    assert_select "input[name='q[phase_in][]'][value='2'][checked]"
    names = Nokogiri::HTML(response.body).css("a.wt-surface p.text-base.font-semibold").map { |p| p.text.strip }
    assert_equal [ phase_two.name ], names.select { |name| name.match?(/\A(一期|二期)7数/) }

    get admin_semester_klasses_path(q: { genre_in: [ "TG" ] })
    names = Nokogiri::HTML(response.body).css("a.wt-surface p.text-base.font-semibold").map { |p| p.text.strip }
    assert_not_includes names, phase_two.name
    assert_includes names, sk.name
  end

  test "class menu orders classes by phase, genre and seq" do
    sk = semester_klasses(:sk_math_2)
    SemesterKlass.create!(
      semester: sk.semester, campuse: sk.campuse, grade: sk.grade, subject: sk.subject,
      teacher: sk.teacher, genre: "JY", seq: 1, times: 2, phase: 2
    )

    get admin_semester_klass_path(sk)

    assert_response :success
    names = Nokogiri::HTML(response.body).css("ul.menu a > span:first-child").map { |span| span.text.strip }
    assert_equal [ "一期7数提2", "一期7数提3", "二期7数精1" ], names.select { |name| name.match?(/\A(一期|二期)7数/) }
  end

  test "show renders the class menu with the current class active" do
    sk = semester_klasses(:sk_math_2)
    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "a.menu-active[aria-current='page']", text: /#{sk.name}/
    assert_select "a[href='#{export_attendance_admin_semester_klass_path(sk)}']", text: /导出考勤/
    assert_select "dialog#remove-modal", text: /历史考勤会保留/
    assert_select "summary", text: /七年级/
    assert_select "summary", text: /数学/
    # 同年级同科目下的其他班级也出现在菜单里，便于切换
    assert_select "a[href='#{admin_semester_klass_path(semester_klasses(:sk_math_3))}']"
  end

  test "exports one attendance sheet per class in a single workbook" do
    grade_8_klass = SemesterKlass.create!(
      campuse: campuses(:campuse_1),
      semester: semesters(:semester_current),
      grade: grades(:grade_8),
      subject: subjects(:math),
      teacher: teachers(:math_teacher_1),
      genre: "TG",
      seq: 1,
      times: 2
    )

    get export_attendances_admin_semester_klasses_path

    assert_response :success
    assert_equal "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", response.media_type
    assert_match(/attachment/, response.headers["Content-Disposition"])
    assert response.body.start_with?("PK")

    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    sheets = workbook.read("xl/workbook.xml").force_encoding("UTF-8")
    assert_includes sheets, "七年级-#{semester_klasses(:sk_math_2).name}"
    assert_includes sheets, "八年级-#{grade_8_klass.name}"

    strings = workbook.read("xl/sharedStrings.xml").force_encoding("UTF-8")
    assert_includes strings, "学员"
    assert_includes strings, semester_klasses(:sk_math_2).klass_students.first.student.name
  end

  test "exports the attendance sheet as xlsx" do
    sk = semester_klasses(:sk_math_2)
    get export_attendance_admin_semester_klass_path(sk)

    assert_response :success
    assert_equal "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", response.media_type
    assert_match(/attachment/, response.headers["Content-Disposition"])
    assert response.body.start_with?("PK")

    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    strings = workbook.read("xl/sharedStrings.xml").force_encoding("UTF-8")
    assert_includes strings, sk.name
    assert_includes strings, sk.klass_students.first.student.name
    assert_includes strings, "学员"
  end

  test "attendance export header shows teacher and schedule and footer shows signatures count and dates" do
    sk = semester_klasses(:sk_math_2)
    slot = TimeSlot.create!(campuse: campuses(:campuse_1), start_time: "13:30", end_time: "16:00")
    sk.update!(time_slot: slot, classroom: classrooms(:one))
    first_course, second_course = sk.courses.order(:seq).first(2)
    first_course.start!(Date.new(2026, 9, 5))
    second_course.start!(Date.new(2026, 9, 12))
    klass_student = sk.klass_students.first
    second_course.attendances.find_by!(klass_student: klass_student).mark_absent!

    get export_attendance_admin_semester_klass_path(sk)

    assert_response :success
    file = Tempfile.new([ "attendance-sheet", ".xlsx" ])
    file.binmode
    file.write(response.body)
    file.close
    sheet = Roo::Excelx.new(file.path).sheet(0)

    assert_equal (
      "#{sk.semester.name}点到表(#{sk.name}【周六下午1:30-4:00】（A101)#{sk.teacher.name}"
    ), sheet.row(1).compact.join

    labels = sheet.column(1)[4..7]
    assert_equal [ "任课老师签名", "点到老师签名", "实到人数", "上课日期" ], labels
    assert_equal [ nil, nil ], sheet.row(5)[1, 2]
    assert_equal [ nil, nil ], sheet.row(6)[1, 2]
    assert_equal [ 1, 0 ], sheet.row(7)[1, 2]
    assert_equal [ "2026-09-05", "2026-09-12" ], sheet.row(8)[1, 2]
  ensure
    file&.unlink
  end

  test "exports only the selected semester's classes" do
    get export_attendances_admin_semester_klasses_path(semester_id: semesters(:semester_previous).id)

    assert_response :success
    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    sheets = workbook.read("xl/workbook.xml").force_encoding("UTF-8")
    assert_includes sheets, semester_klasses(:sk_math_1).name
    assert_not_includes sheets, semester_klasses(:sk_math_2).name
  end

  test "exports a class from another semester" do
    sk = semester_klasses(:sk_math_1)

    get export_attendance_admin_semester_klass_path(sk)

    assert_response :success
    assert_equal "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", response.media_type
    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    strings = workbook.read("xl/sharedStrings.xml").force_encoding("UTF-8")
    assert_includes strings, sk.name
  end

  test "copy_create can copy a class into the next semester" do
    next_semester = semesters(:semester_next)
    source = semester_klasses(:sk_math_2)
    Reservation.create!(
      student: students(:student_7_2), semester: next_semester, subject: source.subject,
      grade: source.grade, genre: source.genre, source_semester: source.semester, source_semester_klass: source
    )

    assert_difference -> { SemesterKlass.count }, 1 do
      post copy_create_admin_semester_klasses_path, params: {
        target_semester_id: next_semester.id,
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 88, times: 2
        }
      }
    end

    sk = SemesterKlass.order(:id).last
    assert_equal next_semester.id, sk.semester_id
    assert_equal source, sk.source_semester_klass
    assert sk.klass_students.exists?(student_id: students(:student_7_2).id)
    assert_redirected_to admin_semester_klass_path(sk)
  end

  private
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

  public

  test "create adds selected students from the chosen lesson" do
    assert_difference -> { KlassStudent.count }, 1 do
      post admin_semester_klasses_path, params: {
        student_ids: [ students(:student_7_4).id ],
        join_course_seq: 2,
        semester_klass: {
          semester_id: semesters(:semester_current).id,
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          campuse_id: campuses(:campuse_1).id,
          genre: "JY", seq: 55, times: 3
        }
      }
    end

    sk = SemesterKlass.order(:id).last
    ks = sk.klass_students.find_by!(student_id: students(:student_7_4).id)
    assert_equal "absent", sk.courses.find_by!(seq: 1).attendances.find_by!(klass_student: ks).status
  end

  test "create reports students skipped for a grade mismatch instead of silently dropping them" do
    post admin_semester_klasses_path, params: {
      student_ids: [ students(:student_8_1).id ], # 八年级，与本班（七年级）不符
      semester_klass: {
        semester_id: semesters(:semester_current).id,
        grade_id: grades(:grade_7).id,
        teacher_id: teachers(:math_teacher_1).id,
        campuse_id: campuses(:campuse_1).id,
        genre: "JY", seq: 56, times: 3
      }
    }

    sk = SemesterKlass.order(:id).last
    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "1 人因年级与班级不符未加入", flash[:notice]
    assert_not sk.klass_students.exists?(student_id: students(:student_8_1).id)
  end

  test "adding a student already in another same-subject class joins with a confirmation notice" do
    student = students(:student_7_1)
    # 该学员当前学期已在 sk_math_2（数学），相对 sk_math_3 属于同科目其他班
    assert student.enrolled_in_same_subject?(semester_klasses(:sk_math_3))

    assert_difference -> { SemesterKlass.count }, 1 do
      post admin_semester_klasses_path, params: {
        student_ids: [ student.id ],
        semester_klass: {
          semester_id: semesters(:semester_current).id,
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 58, times: 2
        }
      }
    end

    created = SemesterKlass.order(:id).last
    assert created.klass_students.exists?(student_id: student.id)
    assert_match "#{student.name} 已在同学期同科目其他班，已一并加入，请确认", flash[:notice]
  end

  test "index renders the student picker for the new class form" do
    get admin_semester_klasses_path

    assert_response :success
    # 开班抽屉按需加载，列表页不再内联渲染全部学员
    assert_select "[data-drawer-lazy-src-value='#{drawer_admin_semester_klasses_path(kind: "new", semester_id: semesters(:semester_current).id)}']"

    get drawer_admin_semester_klasses_path(kind: "new")

    assert_response :success
    assert_select "[data-controller='student-multiselect'][data-student-multiselect-grade-selector-value='#klass_new_semester_klass_grade_id']"
    assert_select "input[type='search'][data-student-multiselect-target='input']"
    assert_select "input[name='join_course_seq'][value='1']"
    assert_select "input#klass_new_student_#{students(:student_7_4).id}"
    assert_select "textarea[name='semester_klass[students_text]']", count: 0
  end

  test "create" do
    assert_difference -> { SemesterKlass.count }, 1 do
      post admin_semester_klasses_path, params: { semester_klass: {
        semester_id: semesters(:semester_current).id,
        grade_id: grades(:grade_7).id,
        teacher_id: teachers(:math_teacher_1).id,
        campuse_id: campuses(:campuse_1).id,
        genre: "JY", seq: 99, times: 3
      } }
    end
    sk = SemesterKlass.last
    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal 3, sk.courses.count
    assert_equal [ 1, 2, 3 ], sk.courses.order(:seq).pluck(:seq)
  end

  test "create rejects a teacher without the grade / genre grant" do
    assert_no_difference -> { SemesterKlass.count } do
      post admin_semester_klasses_path, params: { semester_klass: {
        semester_id: semesters(:semester_current).id,
        grade_id: grades(:grade_8).id,
        teacher_id: teachers(:teacher_7_tg).id,
        campuse_id: campuses(:campuse_1).id,
        genre: "TG", seq: 98, times: 3
      } }
    end

    assert_redirected_to admin_semester_klasses_path
    assert_match "该教师没有该年级 / 班型的带课权限", flash[:alert]
  end

  test "create allows opening a class without a teacher when a subject is selected" do
    assert_difference -> { SemesterKlass.count }, 1 do
      post admin_semester_klasses_path, params: { semester_klass: {
        semester_id: semesters(:semester_current).id,
        grade_id: grades(:grade_8).id,
        subject_id: subjects(:eng).id,
        teacher_id: "",
        genre: "JY", times: "", day_type: ""
      } }
    end

    sk = SemesterKlass.order(:id).last
    assert_nil sk.teacher
    assert_equal subjects(:eng), sk.subject
    assert_equal 12, sk.times
    assert sk.name.start_with?("一期8英精")
    assert_redirected_to admin_semester_klass_path(sk)
  end

  test "create requires a subject when no teacher is selected" do
    assert_no_difference -> { SemesterKlass.count } do
      post admin_semester_klasses_path, params: { semester_klass: {
        semester_id: semesters(:semester_current).id,
        grade_id: grades(:grade_7).id,
        teacher_id: "",
        genre: "JY", times: 2
      } }
    end

    assert_redirected_to admin_semester_klasses_path(semester_id: semesters(:semester_current).id)
    assert_match "请选择科目", flash[:alert]
  end

  test "create prefers the selected teacher's subject when both teacher and subject are submitted" do
    assert_difference -> { SemesterKlass.count }, 1 do
      post admin_semester_klasses_path, params: { semester_klass: {
        semester_id: semesters(:semester_current).id,
        grade_id: grades(:grade_7).id,
        teacher_id: teachers(:math_teacher_1).id,
        subject_id: subjects(:eng).id,
        genre: "JY", times: 2
      } }
    end

    sk = SemesterKlass.order(:id).last
    assert_equal teachers(:math_teacher_1), sk.teacher
    assert_equal subjects(:math), sk.subject
  end

  test "teacherless class renders pages and can be assigned or cleared later" do
    sk = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: nil,
      genre: "TG", seq: 88, times: 2
    )

    get admin_semester_klasses_path
    assert_response :success
    assert_match "未指定教师", response.body

    get admin_semester_klass_path(sk)
    assert_response :success
    assert_match "未指定教师", response.body

    get drawer_admin_semester_klasses_path(kind: "edit", id: sk.id)
    assert_response :success
    assert_select "input#klass_#{sk.id}_teacher_search[required]", count: 0
    assert_select "select[name='semester_klass[subject_id]'] option[selected][value='#{sk.subject_id}']"

    patch admin_semester_klass_path(sk), params: { semester_klass: {
      teacher_id: teachers(:math_teacher_1).id, subject_id: subjects(:eng).id
    } }
    assert_redirected_to admin_semester_klass_path(sk)
    sk.reload
    assert_equal teachers(:math_teacher_1), sk.teacher
    assert_equal subjects(:math), sk.subject

    patch admin_semester_klass_path(sk), params: { semester_klass: {
      teacher_id: "", subject_id: sk.subject_id
    } }
    assert_redirected_to admin_semester_klass_path(sk)
    sk.reload
    assert_nil sk.teacher
    assert_equal subjects(:math), sk.subject
  end

  test "create still accepts the teacher whose grants match" do
    assert_difference -> { SemesterKlass.count }, 1 do
      post admin_semester_klasses_path, params: { semester_klass: {
        semester_id: semesters(:semester_current).id,
        grade_id: grades(:grade_7).id,
        teacher_id: teachers(:teacher_7_tg).id,
        campuse_id: campuses(:campuse_1).id,
        genre: "TG", seq: 97, times: 3
      } }
    end
  end

  test "create refuses a semester from another campus instead of falling back" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(
      name: "其他学期", seq: 88
    )

    assert_no_difference -> { SemesterKlass.count } do
      post admin_semester_klasses_path, params: { semester_klass: {
        semester_id: other_semester.id,
        campuse_id: other_campuse.id,
        grade_id: grades(:grade_7).id,
        teacher_id: teachers(:math_teacher_1).id,
        genre: "JY", seq: 98, times: 1
      } }
    end

    assert_redirected_to admin_semester_klasses_path
    assert_match "不属于当前校区", flash[:alert]
  end

  test "create refuses backfilling a class into a historical semester" do
    previous = semesters(:semester_previous)

    assert_no_difference -> { SemesterKlass.count } do
      post admin_semester_klasses_path, params: { semester_klass: {
        semester_id: previous.id,
        grade_id: grades(:grade_7).id,
        teacher_id: teachers(:math_teacher_1).id,
        campuse_id: campuses(:campuse_1).id,
        genre: "JY", seq: 77, times: 2
      } }
    end

    assert_redirected_to admin_semester_klasses_path
    assert_match "已锁定只读", flash[:alert]
  end

  test "create can open a class in the next semester from the current semester" do
    next_semester = semesters(:semester_next)

    assert_difference -> { SemesterKlass.count }, 1 do
      post admin_semester_klasses_path, params: { semester_klass: {
        semester_id: next_semester.id,
        grade_id: grades(:grade_7).id,
        teacher_id: teachers(:math_teacher_1).id,
        campuse_id: campuses(:campuse_1).id,
        genre: "JY", seq: 78, times: 2
      } }
    end

    sk = SemesterKlass.order(:id).last
    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal next_semester, sk.semester
    assert_equal [ 1, 2 ], sk.courses.order(:seq).pluck(:seq)
  end

  test "create in the next semester uses that semester's configured times" do
    GradeSubject.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_next),
      grade: grades(:grade_7), subject: subjects(:math), times: 20
    )

    post admin_semester_klasses_path, params: { semester_klass: {
      semester_id: semesters(:semester_next).id,
      grade_id: grades(:grade_7).id,
      teacher_id: teachers(:math_teacher_1).id,
      campuse_id: campuses(:campuse_1).id,
      genre: "JY", seq: 79, times: ""
    } }

    assert_equal 20, SemesterKlass.order(:id).last.times
  end

  test "create rejects a semester beyond the next semester" do
    beyond = campuses(:campuse_1).semesters.create!(name: "下下学期", seq: 4, calendar_type: "weekend")

    assert_no_difference -> { SemesterKlass.count } do
      post admin_semester_klasses_path, params: { semester_klass: {
        semester_id: beyond.id,
        grade_id: grades(:grade_7).id,
        teacher_id: teachers(:math_teacher_1).id,
        campuse_id: campuses(:campuse_1).id,
        genre: "JY", seq: 80, times: 2
      } }
    end

    assert_redirected_to admin_semester_klasses_path
    assert_match "该学期为更晚的未来学期", flash[:alert]
  end

  test "index hides 开班 when viewing a historical semester" do
    get admin_semester_klasses_path(q: { semester_id_eq: semesters(:semester_previous).id })

    assert_response :success
    assert_select "label[for='drawer-klass-new']", count: 0
  end

  test "index offers 开班 when viewing the next semester" do
    get admin_semester_klasses_path(q: { semester_id_eq: semesters(:semester_next).id })

    assert_response :success
    assert_select "label[for='drawer-klass-new']", text: "开班"
    assert_select "[data-drawer-lazy-src-value='#{drawer_admin_semester_klasses_path(kind: "new", semester_id: semesters(:semester_next).id)}']"
  end

  # 阶段3：历史视图保留复制视图入口、去掉批量编辑；准备视图相反（只可排课级批量编辑）
  test "historical semester view hides batch edit and offers copy view" do
    get admin_semester_klasses_path(q: { semester_id_eq: semesters(:semester_previous).id })

    assert_response :success
    assert_select "a", text: "批量编辑", count: 0
    assert_select "a", text: "复制视图", minimum: 1
  end

  test "preparing semester view offers batch edit without copy view" do
    get admin_semester_klasses_path(q: { semester_id_eq: semesters(:semester_next).id })

    assert_response :success
    assert_select "a", text: "批量编辑", minimum: 1
    assert_select "a", text: "复制视图", count: 0
  end

  test "batch edit table stays available in the preparing semester" do
    get admin_semester_klasses_path(q: { semester_id_eq: semesters(:semester_next).id }, edit: "1")

    assert_response :success
    assert_select "tr[id='klass_row_#{semester_klasses(:sk_math_n2).id}']", minimum: 1
  end

  test "batch edit table locks structural fields on preparing classes with students" do
    locked = semester_klasses(:sk_math_n2)
    empty = semester_klasses(:sk_math_n1)
    KlassStudent.create!(semester_klass: locked, student: students(:student_7_2), status: "in")

    get admin_semester_klasses_path(q: { semester_id_eq: semesters(:semester_next).id }, edit: "1")

    assert_response :success
    %w[grade_id phase subject_id genre].each do |field|
      assert_select "tr#klass_row_#{locked.id} select[name='semester_klass[#{field}]'][disabled]", count: 1
    end
    assert_select "tr#klass_row_#{locked.id} input[name='semester_klass[times]'][disabled]", count: 1
    assert_select "tr#klass_row_#{locked.id} select[name='semester_klass[classroom_id]']:not([disabled])", count: 1
    # 下学期空班仍可完整编辑
    assert_select "tr#klass_row_#{empty.id} select[name='semester_klass[grade_id]']:not([disabled])", count: 1
    assert_select "tr#klass_row_#{empty.id} select[name='semester_klass[subject_id]']:not([disabled])", count: 1
    assert_select "tr#klass_row_#{empty.id} select[name='semester_klass[genre]']:not([disabled])", count: 1
    assert_select "tr#klass_row_#{empty.id} input[name='semester_klass[times]']:not([disabled])", count: 1
  end

  test "batch edit table disables all fields for an executed preparing class" do
    sk = semester_klasses(:sk_math_n2)
    sk.create_courses
    sk.courses.first.update!(start_date: Date.current)

    get admin_semester_klasses_path(q: { semester_id_eq: semesters(:semester_next).id }, edit: "1")

    assert_response :success
    assert_select "tr#klass_row_#{sk.id} select[disabled]", count: 8
    assert_select "tr#klass_row_#{sk.id} input[name='semester_klass[seq]'][disabled]", count: 1
    assert_select "tr#klass_row_#{sk.id} input[name='semester_klass[times]'][disabled]", count: 1
    assert_select "tr#klass_row_#{sk.id} select[name='semester_klass[teacher_id]'][title*='已有开课']", count: 1
  end

  # 阶段3：详情页徽标与入口按学期状态区分
  test "show marks a preparing class with the preparing badge" do
    sk = semester_klasses(:sk_math_n2)

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select ".badge", text: "下学期 · 准备中"
    assert_select "label[for='drawer-klass-show']", text: "编辑班级"
    assert_select "label[for='drawer-klass-copy']", count: 0
  end

  test "show marks a historical class as locked with copy entry kept" do
    sk = semester_klasses(:sk_math_1)

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select ".badge", text: "历史 · 已锁定"
    assert_select "label[for='drawer-klass-show']", count: 0
    assert_select "label[for='drawer-klass-copy']", text: "复制班级"
  end

  test "edit drawer locks structural fields for a current class with students" do
    sk = semester_klasses(:sk_math_2)

    get drawer_admin_semester_klasses_path(kind: "edit", id: sk.id)

    assert_response :success
    assert_select "form[data-controller='klass-times'][data-klass-times-subject-locked-value='true']"
    assert_select "select[name='semester_klass[subject_id]'][disabled]"
    assert_select "input[name='semester_klass[times]'][disabled]"
    assert_select "input[name='semester_klass[genre]'][disabled]", count: 5
    assert_select "input[name='semester_klass[phase]'][disabled]", count: 2
    assert_select "input[name='semester_klass[grade_id]'][disabled]", minimum: 1
    assert_select "select[name='semester_klass[classroom_id]']:not([disabled])"
    assert_select "p", text: /班级已有学员，仅支持调整排课字段/
  end

  test "edit drawer allows structural fields for an empty current class" do
    sk = semester_klasses(:sk_math_3)

    get drawer_admin_semester_klasses_path(kind: "edit", id: sk.id)

    assert_response :success
    assert_select "form[data-controller='klass-times'][data-klass-times-subject-locked-value='false'][data-klass-times-teacher-locks-subject-value='false']"
    assert_select "select[name='semester_klass[subject_id]']:not([disabled])"
    assert_select "input[name='semester_klass[times]']:not([disabled])"
    assert_select "input[name='semester_klass[genre]']:not([disabled])", count: 5
    assert_select "input[name='semester_klass[phase]']:not([disabled])", count: 2
    assert_select "input[name='semester_klass[grade_id]']:not([disabled])", minimum: 1
    assert_select "p", text: /班级尚无学员/
  end

  test "edit drawer disables structural fields for a preparing class with students" do
    sk = semester_klasses(:sk_math_n2)
    KlassStudent.create!(semester_klass: sk, student: students(:student_7_2), status: "in")

    get drawer_admin_semester_klasses_path(kind: "edit", id: sk.id)

    assert_response :success
    assert_select "select[name='semester_klass[subject_id]'][disabled]"
    assert_select "input[name='semester_klass[times]'][disabled]"
    assert_select "select[name='semester_klass[classroom_id]']:not([disabled])"
    assert_select "p", text: /下学期班级已有学员/
  end

  test "edit drawer allows structural fields for an empty preparing class" do
    sk = semester_klasses(:sk_math_n2)

    get drawer_admin_semester_klasses_path(kind: "edit", id: sk.id)

    assert_response :success
    assert_select "select[name='semester_klass[subject_id]']:not([disabled])"
    assert_select "input[name='semester_klass[times]']:not([disabled])"
    assert_select "input[name='semester_klass[genre]']:not([disabled])"
    assert_select "input[name='semester_klass[phase]']:not([disabled])"
    assert_select "input[name='semester_klass[grade_id]']:not([disabled])"
    assert_select "p", text: /下学期班级尚无学员/
  end

  test "edit drawer refuses a historical class" do
    sk = semester_klasses(:sk_math_1)

    get drawer_admin_semester_klasses_path(kind: "edit", id: sk.id)

    assert_response :redirect
    assert_match "已锁定只读", flash[:alert]
  end

  test "copy drawer opens for a historical source class" do
    sk = semester_klasses(:sk_math_1)

    get drawer_admin_semester_klasses_path(kind: "copy", id: sk.id)

    assert_response :success
  end

  test "copy drawer refuses a preparing source class" do
    sk = semester_klasses(:sk_math_n2)

    get drawer_admin_semester_klasses_path(kind: "copy", id: sk.id)

    assert_response :redirect
    assert_match "下学期", flash[:alert]
  end

  test "drawer defaults the new class semester to the semester filter" do
    beyond = campuses(:campuse_1).semesters.create!(name: "下下学期", seq: 4, calendar_type: "weekend")

    get drawer_admin_semester_klasses_path(kind: "new", semester_id: semesters(:semester_next).id)

    assert_response :success
    assert_select "select[name='semester_klass[semester_id]'][data-klass-times-target='semester']"
    assert_select "select[name='semester_klass[semester_id]'] option[selected][value='#{semesters(:semester_next).id}']",
      text: semesters(:semester_next).name
    assert_select "select[name='semester_klass[semester_id]'] option[value='#{semesters(:semester_current).id}']"
    assert_select "select[name='semester_klass[semester_id]'] option[value='#{beyond.id}']", count: 0
    assert_select "input[type='hidden'][name='semester_klass[semester_id]']", count: 0
  end

  test "drawer defaults the new class semester to current without a filter" do
    get drawer_admin_semester_klasses_path(kind: "new")

    assert_response :success
    assert_select "select[name='semester_klass[semester_id]'] option[selected][value='#{semesters(:semester_current).id}']",
      text: semesters(:semester_current).name
  end

  test "drawer refuses a requested semester that cannot be opened" do
    beyond = campuses(:campuse_1).semesters.create!(name: "下下学期", seq: 4, calendar_type: "weekend")

    get drawer_admin_semester_klasses_path(kind: "new", semester_id: beyond.id)

    assert_redirected_to admin_semester_klasses_path(semester_id: beyond.id)
    assert_match "该学期为更晚的未来学期", flash[:alert]
  end

  test "manager only sees classes in authorized grades" do
    sign_in_as users(:two)

    get admin_semester_klasses_path
    assert_response :success
    assert_select "a[href='#{admin_semester_klass_path(semester_klasses(:sk_math_2))}']", count: 0

    get admin_semester_klass_path(semester_klasses(:sk_math_2))
    assert_response :not_found
  end

  test "manager cannot create a class in an unauthorized grade" do
    sign_in_as users(:two)

    assert_no_difference -> { SemesterKlass.count } do
      post admin_semester_klasses_path, params: { semester_klass: {
        grade_id: grades(:grade_7).id,
        teacher_id: teachers(:math_teacher_1).id,
        genre: "JY", seq: 97, times: 1
      } }
    end

    assert_redirected_to admin_semester_klasses_path
    assert_match "无权操作该年级", flash[:alert]
  end

  test "cannot view a class from another campus" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(name: "其他学期", seq: 1)
    sk = SemesterKlass.create!(
      campuse: other_campuse, semester: other_semester,
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 9, times: 1
    )

    get admin_semester_klass_path(sk)

    assert_response :not_found
  end

  test "create falls back to the configured times when blank" do
    grade_subjects(:one).update!(times: 20)

    post admin_semester_klasses_path, params: { semester_klass: {
      semester_id: semesters(:semester_current).id,
      grade_id: grades(:grade_7).id,
      teacher_id: teachers(:math_teacher_1).id,
      campuse_id: campuses(:campuse_1).id,
      genre: "JY", seq: 1, times: ""
    } }

    assert_equal 20, SemesterKlass.order(:id).last.times
  end

  test "create assigns the next seq when the combo already exists" do
    sk = semester_klasses(:sk_math_2)

    assert_difference -> { SemesterKlass.count }, 1 do
      post admin_semester_klasses_path, params: { semester_klass: {
        semester_id: sk.semester_id, grade_id: sk.grade_id,
        teacher_id: sk.teacher_id, campuse_id: sk.campuse_id,
        genre: sk.genre, seq: sk.seq, times: 3
      } }
    end

    created = SemesterKlass.order(:id).last
    assert_equal 5, created.seq
    assert_equal "一期7数提5", created.name
    assert_redirected_to admin_semester_klass_path(created)
  end

  test "create allows the same class combination in the other phase" do
    source = semester_klasses(:sk_math_2)

    assert_difference -> { SemesterKlass.count }, 1 do
      post admin_semester_klasses_path, params: { semester_klass: {
        semester_id: source.semester_id, grade_id: source.grade_id,
        teacher_id: source.teacher_id, campuse_id: source.campuse_id,
        genre: source.genre, times: 3, phase: 2
      } }
    end

    created = SemesterKlass.order(:id).last
    assert_equal 2, created.phase
    assert_equal "二期7数提1", created.name
    assert_redirected_to admin_semester_klass_path(created)
  end

  test "add_students adds selected students from the chosen lesson" do
    sk = semester_klasses(:sk_math_2)

    assert_difference -> { sk.klass_students.count }, 1 do
      post add_students_admin_semester_klass_path(sk), params: {
        student_ids: [ students(:student_7_3).id ],
        join_course_seq: 4
      }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已加入 1 名学员", flash[:notice]
    ks = sk.klass_students.find_by!(student_id: students(:student_7_3).id)
    # 第 4 课入班：之前的课次补记缺课，第 4 课尚未开课不生成考勤
    assert_equal "absent", sk.courses.find_by!(seq: 1).attendances.find_by!(klass_student_id: ks.id).status
    assert_nil sk.courses.find_by!(seq: 4).attendances.find_by(klass_student_id: ks.id)
  end

  test "add_students marks a matching pending reservation generated when manually adding a student" do
    sk = semester_klasses(:sk_math_n1)
    student = students(:student_7_2)
    reservation = Reservation.create!(
      student: student, semester: sk.semester, subject: sk.subject,
      grade: sk.grade, genre: "JY", teacher: teachers(:math_teacher_2),
      source_semester: semesters(:semester_current),
      source_semester_klass: semester_klasses(:sk_math_2)
    )

    post add_students_admin_semester_klass_path(sk), params: { student_ids: [ student.id ] }

    assert_redirected_to admin_semester_klass_path(sk)
    assert sk.klass_students.exists?(student_id: student.id)
    reservation.reload
    assert reservation.generated?
    assert_equal sk.id, reservation.semester_klass_id
    assert_equal sk.teacher_id, reservation.teacher_id
  end

  test "roster drawer lists only pending reservations matching the class semester grade and subject" do
    sk = semester_klasses(:sk_math_n1)
    enrolled_student = students(:student_7_4)
    KlassStudent.create!(semester_klass: sk, student: enrolled_student, status: "in")
    pending = Reservation.create!(
      student: students(:student_7_1), semester: sk.semester, subject: sk.subject,
      grade: sk.grade, genre: "TG", teacher: teachers(:math_teacher_1),
      source_semester: semesters(:semester_current),
      source_semester_klass: semester_klasses(:sk_math_2)
    )
    generated = Reservation.create!(
      student: students(:student_7_2), semester: sk.semester, subject: sk.subject,
      grade: sk.grade, genre: "TG", teacher: teachers(:math_teacher_1),
      semester_klass: semester_klasses(:sk_math_n2)
    )
    other_subject = Reservation.create!(
      student: students(:student_7_3), semester: sk.semester, subject: subjects(:eng),
      grade: sk.grade, genre: "TG", teacher: teachers(:eng_teacher_1)
    )
    other_grade = Reservation.create!(
      student: students(:student_8_1), semester: sk.semester, subject: sk.subject,
      grade: grades(:grade_8), genre: "TG", teacher: teachers(:math_teacher_1)
    )
    enrolled = Reservation.create!(
      student: enrolled_student, semester: sk.semester, subject: sk.subject,
      grade: sk.grade, genre: "TG", teacher: teachers(:math_teacher_1)
    )

    get drawer_admin_semester_klasses_path(kind: "roster", id: sk.id)

    assert_response :success
    assert_select "input[type='radio'][value='reservations']", count: 1
    assert_select "input[name='reservation_ids[]']", count: 1
    assert_select "input[name='reservation_ids[]'][value='#{pending.id}']", count: 1
    [ generated, other_subject, other_grade, enrolled ].each do |reservation|
      assert_select "input[name='reservation_ids[]'][value='#{reservation.id}']", count: 0
    end
  end

  test "roster drawer shows an empty hint for reservation mode when there are no matching reservations" do
    sk = semester_klasses(:sk_math_2)

    get drawer_admin_semester_klasses_path(kind: "roster", id: sk.id)

    assert_response :success
    assert_select "input[type='radio'][value='reservations']", count: 1
    assert_select "[data-student-add-mode-target='reservations']", text: /没有符合条件的待分班预留学员/
  end

  test "add_students enrolls a selected pending reservation and marks it generated" do
    sk = semester_klasses(:sk_math_n1)
    student = students(:student_7_2)
    reservation = Reservation.create!(
      student: student, semester: sk.semester, subject: sk.subject,
      grade: sk.grade, genre: "JY", teacher: teachers(:math_teacher_2),
      source_semester: semesters(:semester_current),
      source_semester_klass: semester_klasses(:sk_math_2)
    )

    assert_difference -> { sk.klass_students.count }, 1 do
      post add_students_admin_semester_klass_path(sk), params: { reservation_ids: [ reservation.id ] }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已加入 1 名学员", flash[:notice]
    assert sk.klass_students.exists?(student_id: student.id)
    reservation.reload
    assert reservation.generated?
    assert_equal sk.id, reservation.semester_klass_id
    assert_equal sk.teacher_id, reservation.teacher_id
  end

  test "roster drawer pre-filters reservations by grade subject and genre" do
    sk = semester_klasses(:sk_math_n1)
    grade7_math_jy = Reservation.create!(
      student: students(:student_7_1), semester: sk.semester, subject: sk.subject,
      grade: sk.grade, genre: "JY", teacher: teachers(:math_teacher_2)
    )
    grade7_eng_tg = Reservation.create!(
      student: students(:student_7_2), semester: sk.semester, subject: subjects(:eng),
      grade: sk.grade, genre: "TG", teacher: teachers(:eng_teacher_1)
    )
    grade8_math_tg = Reservation.create!(
      student: students(:student_8_1), semester: sk.semester, subject: sk.subject,
      grade: grades(:grade_8), genre: "TG", teacher: teachers(:math_teacher_1)
    )

    get drawer_admin_semester_klasses_path(
      kind: "roster", id: sk.id, student_add_mode: "reservations",
      reservation_grade_id: sk.grade_id, reservation_subject_id: sk.subject_id, reservation_genre: "JY"
    )

    assert_response :success
    assert_select "input[type='radio'][value='reservations'][checked]", count: 1
    assert_select "input[name='reservation_ids[]'][value='#{grade7_math_jy.id}']", count: 1
    [ grade7_eng_tg, grade8_math_tg ].each do |reservation|
      assert_select "input[name='reservation_ids[]'][value='#{reservation.id}']", count: 0
    end

    get drawer_admin_semester_klasses_path(
      kind: "roster", id: sk.id,
      reservation_grade_id: "", reservation_subject_id: "", reservation_genre: ""
    )

    assert_response :success
    [ grade7_math_jy, grade7_eng_tg, grade8_math_tg ].each do |reservation|
      assert_select "input[name='reservation_ids[]'][value='#{reservation.id}']", count: 1
    end

    get drawer_admin_semester_klasses_path(
      kind: "roster", id: sk.id,
      reservation_grade_id: grades(:grade_8).id, reservation_subject_id: sk.subject_id, reservation_genre: ""
    )

    assert_response :success
    assert_select "input[name='reservation_ids[]'][value='#{grade8_math_tg.id}']", count: 1
    [ grade7_math_jy, grade7_eng_tg ].each do |reservation|
      assert_select "input[name='reservation_ids[]'][value='#{reservation.id}']", count: 0
    end
  end

  test "add_students accepts a selected reservation from another subject without backfilling it" do
    sk = semester_klasses(:sk_math_n1)
    student = students(:student_7_3)
    reservation = Reservation.create!(
      student: student, semester: sk.semester, subject: subjects(:eng),
      grade: sk.grade, genre: "TG", teacher: teachers(:eng_teacher_1)
    )

    assert_difference -> { sk.klass_students.count }, 1 do
      post add_students_admin_semester_klass_path(sk), params: { reservation_ids: [ reservation.id ] }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert sk.klass_students.exists?(student_id: student.id)
    assert_nil reservation.reload.semester_klass_id
  end

  test "add_students rejects reservations outside the class semester" do
    sk = semester_klasses(:sk_math_n1)
    reservation = Reservation.create!(
      student: students(:student_7_3), semester: semesters(:semester_current), subject: sk.subject,
      grade: sk.grade, genre: "TG", teacher: teachers(:math_teacher_1)
    )

    assert_no_difference -> { sk.klass_students.count } do
      post add_students_admin_semester_klass_path(sk), params: { reservation_ids: [ reservation.id ] }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "所选预留学员已进班或不可用", flash[:alert]
    assert_nil reservation.reload.semester_klass_id
  end

  test "add_students requires at least one selected or pasted student" do
    sk = semester_klasses(:sk_math_2)

    assert_no_difference -> { sk.klass_students.count } do
      post add_students_admin_semester_klass_path(sk), params: {}
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "请选择或粘贴要加入的学员", flash[:alert]
  end

  test "add_students allows adding students to a same-grade class owned by another director" do
    director = create_grade_director
    peer = create_grade_director(genres: [ "JY" ])
    sk = semester_klasses(:sk_math_3)
    sk.update!(grade_director: peer)
    sign_in_as director

    assert_difference -> { sk.klass_students.count }, 1 do
      post add_students_admin_semester_klass_path(sk), params: { student_ids: [ students(:student_7_3).id ] }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已加入 1 名学员", flash[:notice]
    assert sk.klass_students.exists?(student_id: students(:student_7_3).id)
    assert_equal peer, sk.reload.grade_director
  end

  test "update" do
    sk = semester_klasses(:sk_math_3)

    put admin_semester_klass_path(sk), params: { semester_klass: {
      genre: "JY", seq: 42, times: 5,
      teacher_id: teachers(:math_teacher_1).id
    } }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal "JY", sk.reload.genre
    assert_equal 42, sk.seq
  end

  test "update refuses structural fields once a current class has students" do
    sk = semester_klasses(:sk_math_2)
    original = sk.attributes.slice("genre", "subject_id", "grade_id", "phase", "times")

    put admin_semester_klass_path(sk), params: { semester_klass: {
      genre: "JY", subject_id: subjects(:eng).id, grade_id: grades(:grade_8).id,
      phase: 2, times: 20, teacher_id: "", seq: sk.seq
    } }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "班级已有学员，仅支持调整排课字段", flash[:alert]
    assert_equal original, sk.reload.attributes.slice("genre", "subject_id", "grade_id", "phase", "times")
  end

  test "update rejects a seq that conflicts within the same grade, subject, genre and phase" do
    target = semester_klasses(:sk_math_3)
    conflict = semester_klasses(:sk_math_2)

    put admin_semester_klass_path(target), params: { semester_klass: {
      genre: target.genre, seq: conflict.seq, times: target.times, teacher_id: target.teacher_id
    } }

    assert_redirected_to admin_semester_klasses_path
    assert_match "已存在该序号", flash[:alert]
    assert_equal 3, target.reload.seq
  end

  test "update syncs courses when times changes" do
    sk = semester_klasses(:sk_math_3)

    assert_difference -> { sk.courses.count }, 2 do
      put admin_semester_klass_path(sk), params: { semester_klass: {
        genre: sk.genre, teacher_id: sk.teacher_id, times: 18
      } }
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal (1..18).to_a, sk.courses.order(:seq).pluck(:seq)
  end

  test "update rejects a grade change once students are enrolled" do
    sk = semester_klasses(:sk_math_2)

    put admin_semester_klass_path(sk), params: { semester_klass: {
      grade_id: grades(:grade_8).id, genre: sk.genre, teacher_id: sk.teacher_id,
      times: sk.times
    } }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "班级已有学员，仅支持调整排课字段", flash[:alert]
    assert_equal grades(:grade_7), sk.reload.grade
  end

  test "create joins students from pasted text and creates missing ones" do
    assert_difference -> { SemesterKlass.count }, 1 do
      assert_difference -> { Student.count }, 1 do
        post admin_semester_klasses_path, params: {
          students_text: "7_学生2,2\n7_学生3\n粘贴新生",
          join_course_seq: 1,
          semester_klass: {
            semester_id: semesters(:semester_current).id,
            grade_id: grades(:grade_7).id,
            teacher_id: teachers(:math_teacher_1).id,
            campuse_id: campuses(:campuse_1).id,
            genre: "JY", seq: 76, times: 3
          }
        }
      end
    end

    sk = SemesterKlass.order(:id).last
    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已加入 3 名学员", flash[:notice]
    assert_match "新建 1 名学员", flash[:notice]

    newcomer = Student.find_by!(name: "粘贴新生")
    assert_equal grades(:grade_7), newcomer.grade
    assert sk.klass_students.exists?(student: newcomer)

    late = sk.klass_students.find_by!(student_id: students(:student_7_2).id)
    first = sk.klass_students.find_by!(student_id: students(:student_7_3).id)
    # 第 2 课入班：第 1 课补记缺课；默认第 1 课入班则不生成缺课
    assert_equal "absent", sk.courses.find_by!(seq: 1).attendances.find_by!(klass_student_id: late.id).status
    assert_nil sk.courses.find_by!(seq: 1).attendances.find_by(klass_student_id: first.id)
  end

  test "add_students creates missing students from pasted text and skips those already in class" do
    sk = semester_klasses(:sk_math_2)

    assert_difference -> { Student.count }, 1 do
      assert_difference -> { sk.klass_students.count }, 1 do
        post add_students_admin_semester_klass_path(sk), params: {
          students_text: "粘贴新增,1\n#{students(:student_7_1).name},1",
          join_course_seq: 1
        }
      end
    end

    assert_redirected_to admin_semester_klass_path(sk)
    newcomer = Student.find_by!(name: "粘贴新增")
    assert_equal sk.grade, newcomer.grade
    assert sk.klass_students.exists?(student: newcomer)
    assert_match "新建 1 名", flash[:notice]
    assert_match "跳过 1 行", flash[:notice]
  end

  # 历史学期是只读参照：允许以其为源复制到下学期，历史班级本身不动
  test "copy_create allows a source class from a historical semester" do
    next_semester = semesters(:semester_next)
    source = semester_klasses(:sk_math_1)

    assert_difference -> { SemesterKlass.count }, 1 do
      post copy_create_admin_semester_klasses_path, params: {
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 88, times: 2
        }
      }
    end

    sk = SemesterKlass.order(:id).last
    assert_equal next_semester.id, sk.semester_id
    assert_equal source, sk.source_semester_klass
    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "复制成功", flash[:notice]
  end

  test "copy_create refuses a source class from the preparing semester" do
    source = semester_klasses(:sk_math_n2)

    assert_no_difference -> { SemesterKlass.count } do
      post copy_create_admin_semester_klasses_path, params: {
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 89, times: 2
        }
      }
    end

    assert_redirected_to admin_semester_klasses_path
    assert_match "只能复制当前或历史学期的班级", flash[:alert]
  end

  test "grade director sees all classes in authorized grades" do
    director = create_grade_director
    own = semester_klasses(:sk_math_2)
    own.update!(grade_director: director)
    peer = semester_klasses(:sk_math_3)
    peer.update!(grade_director: create_grade_director(genres: [ "JY" ]))
    sign_in_as director

    # 取消「只看归属于我的班级」后，同年级共享可见
    get admin_semester_klasses_path(mine: "")

    assert_response :success
    assert_select "a[href='#{admin_semester_klass_path(own)}']", minimum: 1
    assert_select "a[href='#{admin_semester_klass_path(peer)}']", minimum: 1
  end

  test "class list defaults to owned classes for grade directors" do
    director = create_grade_director
    own = semester_klasses(:sk_math_2)
    own.update!(grade_director: director)
    peer = semester_klasses(:sk_math_3)
    peer.update!(grade_director: create_grade_director(genres: [ "JY" ]))
    sign_in_as director

    get admin_semester_klasses_path

    assert_response :success
    assert_select "input[type='checkbox'][name='mine'][checked]"
    assert_select "a[href='#{admin_semester_klass_path(own)}']", minimum: 1
    assert_select "a[href='#{admin_semester_klass_path(peer)}']", count: 0
  end

  test "admins see the whole list by default and can filter to owned classes" do
    mine = semester_klasses(:sk_math_2)
    mine.update!(grade_director: users(:one))

    get admin_semester_klasses_path

    assert_response :success
    assert_select "input[type='checkbox'][name='mine'][checked]", count: 0
    assert_select "a[href='#{admin_semester_klass_path(semester_klasses(:sk_math_3))}']", minimum: 1

    get admin_semester_klasses_path(mine: "1")

    assert_select "a[href='#{admin_semester_klass_path(mine)}']", minimum: 1
    assert_select "a[href='#{admin_semester_klass_path(semester_klasses(:sk_math_3))}']", count: 0
  end

  test "grade director sees the category summary cards scoped to authorized classes" do
    director = create_grade_director
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_2), student: students(:student_7_2), status: "in")
    # 未授权年级的班级与学员不应进入汇总
    grade_8_klass = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_8), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 99, times: 1
    )
    KlassStudent.create!(semester_klass: grade_8_klass, student: students(:student_8_1), status: "in")
    sign_in_as director

    # 汇总卡口径是授权年级共享可见，显式取消归属勾选
    get admin_semester_klasses_path(mine: "")

    assert_response :success
    # 全校规模统计卡仍不显示，业务汇总卡按可见班级展示，且年级主任只看到比率、不显示人数
    assert_select "p", text: "已开课次", count: 0
    assert_select "div[data-filter-summary='new']", text: /50\.00%/
    assert_select "div[data-filter-summary='new']", text: /\d+\s*人/, count: 0
    assert_select "p", text: /筛选班级汇总.*?\d+\s*人/m, count: 0
  end

  test "grade director can open another director's class in the same grade" do
    director = create_grade_director
    peer_class = semester_klasses(:sk_math_3)
    peer_class.update!(grade_director: create_grade_director(genres: [ "JY" ]))
    sign_in_as director

    get admin_semester_klass_path(peer_class)

    assert_response :success
  end

  test "grade director cannot open a class in an unauthorized grade" do
    director = create_grade_director
    other_grade_klass = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_8), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 99, times: 1
    )
    sign_in_as director

    get admin_semester_klass_path(other_grade_klass)

    assert_response :not_found
  end

  test "editing another director's class keeps its owner" do
    director = create_grade_director(genres: [ "TG" ])
    peer = create_grade_director(genres: [ "JY" ])
    peer_class = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", seq: 96, times: 1, grade_director: peer
    )
    sign_in_as director

    patch admin_semester_klass_path(peer_class), params: { semester_klass: {
      grade_id: grades(:grade_7).id, teacher_id: teachers(:math_teacher_1).id,
      genre: "JY", seq: 96, times: 2
    } }

    assert_redirected_to admin_semester_klass_path(peer_class)
    assert_equal peer, peer_class.reload.grade_director
  end

  test "grade director's new class records them as creator" do
    director = create_grade_director
    sign_in_as director

    assert_difference -> { SemesterKlass.count }, 1 do
      post admin_semester_klasses_path, params: {
        semester_klass: {
          grade_id: grades(:grade_7).id, teacher_id: teachers(:math_teacher_1).id,
          genre: "TG", seq: 71, times: 2
        }
      }
    end

    sk = SemesterKlass.order(:id).last
    assert_equal director, sk.created_by
    assert_equal director, sk.grade_director
    assert_redirected_to admin_semester_klass_path(sk)
  end

  test "admin-created class is assigned to the matching grade director" do
    director = create_grade_director

    post admin_semester_klasses_path, params: {
      semester_klass: {
        grade_id: grades(:grade_7).id, teacher_id: teachers(:math_teacher_1).id,
        genre: "TG", seq: 73, times: 2
      }
    }

    sk = SemesterKlass.order(:id).last
    assert_equal users(:one), sk.created_by
    assert_equal director, sk.grade_director
  end

  test "admin can create a class without a grade director owner" do
    create_grade_director

    post admin_semester_klasses_path, params: {
      semester_klass: {
        grade_id: grades(:grade_7).id, teacher_id: teachers(:math_teacher_1).id,
        genre: "TG", seq: 74, times: 2, grade_director_id: "none"
      }
    }

    assert_nil SemesterKlass.order(:id).last.grade_director
  end

  test "admin class form offers grade director assignment" do
    get drawer_admin_semester_klasses_path(kind: "new")

    assert_select "select[name='semester_klass[grade_director_id]']"
  end

  test "grade director class form does not offer owner switch" do
    director = create_grade_director
    sign_in_as director

    get drawer_admin_semester_klasses_path(kind: "new")

    assert_select "select[name='semester_klass[grade_director_id]']", count: 0
  end

  test "grade director can open a class with another genre and assigns target slot owner" do
    director = create_grade_director(genres: [ "TG" ])
    peer = create_grade_director(genres: [ "JY" ])
    sign_in_as director

    assert_difference -> { SemesterKlass.count }, 1 do
      post admin_semester_klasses_path, params: {
        semester_klass: {
          grade_id: grades(:grade_7).id, teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 72, times: 2
        }
      }
    end

    created = SemesterKlass.order(:id).last
    assert_redirected_to admin_semester_klass_path(created)
    assert_equal director, created.created_by
    assert_equal peer, created.grade_director
  end

  test "grade director cannot create a class in an unauthorized grade" do
    director = create_grade_director(genres: [ "TG" ])
    sign_in_as director

    assert_no_difference -> { SemesterKlass.count } do
      post admin_semester_klasses_path, params: {
        semester_klass: {
          grade_id: grades(:grade_8).id, teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 72, times: 2
        }
      }
    end

    assert_redirected_to admin_semester_klasses_path
    assert_match "无权操作该年级的班级", flash[:alert]
  end

  test "manager cannot delete a class" do
    manager = User.create!(name: "删除班级经理#{User.count}", password: "password")
    UserCampuse.create!(
      user: manager, campuse: campuses(:campuse_1), role: "manager",
      grade_ids: [ grades(:grade_7).id ]
    )
    sign_in_as manager
    sk = semester_klasses(:sk_math_2)

    assert_no_difference -> { SemesterKlass.count } do
      delete admin_semester_klass_path(sk)
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "只有超级管理员可以删除班级", flash[:alert]

    get admin_semester_klass_path(sk)
    assert_response :success
    assert_select "button[data-turbo-confirm*='确定删除班级']", count: 0
  end

  test "grade director cannot delete their own class" do
    director = create_grade_director
    sk = semester_klasses(:sk_math_2)
    sk.update!(grade_director: director)
    sign_in_as director

    assert_no_difference -> { SemesterKlass.count } do
      delete admin_semester_klass_path(sk)
    end

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "只有超级管理员可以删除班级", flash[:alert]

    get admin_semester_klass_path(sk)
    assert_response :success
    assert_select "button[data-turbo-confirm*='确定删除班级']", count: 0
  end

  test "grade director cannot delete another director's class" do
    director = create_grade_director(genres: [ "TG" ])
    peer_class = semester_klasses(:sk_math_3)
    peer_class.update!(grade_director: create_grade_director(genres: [ "JY" ]))
    sign_in_as director

    assert_no_difference -> { SemesterKlass.count } do
      delete admin_semester_klass_path(peer_class)
    end

    assert_redirected_to admin_semester_klass_path(peer_class)
    assert_match "只有超级管理员可以删除班级", flash[:alert]

    get admin_semester_klass_path(peer_class)
    assert_response :success
    assert_select "button[data-turbo-confirm*='确定删除班级']", count: 0
  end

  test "grade director cannot delete an unassigned class" do
    director = create_grade_director
    sk = semester_klasses(:sk_math_2)
    sk.update!(grade_director: nil)
    sign_in_as director

    assert_no_difference -> { SemesterKlass.count } do
      delete admin_semester_klass_path(sk)
    end

    assert_match "只有超级管理员可以删除班级", flash[:alert]
  end

  test "update saves the default classroom and rejects a classroom from another campus" do
    sk = semester_klasses(:sk_math_2)
    attrs = {
      grade_id: sk.grade_id, teacher_id: sk.teacher_id, genre: sk.genre,
      seq: sk.seq, times: sk.times
    }

    patch admin_semester_klass_path(sk), params: { semester_klass: attrs.merge(classroom_id: classrooms(:one).id) }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal classrooms(:one), sk.reload.classroom

    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")
    foreign = Classroom.create!(campuse: other_campuse, name: "外区教室")
    patch admin_semester_klass_path(sk), params: { semester_klass: attrs.merge(classroom_id: foreign.id) }

    assert_redirected_to admin_semester_klasses_path
    assert_match "班级更新失败", flash[:alert]
    assert_equal classrooms(:one), sk.reload.classroom
  end

  test "class drawers offer the campus classrooms" do
    get drawer_admin_semester_klasses_path(kind: "edit", id: semester_klasses(:sk_math_2).id)

    assert_response :success
    assert_select "select[name='semester_klass[classroom_id]'] option", text: "A101"
  end

  test "show displays course settings with the class defaults and overrides" do
    sk = semester_klasses(:sk_math_2)
    sk.update!(classroom: classrooms(:one), time_slot: time_slots(:one))
    sk.courses.find_by!(seq: 1).update!(classroom: classrooms(:two), time_slot: time_slots(:two))

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "th[data-course-settings-classroom-label='B202'][data-course-settings-time-slot-label='10:00-11:30']", count: 1
    assert_select "th[data-course-settings-classroom-label='A101'][data-course-settings-time-slot-label='08:00-09:30']", minimum: 15
    assert_select "dialog#course-settings-modal"
    assert_select "#course-settings-modal select[name='classroom_id'] option", text: "A101"
    assert_select "#course-settings-modal select[name='time_slot_id'] option", text: "08:00-09:30"
  end

  test "update saves the default time slot and rejects a time slot from another campus" do
    sk = semester_klasses(:sk_math_2)
    attrs = {
      grade_id: sk.grade_id, teacher_id: sk.teacher_id, genre: sk.genre,
      seq: sk.seq, times: sk.times
    }

    patch admin_semester_klass_path(sk), params: { semester_klass: attrs.merge(time_slot_id: time_slots(:one).id) }

    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal time_slots(:one), sk.reload.time_slot

    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")
    foreign = TimeSlot.create!(campuse: other_campuse, start_time: "14:00", end_time: "15:30")
    patch admin_semester_klass_path(sk), params: { semester_klass: attrs.merge(time_slot_id: foreign.id) }

    assert_redirected_to admin_semester_klasses_path
    assert_match "班级更新失败", flash[:alert]
    assert_equal time_slots(:one), sk.reload.time_slot
  end

  test "class drawers offer the campus time slots" do
    get drawer_admin_semester_klasses_path(kind: "edit", id: semester_klasses(:sk_math_2).id)

    assert_response :success
    assert_select "select[name='semester_klass[time_slot_id]'] option", text: "08:00-09:30"
  end

  test "create enrolls a student whose time slot conflicts with an enrolled class and warns" do
    enrolled = semester_klasses(:sk_math_2)
    enrolled.update!(time_slot: time_slots(:one))
    student = students(:student_7_1)

    post admin_semester_klasses_path, params: {
      student_ids: [ student.id ],
      semester_klass: {
        semester_id: semesters(:semester_current).id,
        grade_id: grades(:grade_7).id,
        teacher_id: teachers(:math_teacher_1).id,
        genre: "TG", times: 2,
        time_slot_id: time_slots(:one).id
      }
    }

    created = SemesterKlass.order(:id).last
    assert_redirected_to admin_semester_klass_path(created)
    assert created.klass_students.exists?(student_id: student.id)
    assert_match "1 人因时段冲突已一并加入，请后续手动调整：#{student.identity_label}（#{enrolled.name}）", flash[:warning]
    assert_nil flash[:notice]
  end

  test "add_students enrolls a selected student who conflicts with another class and warns" do
    sk = semester_klasses(:sk_math_2)
    blocking = semester_klasses(:sk_math_3)
    blocking.update!(time_slot: time_slots(:one))
    sk.update!(time_slot: time_slots(:one))
    student = students(:student_7_2)
    KlassStudent.create!(semester_klass: blocking, student: student, status: "in")

    assert_difference -> { sk.klass_students.count }, 1 do
      post add_students_admin_semester_klass_path(sk), params: { student_ids: [ student.id ] }
    end

    assert sk.klass_students.exists?(student_id: student.id)
    assert_match "1 人因时段冲突已一并加入，请后续手动调整：#{student.identity_label}（#{blocking.name}）", flash[:warning]
    assert_nil flash[:notice]
  end

  test "copy_create enrolls a reserved student who conflicts with an existing next semester class and warns" do
    source = semester_klasses(:sk_math_2)
    next_semester = semesters(:semester_next)
    student = students(:student_7_1)
    blocking = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: next_semester, grade: grades(:grade_7),
      subject: subjects(:math), teacher: teachers(:math_teacher_1), genre: "TG", seq: 61, times: 1,
      time_slot: time_slots(:one)
    )
    KlassStudent.create!(semester_klass: blocking, student: student, status: "in")
    reservation = Reservation.create!(
      student: student, semester: next_semester, subject: subjects(:math), grade: grades(:grade_7),
      genre: "JY", source_semester: source.semester, source_semester_klass: source
    )

    assert_difference -> { SemesterKlass.count }, 1 do
      post copy_create_admin_semester_klasses_path, params: {
        target_semester_id: next_semester.id,
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "JY", seq: 88, times: 2,
          time_slot_id: time_slots(:one).id
        }
      }
    end

    copy = SemesterKlass.order(:id).last
    assert_equal source, copy.source_semester_klass
    assert copy.klass_students.exists?(student_id: student.id)
    assert_equal copy.id, reservation.reload.semester_klass_id
    assert_match "1 人因时段冲突已一并加入，请后续手动调整：#{student.identity_label}（#{blocking.name}）", flash[:warning]
    assert_nil flash[:notice]
  end

  test "supplemental copy enrolls a newcomer who conflicts with an existing next semester class and warns" do
    source = semester_klasses(:sk_math_2)
    next_semester = semesters(:semester_next)
    existing = students(:student_7_1)
    newcomer = students(:student_7_2)
    copied = SemesterKlass.create!(
      campuse: source.campuse, semester: next_semester, grade: source.grade,
      subject: source.subject, teacher: source.teacher, genre: source.genre, seq: 62, times: 1,
      source_semester_klass: source, time_slot: time_slots(:one)
    )
    copied.klass_students.create!(student: existing, status: "in")
    blocking = SemesterKlass.create!(
      campuse: source.campuse, semester: next_semester, grade: source.grade,
      subject: source.subject, teacher: source.teacher, genre: "TG", seq: 63, times: 1,
      time_slot: time_slots(:one)
    )
    KlassStudent.create!(semester_klass: blocking, student: newcomer, status: "in")
    reservations = [ existing, newcomer ].map do |student|
      Reservation.create!(
        student: student, semester: next_semester, subject: source.subject, grade: source.grade,
        genre: source.genre, source_semester: source.semester, source_semester_klass: source
      )
    end

    assert_no_difference -> { SemesterKlass.count } do
      post copy_create_admin_semester_klasses_path, params: {
        target_semester_id: next_semester.id,
        source_klass_id: source.id,
        student_scope: "all",
        semester_klass: {
          grade_id: grades(:grade_7).id,
          teacher_id: teachers(:math_teacher_1).id,
          genre: "TG", seq: 88, times: 2
        }
      }
    end

    assert_redirected_to admin_semester_klass_path(copied)
    assert copied.klass_students.exists?(student_id: newcomer.id)
    assert_equal copied.id, reservations.last.reload.semester_klass_id
    assert_match "已补充 1 名新预留学员", flash[:warning]
    assert_match "1 人因时段冲突已一并加入，请后续手动调整：#{newcomer.identity_label}（#{blocking.name}）", flash[:warning]
    assert_nil flash[:notice]
  end

  private
    def create_exam_for_score_view(name, exam_type: "weekly", grade_ids:, semester: semesters(:semester_current))
      exam = Exam.create!(
        campuse: campuses(:campuse_1), semester:, name:, exam_type:, grade_ids:, created_by: users(:one)
      )
      # 新建考试会自动沿用上一场配置，这里清空后由用例显式配置本场满分
      exam.exam_full_scores.delete_all
      exam
    end

    def create_grade_director(genres: [ "TG" ])
      user = User.create!(name: "年级主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: genres
      )
      user
    end
end
