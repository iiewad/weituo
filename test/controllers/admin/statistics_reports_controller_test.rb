require "test_helper"

class Admin::StatisticsReportsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "default tab is overview with summary cards and export" do
    get admin_statistics_reports_path

    assert_response :success
    assert_select "h1", text: "统计报表"
    assert_select "nav.tabs a.tab-active", text: "概览"
    assert_select "nav.tabs a[aria-current='page']", text: "概览"
    assert_select "select[name='semester_id'] option[selected][value='#{semesters(:semester_current).id}']"
    assert_select "label", text: "学期"
    assert_select "input[name='tab'][value='overview']"
    assert_select "a[href='#{export_admin_statistics_reports_path(semester_id: semesters(:semester_current).id)}']",
      text: /导出统计总表/
    assert_select "p", text: "预留基数（科次）", count: 1
    assert_select "h2", text: "各年级汇总", count: 1
    # 新增分类看下一学期（分类学期），不是统计学期
    assert_select "h2", text: /新增生源分类（#{semesters(:semester_next).name}）/, count: 1
    assert_select "h2", text: "班级预留报表", count: 0
    assert_select "h2", text: "新增/拓科/回流报表", count: 0
    assert_select "select[name='q[grade_id_eq]']", count: 0
    # 预留设置属于页面级操作，不随 tab 变化
    assert_select "label[for='drawer-reserve-setting']", text: "预留设置"
    assert_select "form[action='#{update_reserve_setting_admin_semester_klasses_path}'] input[name='tab'][value='overview']"
    assert_select "a[href='#{copy_admin_semester_klasses_path}']", count: 0
  end

  test "shows approved exclusions in the page header" do
    student = students(:student_7_1)
    StudentExclusion.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current), student:,
      status: "approved", reason: "特殊学员",
      requested_by: users(:one), reviewed_by: users(:one), reviewed_at: Time.current
    )

    get admin_statistics_reports_path

    assert_response :success
    assert_select "label.drawer-button", text: "已排除 1 人"
    assert_select "div", text: /#{Regexp.escape(student.identity_label)}/
  end

  test "ignores exclusions from other semesters in the page header" do
    StudentExclusion.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_previous), student: students(:student_7_1),
      status: "approved", reason: "历史排除",
      requested_by: users(:one), reviewed_by: users(:one), reviewed_at: Time.current
    )

    get admin_statistics_reports_path

    assert_response :success
    assert_select "span.badge", text: "已排除 0 人"
  end

  test "class tab renders class report filters" do
    get admin_statistics_reports_path(tab: "class")

    assert_response :success
    assert_select "nav.tabs a.tab-active", text: "班级预留"
    assert_select "h2", text: "班级预留报表", count: 1
    assert_select "p", text: "统计班级", count: 1
    assert_select "p", text: "平均预留率", count: 1
    assert_select "select[name='q[grade_id_eq]']"
    assert_select "input[name='tab'][value='class']", minimum: 1
    assert_select "p", text: "预留基数（科次）", count: 0
    # 班级预留 tab 不再提供复制班级入口
    assert_select "a[href='#{copy_admin_semester_klasses_path}']", count: 0
  end

  test "grade tab renders grade report only" do
    get admin_statistics_reports_path(tab: "grade")

    assert_response :success
    assert_select "nav.tabs a.tab-active", text: "新增/拓科/回流"
    assert_select "input[name='tab'][value='grade']"
    assert_select "h2", text: "新增/拓科/回流报表", count: 1
    assert_select "td", text: "#{semesters(:semester_current).name}小计"
    assert_select "select[name='q[grade_id_eq]']", count: 0
    assert_select "p", text: "统计班级", count: 0
  end

  test "invalid tab falls back to overview" do
    get admin_statistics_reports_path(tab: "bogus")

    assert_response :success
    assert_select "nav.tabs a.tab-active", text: "概览"
    assert_select "p", text: "预留基数（科次）", count: 1
  end

  test "grade tab follows the selected semester" do
    get admin_statistics_reports_path(tab: "grade", semester_id: semesters(:semester_previous).id)

    assert_response :success
    assert_select "td", text: "#{semesters(:semester_previous).name}小计"
    assert_select "td", text: "#{semesters(:semester_current).name}小计", count: 0
    assert_select "td", text: "#{semesters(:semester_next).name}小计", count: 0
  end

  test "all semesters keeps current-semester overview and class while grade covers all" do
    get admin_statistics_reports_path(semester_id: "all")
    assert_response :success
    assert_select "div", text: /概览按当前学期（#{semesters(:semester_current).name}）统计/
    assert_select "p", text: "预留基数（科次）", count: 1
    assert_select "h2", text: "各年级汇总", count: 1
    assert_select "h2", text: "班级预留报表", count: 0

    get admin_statistics_reports_path(tab: "class", semester_id: "all")
    assert_response :success
    assert_select "div", text: /班级预留按当前学期（#{semesters(:semester_current).name}）统计/
    assert_select "h2", text: "班级预留报表", count: 1
    assert_select "input[name='semester_id'][value='all']", minimum: 1

    get admin_statistics_reports_path(tab: "grade", semester_id: "all")
    assert_response :success
    assert_select "div", text: /新增\/拓科\/回流报表按学期分组展示全部学期/
    assert_select "td", text: "#{semesters(:semester_previous).name}小计"
    assert_select "td", text: "#{semesters(:semester_current).name}小计"
  end

  test "class filters, tab links and export preserve shared semester and q" do
    filters = {
      grade_id_eq: grades(:grade_7).id,
      subject_id_eq: subjects(:math).id,
      teacher_id_eq: teachers(:math_teacher_1).id,
      genre_eq: "TG"
    }
    get admin_statistics_reports_path(tab: "class", semester_id: semesters(:semester_current).id, q: filters)

    assert_response :success
    assert_select "select[name='q[grade_id_eq]'] option[selected][value='#{grades(:grade_7).id}']"
    assert_select "select[name='q[subject_id_eq]'] option[selected][value='#{subjects(:math).id}']"
    assert_select "select[name='q[teacher_id_eq]'] option[selected][value='#{teachers(:math_teacher_1).id}']"
    assert_select "select[name='q[genre_eq]'] option[selected][value='TG']"
    assert_select "input[name='semester_id'][value='#{semesters(:semester_current).id}']", minimum: 1
    assert_select "input[name='tab'][value='class']", minimum: 1
    assert_select "a[href='#{export_admin_statistics_reports_path(semester_id: semesters(:semester_current).id, q: filters)}']",
      text: /导出统计总表/
    assert_select "a[href='#{admin_statistics_reports_path(tab: "overview", semester_id: semesters(:semester_current).id, q: filters)}']",
      text: "概览"
    assert_select "a[href='#{admin_statistics_reports_path(tab: "grade", semester_id: semesters(:semester_current).id, q: filters)}']",
      text: "新增/拓科/回流"
  end

  test "class filters narrow the page rows and the exported class sheet" do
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

    get admin_statistics_reports_path(
      tab: "class", semester_id: semesters(:semester_current).id,
      q: { grade_id_eq: grades(:grade_7).id }
    )

    assert_response :success
    assert_not_includes response.body, grade_8_klass.name

    get export_admin_statistics_reports_path(
      semester_id: semesters(:semester_current).id,
      q: { grade_id_eq: grades(:grade_7).id }
    )

    assert_response :success
    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    strings = workbook.read("xl/sharedStrings.xml").force_encoding("UTF-8")
    assert_includes strings, "年级：七年级"
    assert_not_includes strings, grade_8_klass.name
  end

  test "malformed q does not break the page or export" do
    get admin_statistics_reports_path(q: "abc")

    assert_response :success
    assert_select "nav.tabs a.tab-active", text: "概览"

    get admin_statistics_reports_path(tab: "class", q: [ "abc" ])

    assert_response :success
    assert_select "h2", text: "班级预留报表", count: 1

    get export_admin_statistics_reports_path(semester_id: semesters(:semester_current).id, q: "abc")

    assert_response :success
    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    sheet_xml = workbook.read("xl/workbook.xml").force_encoding("UTF-8")
    assert_includes sheet_xml, %(name="班级预留报表")
  end

  test "legacy semester filter in q is ignored in favor of the shared semester" do
    get admin_statistics_reports_path(
      tab: "class", semester_id: semesters(:semester_current).id,
      q: { semester_id_eq: semesters(:semester_previous).id }
    )

    assert_response :success
    assert_select "input[name='q[semester_id_eq]']", count: 0
    assert_select "tbody tr", minimum: 1
  end

  test "no-next-semester warning is only shown outside the grade tab" do
    get admin_statistics_reports_path(semester_id: semesters(:semester_next).id)
    assert_response :success
    assert_select "div", text: /实际预留为 0/

    get admin_statistics_reports_path(tab: "grade", semester_id: semesters(:semester_next).id)
    assert_response :success
    assert_select "div", text: /实际预留为 0/, count: 0
  end

  test "manager only sees allowed grades on every tab" do
    sign_in_as users(:two)

    %w[overview class grade].each do |tab|
      get admin_statistics_reports_path(tab:)

      assert_response :success
      assert_select "span.badge", text: "七年级", count: 0
    end
  end

  test "export streams the merged ten-sheet workbook" do
    get export_admin_statistics_reports_path(semester_id: semesters(:semester_current).id)

    assert_response :success
    assert_equal "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", response.media_type
    assert_match(/attachment/, response.headers["Content-Disposition"])

    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    sheet_xml = workbook.read("xl/workbook.xml").force_encoding("UTF-8")
    %w[明细 汇总 新增分类汇总 纯新生 拓科 回流 班级预留报表 班级预留学员明细 新增拓科回流报表 新增拓科回流学员明细].each do |name|
      assert_includes sheet_xml, %(name="#{name}")
    end

    strings = workbook.read("xl/sharedStrings.xml").force_encoding("UTF-8")
    assert_includes strings, "预留基数(科次)"
    assert_includes strings, "全校合计"
    assert_includes strings, "新增合计"
    assert_includes strings, "纯新生 · #{semesters(:semester_next).name}"
    assert_includes strings, "筛选条件：学期：#{semesters(:semester_current).name}"
  end

  test "export all semesters keeps current-semester sections and all-semester grade report" do
    get export_admin_statistics_reports_path(semester_id: "all")

    assert_response :success
    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    sheet_xml = workbook.read("xl/workbook.xml").force_encoding("UTF-8")
    %w[明细 汇总 新增分类汇总 纯新生 拓科 回流 班级预留报表 班级预留学员明细 新增拓科回流报表 新增拓科回流学员明细].each do |name|
      assert_includes sheet_xml, %(name="#{name}")
    end

    strings = workbook.read("xl/sharedStrings.xml").force_encoding("UTF-8")
    assert_includes strings, "筛选条件：学期：#{semesters(:semester_current).name}"
    assert_includes strings, "筛选条件：全部学期"
  end

  test "grade director only gets the class tab scoped to own classes" do
    director = create_grade_director
    semester_klasses(:sk_math_2).update!(grade_director: director)
    sign_in_as director

    get admin_statistics_reports_path

    assert_response :success
    assert_select "nav.tabs a.tab-active", text: "班级预留"
    assert_select "nav.tabs a", text: "概览", count: 0
    assert_select "nav.tabs a", text: "新增/拓科/回流", count: 0
    assert_select "label[for='drawer-reserve-setting']", count: 0
    assert_select "tbody tr", count: 1

    get admin_statistics_reports_path(tab: "overview")

    assert_select "nav.tabs a.tab-active", text: "班级预留"
  end

  test "grade director cannot export the full workbook" do
    director = create_grade_director
    sign_in_as director

    get export_admin_statistics_reports_path

    assert_redirected_to admin_statistics_reports_path(tab: "class", semester_id: semesters(:semester_current).id)
    assert_match "暂不支持导出统计总表", flash[:alert]
  end

  private
    def create_grade_director(genres: [ "TG" ])
      user = User.create!(name: "年级主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: genres
      )
      user
    end
end
