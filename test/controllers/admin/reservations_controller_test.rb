require "test_helper"

class Admin::ReservationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @sk = semester_klasses(:sk_math_2)
    @student = students(:student_7_1)
    @other = students(:student_7_2)
  end

  def reserve(student, genre:, grade: grades(:grade_8), semester: semesters(:semester_next),
      teacher: teachers(:math_teacher_1), source: @sk)
    Reservation.create!(
      student: student, semester: semester, subject: subjects(:math), grade: grade,
      teacher: teacher, genre: genre, source_semester: source.semester, source_semester_klass: source
    )
  end

  test "index surfaces and lists current-semester pending reservations after a switch" do
    Reservation.create!(student: @student, semester: semesters(:semester_current),
      subject: subjects(:math), grade: grades(:grade_7), genre: "TG")
    reserve(@other, genre: "TG") # 下学期预留仍在主视图

    get admin_reservations_path

    assert_response :success
    assert_select "*", text: /还有 1 条待分班预留/
    assert_select "tbody tr[data-reservation-row]", count: 1
    assert_select "td", text: /#{@other.identity_label}/

    get admin_reservations_path(view: "carryover", status: "pending")

    assert_response :success
    assert_select "*", text: /当前学期待处理/
    assert_select "tbody tr[data-reservation-row]", count: 1
    assert_select "td", text: /#{@student.identity_label}/
  end

  test "index lists reservations targeting the selected semester" do
    reserve(@student, genre: "JY")
    reserve(@other, genre: "TG", source: semester_klasses(:sk_math_1))

    get admin_reservations_path

    assert_response :success
    assert_select "th", text: "来源"
    assert_select "th", text: "预留目标学期", count: 0
    assert_select "tbody tr[data-reservation-row]", count: 2
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{@other.identity_label}/
    # 年级 / 科目 / 班型 / 阶段移到分组表头
    assert_select "tr[data-reservation-section='pending'] td", text: /八年级.*数学.*精英班 一期/
    # 首列为勾选框：第 2 列学员，第 3 列来源（源学期 + 源班级）
    assert_select "tbody tr[data-reservation-row] td:nth-child(3)", text: /#{Regexp.escape(semesters(:semester_previous).name)}/
    assert_select "td", text: /待分班/, count: 2
    # 单行只提供修改 / 取消，不再提供「生成班级」，生成统一走批量进班
    assert_select "th", text: "操作"
    assert_select "button, a", text: /生成班级/, count: 0
  end

  test "index offers edit and cancel for pending reservations" do
    reservation = reserve(@student, genre: "JY")

    get admin_reservations_path

    assert_select "button[data-modal-id='reservation-edit-modal-#{reservation.id}']", text: "修改"
    assert_select "dialog#reservation-edit-modal-#{reservation.id}" do
      assert_select "form[action='#{admin_reservation_path(reservation)}']" do
        assert_select "select[name='grade_id'] option", text: "八年级"
        assert_select "select[name='genre']"
        assert_select "select[name='teacher_id'] option", text: "暂不指定"
        assert_select "select[name='paid'] option[selected][value='0']", text: "未缴费"
      end
    end
    assert_select "button", text: "未缴"
    assert_select "button", text: "取消"
  end

  test "index filters by source class and shows the source class column" do
    reserve(@student, genre: "JY")
    reserve(@other, genre: "TG", source: semester_klasses(:sk_math_1))

    get admin_reservations_path(q: { source_semester_klass_id_eq: @sk.id })

    assert_response :success
    assert_select "tbody tr[data-reservation-row]", count: 1
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{@other.identity_label}/, count: 0
    assert_select "td", text: /#{Regexp.escape(@sk.name)}/
    assert_select "span.badge", text: /源班级：#{Regexp.escape(@sk.name)}/
  end

  test "index only shows reservations targeting the next semester" do
    reserve(@student, genre: "JY") # 目标下学期，应显示
    reserve(@other, genre: "TG", semester: semesters(:semester_current), source: semester_klasses(:sk_math_1))

    get admin_reservations_path

    assert_select "tbody tr[data-reservation-row]", count: 1
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{@other.identity_label}/, count: 0
  end

  test "index fixes the target semester to the next one without a semester selector" do
    reserve(@student, genre: "JY")

    get admin_reservations_path(semester_id: semesters(:semester_previous).id)

    assert_response :success
    assert_select "input[name='semester_id']", count: 0
    assert_match "#{semesters(:semester_current).name}续#{semesters(:semester_next).name}", response.body
    assert_select "tbody tr[data-reservation-row]", count: 1
  end

  test "index filters by reservation content" do
    reserve(@student, genre: "JY")
    reserve(@other, genre: "TG")

    get admin_reservations_path(q: { genre_in: [ "JY" ] })

    assert_select "tbody tr[data-reservation-row]", count: 1
    assert_select "td", text: /#{@student.identity_label}/

    get admin_reservations_path(q: { genre_in: [ "XQ" ] })

    assert_select "tbody tr[data-reservation-row]", count: 0

    # 年级 + 科目组合筛选
    get admin_reservations_path(
      q: { grade_id_in: [ grades(:grade_8).id ], subject_id_in: [ subjects(:math).id ] }
    )

    assert_select "tbody tr[data-reservation-row]", count: 2

    get admin_reservations_path(q: { student_name_cont: @other.name.last(2) }, status: "pending")

    assert_select "tbody tr[data-reservation-row]", count: 1
    assert_select "td", text: /#{@other.identity_label}/
  end

  test "index filters out generated reservations unless asked" do
    reserve(@student, genre: "JY")
    Reservation.last.update!(semester_klass: semester_klasses(:sk_math_1))

    get admin_reservations_path(status: "pending")

    assert_select "tbody tr[data-reservation-row]", count: 0

    get admin_reservations_path(status: "generated")

    assert_select "tbody tr[data-reservation-row]", count: 1
    assert_select "tr[data-reservation-section='generated'] td", text: /已进班.*#{Regexp.escape(semester_klasses(:sk_math_1).name)}/
  end

  test "manager sees reservations from their own grade into the grade above" do
    sign_in_as users(:two)
    reserve(@student, genre: "JY")
    # 目标年级与来源班级都不在授权年级（八、九年级）内
    hidden = SemesterKlass.create!(
      campuse: campuses(:campuse_1), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      seq: 91, genre: "TG", grade: grades(:grade_7), semester: semesters(:semester_current), times: 1
    )
    Reservation.create!(
      student: @other, semester: semesters(:semester_next), subject: subjects(:math), grade: grades(:grade_7),
      teacher: teachers(:math_teacher_1), genre: "JY", source_semester: hidden.semester, source_semester_klass: hidden
    )

    get admin_reservations_path

    assert_select "tbody tr[data-reservation-row]", count: 1
    assert_select "td", text: /#{@student.identity_label}/
  end

  test "management actions refuse reservations outside the current and next semester" do
    beyond = Semester.create!(campuse: campuses(:campuse_1), name: "远期学期", seq: 9, calendar_type: "weekend")
    far = reserve(@student, genre: "JY", semester: beyond)
    historical = reserve(@other, genre: "JY", semester: semesters(:semester_previous))

    patch admin_reservation_path(far), params: {
      grade_id: grades(:grade_7).id, genre: "TG", teacher_id: ""
    }
    assert_redirected_to admin_reservations_path
    assert_match "该学期为更晚的未来学期", flash[:alert]
    assert_equal grades(:grade_8), far.reload.grade

    patch toggle_paid_admin_reservation_path(historical)
    assert_redirected_to admin_reservations_path
    assert_match "已锁定只读", flash[:alert]
    assert_not historical.reload.paid

    assert_no_difference "Reservation.count" do
      delete admin_reservation_path(far)
    end
    assert_redirected_to admin_reservations_path
    assert_match "该学期为更晚的未来学期", flash[:alert]
    assert far.reload.persisted?
  end

  test "update changes the reservation target" do
    reservation = reserve(@student, genre: "JY")

    patch admin_reservation_path(reservation), params: {
      grade_id: grades(:grade_7).id, genre: "TG", teacher_id: teachers(:math_teacher_2).id
    }

    assert_redirected_to admin_reservations_path
    reservation.reload
    assert_equal grades(:grade_7), reservation.grade
    assert_equal "TG", reservation.genre
    assert_equal teachers(:math_teacher_2), reservation.teacher
  end

  test "update saves the paid flag" do
    reservation = reserve(@student, genre: "JY")

    patch admin_reservation_path(reservation), params: {
      grade_id: reservation.grade_id, genre: reservation.genre, teacher_id: "", paid: "1"
    }

    assert_redirected_to admin_reservations_path
    assert reservation.reload.paid?
  end

  test "update can set the paid mark back to unpaid" do
    reservation = reserve(@student, genre: "JY")
    reservation.update!(paid: true)

    patch admin_reservation_path(reservation), params: {
      grade_id: reservation.grade_id, genre: reservation.genre, teacher_id: "", paid: "0"
    }

    assert_redirected_to admin_reservations_path
    assert_equal false, reservation.reload.paid
  end

  test "toggle_paid switches unpaid and paid for pending and generated reservations" do
    reservation = reserve(@student, genre: "JY")
    assert_equal false, reservation.paid

    patch toggle_paid_admin_reservation_path(reservation)

    assert_redirected_to admin_reservations_path
    assert_equal true, reservation.reload.paid
    assert_match "已标记为已缴费", flash[:notice]

    patch toggle_paid_admin_reservation_path(reservation)

    assert_equal false, reservation.reload.paid
    assert_match "已标记为未缴费", flash[:notice]

    reservation.update!(semester_klass: semester_klasses(:sk_math_1), paid: false)
    patch toggle_paid_admin_reservation_path(reservation)

    assert_equal true, reservation.reload.paid
  end

  test "only admins can toggle or update the paid flag" do
    sign_in_as users(:two)
    reservation = reserve(@student, genre: "JY")

    patch toggle_paid_admin_reservation_path(reservation)

    assert_response :not_found
    refute reservation.reload.paid?

    patch admin_reservation_path(reservation), params: {
      grade_id: reservation.grade_id, genre: reservation.genre, teacher_id: reservation.teacher_id, paid: "1"
    }

    assert_match "只有管理员可以变更缴费状态", flash[:alert]
    refute reservation.reload.paid?
  end

  test "non-admin views show the paid status without the toggle" do
    sign_in_as users(:two)
    reservation = reserve(@student, genre: "JY")
    reservation.update!(paid: true)

    get admin_reservations_path

    assert_select "span.badge", text: "已缴"
    assert_select "form[action*='toggle_paid']", count: 0
    assert_select "input[name='paid']", count: 0
  end

  test "toggle_paid rejects reservations outside the user's scope" do
    sign_in_as users(:two)
    hidden = SemesterKlass.create!(
      campuse: campuses(:campuse_1), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      seq: 93, genre: "TG", grade: grades(:grade_7), semester: semesters(:semester_current), times: 1
    )
    reservation = Reservation.create!(
      student: @other, semester: semesters(:semester_next), subject: subjects(:math), grade: grades(:grade_7),
      teacher: teachers(:math_teacher_1), genre: "JY", source_semester: hidden.semester, source_semester_klass: hidden
    )

    patch toggle_paid_admin_reservation_path(reservation)

    assert_response :not_found
    refute reservation.reload.paid?
  end

  test "only admins see the batch payment entry and modal" do
    get admin_reservations_path

    assert_select "button[data-modal-id='reservation-batch-paid-modal']", text: "按名单标记缴费"
    assert_select "dialog#reservation-batch-paid-modal form[action='#{batch_paid_admin_reservations_path}'] textarea[name='names']"

    sign_in_as users(:two)
    get admin_reservations_path

    assert_select "button[data-modal-id='reservation-batch-paid-modal']", count: 0
    assert_select "textarea[name='names']", count: 0
  end

  test "batch_paid marks pasted names and reports unmatched names" do
    reservation = reserve(@student, genre: "JY")
    other = reserve(@other, genre: "TG")

    with_memory_cache do
      post batch_paid_admin_reservations_path, params: { names: "#{@student.name}\n查无此人", paid: "1" }

      assert_equal [ "未匹配：查无此人" ], FlashDetails.load(flash[:details_token])
    end

    assert_redirected_to admin_reservations_path
    assert reservation.reload.paid?
    refute other.reload.paid?
    assert_match "已按名单标记 1 名学员为已缴费", flash[:notice]
    assert_match "1 个姓名未匹配", flash[:notice]
  end

  test "batch_paid can clear the paid flag" do
    reservation = reserve(@student, genre: "JY")
    reservation.update!(paid: true)

    post batch_paid_admin_reservations_path, params: { names: @student.name, paid: "0" }

    assert_redirected_to admin_reservations_path
    refute reservation.reload.paid?
    assert_match "标记 1 名学员为未缴费", flash[:notice]
  end

  test "batch_paid reads the first column of an Excel paste and strips the identity suffix" do
    reservation = reserve(@student, genre: "JY")
    other = reserve(@other, genre: "TG")

    post batch_paid_admin_reservations_path,
      params: { names: "#{@student.name}（序号 2）\t八年级\n#{@other.name}，八年级" }

    assert_redirected_to admin_reservations_path
    assert reservation.reload.paid?
    assert other.reload.paid?
    assert_match "已按名单标记 2 名学员", flash[:notice]
  end

  test "batch_paid only matches reservations inside the current filter" do
    reservation = reserve(@student, genre: "JY") # 目标年级 grade_8

    post batch_paid_admin_reservations_path,
      params: { names: @student.name, paid: "1", q: { grade_id_in: [ grades(:grade_7).id ] } }

    assert_match "grade_id_in", response.location
    refute reservation.reload.paid?
    assert_match "都没有匹配到预留", flash[:alert]
  end

  test "only admins can batch mark payment" do
    sign_in_as users(:two)
    reservation = reserve(@student, genre: "JY")

    post batch_paid_admin_reservations_path, params: { names: @student.name, paid: "1" }

    assert_response :not_found
    refute reservation.reload.paid?
  end

  test "batch_paid rejects an empty list" do
    post batch_paid_admin_reservations_path, params: { names: "  \n " }

    assert_redirected_to admin_reservations_path
    assert_match "请粘贴需要标记的学员姓名", flash[:alert]
  end

  test "only admins see the batch delete entry and modal" do
    reserve(@student, genre: "JY")

    get admin_reservations_path

    assert_select "button[data-reservation-select-target='deleteButton']", text: "批量删除"
    assert_select "dialog#reservation-batch-delete-modal form[action='#{batch_destroy_admin_reservations_path}']"

    sign_in_as users(:two)
    get admin_reservations_path

    assert_select "button[data-reservation-select-target='deleteButton']", count: 0
    assert_select "#reservation-batch-delete-modal", count: 0
  end

  test "only admins can select generated reservations for batch delete" do
    generated = reserve(@other, genre: "TG")
    generated.update!(semester_klass: semester_klasses(:sk_math_1))

    get admin_reservations_path(status: "all")

    assert_select "input[data-reservation-select-target='rowCheckbox'][value='#{generated.id}'][data-group-key='generated-#{semester_klasses(:sk_math_1).id}']"
    assert_select "input[data-reservation-select-target='groupSelectAll'][data-group-key='generated-#{semester_klasses(:sk_math_1).id}']"

    sign_in_as users(:two)
    get admin_reservations_path(status: "all")

    assert_select "input[data-reservation-select-target='rowCheckbox'][value='#{generated.id}']", count: 0
    assert_select "input[data-reservation-select-target='groupSelectAll'][data-group-key^='generated-']", count: 0
  end

  test "admin can batch delete pending and generated reservations without touching class enrollments" do
    pending = reserve(@student, genre: "JY")
    generated = reserve(@other, genre: "TG")
    generated.update!(semester_klass: semester_klasses(:sk_math_1))
    kept = reserve(students(:student_7_3), genre: "JY")
    enrollment = KlassStudent.create!(semester_klass: semester_klasses(:sk_math_1), student: @other, status: "in")

    assert_difference -> { Reservation.count }, -2 do
      delete batch_destroy_admin_reservations_path, params: { reservation_ids: [ pending.id, generated.id ] }
    end

    assert_redirected_to admin_reservations_path
    assert_match "已删除 2 条预留记录", flash[:notice]
    refute Reservation.exists?(pending.id)
    refute Reservation.exists?(generated.id)
    assert Reservation.exists?(kept.id)
    assert KlassStudent.exists?(enrollment.id)
  end

  test "batch_destroy keeps the current list filters" do
    reservation = reserve(@student, genre: "JY")

    delete batch_destroy_admin_reservations_path,
      params: { reservation_ids: [ reservation.id ], status: "all", q: { grade_id_in: [ grades(:grade_8).id ] } }

    assert_match "status=all", response.location
    assert_match "grade_id_in", response.location
    refute Reservation.exists?(reservation.id)
  end

  test "batch destroy is denied for non-admin users" do
    reservation = reserve(@student, genre: "JY")
    sign_in_as users(:two)

    assert_no_difference -> { Reservation.count } do
      delete batch_destroy_admin_reservations_path, params: { reservation_ids: [ reservation.id ] }
    end

    assert_response :not_found
  end

  test "batch_destroy rejects an empty selection" do
    delete batch_destroy_admin_reservations_path, params: { reservation_ids: [] }

    assert_redirected_to admin_reservations_path
    assert_match "请选择要删除的预留", flash[:alert]
  end

  test "batch_destroy refuses reservations outside the current and next semester" do
    beyond = Semester.create!(campuse: campuses(:campuse_1), name: "远期学期", seq: 9, calendar_type: "weekend")
    far = reserve(@student, genre: "JY", semester: beyond)

    assert_no_difference -> { Reservation.count } do
      delete batch_destroy_admin_reservations_path, params: { reservation_ids: [ far.id ] }
    end

    assert_redirected_to admin_reservations_path
    assert_match "该学期为更晚的未来学期", flash[:alert]
    assert far.reload.persisted?
  end

  test "update can clear the teacher" do
    reservation = reserve(@student, genre: "JY")

    patch admin_reservation_path(reservation), params: { grade_id: reservation.grade_id, genre: reservation.genre, teacher_id: "" }

    assert_nil reservation.reload.teacher
  end

  test "update rejects a teacher from another subject" do
    reservation = reserve(@student, genre: "JY")

    patch admin_reservation_path(reservation), params: {
      grade_id: reservation.grade_id, genre: reservation.genre, teacher_id: teachers(:eng_teacher_1).id
    }

    assert_match "所选教师不是本科目的在任教师", flash[:alert]
    assert_equal teachers(:math_teacher_1), reservation.reload.teacher
  end

  test "update rejects a teacher without the grade / genre grant" do
    reservation = reserve(@student, genre: "JY")

    patch admin_reservation_path(reservation), params: {
      grade_id: reservation.grade_id, genre: reservation.genre, teacher_id: teachers(:teacher_7_tg).id
    }

    assert_match "该教师没有该年级 / 班型的带课权限", flash[:alert]
    assert_equal teachers(:math_teacher_1), reservation.reload.teacher
  end

  test "grade director can move a reservation across genres" do
    director = create_grade_director(genres: [ "JY" ])
    director.user_campuses.find_by(campuse: campuses(:campuse_1))
            .update!(grade_ids: [ grades(:grade_7).id, grades(:grade_8).id ])
    @sk.update!(grade_director: director)
    reservation = reserve(@student, genre: "JY")
    sign_in_as director

    patch admin_reservation_path(reservation), params: {
      grade_id: reservation.grade_id, genre: "TG", teacher_id: ""
    }

    assert_equal "TG", reservation.reload.genre
  end

  test "generated reservations cannot be updated or cancelled" do
    reservation = reserve(@student, genre: "JY")
    reservation.update!(semester_klass: semester_klasses(:sk_math_1))

    patch admin_reservation_path(reservation), params: { grade_id: grades(:grade_7).id, genre: "TG" }

    assert_match "已进班的预留不能修改", flash[:alert]
    assert_equal "JY", reservation.reload.genre

    assert_no_difference -> { Reservation.count } do
      delete admin_reservation_path(reservation)
    end
    assert_match "已进班的预留不能取消", flash[:alert]
  end

  test "destroy cancels a pending reservation" do
    reservation = reserve(@student, genre: "JY")

    assert_difference -> { Reservation.count }, -1 do
      delete admin_reservation_path(reservation)
    end
    assert_match "已取消", flash[:notice]
  end

  test "manager cannot update or cancel reservations outside their grades" do
    sign_in_as users(:two)
    hidden = SemesterKlass.create!(
      campuse: campuses(:campuse_1), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      seq: 92, genre: "TG", grade: grades(:grade_7), semester: semesters(:semester_current), times: 1
    )
    reservation = Reservation.create!(
      student: @other, semester: semesters(:semester_next), subject: subjects(:math), grade: grades(:grade_7),
      teacher: teachers(:math_teacher_1), genre: "JY", source_semester: hidden.semester, source_semester_klass: hidden
    )

    patch admin_reservation_path(reservation), params: { grade_id: grades(:grade_7).id, genre: "TG" }
    assert_response :not_found

    assert_no_difference -> { Reservation.count } do
      delete admin_reservation_path(reservation)
    end
    assert_response :not_found
  end

  test "index renders batch selection and shows every filter" do
    pending = reserve(@student, genre: "JY")
    generated = reserve(@other, genre: "TG")
    generated.update!(semester_klass: semester_klasses(:sk_math_1))

    get admin_reservations_path

    assert_select "input[data-reservation-select-target='rowCheckbox'][value='#{pending.id}'][data-group-key]"
    assert_select "input[data-reservation-select-target='rowCheckbox'][value='#{generated.id}']", count: 0
    assert_select "dialog#reservation-batch-enroll-modal [data-reservation-select-target='batchModalSlot'] #batch-enroll-content form[action='#{batch_enroll_admin_reservations_path}']"
    assert_select "dialog#reservation-batch-enroll-modal [data-reservation-select-target='batchModalSlot'] #batch-enroll-content [data-reservation-select-target='groupNames']"
    assert_select "#drawer-batch-enroll[data-reservation-select-target='batchDrawerToggle']"
    assert_select ".drawer-end [data-reservation-select-target='batchDrawerSlot']"
    assert_select "form details", count: 0
    assert_select "form input[name='q[grade_id_in][]']", minimum: 1
    assert_select "form input[name='q[subject_id_in][]']", minimum: 1
    assert_select "form input[name='q[genre_in][]']", minimum: 1
    # 目标学期固定在页头展示，不再提供学期筛选
    assert_select "form input[name='semester_id']", count: 0
    assert_select "form select[name='q[teacher_id_eq]']"
    assert_select "form select[name='q[source_semester_id_eq]']", count: 0
  end

  test "index shows status cards with counts that ignore the active status" do
    reserve(@student, genre: "JY")
    generated = reserve(@other, genre: "TG")
    generated.update!(semester_klass: semester_klasses(:sk_math_1))

    get admin_reservations_path

    assert_select "a[data-status-card='all']", text: /全部\s*2/
    assert_select "a[data-status-card='pending']", text: /待分班\s*1/
    assert_select "a[data-status-card='generated']", text: /已进班\s*1/
    assert_select "a[data-status-card='pending'][href*='status=pending']"

    # 切到待分班后三张卡的数量保持不变，列表只剩待分班
    get admin_reservations_path(status: "pending")

    assert_select "a[data-status-card='all']", text: /全部\s*2/
    assert_select "a[data-status-card='pending']", text: /待分班\s*1/
    assert_select "tbody tr[data-reservation-row]", count: 1
  end

  test "index defaults to only unplaced reservations and can switch to all or generated" do
    pending = reserve(@student, genre: "JY")
    generated = reserve(@other, genre: "TG")
    generated.update!(semester_klass: semester_klasses(:sk_math_1))

    get admin_reservations_path

    assert_select "#reservation_only_unplaced, label", text: "仅看未入班", count: 0
    assert_select "tbody tr[data-reservation-row]", count: 1
    assert_select "td", text: /#{pending.student.identity_label}/
    assert_select "tr[data-reservation-section='pending']"
    assert_select "tr[data-reservation-section='generated']", count: 0
    assert_select "a[data-status-card='all'][href*='status=all']"
    assert_select "a[data-status-card='pending'][href*='status=pending']"
    assert_select "a[data-status-card='generated'][href*='status=generated']"

    get admin_reservations_path(status: "all")

    assert_select "form input[name='status'][type='hidden'][value='all']"
    assert_select "tbody tr[data-reservation-row]", count: 2
    assert_select "tr[data-reservation-section='generated']"

    get admin_reservations_path(status: "generated")

    assert_select "form input[name='status'][type='hidden'][value='generated']"
    assert_select "tbody tr[data-reservation-row]", count: 1
    assert_select "tr[data-reservation-section='generated']"
  end

  test "index groups pending rows by batch group and generated rows by target class" do
    @student.update!(grade: grades(:grade_8))
    @other.update!(grade: grades(:grade_8))
    first = reserve(@student, genre: "JY")
    reserve(@other, genre: "JY")
    generated = reserve(students(:student_7_3), genre: "TG")
    generated.update!(semester_klass: semester_klasses(:sk_math_1))

    get admin_reservations_path(status: "all")

    assert_select "tbody tr[data-reservation-row]", count: 3
    assert_select "tr[data-reservation-section='pending']", count: 1
    assert_select "tr[data-reservation-section='pending'] td", text: /八年级.*数学.*精英班 一期/
    assert_select "tr[data-reservation-section='pending'] td", text: /2 人/
    assert_select "input[data-reservation-select-target='groupSelectAll'][data-group-key='#{first.group_key_string}']"
    assert_select "tr[data-reservation-section='generated'] td", text: /已进班/
    assert_select "tr[data-reservation-section='generated'] td", text: /#{Regexp.escape(semester_klasses(:sk_math_1).name)}/
    # 超级管理员可勾选已进班预留批量删除
    assert_select "tbody tr[data-reservation-row] input[data-reservation-select-target='rowCheckbox'][value='#{generated.id}']"
  end

  test "filter options stay available without matching reservations and respect the user's grades" do
    sign_in_as users(:two)
    reserve(@student, genre: "TG") # 目标八年级，在manager授权内
    Reservation.create!(
      student: @other, semester: semesters(:semester_next), subject: subjects(:eng), grade: grades(:grade_7),
      teacher: teachers(:eng_teacher_1), genre: "JY",
      source_semester: @sk.semester, source_semester_klass: @sk
    )

    get admin_reservations_path

    assert_select "tbody tr[data-reservation-row]", count: 1
    # 年级 / 科目 / 班型来自字典而不是预留数据，空表时也能筛选；年级仍限授权范围
    assert_select "input[name='q[grade_id_in][]'][value='#{grades(:grade_8).id}']"
    assert_select "input[name='q[grade_id_in][]'][value='#{grades(:grade_9).id}']"
    assert_select "input[name='q[grade_id_in][]'][value='#{grades(:grade_7).id}']", count: 0
    assert_select "input[name='q[subject_id_in][]'][value='#{subjects(:math).id}']"
    assert_select "input[name='q[subject_id_in][]'][value='#{subjects(:eng).id}']"
    assert_select "input[name='q[genre_in][]']", count: SemesterKlass::GENRE_MAP.size
    assert_select "select[name='q[teacher_id_eq]'] option", text: "张（数学）"
    assert_select "select[name='q[teacher_id_eq]'] option", text: "王（英语）", count: 0
  end

  test "filter options follow the next semester's grade subject configuration" do
    GradeSubject.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_next),
      grade: grades(:grade_8), subject: subjects(:math), times: 16
    )

    get admin_reservations_path

    assert_select "input[name='q[grade_id_in][]']", count: 1
    assert_select "input[name='q[grade_id_in][]'][value='#{grades(:grade_8).id}']"
    assert_select "input[name='q[subject_id_in][]']", count: 1
    assert_select "input[name='q[subject_id_in][]'][value='#{subjects(:math).id}']"
  end

  test "grade director sees no grade filter and all genres" do
    director = create_grade_director(genres: [ "TG", "JY" ])
    @sk.update!(grade_director: director)
    reserve(@student, genre: "TG")
    sign_in_as director

    get admin_reservations_path

    assert_select "legend", text: "目标年级", count: 0
    assert_select "input[name='q[grade_id_in][]']", count: 0
    SemesterKlass::GENRE_MAP.each_value do |code|
      assert_select "input[name='q[genre_in][]'][value='#{code}']", count: 1
    end
  end

  test "source class filter badge does not expose classes outside the user's scope" do
    sign_in_as users(:two)
    get admin_reservations_path(semester_id: semesters(:semester_next).id, q: { source_semester_klass_id_eq: @sk.id })

    assert_select "span.badge", text: /源班级：已删除/
    assert_select "span.badge", text: /#{Regexp.escape(@sk.name)}/, count: 0
  end

  test "teacher filter can be cleared without losing other filters" do
    sign_in_as users(:two)
    reserve(@student, genre: "TG")

    get admin_reservations_path(
      semester_id: semesters(:semester_next).id,
      q: { teacher_id_eq: teachers(:math_teacher_1).id, grade_id_in: [ grades(:grade_8).id ] }
    )

    clear_link = css_select("a[aria-label='清除教师筛选']").first
    assert clear_link
    assert_includes clear_link["href"], "grade_id_in"
    refute_includes clear_link["href"], "teacher_id_eq"
    assert_select "input[name='q[grade_id_in][]'][value='#{grades(:grade_8).id}'][checked]"
  end

  test "generated rows show the class each student entered and the enrollment status" do
    @student.update!(grade: grades(:grade_8))
    reservation = reserve(@student, genre: "JY")
    target = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_next), grade: grades(:grade_8),
      subject: subjects(:math), teacher: teachers(:math_teacher_1), genre: "JY", phase: 1, seq: 96, times: 1
    )
    post batch_enroll_admin_reservations_path, params: { mode: "join", reservation_ids: [ reservation.id ], klass_id: target.id }

    get admin_reservations_path(status: "generated")

    assert_select "th", text: "进班"
    assert_select "tr[data-reservation-section='generated'] td", text: /八年级.*数学/
    assert_select "tr[data-reservation-section='generated'] td", text: /精英班 一期/
    assert_select "tbody tr[data-reservation-row] td", text: /#{Regexp.escape(target.name)}/
    assert_select "tbody tr[data-reservation-row] span.badge", text: "在班"

    enrollment = KlassStudent.find_by(semester_klass: target, student: @student)
    enrollment.update!(status: "out")

    get admin_reservations_path(status: "generated")

    assert_select "tbody tr[data-reservation-row] span.badge", text: "退课"

    enrollment.archive!

    get admin_reservations_path(status: "generated")

    assert_select "tbody tr[data-reservation-row] span.badge", text: "已移出"
  end

  test "index paginates reservations and keeps filters in page links" do
    26.times do |i|
      student = Student.create!(campuse: campuses(:campuse_1), name: "分页学员#{i}", grade: grades(:grade_8))
      reserve(student, genre: "JY")
    end

    get admin_reservations_path

    assert_select "nav[aria-label='预留分页']"
    assert_select "nav[aria-label='预留分页'] a[href*='page=2']"
    assert_select "tbody tr[data-reservation-row]", count: 25

    get admin_reservations_path(page: 2)

    assert_select "tbody tr[data-reservation-row]", count: 1
  end

  test "index renders into a turbo frame and keeps filters inside it" do
    reserve(@student, genre: "JY")

    get admin_reservations_path,
      headers: { "Turbo-Frame" => "reservations_content" }

    assert_response :success
    assert_select "body > turbo-frame#reservations_content", count: 1
    assert_select "turbo-frame#reservations_content form input[name='q[grade_id_in][]']"
    assert_select "turbo-frame#reservations_content input[data-reservation-select-target='rowCheckbox']"
  end

  test "batch_enroll generates one class per group and enrolls only selected students" do
    @student.update!(grade: grades(:grade_8))
    @other.update!(grade: grades(:grade_8))
    first = reserve(@student, genre: "JY")
    second = reserve(@other, genre: "JY")
    reserve(students(:student_7_3), genre: "JY")

    assert_difference -> { SemesterKlass.where(semester: semesters(:semester_next)).count }, 1 do
      post batch_enroll_admin_reservations_path, params: { mode: "generate", reservation_ids: [ first.id, second.id ] }
    end

    assert_redirected_to admin_reservations_path
    assert_match "已生成 1 个班级", flash[:notice]

    klass = SemesterKlass.where(semester: semesters(:semester_next)).order(:id).last
    assert_equal teachers(:math_teacher_1), klass.teacher
    assert_equal [ @student.id, @other.id ].sort, klass.klass_students.pluck(:student_id).sort
    assert first.reload.generated?
    assert second.reload.generated?
    assert Reservation.pending.exists?(student: students(:student_7_3))
  end

  test "batch_enroll picks a teacher for groups without one" do
    @student.update!(grade: grades(:grade_8))
    reservation = reserve(@student, genre: "JY", teacher: nil)
    key = reservation.group_key_string

    post batch_enroll_admin_reservations_path, params: {
      mode: "generate", reservation_ids: [ reservation.id ],
      groups: { key => { teacher_id: teachers(:math_teacher_2).id } }
    }

    klass = SemesterKlass.where(semester: semesters(:semester_next)).order(:id).last
    assert_equal teachers(:math_teacher_2), klass.teacher
    assert_equal teachers(:math_teacher_2), reservation.reload.teacher
  end

  test "batch_enroll ignores a teacher without the grade / genre grant" do
    @student.update!(grade: grades(:grade_8))
    reservation = reserve(@student, genre: "JY", teacher: nil)
    key = reservation.group_key_string

    assert_no_difference -> { SemesterKlass.count } do
      post batch_enroll_admin_reservations_path, params: {
        mode: "generate", reservation_ids: [ reservation.id ],
        groups: { key => { teacher_id: teachers(:teacher_7_tg).id } }
      }
    end

    assert_match "部分分组未选择本科目的在任教师", flash[:alert]
    assert Reservation.pending.exists?(id: reservation.id)
  end

  test "batch_enroll applies customized class info per group" do
    reservation = reserve(@student, genre: "JY", teacher: nil)
    key = reservation.group_key_string

    post batch_enroll_admin_reservations_path, params: {
      mode: "generate", reservation_ids: [ reservation.id ],
      groups: { key => {
        grade_id: grades(:grade_7).id, genre: "TG", phase: 2,
        teacher_id: teachers(:math_teacher_2).id, times: 8
      } }
    }

    assert_redirected_to admin_reservations_path
    klass = SemesterKlass.where(semester: semesters(:semester_next)).order(:id).last
    assert_equal grades(:grade_7), klass.grade
    assert_equal "TG", klass.genre
    assert_equal 2, klass.phase
    assert_equal teachers(:math_teacher_2), klass.teacher
    assert_equal 8, klass.times
    assert_equal 8, klass.courses.count
    assert reservation.reload.generated?
  end

  test "batch_enroll refuses groups without a teacher" do
    reservation = reserve(@student, genre: "JY", teacher: nil)

    assert_no_difference -> { SemesterKlass.count } do
      post batch_enroll_admin_reservations_path, params: { mode: "generate", reservation_ids: [ reservation.id ] }
    end

    assert_match "部分分组未选择本科目的在任教师", flash[:alert]
    assert Reservation.pending.exists?(id: reservation.id)
  end

  test "batch_enroll skips a group whose students are not promoted and creates no empty class" do
    reservation = reserve(@student, genre: "JY") # 七年级，目标八年级，未升级

    assert_no_difference -> { SemesterKlass.count } do
      post batch_enroll_admin_reservations_path, params: { mode: "generate", reservation_ids: [ reservation.id ] }
    end

    assert_match "尚未升级到目标年级", flash[:alert]
    assert Reservation.pending.exists?(id: reservation.id)
  end

  test "batch_enroll joins an existing class when semester and subject match" do
    @student.update!(grade: grades(:grade_8))
    reservation = reserve(@student, genre: "JY")
    target = SemesterKlass.create!(
      campuse: campuses(:campuse_1), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      seq: 40, genre: "JY", grade: grades(:grade_8), semester: semesters(:semester_next), times: 1
    )

    post batch_enroll_admin_reservations_path, params: { mode: "join", reservation_ids: [ reservation.id ], klass_id: target.id }

    assert_redirected_to admin_reservations_path
    assert_match "已将 1 名学员加入班级", flash[:notice]
    assert_equal [ @student.id ], target.klass_students.pluck(:student_id)
    assert_equal target, reservation.reload.semester_klass
  end

  test "batch_enroll refuses to join a class whose grade differs from the reservation target" do
    reservation = reserve(@student, genre: "JY") # 目标八年级
    target = SemesterKlass.create!(
      campuse: campuses(:campuse_1), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      seq: 42, genre: "JY", grade: grades(:grade_7), semester: semesters(:semester_next), times: 1
    )

    assert_no_difference -> { KlassStudent.count } do
      post batch_enroll_admin_reservations_path, params: { mode: "join", reservation_ids: [ reservation.id ], klass_id: target.id }
    end

    assert_match "同一目标学期、科目与年级", flash[:alert]
    assert_nil reservation.reload.semester_klass
  end

  test "batch_enroll skips a student not yet promoted even when the class grade matches the target" do
    reservation = reserve(@student, genre: "JY") # 目标八年级，学员仍七年级未升级
    target = SemesterKlass.create!(
      campuse: campuses(:campuse_1), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      seq: 43, genre: "JY", grade: grades(:grade_8), semester: semesters(:semester_next), times: 1
    )

    assert_no_difference -> { KlassStudent.count } do
      post batch_enroll_admin_reservations_path, params: { mode: "join", reservation_ids: [ reservation.id ], klass_id: target.id }
    end

    assert_match "已将 0 名学员加入班级", flash[:notice]
    assert_match "1 名年级与班级不符", flash[:notice]
    assert Reservation.pending.exists?(id: reservation.id)
  end

  test "batch_enroll rejects joining a class from another semester" do
    reservation = reserve(@student, genre: "JY")
    target = SemesterKlass.create!(
      campuse: campuses(:campuse_1), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      seq: 41, genre: "TG", grade: grades(:grade_7), semester: semesters(:semester_current), times: 1
    )

    assert_no_difference -> { KlassStudent.count } do
      post batch_enroll_admin_reservations_path, params: { mode: "join", reservation_ids: [ reservation.id ], klass_id: target.id }
    end

    assert_match "同一目标学期、科目与年级", flash[:alert]
    assert_nil reservation.reload.semester_klass
  end

  test "batch_enroll ignores reservations outside the manager's grades" do
    sign_in_as users(:two)
    hidden = SemesterKlass.create!(
      campuse: campuses(:campuse_1), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      seq: 93, genre: "TG", grade: grades(:grade_7), semester: semesters(:semester_current), times: 1
    )
    reservation = Reservation.create!(
      student: @other, semester: semesters(:semester_next), subject: subjects(:math), grade: grades(:grade_7),
      teacher: teachers(:math_teacher_1), genre: "JY", source_semester: hidden.semester, source_semester_klass: hidden
    )

    assert_no_difference -> { SemesterKlass.where(semester: semesters(:semester_next)).count } do
      post batch_enroll_admin_reservations_path, params: { mode: "generate", reservation_ids: [ reservation.id ] }
    end

    assert_match "请先选择待分班的预留学员", flash[:alert]
    assert Reservation.pending.exists?(id: reservation.id)
  end

  test "grade director sees reservations sourced from any class in authorized grades" do
    director = create_grade_director
    @sk.update!(grade_director: director)
    reserve(@student, genre: "JY")
    other_klass = semester_klasses(:sk_math_3)
    Reservation.create!(
      student: @other, semester: semesters(:semester_next), subject: subjects(:math), grade: grades(:grade_8),
      teacher: teachers(:math_teacher_1), genre: "JY",
      source_semester: other_klass.semester, source_semester_klass: other_klass
    )
    sign_in_as director

    get admin_reservations_path

    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{@other.identity_label}/
  end

  test "grade director can generate a class in another genre and assigns target slot owner" do
    director = create_grade_director(genres: [ "TG" ])
    peer = create_grade_director(genres: [ "JY" ])
    @sk.update!(grade_director: director)
    reservation = reserve(@student, genre: "JY", grade: grades(:grade_7))
    sign_in_as director

    assert_difference -> { SemesterKlass.where(semester: semesters(:semester_next)).count }, 1 do
      post batch_enroll_admin_reservations_path,
        params: { mode: "generate", reservation_ids: [ reservation.id ] }
    end

    assert_match "已生成 1 个班级", flash[:notice]
    klass = reservation.reload.semester_klass
    assert_equal "JY", klass.genre
    assert_equal grades(:grade_7), klass.grade
    assert_equal peer, klass.grade_director
  end

  test "grade director cannot join a class in an unauthorized grade" do
    director = create_grade_director(genres: [ "TG" ])
    @sk.update!(grade_director: director)
    reservation = reserve(@student, genre: "TG")
    other_klass = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_next), grade: grades(:grade_8),
      subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", phase: 1, seq: 95, times: 1
    )
    sign_in_as director

    post batch_enroll_admin_reservations_path,
      params: { mode: "join", reservation_ids: [ reservation.id ], klass_id: other_klass.id }

    assert_match "同一目标学期、科目与年级", flash[:alert]
    assert_nil reservation.reload.semester_klass
  end

  test "grade director can join another director's same-grade class" do
    director = create_grade_director(genres: [ "TG" ])
    peer = create_grade_director(genres: [ "JY" ])
    @sk.update!(grade_director: director)
    reservation = reserve(@student, genre: "JY", grade: grades(:grade_7))
    other_klass = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_next), grade: grades(:grade_7),
      subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", phase: 1, seq: 95, times: 1, grade_director: peer
    )
    sign_in_as director

    post batch_enroll_admin_reservations_path,
      params: { mode: "join", reservation_ids: [ reservation.id ], klass_id: other_klass.id }

    assert_match "已将 1 名学员加入班级", flash[:notice]
    assert_equal other_klass, reservation.reload.semester_klass
    assert other_klass.klass_students.exists?(student_id: @student.id)
    assert_equal peer, other_klass.reload.grade_director
  end

  test "batch modal keeps the reservation target grade and genre selected" do
    director = create_grade_director(genres: [ "TG" ])
    @sk.update!(grade_director: director)
    reserve(@student, genre: "JY", grade: grades(:grade_8))
    sign_in_as director

    get admin_reservations_path

    assert_response :success
    # 目标年级超出年级主任授权、目标班型虽不再受限，两者仍要原样选中，不能静默落到第一个选项
    assert_select "select[name$='[grade_id]'] option[selected][value='#{grades(:grade_8).id}']", minimum: 1
    assert_select "select[name$='[genre]'] option[selected][value='JY']", minimum: 1
  end

  test "grade director cannot generate a class for an unauthorized target grade" do
    director = create_grade_director(genres: [ "TG" ])
    @sk.update!(grade_director: director)
    reservation = reserve(@student, genre: "TG", grade: grades(:grade_8))
    sign_in_as director

    assert_no_difference -> { SemesterKlass.where(semester: semesters(:semester_next)).count } do
      post batch_enroll_admin_reservations_path, params: {
        mode: "generate",
        reservation_ids: [ reservation.id ],
        groups: { reservation.group_key_string => { grade_id: grades(:grade_8).id, genre: "TG" } }
      }
    end

    assert_match "只能在授权年级内生成班级", flash[:alert]
    assert_nil reservation.reload.semester_klass
  end

  test "manager cannot generate a class for a target grade outside authorized grades" do
    sign_in_as users(:two)
    source = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_8), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 120, times: 1
    )
    reservation = Reservation.create!(
      student: students(:student_8_1), semester: semesters(:semester_next),
      subject: subjects(:math), grade: grades(:grade_7), teacher: teachers(:math_teacher_1),
      genre: "TG", source_semester: source.semester, source_semester_klass: source
    )

    assert_no_difference -> { SemesterKlass.where(semester: semesters(:semester_next)).count } do
      post batch_enroll_admin_reservations_path, params: {
        mode: "generate",
        reservation_ids: [ reservation.id ],
        groups: { reservation.group_key_string => { grade_id: grades(:grade_7).id, genre: "TG" } }
      }
    end

    assert_match "只能在授权年级内生成班级", flash[:alert]
    assert_nil reservation.reload.semester_klass
  end

  test "index shows the source续target label in the page header" do
    get admin_reservations_path

    assert_response :success
    assert_select "input[name='semester_id']", count: 0
    assert_match "#{semesters(:semester_current).name}续#{semesters(:semester_next).name}", response.body
  end

  test "batch_enroll enrolls a conflicting student when joining an existing class and warns" do
    @student.update!(grade: grades(:grade_8))
    reservation = reserve(@student, genre: "JY")
    target = SemesterKlass.create!(
      campuse: campuses(:campuse_1), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      seq: 44, genre: "JY", grade: grades(:grade_8), semester: semesters(:semester_next), times: 1,
      time_slot: time_slots(:one)
    )
    blocking = SemesterKlass.create!(
      campuse: campuses(:campuse_1), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      seq: 45, genre: "TG", grade: grades(:grade_8), semester: semesters(:semester_next), times: 1,
      time_slot: time_slots(:one)
    )
    KlassStudent.create!(semester_klass: blocking, student: @student, status: "in")

    post batch_enroll_admin_reservations_path, params: { mode: "join", reservation_ids: [ reservation.id ], klass_id: target.id }

    assert_redirected_to admin_reservations_path
    assert_match "已将 1 名学员加入班级", flash[:warning]
    assert_match "1 人因时段冲突已一并加入，请后续手动调整：#{@student.identity_label}（#{blocking.name}）", flash[:warning]
    assert_nil flash[:notice]
    assert_equal target.id, reservation.reload.semester_klass_id
    assert target.klass_students.exists?(student_id: @student.id)
  end

  private
    def with_memory_cache
      original_cache = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      yield
    ensure
      Rails.cache = original_cache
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
