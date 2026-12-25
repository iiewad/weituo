require "test_helper"
require "tempfile"

class Admin::ExamScoresControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    ExamFullScore.create!(
      exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math), full_score: 100
    )
  end


  test "index shows progress and saved scores" do
    get admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    assert_match "在班学员", response.body
    assert_select "p", text: "已录", count: 1
    assert_select "p", text: "未录", count: 1
    # 年级进度写在筛选按钮的文案里（不单独占一块「按年级进度」）
    assert_match /aria-label="七年级 \d+(\.\d+)?%"/, response.body
    assert_no_match "按年级进度", response.body
    assert_select "td", text: /88 \/ 100/
    assert_match students(:student_7_1).name, response.body
    # 行带稳定 id，保存成绩后由 Turbo Stream 就地替换
    assert_select "tr#exam_score_row_#{students(:student_7_1).id}"
    # 每行只保留一个「登记」入口：打开超大沟通工作台，同时带入当次成绩与本场考试
    assert_select "tr#exam_score_row_#{students(:student_7_1).id} button[data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{admin_communication_timeline_path(students(:student_7_1), embedded: 1, exam_record_id: exam_records(:record_1).id, exam_id: exams(:exam_current).id)}']", text: "登记"
    assert_select "tr#exam_score_row_#{students(:student_7_1).id} button", text: "沟通", count: 0
    assert_select "div[data-drawer-lazy-src-value='#{drawer_admin_exam_score_path(exams(:exam_current), students(:student_7_1))}']", count: 0
    assert_select "label.drawer-button", text: "沟通", count: 0
    assert_select "label.drawer-button", text: "登记", count: 0
    assert_select "div[data-controller='communication-drawer'] input#communication-workspace-toggle.drawer-toggle"
    assert_select "div[data-controller='communication-drawer'] turbo-frame#communication-workspace-frame"
    assert_select "dialog#communication-modal", count: 0
  end

  test "name search submits automatically without a query button" do
    get admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    assert_select "input[type=search][name=name][data-action*='debounceSubmit']"
    assert_select "input[type=submit]", count: 0
    assert_select "button", text: "查询", count: 0
  end

  test "index filters by name" do
    get admin_exam_scores_path(exams(:exam_current)), params: { name: "7_学生1" }

    assert_response :success
    assert_match students(:student_7_1).name, response.body
  end

  test "index filters pending students" do
    get admin_exam_scores_path(exams(:exam_current), status: "pending")

    assert_response :success
    assert_no_match students(:student_7_1).name, response.body
    assert_match "当前筛选条件下没有学员", response.body
  end

  test "index filters students by class genre" do
    klass = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "XQ", phase: 1, seq: 1, times: 16
    )
    KlassStudent.create!(semester_klass: klass, student: students(:student_7_2), status: "in")

    get admin_exam_scores_path(exams(:exam_current)), params: { genre_ids: [ "XQ" ] }

    assert_response :success
    assert_select "div[aria-label='班型筛选']"
    assert_match students(:student_7_2).name, response.body
    assert_no_match students(:student_7_1).name, response.body

    get admin_exam_scores_path(exams(:exam_current)), params: { genre_ids: [ "TG" ] }

    assert_response :success
    assert_match students(:student_7_1).name, response.body
    assert_no_match students(:student_7_2).name, response.body
  end

  test "index sorts by a subject score and toggles the direction" do
    klass = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "XQ", phase: 1, seq: 1, times: 16
    )
    KlassStudent.create!(semester_klass: klass, student: students(:student_7_2), status: "in")
    record = ExamRecord.create!(
      exam: exams(:exam_current), student: students(:student_7_2), grade: grades(:grade_7)
    )
    record.exam_scores.create!(subject: subjects(:math), score: 70, full_score: 100)

    get admin_exam_scores_path(exams(:exam_current)),
      params: { sort_subject_id: subjects(:math).id, sort_dir: "asc" }

    assert_response :success
    assert_select "th a[title='按数学分数排序'] span", text: "▲"
    rows = css_select("tbody tr").map(&:text)
    assert_operator rows.index { |row| row.include?(students(:student_7_2).name) },
      :<, rows.index { |row| row.include?(students(:student_7_1).name) }

    get admin_exam_scores_path(exams(:exam_current)),
      params: { sort_subject_id: subjects(:math).id, sort_dir: "desc" }

    assert_response :success
    assert_select "th a[title='按数学分数排序'] span", text: "▼"
    rows = css_select("tbody tr").map(&:text)
    assert_operator rows.index { |row| row.include?(students(:student_7_1).name) },
      :<, rows.index { |row| row.include?(students(:student_7_2).name) }
  end

  test "index is limited to the allowed grades" do
    sign_in_as users(:two)

    get admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    assert_no_match students(:student_7_1).name, response.body
  end

  test "edit renders the existing scores" do
    get edit_admin_exam_score_path(exams(:exam_current), students(:student_7_1))

    assert_response :success
    assert_select "input[name='scores[1][score]']"
    assert_select "input[type=hidden][name=lock_token]"
    # 头部展示学员总分与录入状态
    assert_select "span.badge", text: "已录"
    assert_select "p", text: "总分"
    # 满分跟随收集配置并锁定，不再提供手工选择
    assert_select "input[type=hidden][name='scores[1][full_score]'][value='100']"
    assert_select "input[type=radio][name='scores[1][full_score]']", count: 0
    assert_match "88", response.body
  end

  test "edit shows no subjects when the exam has no collection config" do
    ExamFullScore.where(exam: exams(:exam_current)).delete_all

    get edit_admin_exam_score_path(exams(:exam_current), students(:student_7_1))

    assert_response :success
    assert_select "input[name^='scores[']", count: 0
    assert_match "还没有配置收集科目", response.body
  end

  test "grade directors cannot open an exam outside their grades" do
    exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "八年级月考", grade_ids: [ grades(:grade_8).id ]
    )
    sign_in_as create_grade_director

    get admin_exam_scores_path(exam)

    assert_response :not_found
  end

  test "drawer renders the score form for a single student" do
    get drawer_admin_exam_score_path(exams(:exam_current), students(:student_7_1)),
      headers: { "Turbo-Frame" => "exam-score-drawer-frame-#{students(:student_7_1).id}" }

    assert_response :success
    assert_select "turbo-frame#exam-score-drawer-frame-#{students(:student_7_1).id}"
    assert_select "input[name='scores[1][score]']"
  end

  test "drawer renders workspace mode flags and close label" do
    get drawer_admin_exam_score_path(exams(:exam_current), students(:student_7_1), workspace: 1, embedded: 1),
      headers: { "Turbo-Frame" => "exam-score-drawer-frame-#{students(:student_7_1).id}" }

    assert_response :success
    assert_select "input[type=hidden][name=workspace][value='1']"
    assert_select "input[type=hidden][name=embedded][value='1']"
    assert_select "label[for='communication-workspace-toggle']", text: "取消"
    assert_select "a", text: "取消", count: 0
  end

  test "edit locks the full score once a default is configured" do
    ExamFullScore.find_by!(exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math))
      .update!(full_score: 120)
    # 已经录过英语也要拿掉：没填满分的科目不再出现在表单里
    exam_records(:record_1).exam_scores.create!(subject: subjects(:eng), score: 70, full_score: 100)

    get edit_admin_exam_score_path(exams(:exam_current), students(:student_7_1))

    assert_response :success
    assert_select "input[type=hidden][name='scores[1][full_score]'][value='120']"
    assert_select "input[type=radio][name='scores[1][full_score]']", count: 0
    assert_select "input[name='scores[2][score]']", count: 0
  end

  test "update corrects a score" do
    patch admin_exam_score_path(exams(:exam_current), students(:student_7_1)), params: {
      scores: { "1" => { score: "92", full_score: "100" } },
      total_score: "180", grade_rank: "5"
    }

    assert_redirected_to admin_exam_scores_path(exams(:exam_current))
    record = exam_records(:record_1).reload
    assert_equal BigDecimal("92"), record.exam_scores.find_by(subject_id: 1).score
    assert_equal BigDecimal("180"), record.total_score
  end

  test "update saves the day-school subject rank and renders it in the row" do
    patch admin_exam_score_path(exams(:exam_current), students(:student_7_1)),
      params: { scores: { "1" => { score: "92", full_score: "100", subject_rank: "6" } } }

    assert_redirected_to admin_exam_scores_path(exams(:exam_current))
    assert_equal 6, exam_records(:record_1).reload.exam_scores.find_by(subject_id: 1).subject_rank
  end

  test "update from the drawer responds with turbo streams instead of a page visit" do
    patch admin_exam_score_path(exams(:exam_current), students(:student_7_1)),
      params: { scores: { "1" => { score: "92", full_score: "100" } } },
      headers: turbo_frame_headers

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_match %(target="exam_score_row_#{students(:student_7_1).id}"), response.body
    assert_match "已更新 #{students(:student_7_1).name} 的成绩", response.body
    assert_equal BigDecimal("92"), exam_records(:record_1).reload.exam_scores.find_by(subject_id: 1).score
  end

  test "update over turbo stream keeps the drawer open with errors" do
    patch admin_exam_score_path(exams(:exam_current), students(:student_7_1)),
      params: { scores: { "1" => { score: "101", full_score: "100" } } },
      headers: turbo_frame_headers

    assert_response :unprocessable_entity
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_match "分数不能大于满分", response.body
    assert_match %(target="exam-score-drawer-frame-#{students(:student_7_1).id}"), response.body
  end

  test "update from the workspace refreshes form history and flash in place" do
    student = students(:student_7_1)
    patch admin_exam_score_path(exams(:exam_current), student),
      params: {
        scores: { "1" => { score: "92", full_score: "100" } },
        total_score: "180", grade_rank: "5",
        workspace: "1", embedded: "1"
      },
      headers: turbo_frame_headers(student)

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_match %(target="exam_score_row_#{student.id}"), response.body
    assert_match %(target="exam-score-drawer-frame-#{student.id}"), response.body
    assert_match %(target="exam-score-history-#{student.id}"), response.body
    assert_match %(target="communication-workspace-flash"), response.body
    assert_no_match %(target="communication-exam-record-field"), response.body
    assert_match "已更新 #{student.name} 的成绩", response.body
    assert_match %(name="workspace"), response.body
    assert_match %(name="embedded"), response.body
    assert_match %(name="scores[1][score]"), response.body
    assert_match %(value="92), response.body
    assert_match "180", response.body

    record = exam_records(:record_1).reload
    assert_equal BigDecimal("92"), record.exam_scores.find_by(subject_id: 1).score
    assert_equal BigDecimal("180"), record.total_score
    assert_equal 5, record.grade_rank
  end

  test "workspace update offers the newly created record in the communication form" do
    student = students(:student_7_2)
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_2), student: student, status: "in")

    patch admin_exam_score_path(exams(:exam_current), student),
      params: { scores: { "1" => { score: "95", full_score: "100" } }, workspace: "1", embedded: "1" },
      headers: turbo_frame_headers(student)

    assert_response :success
    record = ExamRecord.find_by!(exam: exams(:exam_current), student: student)
    assert_equal BigDecimal("95"), record.exam_scores.find_by(subject_id: 1).score
    assert_match %(target="exam_score_row_#{student.id}"), response.body
    assert_match %(target="communication-exam-record-field"), response.body
    assert_match "不关联成绩", response.body
    assert_match(/(?:value="#{record.id}"[^>]*selected|selected[^>]*value="#{record.id}")/, response.body)
  end

  test "workspace update failure keeps workspace mode and clears the previous notice" do
    student = students(:student_7_1)
    patch admin_exam_score_path(exams(:exam_current), student),
      params: { scores: { "1" => { score: "101", full_score: "100" } }, workspace: "1", embedded: "1" },
      headers: turbo_frame_headers(student)

    assert_response :unprocessable_entity
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_match "分数不能大于满分", response.body
    assert_match %(target="exam-score-drawer-frame-#{student.id}"), response.body
    assert_match %(target="communication-workspace-flash"), response.body
    assert_match %(name="workspace"), response.body
    assert_match %(name="embedded"), response.body
  end

  test "update rejects a stale lock token" do
    record = exam_records(:record_1)
    token = record.updated_at.iso8601(6)
    record.update_columns(updated_at: record.updated_at + 1.minute)

    patch admin_exam_score_path(exams(:exam_current), students(:student_7_1)),
      params: { scores: { "1" => { score: "92", full_score: "100" } }, lock_token: token },
      headers: turbo_frame_headers

    assert_response :unprocessable_entity
    assert_match "该学员成绩刚被其他人修改", response.body
    assert_equal BigDecimal("88"), record.reload.exam_scores.find_by(subject_id: 1).score
  end

  test "update shows validation errors" do
    patch admin_exam_score_path(exams(:exam_current), students(:student_7_1)), params: {
      scores: { "1" => { score: "101", full_score: "100" } }
    }

    assert_response :unprocessable_entity
    assert_match "分数不能大于满分", response.body
  end

  test "export returns an xlsx" do
    get export_admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    assert_equal "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", response.media_type
  end

  test "index orders subject columns by the subject position" do
    ExamFullScore.create!(
      exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:eng), full_score: 100
    )
    # 同序号时按编码排（ENG 在 MATH 前）；把数学的排序号调小后应排到前面
    subjects(:eng).update!(position: 2)
    subjects(:math).update!(position: 1)

    get admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    headers = css_select("thead th").map(&:text)
    assert_operator headers.index { |text| text.include?("数学") },
      :<, headers.index { |text| text.include?("英语") }
  end

  test "index only shows subjects with a full score config" do
    # 英语有历史成绩但没有本次收集配置，不应出现在明细列里
    exam_records(:record_1).exam_scores.create!(subject: subjects(:eng), score: 70, full_score: 100)

    get admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    headers = css_select("thead th").map(&:text)
    assert(headers.any? { |text| text.include?("数学") })
    assert(headers.none? { |text| text.include?("英语") })
  end

  test "index shows no subject columns without a collection config" do
    ExamFullScore.where(exam: exams(:exam_current)).delete_all

    get admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    headers = css_select("thead th").map(&:text)
    assert(headers.none? { |text| text.include?("数学") || text.include?("英语") })
  end

  test "export only includes subjects with a full score config" do
    get export_admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    file = Tempfile.new([ "exam-scores", ".xlsx" ])
    file.binmode
    file.write(response.body)
    file.close
    headers = Roo::Excelx.new(file.path).row(3)
    assert_includes headers, "数学分数"
    assert_not_includes headers, "英语分数"
  ensure
    file&.unlink
  end

  test "export has no subject columns without a collection config" do
    ExamFullScore.where(exam: exams(:exam_current)).delete_all

    get export_admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    file = Tempfile.new([ "exam-scores", ".xlsx" ])
    file.binmode
    file.write(response.body)
    file.close
    headers = Roo::Excelx.new(file.path).row(3)
    assert_equal [ "年级", "姓名", "日校", "总分", "年级排名", "录入时间" ], headers
  ensure
    file&.unlink
  end

  test "index offers the exam semester classes as a class filter" do
    get admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    assert_select "select[name=klass_id] option", text: /#{semester_klasses(:sk_math_2).name}/
    assert_select "select[name=klass_id] option", text: /#{semester_klasses(:sk_math_3).name}/
    # 其他学期的班级不出现
    assert_select "select[name=klass_id] option", text: /#{semester_klasses(:sk_math_1).name}/, count: 0
  end

  test "index filters the roster by class" do
    KlassStudent.create!(
      semester_klass: semester_klasses(:sk_math_3), student: students(:student_7_2), status: "in"
    )

    get admin_exam_scores_path(exams(:exam_current)), params: { klass_id: semester_klasses(:sk_math_3).id }

    assert_response :success
    assert_match students(:student_7_2).name, response.body
    assert_no_match students(:student_7_1).name, response.body
  end

  test "index ignores a class outside the exam semester" do
    get admin_exam_scores_path(exams(:exam_current)), params: { klass_id: semester_klasses(:sk_math_1).id }

    assert_response :success
    assert_match students(:student_7_1).name, response.body
  end

  test "index filters the roster by the selected grades" do
    create_grade8_class_with_student

    get admin_exam_scores_path(exams(:exam_current)), params: { grade_ids: [ grades(:grade_8).id ] }

    assert_response :success
    assert_match students(:student_8_1).name, response.body
    assert_no_match students(:student_7_1).name, response.body
  end

  test "grade directors only see classes of authorized grades" do
    grade8_klass = create_grade8_class_with_student

    sign_in_as create_grade_director
    get admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    assert_select "select[name=klass_id] option", text: /#{grade8_klass.name}/, count: 0

    # 越权班级 id 被忽略，仍按授权年级展示
    get admin_exam_scores_path(exams(:exam_current)), params: { klass_id: grade8_klass.id }
    assert_response :success
    assert_no_match students(:student_8_1).name, response.body
    assert_match students(:student_7_1).name, response.body

    # 越权年级 id 同样被忽略
    get admin_exam_scores_path(exams(:exam_current)), params: { grade_ids: [ grades(:grade_8).id ] }
    assert_response :success
    assert_no_match students(:student_8_1).name, response.body
    assert_match students(:student_7_1).name, response.body
  end

  test "managers can view scores but cannot edit them" do
    sign_in_as users(:two)

    get admin_exam_scores_path(exams(:exam_current))
    assert_response :success

    get edit_admin_exam_score_path(exams(:exam_current), students(:student_7_1))
    assert_redirected_to root_path
    assert_match "无权限修改成绩", flash[:alert]
  end

  test "grade directors see only progress rates, not recorded student counts" do
    sign_in_as create_grade_director

    get admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    assert_select "div.wt-surface", text: /完成率/, count: 1
    assert_select "p", text: "在班学员", count: 0
    assert_select "p", text: "已录", count: 0
    assert_select "p", text: "未录", count: 0
    assert_match /aria-label="七年级 \d+(\.\d+)?%"/, response.body
    assert_no_match /七年级\s+\d+\/\d+/, response.body
  end

  test "grade directors can correct scores within authorized grades" do
    director = create_grade_director
    sign_in_as director

    get admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    assert_select "button[data-controller='communication-drawer-trigger'][data-communication-drawer-trigger-url-value='#{admin_communication_timeline_path(students(:student_7_1), embedded: 1, exam_record_id: exam_records(:record_1).id, exam_id: exams(:exam_current).id)}']", text: "登记"

    patch admin_exam_score_path(exams(:exam_current), students(:student_7_1)),
      params: { scores: { "1" => { score: "95", full_score: "100" } } }

    assert_redirected_to admin_exam_scores_path(exams(:exam_current))
    assert_equal BigDecimal("95"), exam_records(:record_1).reload.exam_scores.find_by(subject_id: 1).score

    # 授权年级以外的学员不能修改
    patch admin_exam_score_path(exams(:exam_current), students(:student_8_1)),
      params: { scores: { "1" => { score: "90", full_score: "100" } } }
    assert_response :not_found
  end

  test "downloads an import template generated from the collection config" do
    get import_template_admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    assert_equal "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", response.media_type
    assert response.body.start_with?("PK")
  end

  test "imports scores from an xlsx file" do
    upload, file = build_upload([ "年级", "姓名", "数学分数" ], [ [ "七年级", students(:student_7_1).name, 95 ] ])

    post import_admin_exam_scores_path(exams(:exam_current)), params: { scores_file: upload }

    assert_redirected_to admin_exam_scores_path(exams(:exam_current))
    assert_equal BigDecimal("95"), exam_records(:record_1).reload.exam_scores.find_by(subject_id: subjects(:math).id).score
  ensure
    file&.unlink
  end

  test "grade directors get all same-grade students in the import template" do
    director = create_grade_director
    # 同年级另一位年级主任分管兴趣班；管理人展示仍区分，但模板按授权年级共享
    other = create_grade_director(genre: "XQ")
    klass = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "XQ", phase: 1, seq: 1, times: 16
    )
    KlassStudent.create!(semester_klass: klass, student: students(:student_7_2), status: "in")
    assert_includes GradeDirectorAssignment.for_students(
      [ students(:student_7_2).id ], campuse: campuses(:campuse_1), semester: semesters(:semester_current)
    ).values, other
    create_grade8_class_with_student

    sign_in_as director
    get import_template_admin_exam_scores_path(exams(:exam_current))

    assert_response :success
    names = template_names(response.body)
    assert_includes names, students(:student_7_1).name
    assert_includes names, students(:student_7_2).name
    refute_includes names, students(:student_8_1).name
  end

  test "managers cannot download the import template or import scores" do
    sign_in_as users(:two)

    get import_template_admin_exam_scores_path(exams(:exam_current))
    assert_redirected_to root_path

    post import_admin_exam_scores_path(exams(:exam_current))
    assert_redirected_to root_path
  end

  private
    def turbo_frame_headers(student = students(:student_7_1))
      {
        "Turbo-Frame" => "exam-score-drawer-frame-#{student.id}",
        "Accept" => "text/vnd.turbo-stream.html, text/html, application/xhtml+xml"
      }
    end

    def create_grade8_class_with_student
      klass = SemesterKlass.create!(
        campuse: campuses(:campuse_1), semester: semesters(:semester_current),
        grade: grades(:grade_8), subject: subjects(:math), teacher: teachers(:math_teacher_1),
        genre: "TG", phase: 1, seq: 1, times: 16
      )
      KlassStudent.create!(semester_klass: klass, student: students(:student_8_1), status: "in")
      klass
    end

    def template_names(body)
      file = Tempfile.new([ "exam-score-template", ".xlsx" ])
      file.binmode
      file.write(body)
      file.close
      xlsx = Roo::Excelx.new(file.path)
      name_col = xlsx.row(1).index("姓名")
      (2..xlsx.last_row).map { |row| xlsx.row(row)[name_col] }
    ensure
      file&.unlink
    end

    def build_upload(headers, rows)
      package = Axlsx::Package.new
      package.workbook.add_worksheet(name: "成绩导入") do |sheet|
        sheet.add_row(headers)
        rows.each { |row| sheet.add_row(row) }
      end
      file = Tempfile.new([ "exam-score-import", ".xlsx" ])
      file.binmode
      file.write(package.to_stream.read)
      file.close
      [ Rack::Test::UploadedFile.new(file.path, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"), file ]
    end

    def create_grade_director(genre: "TG")
      user = User.create!(name: "成绩主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ genre ]
      )
      user
    end
end
