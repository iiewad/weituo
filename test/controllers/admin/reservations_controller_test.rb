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

  test "index lists reservations targeting the selected semester" do
    reserve(@student, genre: "JY")
    reserve(@other, genre: "TG", source: semester_klasses(:sk_math_1))

    get admin_reservations_path(semester_id: semesters(:semester_next).id)

    assert_response :success
    assert_select "th", text: "源学期"
    assert_select "th", text: "预留目标学期", count: 0
    assert_select "tbody tr", count: 2
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{@other.identity_label}/
    assert_select "td", text: "精英班 一期"
    assert_select "td", text: "八年级"
    # 首列为勾选框：第 2 列学员，第 3 列源学期
    assert_select "tbody tr td:nth-child(3)", text: semesters(:semester_previous).name
    assert_select "td", text: /待分班/, count: 2
    # 单行只提供修改 / 取消，不再提供「生成班级」，生成统一走批量进班
    assert_select "th", text: "操作"
    assert_select "button, a", text: /生成班级/, count: 0
  end

  test "index offers edit and cancel for pending reservations" do
    reservation = reserve(@student, genre: "JY")

    get admin_reservations_path(semester_id: semesters(:semester_next).id)

    assert_select "label[for='drawer-reservation-#{reservation.id}']", text: "修改"
    assert_select "form[action='#{admin_reservation_path(reservation)}']" do
      assert_select "select[name='grade_id'] option", text: "八年级"
      assert_select "select[name='genre']"
      assert_select "select[name='teacher_id'] option", text: "暂不指定"
    end
    assert_select "button", text: "取消"
  end

  test "index filters by source class and shows the source class column" do
    reserve(@student, genre: "JY")
    reserve(@other, genre: "TG", source: semester_klasses(:sk_math_1))

    get admin_reservations_path(
      semester_id: semesters(:semester_next).id,
      q: { source_semester_klass_id_eq: @sk.id }
    )

    assert_response :success
    assert_select "th", text: "源班级"
    assert_select "tbody tr", count: 1
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{@other.identity_label}/, count: 0
    assert_select "td", text: @sk.name
    assert_select "span.badge", text: /源班级：#{Regexp.escape(@sk.name)}/
  end

  test "index only shows reservations targeting the current semester" do
    reserve(@student, genre: "JY")
    reserve(@other, genre: "TG", semester: semesters(:semester_current), source: semester_klasses(:sk_math_1))

    get admin_reservations_path

    assert_select "tbody tr", count: 1
    assert_select "td", text: /#{@other.identity_label}/
    assert_select "td", text: /#{@student.identity_label}/, count: 0
  end

  test "index filters by reservation content" do
    reserve(@student, genre: "JY")
    reserve(@other, genre: "TG")
    semester_id = semesters(:semester_next).id

    get admin_reservations_path(semester_id: semester_id, q: { genre_eq: "JY" })

    assert_select "tbody tr", count: 1
    assert_select "td", text: /#{@student.identity_label}/

    get admin_reservations_path(semester_id: semester_id, q: { genre_eq: "XQ" })

    assert_select "tbody tr", count: 0

    get admin_reservations_path(semester_id: semester_id, q: { student_name_cont: @other.name.last(2) }, status: "pending")

    assert_select "tbody tr", count: 1
    assert_select "td", text: /#{@other.identity_label}/
  end

  test "index filters out generated reservations unless asked" do
    reserve(@student, genre: "JY")
    Reservation.last.update!(semester_klass: semester_klasses(:sk_math_1))
    semester_id = semesters(:semester_next).id

    get admin_reservations_path(semester_id: semester_id, status: "pending")

    assert_select "tbody tr", count: 0

    get admin_reservations_path(semester_id: semester_id, status: "generated")

    assert_select "tbody tr", count: 1
    assert_select "td", text: /已生成 · #{semester_klasses(:sk_math_1).name}/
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

    get admin_reservations_path(semester_id: semesters(:semester_next).id)

    assert_select "tbody tr", count: 1
    assert_select "td", text: /#{@student.identity_label}/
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

  test "generated reservations cannot be updated or cancelled" do
    reservation = reserve(@student, genre: "JY")
    reservation.update!(semester_klass: semester_klasses(:sk_math_1))

    patch admin_reservation_path(reservation), params: { grade_id: grades(:grade_7).id, genre: "TG" }

    assert_match "已生成班级的预留不能修改", flash[:alert]
    assert_equal "JY", reservation.reload.genre

    assert_no_difference -> { Reservation.count } do
      delete admin_reservation_path(reservation)
    end
    assert_match "已生成班级的预留不能取消", flash[:alert]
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

    get admin_reservations_path(semester_id: semesters(:semester_next).id)

    assert_select "input[data-reservation-select-target='rowCheckbox'][value='#{pending.id}'][data-group-key]"
    assert_select "input[data-reservation-select-target='rowCheckbox'][value='#{generated.id}']", count: 0
    assert_select "#batch-enroll-drawer form[action='#{batch_enroll_admin_reservations_path}']"
    assert_select "#batch-enroll-drawer [data-reservation-select-target='groupNames']"
    assert_select "form details", count: 0
    assert_select "form select[name='q[grade_id_eq]']"
    assert_select "form select[name='q[subject_id_eq]']"
    assert_select "form select[name='q[genre_eq]']"
    assert_select "form select[name='q[teacher_id_eq]']"
    assert_select "form select[name='q[source_semester_id_eq]']", count: 0
  end

  test "index paginates reservations and keeps filters in page links" do
    26.times do |i|
      student = Student.create!(campuse: campuses(:campuse_1), name: "分页学员#{i}", grade: grades(:grade_8))
      reserve(student, genre: "JY")
    end

    get admin_reservations_path(semester_id: semesters(:semester_next).id)

    assert_select "nav[aria-label='预留分页']"
    assert_select "nav[aria-label='预留分页'] a[href*='page=2']"
    assert_select "tbody tr", count: 25

    get admin_reservations_path(semester_id: semesters(:semester_next).id, page: 2)

    assert_select "tbody tr", count: 1
  end

  test "index renders into a turbo frame and keeps filters inside it" do
    reserve(@student, genre: "JY")

    get admin_reservations_path(semester_id: semesters(:semester_next).id),
      headers: { "Turbo-Frame" => "reservations_content" }

    assert_response :success
    assert_select "body > turbo-frame#reservations_content", count: 1
    assert_select "turbo-frame#reservations_content form select[name='q[grade_id_eq]']"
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

  test "grade director only sees reservations sourced from own classes" do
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

    get admin_reservations_path(semester_id: semesters(:semester_next).id)

    assert_response :success
    assert_select "td", text: /#{@student.identity_label}/
    assert_select "td", text: /#{@other.identity_label}/, count: 0
  end

  test "grade director cannot generate a class with an unauthorized genre" do
    director = create_grade_director(genres: [ "TG" ])
    @sk.update!(grade_director: director)
    reservation = reserve(@student, genre: "JY")
    sign_in_as director

    assert_no_difference -> { SemesterKlass.where(semester: semesters(:semester_next)).count } do
      post batch_enroll_admin_reservations_path,
        params: { mode: "generate", reservation_ids: [ reservation.id ] }
    end

    assert_match "年级主任只能在授权年级与班型内生成班级", flash[:alert]
    assert_nil reservation.reload.semester_klass
  end

  test "grade director cannot join another director's class" do
    director = create_grade_director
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

  test "batch drawer keeps the reservation target grade and genre selected" do
    director = create_grade_director(genres: [ "TG" ])
    @sk.update!(grade_director: director)
    reserve(@student, genre: "JY", grade: grades(:grade_8))
    sign_in_as director

    get admin_reservations_path(semester_id: semesters(:semester_next).id)

    assert_response :success
    # 这两个值都超出年级主任授权，仍要原样选中，不能静默落到第一个授权项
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

    assert_match "年级主任只能在授权年级与班型内生成班级", flash[:alert]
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

  test "semester filter labels options as source续target" do
    get admin_reservations_path(semester_id: semesters(:semester_next).id)

    assert_response :success
    assert_select "select[name='semester_id'] option", count: 2
    assert_select "select[name='semester_id'] option[selected][value='#{semesters(:semester_next).id}']",
      text: "#{semesters(:semester_current).name}续#{semesters(:semester_next).name}"
    assert_select "select[name='semester_id'] option", text: semesters(:semester_previous).name, count: 0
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
