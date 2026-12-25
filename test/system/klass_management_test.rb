require "application_system_test_case"

class KlassManagementTest < ApplicationSystemTestCase
  test "从班级菜单切换到同科目的其他班级" do
    sign_in
    visit admin_semester_klass_path(semester_klasses(:sk_math_2))

    find("summary[aria-label='切换班级']").click
    within(".dropdown-content .menu") { click_link semester_klasses(:sk_math_3).name }

    assert_current_path admin_semester_klass_path(semester_klasses(:sk_math_3))
    find("summary[aria-label='切换班级']").click
    assert_selector ".dropdown-content a.menu-active", text: semester_klasses(:sk_math_3).name
  end

  test "预留下学期并在预留表中生成班级" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    visit admin_semester_klass_path(sk)

    find("input[data-attendance-select-target='rowCheckbox'][value='#{students(:student_7_1).id}']").check
    click_button "预留"

    within("#reserve-drawer") do
      assert_selector "[data-attendance-select-target='reserveList']", text: students(:student_7_1).name
      within("form[action='#{reserve_admin_semester_klass_path(sk)}']") do
        select "精英班", from: "班型"
        click_button "确认预留"
      end
    end

    assert_text "已预留 1 名学员"
    # 预留只登记，不直接建班
    assert_equal 0, SemesterKlass.where(semester: semesters(:semester_next)).count

    # 学员年级与班级年级一致才可进班：生成班级前先把学员升级到预留的目标年级
    students(:student_7_1).update!(grade: grades(:grade_8))

    visit admin_reservations_path(semester_id: semesters(:semester_next).id)
    assert_text "待分班"

    reservation = Reservation.find_by!(student: students(:student_7_1), semester: semesters(:semester_next))
    find("input[data-reservation-select-target='rowCheckbox'][value='#{reservation.id}']").check
    click_button "批量进班"

    within("#batch-enroll-content") do
      key = reservation.group_key_string
      # 预留时未指定教师，生成前需在弹窗里为分组选择本科目教师
      within("[data-batch-group='#{key}']") { select "张", from: "教师" }
      click_button "确认进班"
    end

    assert_text "已生成 1 个班级"
    target = SemesterKlass.where(semester: semesters(:semester_next)).order(:id).last
    assert_equal grades(:grade_8), target.grade
    assert target.klass_students.exists?(student_id: students(:student_7_1).id)
  end

  test "预留抽屉列出无法重复预留的学员姓名" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    KlassStudent.create!(semester_klass: sk, student: students(:student_7_2), status: "in")
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_8), teacher: teachers(:math_teacher_1), genre: "JY",
      source_semester: sk.semester, source_semester_klass: sk
    )
    visit admin_semester_klass_path(sk)

    find("input[data-attendance-select-target='rowCheckbox'][value='#{students(:student_7_1).id}']").check
    find("input[data-attendance-select-target='rowCheckbox'][value='#{students(:student_7_2).id}']").check
    click_button "预留"

    within("#reserve-drawer") do
      assert_selector "[data-attendance-select-target='reserveList']", text: students(:student_7_2).identity_label
      assert_selector "[data-attendance-select-target='reserveSkipped']",
        text: "以下 1 名学员已预留或不在班，无需重复预留：#{students(:student_7_1).identity_label}"
    end
  end

  test "在预留抽屉直接加入下学期已有班级" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    target = semester_klasses(:sk_math_n1)
    visit admin_semester_klass_path(sk)

    find("input[data-attendance-select-target='rowCheckbox'][value='#{students(:student_7_1).id}']").check
    click_button "预留"

    within("#reserve-drawer") do
      choose "加入下学期已有班级"
      select "#{target.name}（#{target.teacher.name} 老师 · 在班 0 人）",
        from: "下学期已有班级（#{target.subject.name}）"
      click_button "确认加入班级"
    end

    assert_text "已将 1 名学员加入班级 #{target.name}"
    assert target.klass_students.active.exists?(student_id: students(:student_7_1).id, status: "in")
    assert Reservation.find_by!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: subjects(:math)
    ).generated?

    visit admin_reservations_path(status: "generated")
    assert_selector "tr[data-reservation-section='generated'] td", text: "已进班"
    assert_selector "tr[data-reservation-row]", text: target.name
  end

  test "在预留抽屉直接开设下学期新班级" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    visit admin_semester_klass_path(sk)

    find("input[data-attendance-select-target='rowCheckbox'][value='#{students(:student_7_1).id}']").check
    click_button "预留"

    within("#reserve-drawer") do
      choose "直接开设新班级"
      select "七年级", from: "目标年级"
      select "精英班", from: "班型"
      click_button "开设新班级并加入"
    end

    assert_text "开设新班级"
    target = SemesterKlass.where(semester: semesters(:semester_next)).order(:id).last
    assert_equal grades(:grade_7), target.grade
    assert_equal "JY", target.genre
    assert target.klass_students.active.exists?(student_id: students(:student_7_1).id, status: "in")
    assert Reservation.find_by!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: subjects(:math)
    ).generated?

    visit admin_reservations_path(status: "generated")
    assert_selector "tr[data-reservation-section='generated'] td", text: "已进班"
    assert_selector "tr[data-reservation-row]", text: target.name
  end

  test "考勤表勾选学员后批量移出" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    visit admin_semester_klass_path(sk)

    find("input[data-attendance-select-target='rowCheckbox'][value='#{students(:student_7_1).id}']").check
    click_button "移出"

    within("dialog#remove-modal") do
      assert_selector "[data-attendance-select-target='removeList']", text: students(:student_7_1).name
      click_button "确认移出"
    end

    assert_text "已移出 1 名学员"
    assert klass_students(:ks_2).reload.archived_at.present?
    assert_text "已移出学员"
  end

  test "已开课的班级不能移出学员" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    sk.courses.find_by!(seq: 1).update!(start_date: Date.current)
    visit admin_semester_klass_path(sk)

    find("input[data-attendance-select-target='rowCheckbox'][value='#{students(:student_7_1).id}']").check

    remove_button = find("button[data-attendance-select-target='removeButton']")
    assert remove_button.disabled?, "已开课后移出按钮应保持禁用"
    assert_includes remove_button["title"], "不能移出学员"

    delete_button = find("button[data-attendance-select-target='transferButton']")
    assert_not delete_button.disabled?, "已开课后应改用转出"
  end

  test "超级管理员可以硬删除班级学员" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    ks = klass_students(:ks_2)
    visit admin_semester_klass_path(sk)

    find("input[data-attendance-select-target='rowCheckbox'][value='#{students(:student_7_1).id}']").check
    click_button "硬删除"

    within("dialog#purge-modal") do
      assert_text "永久删除"
      click_button "确认硬删除"
    end

    assert_text "已硬删除 1 名学员"
    assert_nil KlassStudent.find_by(id: ks.id)
  end

  test "超级管理员能看到硬删除入口" do
    sign_in
    visit admin_semester_klass_path(semester_klasses(:sk_math_2))

    assert_selector "button[data-attendance-select-target='purgeButton']"
  end

  test "管理员看不到硬删除入口" do
    manager = User.create!(name: "硬删除经理#{SecureRandom.hex(4)}", password: "password")
    UserCampuse.create!(
      user: manager, campuse: campuses(:campuse_1), role: "manager",
      grade_ids: [ grades(:grade_7).id ]
    )
    sign_in(name: manager.name)

    visit admin_semester_klass_path(semester_klasses(:sk_math_2))

    assert_no_selector "button[data-attendance-select-target='purgeButton']"
  end

  test "年级主任看不到硬删除入口" do
    director = User.create!(name: "系统测试主任#{SecureRandom.hex(4)}", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    sk = semester_klasses(:sk_math_2)
    sk.update!(grade_director: director)
    sign_in(name: director.name)

    visit admin_semester_klass_path(sk)

    assert_no_selector "button[data-attendance-select-target='purgeButton']"
  end

  test "开班搜索不到学员时可以快速添加并直接选中" do
    sign_in
    visit admin_semester_klasses_path

    find("label[for='drawer-klass-new']").click
    drawer = find("#drawer-klass-new", visible: :all).ancestor(".drawer-end")

    within(drawer) do
      choose_grade "七年级"
      fill_in "搜索学员姓名", with: "新学员"
      assert_text "没有匹配的学员"
      click_button "快速添加学员"
      assert_selector "[data-student-multiselect-target='selected']", text: "新学员", wait: 5
      pick_teacher "张"
      fill_in "课次", with: "3"
      click_button "开班"
    end

    assert_text "班级创建成功"
    created = SemesterKlass.order(:id).last
    assert created.klass_students.exists?(student: Student.find_by!(name: "新学员"))
  end

  test "开班可以粘贴名单导入学员" do
    sign_in
    visit admin_semester_klasses_path

    find("label[for='drawer-klass-new']").click
    drawer = find("#drawer-klass-new", visible: :all).ancestor(".drawer-end")

    within(drawer) do
      choose_grade "七年级"
      choose "粘贴名单"
      fill_in "粘贴名单（每行：姓名,入班课次）", with: "7_学生2,2\n7_学生3\n新粘同学,1\n新粘同学,1"
      pick_teacher "张"
      fill_in "课次", with: "3"
      click_button "开班"
    end

    assert_text "班级创建成功"
    assert_text "新建 1 名学员"
    assert_text "跳过 1 行"
    created = SemesterKlass.order(:id).last
    assert created.klass_students.exists?(student: students(:student_7_2))
    assert created.klass_students.exists?(student: students(:student_7_3))
    newcomer = Student.find_by!(name: "新粘同学")
    assert_equal created.grade, newcomer.grade
    assert created.klass_students.exists?(student: newcomer)
  end

  test "开班可以选择第二阶段" do
    sign_in
    visit admin_semester_klasses_path

    find("label[for='drawer-klass-new']").click
    drawer = find("#drawer-klass-new", visible: :all).ancestor(".drawer-end")

    within(drawer) do
      choose_phase "第二阶段"
      choose_genre "提高班"
      choose_grade "七年级"
      pick_teacher "张"
      fill_in "课次", with: "3"
      click_button "开班"
    end

    assert_text "班级创建成功"
    created = SemesterKlass.order(:id).last
    assert_equal 2, created.phase
    assert_equal "二期7数提1", created.name
    assert_text created.name
  end

  test "班级页操作按钮排在同一行" do
    sign_in
    visit admin_semester_klass_path(semester_klasses(:sk_math_2))

    tops = all("[data-page-actions] > *").map { |el| el.evaluate_script("this.getBoundingClientRect().top") }
    assert_operator tops.max - tops.min, :<=, 4, "按钮未横排：#{tops.inspect}"
  end

  test "班级考勤页可以开班" do
    sign_in
    visit admin_semester_klass_path(semester_klasses(:sk_math_2))

    find("label[for='drawer-klass-new']").click
    drawer = find("#drawer-klass-new", visible: :all).ancestor(".drawer-end")

    within(drawer) do
      choose_genre "提高班"
      choose_grade "七年级"
      pick_teacher "张"
      fill_in "课次", with: "3"
      click_button "开班"
    end

    assert_text "班级创建成功"
    created = SemesterKlass.order(:id).last
    assert_current_path admin_semester_klass_path(created)
    assert_equal 3, created.courses.count
  end

  test "可以选择课次批量开课" do
    sign_in
    sk = semester_klasses(:sk_math_2)
    visit admin_semester_klass_path(sk)

    select "第 3 课", from: "开课到"
    click_button "批量开课"

    assert_text "已开第 1–3 课"
    assert_equal 3, sk.courses.where.not(start_date: nil).count
    # 「开第 N 课」单节按钮已移除；批量开课后「开课到」默认选中下一个未开课课次
    assert_selector "select#through_seq option[selected]", text: "第 4 课"
  end

  test "超级管理员可以删除未开课的班级" do
    sign_in
    sk = semester_klasses(:sk_math_3)
    visit admin_semester_klass_path(sk)

    accept_confirm(/确定删除班级/) { click_button "删除班级" }

    assert_text "已删除班级 #{sk.name}"
    assert_current_path admin_semester_klasses_path
    assert_not SemesterKlass.exists?(sk.id)
  end

  test "管理员和年级主任看不到删除班级入口" do
    manager = User.create!(name: "删除班级经理#{SecureRandom.hex(4)}", password: "password")
    UserCampuse.create!(
      user: manager, campuse: campuses(:campuse_1), role: "manager",
      grade_ids: [ grades(:grade_7).id ]
    )
    sign_in(name: manager.name)

    visit admin_semester_klass_path(semester_klasses(:sk_math_2))

    assert_no_selector "button", text: "删除班级"
  end

  test "年级主任看不到删除班级入口" do
    director = User.create!(name: "删除班级主任#{SecureRandom.hex(4)}", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    sk = semester_klasses(:sk_math_2)
    sk.update!(grade_director: director)
    sign_in(name: director.name)

    visit admin_semester_klass_path(sk)

    assert_no_selector "button", text: "删除班级"
  end

  test "切换年级和教师会持续更新课次默认值" do
    sign_in
    visit admin_semester_klasses_path

    find("label[for='drawer-klass-new']").click
    drawer = find("#drawer-klass-new", visible: :all).ancestor(".drawer-end")

    within(drawer) do
      choose_grade "七年级"
      pick_teacher "张"
      assert_field "课次", with: "16"

      choose_grade "八年级"
      pick_teacher "王"
      assert_field "课次", with: "12"

      choose_grade "七年级"
      assert_field "课次", with: ""
      pick_teacher "张"
      assert_field "课次", with: "16"
    end
  end

  test "学员名单抽屉可从预留表选学员并回填预留" do
    sign_in
    sk = semester_klasses(:sk_math_n1)
    student = students(:student_7_1)
    reservation = Reservation.create!(
      student: student, semester: sk.semester, subject: sk.subject,
      grade: sk.grade, genre: "JY", teacher: teachers(:math_teacher_2),
      source_semester: semesters(:semester_current),
      source_semester_klass: semester_klasses(:sk_math_2)
    )
    visit admin_semester_klass_path(sk)

    find("label[for='drawer-klass-roster']").click
    drawer = find("#drawer-klass-roster", visible: :all).ancestor(".drawer-end")
    within(drawer) do
      find("input[type='radio'][value='reservations']").choose
      # 默认按本班班型（提高班）预筛选，切到精英班后重新加载抽屉
      find("select[name='reservation_genre']").select("精英班")
      click_button "筛选"
      find("input[name='reservation_ids[]'][value='#{reservation.id}']").check
      click_button "加入班级"
    end

    assert_text "学员名单已更新，已加入 1 名学员"
    assert sk.klass_students.active.exists?(student_id: student.id)
    reservation.reload
    assert reservation.generated?
    assert_equal sk.id, reservation.semester_klass_id
  end

  test "在班级管理页开班并生成课次" do
    sign_in
    visit admin_semester_klasses_path

    find("label[for='drawer-klass-new']").click
    drawer = find("#drawer-klass-new", visible: :all).ancestor(".drawer-end")

    within(drawer) do
      choose_genre "精英班"
      choose_grade "七年级"
      pick_teacher "张"
      assert_field "课次", with: "16"
      fill_in "课次", with: "3"
      click_button "开班"
    end

    assert_text "班级创建成功"
    assert_text "一期7数精1"
    assert_equal 3, SemesterKlass.order(:id).last.courses.count
  end

  test "开班抽屉默认选中负责的首个年级和提高班，教师可搜索选择" do
    sign_in
    visit admin_semester_klasses_path

    find("label[for='drawer-klass-new']").click
    drawer = find("#drawer-klass-new", visible: :all).ancestor(".drawer-end")

    within(drawer) do
      assert_checked_field "klass_new_semester_klass_grade_id_#{grades(:grade_7).id}"
      assert_checked_field "klass_new_semester_klass_genre_tg"
      assert_field "教师", with: ""

      # 按科目搜索：列出该科目的全部教师
      fill_in "教师", with: "英语"
      results = find("[data-search-select-target='results']")
      assert results.has_button?("王")
      assert results.has_button?("李")
      assert results.has_no_button?("张")

      # 按姓名搜索后选中，隐藏的 select 同步写入教师 id
      fill_in "教师", with: "李"
      within("[data-search-select-target='results']") { click_button "李" }
      assert_field "教师", with: "李"
      assert_equal teachers(:eng_teacher_2).id.to_s,
        find("select[name='semester_klass[teacher_id]']", visible: :all).value

      # 没有匹配项，且不会留下选不中的自由文本
      fill_in "教师", with: "不存在的老师"
      assert_text "没有匹配的选项"
      find("h3", text: "开班", match: :first).click
      assert_field "教师", with: "李"
    end
  end

  private
    # 开班抽屉里年级、班型、阶段是按钮组，教师是可搜索选择器
    def choose_grade(name)
      choose "klass_new_semester_klass_grade_id_#{Grade.find_by!(name:).id}"
    end

    def choose_genre(name)
      choose "klass_new_semester_klass_genre_#{SemesterKlass::GENRE_MAP.fetch(name).downcase}"
    end

    def choose_phase(name)
      choose "klass_new_semester_klass_phase_#{SemesterKlass::PHASE_MAP.key(name)}"
    end

    def pick_teacher(name)
      fill_in "教师", with: name
      within("[data-search-select-target='results']") { click_button name }
    end
end
