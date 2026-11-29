require "test_helper"

class Admin::RenewalReportsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index renders summary cards and export link" do
    get admin_renewal_reports_path

    assert_response :success
    assert_select "h1", text: "续报统计"
    assert_select "a[href='#{export_admin_renewal_reports_path(semester_id: semesters(:semester_current).id)}']",
      text: /导出统计总表/
    assert_select "select[name='semester_id'] option[selected][value='#{semesters(:semester_current).id}']"
    assert_select "select[name='semester_id'] option[value='all']", text: "全部学期"
    assert_select "label", text: "学期"
    assert_select "h2", text: "年级报表"
    assert_select "select[name='grade_semester_id']", count: 0
  end

  test "index supports all semesters and shows only the grade report" do
    get admin_renewal_reports_path(semester_id: "all")

    assert_response :success
    assert_select "select[name='semester_id'] option[selected][value='all']", text: "全部学期"
    assert_select "a[href='#{export_admin_renewal_reports_path(semester_id: "all")}']", text: /导出年级报表/
    assert_select "div", text: /当前为「全部学期」/
    assert_select "div", text: /上方汇总卡、各年级汇总和新增生源分类按当前学期（#{semesters(:semester_current).name}）显示/
    assert_select "p", text: "预留基数（科次）", count: 1
    assert_select "h2", text: "各年级汇总", count: 1
    assert_select "h2", text: /新增生源分类（当前学期）/, count: 1
    assert_select "td", text: "#{semesters(:semester_previous).name}小计"
    assert_select "td", text: "#{semesters(:semester_current).name}小计"
  end

  test "index selects the statistical semester and shows its next semester as reserve comparison" do
    get admin_renewal_reports_path(semester_id: semesters(:semester_previous).id)

    assert_response :success
    assert_select "select[name='semester_id'] option[selected][value='#{semesters(:semester_previous).id}']"
    assert_select "div", text: /预留对照（下一学期）/
    assert_select "span.badge", text: semesters(:semester_current).name
    # 同一个学期筛选器也驱动下方年级报表，只展示所选学期
    assert_select "td", text: "#{semesters(:semester_previous).name}小计"
    assert_select "td", text: "#{semesters(:semester_current).name}小计", count: 0
    assert_select "td", text: "#{semesters(:semester_next).name}小计", count: 0
  end

  test "index keeps category stats when there is no next semester" do
    get admin_renewal_reports_path(semester_id: semesters(:semester_next).id)

    assert_response :success
    assert_select "div", text: /实际预留为 0/
    assert_no_match(/预留与新增数据均为 0/, response.body)
  end

  test "index only shows grades allowed for managers" do
    sign_in_as users(:two)

    get admin_renewal_reports_path

    assert_response :success
    assert_select "span.badge", text: "七年级", count: 0
  end

  test "export streams the merged eight-sheet workbook" do
    get export_admin_renewal_reports_path(semester_id: semesters(:semester_current).id)

    assert_response :success
    assert_equal "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", response.media_type
    assert_match(/attachment/, response.headers["Content-Disposition"])

    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    sheet_xml = workbook.read("xl/workbook.xml").force_encoding("UTF-8")
    %w[明细 汇总 新增分类汇总 纯新生 拓科 回流 年级报表 学员明细].each do |name|
      assert_includes sheet_xml, %(name="#{name}")
    end

    strings = workbook.read("xl/sharedStrings.xml").force_encoding("UTF-8")
    assert_includes strings, "预留基数(科次)"
    assert_includes strings, "全校合计"
    assert_includes strings, "新增合计"
    assert_includes strings, "纯新生 · #{semesters(:semester_current).name}"
    assert_not_includes strings, "纯新生 · #{semesters(:semester_next).name}"
    assert_includes strings, "筛选条件：学期：#{semesters(:semester_current).name}"
  end

  test "export all semesters streams only the grade report workbook" do
    get export_admin_renewal_reports_path(semester_id: "all")

    assert_response :success
    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    sheet_xml = workbook.read("xl/workbook.xml").force_encoding("UTF-8")
    assert_includes sheet_xml, %(name="年级报表")
    assert_includes sheet_xml, %(name="学员明细")
    assert_not_includes sheet_xml, %(name="明细")
    assert_not_includes sheet_xml, %(name="汇总")

    strings = workbook.read("xl/sharedStrings.xml").force_encoding("UTF-8")
    assert_includes strings, "筛选条件：全部学期"
  end
end
