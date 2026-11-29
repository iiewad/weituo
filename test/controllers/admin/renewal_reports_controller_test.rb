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
  end

  test "index selects another source semester and shows its next semester as target" do
    get admin_renewal_reports_path(semester_id: semesters(:semester_previous).id)

    assert_response :success
    assert_select "select[name='semester_id'] option[selected][value='#{semesters(:semester_previous).id}']"
    assert_select "span.badge", text: semesters(:semester_current).name
  end

  test "index only shows grades allowed for managers" do
    sign_in_as users(:two)

    get admin_renewal_reports_path

    assert_response :success
    assert_select "span.badge", text: "七年级", count: 0
  end

  test "export streams the six-sheet workbook" do
    get export_admin_renewal_reports_path(semester_id: semesters(:semester_current).id)

    assert_response :success
    assert_equal "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", response.media_type
    assert_match(/attachment/, response.headers["Content-Disposition"])

    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    sheet_xml = workbook.read("xl/workbook.xml").force_encoding("UTF-8")
    %w[明细 汇总 新增分类汇总 纯新生 拓科 回流].each do |name|
      assert_includes sheet_xml, %(name="#{name}")
    end

    strings = workbook.read("xl/sharedStrings.xml").force_encoding("UTF-8")
    assert_includes strings, "预留基数(科次)"
    assert_includes strings, "全校合计"
    assert_includes strings, "新增合计"
  end
end
