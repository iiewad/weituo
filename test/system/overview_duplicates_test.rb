require "application_system_test_case"

class OverviewDuplicatesTest < ApplicationSystemTestCase
  test "按勾选的班级范围即时比对重复学员" do
    math_klass = semester_klasses(:sk_math_2)
    math_peer = semester_klasses(:sk_math_3)
    eng_klass = semester_klasses(:sk_eng_c1)
    cross_student = students(:student_7_2)
    same_group_student = students(:student_7_3)

    KlassStudent.create!(semester_klass: math_klass, student: cross_student, status: "in")
    KlassStudent.create!(semester_klass: eng_klass, student: cross_student, status: "in")
    KlassStudent.create!(semester_klass: math_klass, student: same_group_student, status: "in")
    KlassStudent.create!(semester_klass: math_peer, student: same_group_student, status: "in")

    sign_in
    visit admin_semester_klasses_path(edit: "overview")

    assert_selector "[data-overview-duplicate-count]", text: "0"
    assert_no_selector "li.is-duplicate"
    assert_no_selector "button[data-overview-duplicates-target='clearButton']", visible: :visible

    select_klass_for_compare(math_klass)
    select_klass_for_compare(eng_klass)

    assert_selector "[data-overview-duplicate-count]", text: "1"
    assert_selector "article[data-overview-klass='#{math_klass.id}'][data-overview-selected='true']"
    assert_selector "article[data-overview-klass='#{eng_klass.id}'] li.is-duplicate[data-overview-student='#{cross_student.id}']"
    assert_selector "article[data-overview-klass='#{math_klass.id}'] li.is-duplicate[data-overview-student='#{cross_student.id}']"
    assert_no_selector "article[data-overview-klass='#{math_klass.id}'] li.is-duplicate[data-overview-student='#{same_group_student.id}']"
    assert_no_selector "article[data-overview-klass='#{math_peer.id}'] li.is-duplicate"

    cross_row = find("article[data-overview-klass='#{math_klass.id}'] li[data-overview-student='#{cross_student.id}']")
    assert_includes cross_row["title"], math_klass.name
    assert_includes cross_row["title"], eng_klass.name
    assert_not_includes cross_row["title"], math_peer.name

    select_klass_for_compare(math_peer)

    assert_selector "[data-overview-duplicate-count]", text: "2"
    assert_selector "article[data-overview-klass='#{math_klass.id}'] li.is-duplicate[data-overview-student='#{same_group_student.id}']"
    assert_selector "article[data-overview-klass='#{math_peer.id}'] li.is-duplicate[data-overview-student='#{same_group_student.id}']"

    within("article[data-overview-klass='#{math_klass.id}']") do
      find("[data-overview-highlight-toggle] input[type='checkbox']").uncheck
    end
    assert_equal "off", find("article[data-overview-klass='#{math_klass.id}']")["data-overview-highlight"]
    assert_equal "on", find("article[data-overview-klass='#{eng_klass.id}']")["data-overview-highlight"]

    deselect_klass_for_compare(math_peer)

    assert_selector "[data-overview-duplicate-count]", text: "1"
    assert_equal "on", find("article[data-overview-klass='#{math_klass.id}']")["data-overview-highlight"]
    assert_no_selector "article[data-overview-klass='#{math_peer.id}'] li.is-duplicate"

    click_button "清空选择"

    assert_selector "[data-overview-duplicate-count]", text: "0"
    assert_no_selector "li.is-duplicate"
    assert_no_selector "button[data-overview-duplicates-target='clearButton']", visible: :visible
  end

  private
    def select_klass_for_compare(klass)
      within("article[data-overview-klass='#{klass.id}']") do
        find("input[data-overview-duplicates-target='selector']").check
      end
    end

    def deselect_klass_for_compare(klass)
      within("article[data-overview-klass='#{klass.id}']") do
        find("input[data-overview-duplicates-target='selector']").uncheck
      end
    end
end
