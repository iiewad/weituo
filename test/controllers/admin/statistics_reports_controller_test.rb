require "test_helper"

class Admin::StatisticsReportsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "default tab opens the summary sub-section with export" do
    get admin_statistics_reports_path

    assert_response :success
    assert_select "h1", text: "统计报表"
    assert_select "nav.tabs a.tab-active", text: "统计总表"
    assert_select "nav.tabs a[aria-current='page']", text: "统计总表"
    assert_select "select[name='semester_id'] option[selected][value='#{semesters(:semester_current).id}']"
    assert_select "label", text: "学期"
    assert_select "input[name='tab'][value='overview']"
    assert_select "a[href='#{export_admin_statistics_reports_path(semester_id: semesters(:semester_current).id)}']",
      text: /导出统计总表/
    assert_select "p", text: "预留基数（科次）", count: 1
    assert_select "p", text: "实际预留（科次）", count: 1
    assert_select "h2", text: "汇总", count: 1
    [ "明细", "新增分类汇总", "纯新生", "拓科", "回流" ].each do |section|
      assert_select "h2", text: section, count: 0
    end
    assert_select "nav[aria-label='统计总表子页签'] a.tab-active", text: "汇总"
    assert_select "nav[aria-label='统计总表子页签'] a[aria-current='page']", text: "汇总"
    assert_select "input[name='section'][value='summary']", minimum: 2
    # 预留设置改为页头直接查看 / 设置
    assert_select "form[action='#{update_reserve_setting_admin_semester_klasses_path}'] input[name='reserve_min_attendances'][value='4']", count: 1
    assert_select "h2", text: "班级预留报表", count: 0
    assert_select "select[name='q[grade_id_eq]']", count: 0
    assert_select "a[href='#{copy_admin_semester_klasses_path}']", count: 0
  end

  test "each sub-section renders only its own block" do
    {
      "summary" => "汇总", "detail" => "明细", "category" => "新增分类汇总",
      "new" => "纯新生", "expand" => "拓科", "return" => "回流"
    }.each do |section, heading|
      get admin_statistics_reports_path(section:)

      assert_response :success
      assert_select "nav[aria-label='统计总表子页签'] a.tab-active", text: heading
      assert_select "h2", text: heading, count: 1
      (Admin::StatisticsReportsController::SECTION_LABELS.values - [ heading ]).each do |other|
        assert_select "h2", text: other, count: 0
      end
      assert_select "p", text: "预留基数（科次）", count: 1
    end
  end

  test "invalid section falls back to summary" do
    get admin_statistics_reports_path(section: "bogus")

    assert_response :success
    assert_select "nav[aria-label='统计总表子页签'] a.tab-active", text: "汇总"
    assert_select "h2", text: "汇总", count: 1
  end

  test "sub-section links preserve tab semester and filters" do
    filters = { grade_id_eq: grades(:grade_7).id, genre_eq: "TG" }
    get admin_statistics_reports_path(section: "detail", semester_id: semesters(:semester_previous).id, q: filters)

    assert_response :success
    assert_select "a[href='#{admin_statistics_reports_path(tab: "overview", section: "summary", semester_id: semesters(:semester_previous).id, q: filters)}']",
      text: "汇总"
    assert_select "a[href='#{admin_statistics_reports_path(tab: "class", section: "detail", semester_id: semesters(:semester_previous).id, q: filters)}']",
      text: "班级预留"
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
    assert_select "nav[aria-label='统计总表子页签']", count: 0
    assert_select "p", text: "统计班级", count: 1
    assert_select "p", text: "平均预留率", count: 1
    assert_select "select[name='q[grade_id_eq]']"
    assert_select "input[name='tab'][value='class']", minimum: 1
    assert_select "p", text: "预留基数（科次）", count: 0
    # 班级预留 tab 不再提供复制班级入口
    assert_select "a[href='#{copy_admin_semester_klasses_path}']", count: 0
  end

  test "classification sections follow the semester next to the selected one" do
    get admin_statistics_reports_path(section: "category", semester_id: semesters(:semester_previous).id)

    assert_response :success
    assert_select "span", text: /分类学期：#{Regexp.escape(semesters(:semester_current).name)}/
    assert_select "span", text: /分类学期：#{Regexp.escape(semesters(:semester_next).name)}/, count: 0
  end

  test "invalid tab falls back to the summary table" do
    get admin_statistics_reports_path(tab: "bogus")

    assert_response :success
    assert_select "nav.tabs a.tab-active", text: "统计总表"
    assert_select "p", text: "预留基数（科次）", count: 1
  end

  test "all semesters keeps current-semester summary and class" do
    get admin_statistics_reports_path(semester_id: "all")
    assert_response :success
    assert_select "div", text: /统计总表按当前学期（#{semesters(:semester_current).name}）统计/
    assert_select "p", text: "预留基数（科次）", count: 1
    assert_select "h2", text: "汇总", count: 1
    assert_select "h2", text: "明细", count: 0
    assert_select "h2", text: "班级预留报表", count: 0

    get admin_statistics_reports_path(tab: "class", semester_id: "all")
    assert_response :success
    assert_select "div", text: /班级预留按当前学期（#{semesters(:semester_current).name}）统计/
    assert_select "h2", text: "班级预留报表", count: 1
    assert_select "input[name='semester_id'][value='all']", minimum: 1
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
    assert_select "a[href='#{admin_statistics_reports_path(tab: "overview", section: "summary", semester_id: semesters(:semester_current).id, q: filters)}']",
      text: "统计总表"
    assert_select "a[href='#{admin_statistics_reports_path(tab: "class", section: "summary", semester_id: semesters(:semester_current).id, q: filters)}']",
      text: "班级预留"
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
    assert_select "nav.tabs a.tab-active", text: "统计总表"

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

  test "no-next-semester warning is only shown on the summary tab" do
    get admin_statistics_reports_path(semester_id: semesters(:semester_next).id)
    assert_response :success
    assert_select "div", text: /实际预留为 0/

    get admin_statistics_reports_path(tab: "class", semester_id: semesters(:semester_next).id)
    assert_response :success
    assert_select "div", text: /实际预留为 0/, count: 0
  end

  test "manager only sees allowed grades on every tab" do
    sign_in_as users(:two)

    %w[overview class].each do |tab|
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
    assert_includes strings, "实际预留(科次)"
    assert_includes strings, "人数(按人去重)"
    assert_includes strings, "预留总人数"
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

  test "grade director only gets the class tab scoped to authorized grades" do
    director = create_grade_director
    semester_klasses(:sk_math_2).update!(grade_director: director)
    sign_in_as director

    get admin_statistics_reports_path

    assert_response :success
    assert_select "nav.tabs a.tab-active", text: "班级预留"
    assert_select "nav.tabs a", text: "统计总表", count: 0
    assert_select "label[for='drawer-reserve-setting']", count: 0
    # 同年级班级共享：七年级两个班都要出现在班级预留里
    assert_select "tbody tr", count: 2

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
