require "test_helper"

class Admin::SemesterSchedulingControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:one)
    @manager = users(:two)
    @campuse = campuses(:campuse_1)
    @school = schools(:school_1)
    @previous = semesters(:semester_previous)
    @current = semesters(:semester_current)
    @next = semesters(:semester_next)
    @grade7 = grades(:grade_7)
    @grade8 = grades(:grade_8)
    @math = subjects(:math)
    @eng = subjects(:eng)
    @teacher_math1 = teachers(:math_teacher_1)
    @teacher_math2 = teachers(:math_teacher_2)
    @teacher_eng1 = teachers(:eng_teacher_1)
    @classroom1 = classrooms(:one)
    @classroom2 = classrooms(:two)
    @slot1 = time_slots(:one)
    @slot2 = time_slots(:two)
    @source_math = semester_klasses(:sk_math_2)
    @source_eng = semester_klasses(:sk_eng_c1)
    @target_math = semester_klasses(:sk_math_n1)
    @target_math_2 = semester_klasses(:sk_math_n2)
    sign_in_as @admin
  end

  test "unauthenticated user is redirected to login" do
    sign_out

    get admin_semester_scheduling_path

    assert_redirected_to new_session_path
  end

  test "routes match singular resource contract" do
    assert_routing({ method: "get", path: "/admin/semester_scheduling" },
      { controller: "admin/semester_scheduling", action: "show" })
    assert_routing({ method: "post", path: "/admin/semester_scheduling/preview_copy" },
      { controller: "admin/semester_scheduling", action: "preview_copy" })
    assert_routing({ method: "post", path: "/admin/semester_scheduling/batch_copy" },
      { controller: "admin/semester_scheduling", action: "batch_copy" })
    assert_routing({ method: "post", path: "/admin/semester_scheduling/preview_reschedule" },
      { controller: "admin/semester_scheduling", action: "preview_reschedule" })
    assert_routing({ method: "post", path: "/admin/semester_scheduling/batch_reschedule" },
      { controller: "admin/semester_scheduling", action: "batch_reschedule" })
    assert_routing({ method: "post", path: "/admin/semester_scheduling/preview_placement" },
      { controller: "admin/semester_scheduling", action: "preview_placement" })
    assert_routing({ method: "post", path: "/admin/semester_scheduling/batch_placement" },
      { controller: "admin/semester_scheduling", action: "batch_placement" })
    assert_routing({ method: "patch", path: "/admin/semester_scheduling/update_threshold" },
      { controller: "admin/semester_scheduling", action: "update_threshold" })
  end

  test "capability guards reject blank role and read-only threshold for grade director" do
    blank_user = User.create!(name: "空角色排课#{User.count}", password: "password")
    UserCampuse.new(
      user: blank_user, school: @school, campuse: @campuse, role: "",
      grade_ids: [ @grade7.id ]
    ).save!(validate: false)
    sign_in_as blank_user

    get admin_semester_scheduling_path
    assert_redirected_to root_path
    assert_match "无权限访问学期交替排课", flash[:alert]

    post preview_copy_admin_semester_scheduling_path, params: { source_klass_ids: [ @source_math.id ] }
    assert_redirected_to root_path
    assert_match "无权限访问学期交替排课", flash[:alert]

    director = create_grade_director
    sign_in_as director
    get admin_semester_scheduling_path
    assert_response :success
    assert_select "form[action='#{update_threshold_admin_semester_scheduling_path}']", count: 0
    assert_select "input#saved-threshold", count: 0
    assert_match "只读", response.body

    patch update_threshold_admin_semester_scheduling_path, params: { threshold: 70 }
    assert_redirected_to root_path
    assert_match "无权限保存预留率阈值", flash[:alert]
    assert_equal 50, @campuse.reload.reserve_rate_threshold
  end

  test "show displays fixed current to next context, pool metrics and sidebar entry" do
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    KlassStudent.create!(student: students(:student_7_2), semester_klass: @source_eng, status: "in")

    get admin_semester_scheduling_path

    assert_response :success
    assert_match "学期交替排课", response.body
    assert_match "当前学期 → 下一学期", response.body
    assert_match "#{@current.name} → #{@next.name}", response.body
    assert_select "tr[data-pool-row][data-klass-id='#{@source_math.id}']" do
      assert_select "td", text: /待分班 1 \/ 已分班 0 \/ 已缴 0/
      assert_select "span.badge", text: "达标"
    end
    assert_select "tr[data-pool-row][data-klass-id='#{@source_eng.id}']" do
      assert_select "span.badge", text: "未达标"
    end
    assert_select "tr[data-pool-row][data-klass-id='#{@source_math.id}'] td", text: /100\.0%/
    assert_select "tr[data-pool-row][data-klass-id='#{@source_eng.id}'] td", text: /0\.0%/
    assert_select "a[data-step-tab='classes']"
    assert_select "a[data-step-tab='copy']"
    assert_select "a[data-step-tab='reschedule']"
    assert_select "a[data-step-tab='placement']"

    get root_path
    # 入口暂时隐藏，直达页仍可用
    assert_select "a[title='学期交替排课']", count: 0
  end

  test "show shows empty state and hides sidebar entry when next semester is absent" do
    @next.update!(current: true)

    get admin_semester_scheduling_path
    assert_response :success
    assert_match "还没有下一学期，暂时无法使用学期交替排课", response.body
    assert_select "tr[data-pool-row]", count: 0

    get root_path
    assert_select "a[title='学期交替排课']", count: 0
  end

  test "switching current semester follows new source and target context" do
    @previous.update!(current: true)

    get admin_semester_scheduling_path

    assert_response :success
    assert_match "#{@previous.name} → #{@current.name}", response.body
    assert_select "tr[data-pool-row][data-klass-id='#{semester_klasses(:sk_math_1).id}']"
    assert_select "tr[data-pool-row][data-klass-id='#{@source_math.id}']", count: 0
  end

  test "class pool filters by grade subject genre phase teacher and rate" do
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    KlassStudent.create!(student: students(:student_7_2), semester_klass: @source_eng, status: "in")
    zero_active = create_klass(
      semester: @current, grade: @grade7, subject: @math, teacher: @teacher_math2,
      seq: 4, genre: "TG", times: 2
    )

    get admin_semester_scheduling_path, params: { step: "classes", filter_subject_id: @math.id }
    assert_response :success
    assert_select "tr[data-pool-row]", count: 3
    assert_select "tr[data-pool-row][data-klass-id='#{zero_active.id}']"
    assert_select "tr[data-pool-row][data-klass-id='#{@source_eng.id}']", count: 0

    get admin_semester_scheduling_path, params: { step: "classes", filter_genre: "JY" }
    assert_select "tr[data-pool-row]", count: 0

    get admin_semester_scheduling_path, params: { step: "classes", filter_phase: "2" }
    assert_select "tr[data-pool-row]", count: 0

    get admin_semester_scheduling_path, params: { step: "classes", filter_teacher_id: @teacher_eng1.id }
    assert_select "tr[data-pool-row]", count: 1
    assert_select "tr[data-pool-row][data-klass-id='#{@source_eng.id}']"

    get admin_semester_scheduling_path, params: { step: "classes", filter_grade_id: @grade8.id }
    assert_select "tr[data-pool-row]", count: 0

    get admin_semester_scheduling_path, params: { step: "classes", rate_filter: "qualified" }
    assert_select "tr[data-pool-row]", count: 1
    assert_select "tr[data-pool-row][data-klass-id='#{@source_math.id}']"

    get admin_semester_scheduling_path, params: { step: "classes", rate_filter: "unqualified" }
    assert_select "tr[data-pool-row]", count: 1
    assert_select "tr[data-pool-row][data-klass-id='#{@source_eng.id}']"
  end

  test "temporary threshold recomputes inclusively without persistence and invalid input falls back" do
    KlassStudent.create!(student: students(:student_7_2), semester_klass: @source_math, status: "in")
    KlassStudent.create!(student: students(:student_8_1), semester_klass: @source_math, status: "in")
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    # 3 active, 1 reserved = 33.3%
    get admin_semester_scheduling_path, params: { step: "classes", threshold: 34 }
    assert_response :success
    assert_match "本次临时调整，不写回", response.body
    assert_select "tr[data-pool-row][data-klass-id='#{@source_math.id}'] span.badge", text: "未达标"
    assert_equal 50, @campuse.reload.reserve_rate_threshold

    # 2 active, 1 reserved = 50% inclusive at 50
    KlassStudent.where(semester_klass: @source_math, student: students(:student_8_1)).delete_all
    get admin_semester_scheduling_path, params: { step: "classes", threshold: 51 }
    assert_select "tr[data-pool-row][data-klass-id='#{@source_math.id}'] span.badge", text: "未达标"

    get admin_semester_scheduling_path, params: { step: "classes", threshold: 50 }
    assert_select "tr[data-pool-row][data-klass-id='#{@source_math.id}'] span.badge", text: "达标"

    get admin_semester_scheduling_path, params: { step: "classes", threshold: "abc" }
    assert_response :success
    assert_match "预留率阈值需为 0-100 的整数", flash[:alert]
    assert_select "#temp-threshold[value='50']"
    assert_equal 50, @campuse.reload.reserve_rate_threshold
  end

  test "dimension rules apply per class and temporary threshold overrides them globally" do
    # student_7_1 已由 fixture 在班，再进 7_2 => 2 在班
    KlassStudent.create!(student: students(:student_7_2), semester_klass: @source_math, status: "in")
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    # 2 active, 1 reserved = 50%，校区默认 50 => 达标
    get admin_semester_scheduling_path, params: { step: "classes" }
    assert_select "tr[data-pool-row][data-klass-id='#{@source_math.id}'] span.badge", text: "达标"

    @campuse.reserve_rate_rules.create!(semester: @current, grade: @grade7, subject: @math,
      genre: "TG", threshold: 70)
    get admin_semester_scheduling_path, params: { step: "classes" }
    assert_select "tr[data-pool-row][data-klass-id='#{@source_math.id}'] span.badge", text: "未达标"
    assert_match "条年级 / 科目 / 班型维度规则", response.body

    # 临时阈值全局覆盖规则
    get admin_semester_scheduling_path, params: { step: "classes", threshold: 40 }
    assert_select "tr[data-pool-row][data-klass-id='#{@source_math.id}'] span.badge", text: "达标"
    assert_match "本次临时阈值已全局覆盖规则", response.body

    # 不匹配该班的规则不影响
    @campuse.reserve_rate_rules.create!(semester: @current, grade: @grade8, threshold: 90)
    get admin_semester_scheduling_path, params: { step: "classes" }
    assert_select "tr[data-pool-row][data-klass-id='#{@source_math.id}'] span.badge", text: "未达标"
  end

  test "admin and manager save threshold with PATCH while invalid values are rejected" do
    assert_difference -> { Ahoy::Event.where(name: "保存预留率阈值").count }, 1 do
      patch update_threshold_admin_semester_scheduling_path, params: { threshold: 75 }
    end
    assert_redirected_to admin_semester_scheduling_path
    assert_match "预留率阈值已保存：≥ 75%", flash[:notice]
    assert_equal 75, @campuse.reload.reserve_rate_threshold
    event = Ahoy::Event.where(name: "保存预留率阈值").last
    props = event.properties.with_indifferent_access
    assert_equal 75, props[:threshold]
    assert_equal @campuse.id, props[:campuse_id]

    [ "101", "-1", "abc", "50.5", "" ].each do |invalid|
      patch update_threshold_admin_semester_scheduling_path, params: { threshold: invalid }
      assert_redirected_to admin_semester_scheduling_path
      assert_match "预留率阈值需为 0-100 的整数", flash[:alert]
      assert_equal 75, @campuse.reload.reserve_rate_threshold
    end

    get admin_semester_scheduling_path
    assert_select "#saved-threshold[value='75']"
    assert_match "预留率 ≥ 75%", response.body

    sign_in_as @manager
    patch update_threshold_admin_semester_scheduling_path, params: { campuse: { reserve_rate_threshold: 60 } }
    assert_redirected_to admin_semester_scheduling_path
    assert_match "预留率阈值已保存：≥ 60%", flash[:notice]
    assert_equal 60, @campuse.reload.reserve_rate_threshold
  end

  test "select all qualified shortcut selects only qualified classes and never writes" do
    KlassStudent.create!(student: students(:student_7_2), semester_klass: @source_math, status: "in")
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    KlassStudent.create!(student: students(:student_7_2), semester_klass: @source_eng, status: "in")

    get admin_semester_scheduling_path,
      params: { step: "copy", select_all_qualified: 1 }
    assert_response :success
    assert_match @source_math.name, response.body
    assert_no_match @source_eng.name, response.body
    assert_select "details[data-copy-override='#{@source_math.id}']"

    get admin_semester_scheduling_path,
      params: { step: "copy", select_all_qualified: 1, threshold: 51 }
    assert_response :success
    assert_match "还没有选择要复制或增量补充的当前学期班级", response.body
    assert_no_match @source_math.name, response.body
    assert_equal 0, SemesterKlass.where(semester_id: @next.id).where.not(id: [ @target_math.id, @target_math_2.id ]).count
  end

  test "copy step form carries manually selected source ids and temporary threshold through preview and batch confirm" do
    KlassStudent.create!(student: students(:student_7_2), semester_klass: @source_eng, status: "in")
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    create_reservation(student: students(:student_7_2), subject: @eng, source_klass: @source_eng)

    get admin_semester_scheduling_path,
      params: { step: "copy", copy_source_ids: [ @source_math.id ], threshold: 60 }
    assert_response :success
    assert_select "form[data-copy-form] input[name='source_klass_ids[]'][value='#{@source_math.id}']", count: 1
    assert_select "form[data-copy-form] input[name='source_klass_ids[]'][value='#{@source_eng.id}']", count: 0
    assert_select "form[data-copy-form] input[name='select_all_qualified']", count: 0
    assert_select "form[data-copy-form] input[name='threshold'][value='60']", count: 1
    assert_match "阈值临时值：≥ 60%", response.body
    assert_no_match @source_eng.name, response.body

    post preview_copy_admin_semester_scheduling_path, params: hidden_form_params("form[data-copy-form]")
    assert_response :success
    assert_select "[data-preview-item='create']", count: 1
    assert_select "[data-preview-item='create'][data-source-id='#{@source_math.id}']"
    assert_match "预留率 ≥ 60%", response.body
    assert_match "本次临时调整，不写回", response.body

    confirm_params = hidden_form_params("form[action='#{batch_copy_admin_semester_scheduling_path}']")
    assert_equal [ @source_math.id.to_s ], Array(confirm_params["source_klass_ids"]).map(&:to_s)
    before_count = SemesterKlass.where(semester_id: @next.id).count
    post batch_copy_admin_semester_scheduling_path, params: confirm_params
    assert_redirected_to admin_semester_scheduling_path
    assert_equal before_count + 1, SemesterKlass.where(semester_id: @next.id).count
    created = SemesterKlass.where(semester_id: @next.id).order(:id).last
    assert_equal @source_math.id, created.source_semester_klass_id
    assert_equal @math.id, created.subject_id
    assert_equal 50, @campuse.reload.reserve_rate_threshold
    props = Ahoy::Event.where(name: "批量复制班级").last.properties.with_indifferent_access
    assert_equal [ @source_math.id ], props[:source_klass_ids]
  end

  test "copy step select all form carries qualified selection through preview and batch confirm" do
    KlassStudent.create!(student: students(:student_7_2), semester_klass: @source_eng, status: "in")
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    create_reservation(student: students(:student_7_2), subject: @eng, source_klass: @source_eng)

    get admin_semester_scheduling_path,
      params: { step: "copy", select_all_qualified: 1, threshold: 60 }
    assert_response :success
    assert_select "form[data-copy-form] input[name='select_all_qualified'][value='1']", count: 1
    assert_select "form[data-copy-form] input[name='source_klass_ids[]']", count: 2
    [ @source_math, @source_eng ].each do |klass|
      assert_select "form[data-copy-form] input[name='source_klass_ids[]'][value='#{klass.id}']", count: 1
    end
    assert_select "form[data-copy-form] input[name='threshold'][value='60']", count: 1

    post preview_copy_admin_semester_scheduling_path, params: hidden_form_params("form[data-copy-form]")
    assert_response :success
    assert_select "[data-preview-item='create']", count: 2
    assert_select "[data-preview-item='create'][data-source-id='#{@source_math.id}']"
    assert_select "[data-preview-item='create'][data-source-id='#{@source_eng.id}']"

    confirm_params = hidden_form_params("form[action='#{batch_copy_admin_semester_scheduling_path}']")
    before_count = SemesterKlass.where(semester_id: @next.id).count
    post batch_copy_admin_semester_scheduling_path, params: confirm_params
    assert_redirected_to admin_semester_scheduling_path
    assert_equal before_count + 2, SemesterKlass.where(semester_id: @next.id).count
    created_source_ids = SemesterKlass.where(semester_id: @next.id)
      .where.not(source_semester_klass_id: nil).pluck(:source_semester_klass_id).sort
    assert_equal [ @source_math.id, @source_eng.id ].sort, created_source_ids
    props = Ahoy::Event.where(name: "批量复制班级").last.properties.with_indifferent_access
    assert_equal [ @source_math.id, @source_eng.id ].sort, props[:source_klass_ids].sort
  end

  test "copy step form supports incremental recopy through preview and confirm" do
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    post batch_copy_admin_semester_scheduling_path, params: { source_klass_ids: [ @source_math.id ] }
    assert_redirected_to admin_semester_scheduling_path
    copied = SemesterKlass.find_by!(semester: @next, source_semester_klass_id: @source_math.id)
    assert KlassStudent.active.exists?(semester_klass_id: copied.id, student_id: students(:student_7_1).id)

    create_reservation(student: students(:student_7_2), source_klass: @source_math)
    get admin_semester_scheduling_path, params: { step: "copy", copy_source_ids: [ @source_math.id ] }
    assert_response :success
    assert_select "form[data-copy-form] input[name='source_klass_ids[]'][value='#{@source_math.id}']", count: 1
    assert_match "增量补充新预留学员", response.body

    post preview_copy_admin_semester_scheduling_path, params: hidden_form_params("form[data-copy-form]")
    assert_response :success
    assert_select "[data-preview-item='incremental'][data-source-id='#{@source_math.id}']"
    assert_equal 1, SemesterKlass.where(semester_id: @next.id, source_semester_klass_id: @source_math.id).count

    confirm_params = hidden_form_params("form[action='#{batch_copy_admin_semester_scheduling_path}']")
    assert_difference -> { KlassStudent.active.where(semester_klass_id: copied.id, status: "in").count }, 1 do
      post batch_copy_admin_semester_scheduling_path, params: confirm_params
    end
    assert_redirected_to admin_semester_scheduling_path
    assert_equal copied.id, Reservation.find_by!(student: students(:student_7_2), semester: @next, subject: @math).semester_klass_id
  end

  test "zero active source class is rejected from copy without creating empty class" do
    assert_no_difference -> { SemesterKlass.count } do
      post preview_copy_admin_semester_scheduling_path,
        params: { source_klass_ids: [ @source_eng.id ] }
    end
    assert_response :success
    assert_match "无在班学员，不参与批量复制", response.body
    assert_match "没有可执行的复制班级", flash[:alert]

    assert_no_difference -> { SemesterKlass.count } do
      post batch_copy_admin_semester_scheduling_path,
        params: { source_klass_ids: [ @source_eng.id ] }
    end
    assert_response :unprocessable_entity
    assert_match "无法执行批量复制", flash[:alert]
  end

  test "copy preview and batch execute create class, backfill reservations, skip grade mismatch and track ahoy" do
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    create_reservation(student: students(:student_7_2), source_klass: @source_math)
    create_reservation(student: students(:student_8_1), grade: @grade8, source_klass: @source_math)
    params = {
      source_klass_ids: [ @source_math.id ],
      unified: {
        classroom_id: @classroom2.id, time_slot_id: @slot2.id, day_type: "sunday"
      },
      overrides: { @source_math.id.to_s => { times: "2" } }
    }

    assert_no_difference -> { SemesterKlass.count } do
      assert_no_difference -> { Ahoy::Event.where(name: "批量复制班级").count } do
        post preview_copy_admin_semester_scheduling_path, params: params
      end
    end
    assert_response :success
    assert_match "预览（尚未写入）", response.body
    assert_select "[data-preview-item='create']"
    assert_match @teacher_math1.name, response.body
    assert_match "年级不符", response.body
    assert_equal @source_math.id, Reservation.find_by!(student: students(:student_7_1)).source_semester_klass_id

    assert_difference -> { SemesterKlass.count }, 1 do
      assert_difference -> { Ahoy::Event.where(name: "批量复制班级").count }, 1 do
        post batch_copy_admin_semester_scheduling_path, params: params
      end
    end
    assert_redirected_to admin_semester_scheduling_path
    assert_match "批量复制完成：新建 1 个班", flash[:notice]
    assert_match "入班 2 人", flash[:notice]
    assert_match "年级不符 1 人", flash[:notice]

    created = SemesterKlass.where(semester_id: @next.id).order(:id).last
    assert_equal @grade7.id, created.grade_id
    assert_equal @math.id, created.subject_id
    assert_equal "TG", created.genre
    assert_equal 1, created.phase
    assert_equal 2, created.times
    assert_equal @teacher_math1.id, created.teacher_id
    assert_equal @classroom2.id, created.classroom_id
    assert_equal @slot2.id, created.time_slot_id
    assert_equal "sunday", created.day_type
    assert_equal @source_math.id, created.source_semester_klass_id
    assert_equal @admin.id, created.created_by_id
    assert_equal 5, created.seq
    assert_equal 2, created.courses.count
    assert_equal 2, KlassStudent.active.where(semester_klass_id: created.id, status: "in").count
    assert_equal 0, Attendance.joins(:course).where(courses: { semester_klass_id: created.id }).count

    [ students(:student_7_1), students(:student_7_2) ].each do |student|
      reservation = Reservation.find_by!(student: student, semester: @next, subject: @math)
      assert_equal created.id, reservation.semester_klass_id
      assert_equal created.teacher_id, reservation.teacher_id
    end
    skipped = Reservation.find_by!(student: students(:student_8_1), semester: @next, subject: @math)
    assert_nil skipped.semester_klass_id
    assert_not KlassStudent.active.exists?(semester_klass_id: created.id, student_id: students(:student_8_1).id)

    @source_math.reload
    assert_equal 16, @source_math.times
    assert_equal "saturday", @source_math.day_type
    assert_nil @source_math.classroom_id
    assert_nil @source_math.time_slot_id
    assert_equal 1, KlassStudent.active.where(semester_klass_id: @source_math.id, status: "in").count
    assert_equal 1, KlassStudent.active.where(semester_klass_id: @source_math.id, student_id: students(:student_7_1).id).count

    props = Ahoy::Event.where(name: "批量复制班级").last.properties.with_indifferent_access
    assert_equal [ @source_math.id ], props[:source_klass_ids]
    assert_equal [ created.id ], props[:target_klass_ids]
    assert_equal 1, props[:created_count]
    assert_equal 0, props[:incremental_count]
    assert_equal 2, props[:enrolled_count]
    assert_equal 1, props[:grade_skipped_count]
    assert_equal 1, props[:skipped_count]
    assert_equal "all", props[:student_scope]
    assert_equal [], props[:override_conflicts]
    assert_equal @classroom2.id, props[:unified].to_h.with_indifferent_access[:classroom_id].to_i
  end

  test "copy paid scope only enrolls paid reservations and skips source without paid roster" do
    create_reservation(student: students(:student_7_1), source_klass: @source_math, paid: false)
    create_reservation(student: students(:student_7_2), source_klass: @source_math, paid: true)

    post preview_copy_admin_semester_scheduling_path,
      params: { source_klass_ids: [ @source_math.id ], student_scope: "paid" }
    assert_response :success
    assert_match "学员范围：仅已缴", response.body

    assert_difference -> { SemesterKlass.count }, 1 do
      post batch_copy_admin_semester_scheduling_path,
        params: { source_klass_ids: [ @source_math.id ], student_scope: "paid" }
    end
    assert_redirected_to admin_semester_scheduling_path
    created = SemesterKlass.where(semester_id: @next.id).order(:id).last
    assert_equal [ students(:student_7_2).id ], KlassStudent.active.where(semester_klass_id: created.id, status: "in").pluck(:student_id)
    unpaid = Reservation.find_by!(student: students(:student_7_1), semester: @next, subject: @math)
    paid = Reservation.find_by!(student: students(:student_7_2), semester: @next, subject: @math)
    assert_nil unpaid.semester_klass_id
    assert_equal created.id, paid.semester_klass_id
    props = Ahoy::Event.where(name: "批量复制班级").last.properties.with_indifferent_access
    assert_equal "paid", props[:student_scope]

    other_source = create_klass(
      semester: @current, grade: @grade7, subject: @math, teacher: @teacher_math2,
      seq: 4, genre: "TG", times: 2
    )
    KlassStudent.create!(student: students(:student_7_3), semester_klass: other_source, status: "in")
    create_reservation(student: students(:student_7_3), source_klass: other_source, paid: false)

    assert_no_difference -> { SemesterKlass.count } do
      post preview_copy_admin_semester_scheduling_path,
        params: { source_klass_ids: [ other_source.id ], student_scope: "paid" }
    end
    assert_response :success
    assert_match "目标学期没有已缴预留学员，无法复制", response.body

    assert_no_difference -> { SemesterKlass.count } do
      post batch_copy_admin_semester_scheduling_path,
        params: { source_klass_ids: [ other_source.id ], student_scope: "paid" }
    end
    assert_response :unprocessable_entity
  end

  test "manual seq conflict blocks preview with hint and batch writes nothing" do
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    params = {
      source_klass_ids: [ @source_math.id ],
      overrides: { @source_math.id.to_s => { seq: "2" } }
    }

    assert_no_difference -> { SemesterKlass.count } do
      post preview_copy_admin_semester_scheduling_path, params: params
    end
    assert_response :success
    expected = "指定的序号 2 与已有班级 #{@target_math.name} 冲突，建议使用序号 5"
    assert_match expected, response.body
    assert_match "硬性阻断", response.body

    assert_no_difference -> { SemesterKlass.count } do
      post batch_copy_admin_semester_scheduling_path, params: params
    end
    assert_response :unprocessable_entity
    assert_match expected, flash[:alert]
  end

  test "copy teacher and classroom conflict blocks by default and override saves with ahoy detail" do
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    blocking_class = create_klass(
      semester: @next, grade: @grade7, subject: @math, teacher: @teacher_math1,
      seq: 5, genre: "TG", phase: 1, times: 2, classroom: @classroom1,
      time_slot: @slot1, day_type: "saturday"
    )
    params = {
      source_klass_ids: [ @source_math.id ],
      unified: {
        classroom_id: @classroom1.id, time_slot_id: @slot1.id, day_type: "saturday"
      }
    }

    post preview_copy_admin_semester_scheduling_path, params: params
    assert_response :success
    assert_match "教师 / 教室冲突（2）", response.body
    assert_match "已知晓，仍然保存", response.body
    assert_select "input[name='override_conflicts']", count: 1
    assert_match "存在 2 条教师 / 教室冲突，请勾选「已知晓，仍然保存」后再执行", flash[:alert]

    assert_no_difference -> { SemesterKlass.count } do
      post batch_copy_admin_semester_scheduling_path, params: params
    end
    assert_response :unprocessable_entity
    assert_match "存在 2 条教师 / 教室冲突", flash[:alert]

    post preview_copy_admin_semester_scheduling_path, params: params.merge(override_conflicts: "1")
    assert_response :success
    assert_match "已勾选已知晓覆盖", response.body

    assert_difference -> { SemesterKlass.count }, 1 do
      post batch_copy_admin_semester_scheduling_path, params: params.merge(override_conflicts: "1")
    end
    assert_redirected_to admin_semester_scheduling_path
    assert_match "已确认覆盖 2 条教师/教室冲突", flash[:notice]

    props = Ahoy::Event.where(name: "批量复制班级").last.properties.with_indifferent_access
    assert_equal 2, props[:override_conflicts].size
    assert_equal %w[classroom teacher],
      props[:override_conflicts].map { |conflict| conflict.with_indifferent_access[:type] }.sort
  end

  test "grade director copy requires ownership and allowed genre and preview hides unauthorized names" do
    director = create_grade_director
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    sign_in_as director

    post preview_copy_admin_semester_scheduling_path,
      params: { source_klass_ids: [ @source_math.id ] }
    assert_response :success
    assert_match "只能复制自己负责的班级", response.body

    @source_math.update_column(:grade_director_id, director.id)
    assert_difference -> { SemesterKlass.count }, 1 do
      post batch_copy_admin_semester_scheduling_path,
        params: { source_klass_ids: [ @source_math.id ] }
    end
    assert_redirected_to admin_semester_scheduling_path
    created = SemesterKlass.where(semester_id: @next.id).order(:id).last
    assert_equal director.id, created.created_by_id
    assert_equal director.id, created.grade_director_id

    jy_source = create_klass(
      semester: @current, grade: @grade7, subject: @math, teacher: @teacher_math2,
      seq: 1, genre: "JY", times: 2, grade_director_id: director.id
    )
    KlassStudent.create!(student: students(:student_7_2), semester_klass: jy_source, status: "in")
    create_reservation(student: students(:student_7_2), source_klass: jy_source, genre: "JY")

    assert_no_difference -> { SemesterKlass.count } do
      post preview_copy_admin_semester_scheduling_path,
        params: { source_klass_ids: [ jy_source.id ] }
    end
    assert_response :success
    assert_match "无权操作该班型的班级", response.body

    hidden_source = create_klass(
      semester: @current, grade: @grade8, subject: @math, teacher: @teacher_math2,
      seq: 1, genre: "TG", times: 2
    )
    KlassStudent.create!(student: students(:student_8_1), semester_klass: hidden_source, status: "in")
    create_reservation(student: students(:student_8_1), grade: @grade8, source_klass: hidden_source)

    assert_no_difference -> { SemesterKlass.count } do
      post preview_copy_admin_semester_scheduling_path,
        params: { source_klass_ids: [ hidden_source.id ] }
    end
    assert_response :success
    assert_match "无权复制该班级（不在授权年级范围）", response.body
    assert_no_match hidden_source.name, response.body

    assert_no_difference -> { SemesterKlass.count } do
      post batch_copy_admin_semester_scheduling_path,
        params: { source_klass_ids: [ hidden_source.id ] }
    end
    assert_response :unprocessable_entity

    assert_no_difference -> { SemesterKlass.count } do
      post batch_copy_admin_semester_scheduling_path,
        params: { source_klass_ids: [ @source_math.id, hidden_source.id ] }
    end
    assert_response :unprocessable_entity
    assert_no_match hidden_source.name, response.body
  end

  test "copy rejects cross campus and cross semester ids without leaking names" do
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    other_campus = Campuse.create!(
      school: @school, name: "合成复制外校区", score_entry_pin: "9876"
    )
    other_klass = create_klass(
      semester: @current, grade: @grade7, subject: @math, teacher: @teacher_math1,
      seq: 9, genre: "TG", times: 2, campuse: other_campus
    )

    [ @target_math.id, other_klass.id ].each do |invalid_id|
      post preview_copy_admin_semester_scheduling_path,
        params: { source_klass_ids: [ invalid_id ] }
      assert_response :not_found
      assert_no_match @target_math.name, response.body
      assert_no_match other_klass.name, response.body
    end

    KlassStudent.create!(student: students(:student_7_2), semester_klass: @source_math, status: "in")
    other_classroom = Classroom.create!(campuse: other_campus, name: "合成外校区教室", capacity: 20)
    other_slot = TimeSlot.create!(
      campuse: other_campus, start_time: "15:00", end_time: "16:00"
    )

    post preview_copy_admin_semester_scheduling_path,
      params: {
        source_klass_ids: [ @source_math.id ],
        unified: { classroom_id: other_classroom.id, time_slot_id: other_slot.id }
      }
    assert_response :success
    assert_match "所选教室不存在或不属于本校区", response.body
    assert_match "所选时段不存在或不属于本校区", response.body
    assert_no_match other_classroom.name, response.body

    assert_no_difference -> { SemesterKlass.count } do
      post batch_copy_admin_semester_scheduling_path,
        params: {
          source_klass_ids: [ @source_math.id ],
          unified: { classroom_id: other_classroom.id, time_slot_id: other_slot.id }
        }
    end
    assert_response :unprocessable_entity

    post preview_copy_admin_semester_scheduling_path, params: { source_klass_ids: [] }
    assert_response :success
    assert_match "请先选择要复制的班级", flash[:alert]
    post batch_copy_admin_semester_scheduling_path, params: { source_klass_ids: [] }
    assert_response :unprocessable_entity
    assert_match "请先选择要复制的班级", flash[:alert]
  end

  test "recopy already copied source incrementally adds new reservations without changing class or creating duplicates" do
    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    post batch_copy_admin_semester_scheduling_path,
      params: { source_klass_ids: [ @source_math.id ], unified: { classroom_id: @classroom1.id } }
    assert_redirected_to admin_semester_scheduling_path
    copied = SemesterKlass.where(semester_id: @next.id).order(:id).last
    original_attrs = copied.attributes.slice(
      "times", "teacher_id", "classroom_id", "time_slot_id", "day_type", "seq", "grade_id", "subject_id", "genre", "phase"
    )
    create_reservation(student: students(:student_7_2), source_klass: @source_math)

    assert_no_difference -> { SemesterKlass.count } do
      post preview_copy_admin_semester_scheduling_path,
        params: {
          source_klass_ids: [ @source_math.id ],
          unified: { classroom_id: @classroom2.id, teacher_id: @teacher_math2.id }
        }
    end
    assert_response :success
    assert_select "[data-preview-item='incremental']"

    assert_no_difference -> { SemesterKlass.count } do
      assert_difference -> { KlassStudent.active.where(semester_klass_id: copied.id, status: "in").count }, 1 do
        post batch_copy_admin_semester_scheduling_path,
          params: {
            source_klass_ids: [ @source_math.id ],
            unified: { classroom_id: @classroom2.id, teacher_id: @teacher_math2.id }
          }
      end
    end
    assert_redirected_to admin_semester_scheduling_path
    copied.reload
    assert_equal original_attrs, copied.attributes.slice(
      "times", "teacher_id", "classroom_id", "time_slot_id", "day_type", "seq", "grade_id", "subject_id", "genre", "phase"
    )
    assert_equal [ students(:student_7_1).id, students(:student_7_2).id ],
      KlassStudent.active.where(semester_klass_id: copied.id, status: "in").pluck(:student_id).sort
    new_reservation = Reservation.find_by!(student: students(:student_7_2), semester: @next, subject: @math)
    assert_equal copied.id, new_reservation.semester_klass_id
    props = Ahoy::Event.where(name: "批量复制班级").last.properties.with_indifferent_access
    assert_equal 0, props[:created_count]
    assert_equal 1, props[:incremental_count]
    assert_equal 1, props[:enrolled_count]
    assert_equal 1, props[:incremental_added_count]

    assert_no_difference -> { SemesterKlass.count } do
      post batch_copy_admin_semester_scheduling_path,
        params: { source_klass_ids: [ @source_math.id ] }
    end
    assert_redirected_to admin_semester_scheduling_path
    assert_equal 2, KlassStudent.active.where(semester_klass_id: copied.id, status: "in").count
    props = Ahoy::Event.where(name: "批量复制班级").last.properties.with_indifferent_access
    assert_equal 0, props[:enrolled_count]
    assert_equal 0, props[:incremental_added_count]
    assert_equal copied.id, Reservation.find_by!(student: students(:student_7_2), semester: @next, subject: @math).semester_klass_id
  end

  test "reschedule preview shows impact notes and batch updates only three fields with started course untouched" do
    klass = @target_math
    course1 = Course.find_by!(semester_klass: klass, seq: 1)
    course1.update!(start_date: Date.new(2026, 9, 5))
    attendance_count = Attendance.joins(:course).where(courses: { semester_klass_id: klass.id }).count
    student_count = KlassStudent.active.where(semester_klass_id: klass.id).count
    params = {
      klass_ids: [ klass.id ],
      unified: {
        time_slot_id: @slot2.id, classroom_id: @classroom2.id, day_type: "sunday"
      }
    }

    assert_no_difference -> { Ahoy::Event.where(name: "批量重排").count } do
      post preview_reschedule_admin_semester_scheduling_path, params: params
    end
    assert_response :success
    assert_match "未单独覆盖课次按 effective_* 立即生效", response.body
    assert_match "已单独设置时段/教室的课次不受影响", response.body
    assert_match "只影响未开课次日期", response.body
    assert_match "不自动改（不自动调用", response.body
    assert_match "sync_calendar", response.body
    assert_match "历史考勤不受影响", response.body
    assert_match "有 15 个未开课次将按新课表日期的校历开课；已开课次日期不变", response.body
    assert_select "[data-reschedule-preview-item][data-klass-id='#{klass.id}']"
    assert_equal [ nil, nil, "saturday" ], [ klass.reload.time_slot_id, klass.classroom_id, klass.day_type ]
    assert_equal Date.new(2026, 9, 5), course1.reload.start_date
    assert_equal attendance_count, Attendance.joins(:course).where(courses: { semester_klass_id: klass.id }).count

    assert_difference -> { Ahoy::Event.where(name: "批量重排").count }, 1 do
      post batch_reschedule_admin_semester_scheduling_path, params: params
    end
    assert_redirected_to admin_semester_scheduling_path
    assert_match "批量重排完成：已调整 1 个班级", flash[:notice]
    assert_match "上课日变更涉及 15 个未开课次按新校历开课", flash[:notice]
    klass.reload
    assert_equal @slot2.id, klass.time_slot_id
    assert_equal @classroom2.id, klass.classroom_id
    assert_equal "sunday", klass.day_type
    assert_equal @teacher_math1.id, klass.teacher_id
    assert_equal @grade7.id, klass.grade_id
    assert_equal 1, klass.phase
    assert_equal 16, klass.times
    assert_equal 2, klass.seq
    assert_equal Date.new(2026, 9, 5), course1.reload.start_date
    assert_equal 15, klass.courses.where(start_date: nil).count
    assert_equal attendance_count, Attendance.joins(:course).where(courses: { semester_klass_id: klass.id }).count
    assert_equal student_count, KlassStudent.active.where(semester_klass_id: klass.id).count

    props = Ahoy::Event.where(name: "批量重排").last.properties.with_indifferent_access
    assert_equal 1, props[:changed_count]
    assert_equal [ klass.id ], props[:klass_ids]
    assert_equal [], props[:override_conflicts]
    assert_equal 15, props[:day_type_unstarted_count]
    assert_equal 1, props[:day_type_started_count]
    change = props[:changes].first.with_indifferent_access
    assert_equal klass.id, change[:klass_id]
    assert_equal %w[time_slot_id classroom_id day_type], change[:changed_fields]
    assert_equal "saturday", change[:before].to_h.with_indifferent_access[:day_type]
    assert_equal "sunday", change[:after].to_h.with_indifferent_access[:day_type]
    assert_equal @slot2.id, change[:after].to_h.with_indifferent_access[:time_slot_id]
    assert_equal @classroom2.id, change[:after].to_h.with_indifferent_access[:classroom_id]
  end

  test "reschedule accepts per class changes overriding unified fields and leaves blank fields unchanged" do
    klass = @target_math
    params = {
      klass_ids: [ klass.id ],
      unified: { time_slot_id: @slot2.id, classroom_id: @classroom1.id },
      changes: { klass.id.to_s => { classroom_id: @classroom2.id } }
    }

    post preview_reschedule_admin_semester_scheduling_path, params: params
    assert_response :success
    assert_select "[data-reschedule-preview-item][data-klass-id='#{klass.id}']"

    post batch_reschedule_admin_semester_scheduling_path, params: params
    assert_redirected_to admin_semester_scheduling_path
    klass.reload
    assert_equal @slot2.id, klass.time_slot_id
    assert_equal @classroom2.id, klass.classroom_id
    assert_equal "saturday", klass.day_type
    assert_equal @teacher_math1.id, klass.teacher_id
  end

  test "reschedule student conflict hard blocks even with override and leaves whole batch unchanged" do
    conflicting_class = create_klass(
      semester: @next, grade: @grade7, subject: @math, teacher: @teacher_math2,
      seq: 5, genre: "TG", phase: 1, times: 2, classroom: @classroom2,
      time_slot: @slot1, day_type: "saturday"
    )
    KlassStudent.create!(
      student: students(:student_7_1), semester_klass: @target_math, status: "in"
    )
    KlassStudent.create!(
      student: students(:student_7_1), semester_klass: conflicting_class, status: "in"
    )
    params = {
      klass_ids: [ @target_math.id, @target_math_2.id ],
      changes: {
        @target_math.id.to_s => {
          time_slot_id: @slot1.id, classroom_id: @classroom2.id, day_type: "saturday"
        },
        @target_math_2.id.to_s => { classroom_id: @classroom2.id }
      }
    }

    post preview_reschedule_admin_semester_scheduling_path, params: params
    assert_response :success
    assert_match "学员冲突（硬拦截，不可覆盖", response.body
    assert_match students(:student_7_1).identity_label, response.body
    assert_no_match "data-override-conflicts", response.body

    assert_no_difference -> { Ahoy::Event.where(name: "批量重排").count } do
      post batch_reschedule_admin_semester_scheduling_path, params: params.merge(override_conflicts: "1")
    end
    assert_response :unprocessable_entity
    assert_match "学员冲突硬拦截", flash[:alert]
    assert_nil @target_math.reload.time_slot_id
    assert_nil @target_math.classroom_id
    assert_equal "saturday", @target_math.day_type
    assert_nil @target_math_2.reload.classroom_id
  end

  test "reschedule teacher and classroom conflict requires override and records detail in ahoy" do
    @target_math_2.update!(time_slot: @slot2, classroom: @classroom2, day_type: "sunday")
    params = {
      klass_ids: [ @target_math.id ],
      unified: {
        time_slot_id: @slot2.id, classroom_id: @classroom2.id, day_type: "sunday"
      }
    }

    post preview_reschedule_admin_semester_scheduling_path, params: params
    assert_response :success
    assert_match "教师 / 教室冲突（班级级，默认拦截，可勾选覆盖，2 条）", response.body
    assert_match "已知晓，仍然保存", response.body
    assert_select "input[name='override_conflicts'][data-override-conflicts]", count: 1
    assert_match "存在 2 条教师 / 教室冲突，请勾选「已知晓，仍然保存」后再保存", flash[:alert]

    assert_no_difference -> { Ahoy::Event.where(name: "批量重排").count } do
      post batch_reschedule_admin_semester_scheduling_path, params: params
    end
    assert_response :unprocessable_entity
    assert_match "存在 2 条教师 / 教室冲突", flash[:alert]
    assert_nil @target_math.reload.time_slot_id

    post batch_reschedule_admin_semester_scheduling_path, params: params.merge(override_conflicts: "1")
    assert_redirected_to admin_semester_scheduling_path
    assert_match "已确认覆盖 2 条教师/教室冲突", flash[:notice]
    @target_math.reload
    assert_equal @slot2.id, @target_math.time_slot_id
    assert_equal @classroom2.id, @target_math.classroom_id
    assert_equal "sunday", @target_math.day_type
    props = Ahoy::Event.where(name: "批量重排").last.properties.with_indifferent_access
    assert_equal 2, props[:override_conflicts].size
    assert_equal %w[classroom teacher],
      props[:override_conflicts].map { |conflict| conflict.with_indifferent_access[:type] }.sort
  end

  test "reschedule rejects day type on daily semester cross campus resources and missing changes" do
    @next.update_columns(calendar_type: "daily")
    get admin_semester_scheduling_path, params: { step: "reschedule" }
    assert_response :success
    assert_match "当前为暑寒学期，不展示也不接受上课日修改", response.body
    assert_select "select[name='unified[day_type]']", count: 0

    post preview_reschedule_admin_semester_scheduling_path,
      params: {
        klass_ids: [ @target_math.id ],
        unified: { day_type: "sunday", classroom_id: @classroom2.id }
      }
    assert_response :success
    assert_match "目标学期不是周末学期，不能修改上课日", response.body
    assert_no_difference -> { Ahoy::Event.where(name: "批量重排").count } do
      post batch_reschedule_admin_semester_scheduling_path,
        params: { klass_ids: [ @target_math.id ], unified: { day_type: "sunday" } }
    end
    assert_response :unprocessable_entity
    assert_equal "saturday", @target_math.reload.day_type

    @next.update_columns(calendar_type: "weekend")
    other_campus = Campuse.create!(school: @school, name: "合成重排外校区", score_entry_pin: "8765")
    other_classroom = Classroom.create!(campuse: other_campus, name: "合成重排教室", capacity: 20)
    other_slot = TimeSlot.create!(campuse: other_campus, start_time: "17:00", end_time: "18:00")
    post preview_reschedule_admin_semester_scheduling_path,
      params: {
        klass_ids: [ @target_math.id ],
        unified: { classroom_id: other_classroom.id, time_slot_id: other_slot.id }
      }
    assert_response :success
    assert_match "所选教室不存在或不属于本校区", response.body
    assert_match "所选时段不存在或不属于本校区", response.body
    assert_nil @target_math.reload.classroom_id
    assert_nil @target_math.time_slot_id

    post preview_reschedule_admin_semester_scheduling_path,
      params: { klass_ids: [ @target_math.id ] }
    assert_response :success
    assert_match "没有需要修改的班级", response.body

    post preview_reschedule_admin_semester_scheduling_path,
      params: { klass_ids: [ @source_math.id ], unified: { classroom_id: @classroom1.id } }
    assert_response :not_found
    assert_no_match @source_math.name, response.body

    cross_campus_klass = create_klass(
      semester: @next, grade: @grade7, subject: @math, teacher: @teacher_math2,
      seq: 5, genre: "TG", times: 2, campuse: other_campus
    )
    post preview_reschedule_admin_semester_scheduling_path,
      params: { klass_ids: [ cross_campus_klass.id ], unified: { classroom_id: @classroom1.id } }
    assert_response :not_found
    assert_no_match cross_campus_klass.name, response.body
  end

  test "grade director reschedule rejects hidden grade without leaking name and allows visible class" do
    director = create_grade_director
    sign_in_as director
    hidden = create_klass(
      semester: @next, grade: @grade8, subject: @math, teacher: @teacher_math2,
      seq: 1, genre: "TG", times: 2
    )

    post preview_reschedule_admin_semester_scheduling_path,
      params: { klass_ids: [ hidden.id ], unified: { classroom_id: @classroom2.id } }
    assert_response :success
    assert_match "班级 ##{hidden.id} 无权操作（不在授权年级范围）", response.body
    assert_no_match hidden.name, response.body

    post batch_reschedule_admin_semester_scheduling_path,
      params: {
        klass_ids: [ @target_math.id, hidden.id ],
        unified: { classroom_id: @classroom2.id }
      }
    assert_response :unprocessable_entity
    assert_nil hidden.reload.classroom_id
    assert_nil @target_math.reload.classroom_id
    assert_no_match hidden.name, response.body

    post batch_reschedule_admin_semester_scheduling_path,
      params: { klass_ids: [ @target_math.id ], unified: { classroom_id: @classroom2.id } }
    assert_redirected_to admin_semester_scheduling_path
    assert_equal @classroom2.id, @target_math.reload.classroom_id
  end

  test "placement workspace defaults to unqualified pending, toggles qualified, and shows generated separately" do
    unqualified_reservation = create_reservation(
      student: students(:student_7_2), source_klass: @source_math
    )
    qualified_source = create_klass(
      semester: @current, grade: @grade8, subject: @math, teacher: @teacher_math1,
      seq: 1, genre: "TG", times: 2
    )
    KlassStudent.create!(student: students(:student_8_1), semester_klass: qualified_source, status: "in")
    qualified_reservation = create_reservation(
      student: students(:student_8_1), grade: @grade8, source_klass: qualified_source
    )
    zero_active_reservation = create_reservation(
      student: students(:student_7_3), subject: @eng, source_klass: @source_eng
    )
    generated_reservation = create_reservation(
      student: students(:student_7_4), source_klass: @source_math,
      semester_klass: @target_math, teacher: @teacher_math1, paid: true
    )

    get admin_semester_scheduling_path, params: { step: "placement" }
    assert_response :success
    assert_select "tr[data-placement-reservation][data-reservation-id='#{unqualified_reservation.id}']"
    assert_select "tr[data-placement-reservation][data-reservation-id='#{zero_active_reservation.id}']"
    assert_select "tr[data-placement-reservation][data-reservation-id='#{qualified_reservation.id}']", count: 0
    assert_select "input[name='show_qualified'][checked]", count: 0
    assert_select "tr[data-generated-reservation][data-reservation-id='#{generated_reservation.id}']"
    assert_select "input[name='reservation_ids[]'][value='#{generated_reservation.id}']", count: 0
    assert_match "已生成归属（不参与安置，共 1 条）", response.body

    get admin_semester_scheduling_path, params: { step: "placement", show_qualified: "1" }
    assert_response :success
    assert_select "tr[data-placement-reservation][data-reservation-id='#{qualified_reservation.id}']"
    assert_select "input[name='show_qualified'][checked]", count: 1
    assert_select "tr[data-generated-reservation][data-reservation-id='#{generated_reservation.id}']"
  end

  test "placement preview and batch create new class, enroll student, backfill reservation and track ahoy" do
    reservation = create_reservation(student: students(:student_7_2), source_klass: @source_math)
    key = reservation.group_key_string
    params = {
      reservation_ids: [ reservation.id ],
      groups: {
        key => {
          target_type: "new", grade_id: @grade7.id, genre: "TG", phase: "1",
          times: "2", teacher_id: @teacher_math1.id, classroom_id: @classroom2.id,
          time_slot_id: @slot2.id, day_type: "sunday"
        }
      }
    }

    assert_no_difference -> { SemesterKlass.count } do
      assert_no_difference -> { Ahoy::Event.where(name: "安置预留学员").count } do
        post preview_placement_admin_semester_scheduling_path, params: params
      end
    end
    assert_response :success
    assert_select "[data-placement-preview]"
    assert_match "新建班", response.body
    assert_match "预计入班 1 人", response.body
    assert_match students(:student_7_2).identity_label, response.body
    assert_nil reservation.reload.semester_klass_id

    assert_difference -> { SemesterKlass.count }, 1 do
      assert_difference -> { Ahoy::Event.where(name: "安置预留学员").count }, 1 do
        post batch_placement_admin_semester_scheduling_path, params: params
      end
    end
    assert_redirected_to admin_semester_scheduling_path
    assert_match "安置完成：新安置 1 人，目标班 1 个", flash[:notice]

    created = SemesterKlass.where(semester_id: @next.id).order(:id).last
    assert_equal @grade7.id, created.grade_id
    assert_equal @math.id, created.subject_id
    assert_equal "TG", created.genre
    assert_equal 1, created.phase
    assert_equal 2, created.times
    assert_equal @teacher_math1.id, created.teacher_id
    assert_equal @classroom2.id, created.classroom_id
    assert_equal @slot2.id, created.time_slot_id
    assert_equal "sunday", created.day_type
    assert_nil created.source_semester_klass_id
    assert_equal @admin.id, created.created_by_id
    assert_equal 5, created.seq
    assert_equal 2, created.courses.count
    assert_equal 0, Attendance.joins(:course).where(courses: { semester_klass_id: created.id }).count

    reservation.reload
    assert_equal created.id, reservation.semester_klass_id
    assert_equal created.teacher_id, reservation.teacher_id
    assert_equal @source_math.id, reservation.source_semester_klass_id
    assert_equal [ students(:student_7_2).id ],
      KlassStudent.active.where(semester_klass_id: created.id, status: "in").pluck(:student_id)
    @source_math.reload
    assert_equal 16, @source_math.times
    assert_equal [ students(:student_7_1).id ],
      KlassStudent.active.where(semester_klass_id: @source_math.id, status: "in").pluck(:student_id)

    props = Ahoy::Event.where(name: "安置预留学员").last.properties.with_indifferent_access
    assert_equal [ @source_math.id ], props[:source_klass_ids]
    assert_equal [ reservation.id ], props[:reservation_ids]
    assert_equal 1, props[:placed_count]
    assert_equal 0, props[:skipped_count]
    assert_equal [ "new" ], props[:target_types]
    assert_equal [ created.id ], props[:target_klass_ids]
    assert_equal [], props[:override_conflicts]
    assert_equal "new", props[:targets].first.with_indifferent_access[:type]
    assert_equal 1, props[:targets].first.with_indifferent_access[:enrolled]
  end

  test "placement into copied class enrolls without creating new class or attendance" do
    reservation = create_reservation(student: students(:student_7_2), source_klass: @source_math)
    copied = create_klass(
      semester: @next, grade: @grade7, subject: @math, teacher: @teacher_math2,
      seq: 5, genre: "TG", phase: 1, times: 2, classroom: @classroom1,
      time_slot: @slot1, day_type: "saturday", source_semester_klass: @source_math
    )
    params = {
      reservation_ids: [ reservation.id ],
      groups: { reservation.group_key_string => { target_type: "copied", klass_id: copied.id } }
    }

    assert_no_difference -> { SemesterKlass.count } do
      post preview_placement_admin_semester_scheduling_path, params: params
    end
    assert_response :success
    assert_match "并入复制来的班", response.body
    assert_match copied.name, response.body
    assert_nil reservation.reload.semester_klass_id

    assert_no_difference -> { SemesterKlass.count } do
      post batch_placement_admin_semester_scheduling_path, params: params
    end
    assert_redirected_to admin_semester_scheduling_path
    assert_match "安置完成：新安置 1 人", flash[:notice]
    reservation.reload
    assert_equal copied.id, reservation.semester_klass_id
    assert_equal copied.teacher_id, reservation.teacher_id
    assert_equal [ students(:student_7_2).id ],
      KlassStudent.active.where(semester_klass_id: copied.id, status: "in").pluck(:student_id)
    assert_equal 0, Attendance.joins(:course).where(courses: { semester_klass_id: copied.id }).count
    copied.reload
    assert_equal [ @classroom1.id, @slot1.id, "saturday", @teacher_math2.id ],
      [ copied.classroom_id, copied.time_slot_id, copied.day_type, copied.teacher_id ]
    props = Ahoy::Event.where(name: "安置预留学员").last.properties.with_indifferent_access
    assert_equal [ "copied" ], props[:target_types]
    assert_equal [ copied.id ], props[:target_klass_ids]
  end

  test "placement rejects arbitrary existing class and skips grade mismatch while leaving pending" do
    reservation = create_reservation(student: students(:student_7_2), source_klass: @source_math)

    post preview_placement_admin_semester_scheduling_path,
      params: {
        reservation_ids: [ reservation.id ],
        groups: { reservation.group_key_string => { target_type: "copied", klass_id: @target_math.id } }
      }
    assert_response :success
    assert_match "所选目标班不符合条件（须为目标学期复制来的同年级同科目班级）", response.body
    assert_nil reservation.reload.semester_klass_id
    assert_no_difference -> { SemesterKlass.count } do
      post batch_placement_admin_semester_scheduling_path,
        params: {
          reservation_ids: [ reservation.id ],
          groups: { reservation.group_key_string => { target_type: "copied", klass_id: @target_math.id } }
        }
    end
    assert_response :unprocessable_entity

    mismatched = create_reservation(
      student: students(:student_8_1), grade: @grade8, source_klass: @source_math
    )
    key = mismatched.group_key_string
    params = {
      reservation_ids: [ mismatched.id ],
      groups: {
        key => {
          target_type: "new", grade_id: @grade7.id, genre: "TG", phase: "1",
          times: "2", teacher_id: @teacher_math1.id, classroom_id: @classroom2.id,
          time_slot_id: @slot2.id, day_type: "sunday"
        }
      }
    }
    post preview_placement_admin_semester_scheduling_path, params: params
    assert_response :success
    assert_match "尚未升级到目标年级（七年级）", response.body
    assert_match "不会创建新班", response.body

    assert_no_difference -> { SemesterKlass.count } do
      post batch_placement_admin_semester_scheduling_path, params: params
    end
    assert_redirected_to admin_semester_scheduling_path
    assert_match "安置完成：新安置 0 人，目标班 0 个，跳过 1 人，年级不符 1 人", flash[:notice]
    assert_nil mismatched.reload.semester_klass_id
    props = Ahoy::Event.where(name: "安置预留学员").last.properties.with_indifferent_access
    assert_equal 0, props[:placed_count]
    assert_equal 1, props[:grade_skipped_count]
    assert_equal 1, props[:skipped_count]
    assert_equal [], props[:target_klass_ids]
  end

  test "placement copied class conflict enrolls student with warning" do
    reservation = create_reservation(student: students(:student_7_2), source_klass: @source_math)
    copied = create_klass(
      semester: @next, grade: @grade7, subject: @math, teacher: @teacher_math2,
      seq: 5, genre: "TG", phase: 1, times: 2, classroom: @classroom1,
      time_slot: @slot1, day_type: "saturday", source_semester_klass: @source_math
    )
    other = create_klass(
      semester: @next, grade: @grade7, subject: @math, teacher: @teacher_math1,
      seq: 6, genre: "TG", phase: 1, times: 2, classroom: @classroom2,
      time_slot: @slot1, day_type: "saturday"
    )
    KlassStudent.create!(student: students(:student_7_2), semester_klass: other, status: "in")
    params = {
      reservation_ids: [ reservation.id ],
      groups: { reservation.group_key_string => { target_type: "copied", klass_id: copied.id } }
    }

    post preview_placement_admin_semester_scheduling_path, params: params
    assert_response :success
    assert_match "时段冲突（已一并加入，请后续手动调整）", response.body
    assert_match other.name, response.body

    post batch_placement_admin_semester_scheduling_path, params: params
    assert_redirected_to admin_semester_scheduling_path
    assert_match "安置完成：新安置 1 人", flash[:warning]
    assert_match "时段冲突 1 人（已一并加入，请后续手动调整）", flash[:warning]
    assert_no_match(/跳过 \d+ 人/, flash[:warning])
    assert_nil flash[:notice]
    assert_equal copied.id, reservation.reload.semester_klass_id
    assert KlassStudent.active.exists?(semester_klass_id: copied.id, student_id: students(:student_7_2).id)
    props = Ahoy::Event.where(name: "安置预留学员").last.properties.with_indifferent_access
    assert_equal 1, props[:placed_count]
    assert_equal 1, props[:conflict_count]
    assert_equal 0, props[:skipped_count]
  end

  test "placement new class teacher and classroom conflict requires override and writes ahoy detail" do
    reservation = create_reservation(student: students(:student_7_2), source_klass: @source_math)
    blocking_class = create_klass(
      semester: @next, grade: @grade7, subject: @math, teacher: @teacher_math1,
      seq: 5, genre: "TG", phase: 1, times: 2, classroom: @classroom1,
      time_slot: @slot1, day_type: "saturday"
    )
    key = reservation.group_key_string
    params = {
      reservation_ids: [ reservation.id ],
      groups: {
        key => {
          target_type: "new", grade_id: @grade7.id, genre: "TG", phase: "1",
          times: "2", teacher_id: @teacher_math1.id, classroom_id: @classroom1.id,
          time_slot_id: @slot1.id, day_type: "saturday"
        }
      }
    }

    post preview_placement_admin_semester_scheduling_path, params: params
    assert_response :success
    assert_match "新建班教师 / 教室冲突（班级级）", response.body
    assert_match "已知晓，仍然保存", response.body
    assert_select "input[name='override_conflicts']", count: 1
    assert_match "存在 2 条教师 / 教室冲突，请勾选「已知晓，仍然保存」后再执行", flash[:alert]

    assert_no_difference -> { SemesterKlass.count } do
      post batch_placement_admin_semester_scheduling_path, params: params
    end
    assert_response :unprocessable_entity
    assert_nil reservation.reload.semester_klass_id

    assert_difference -> { SemesterKlass.count }, 1 do
      post batch_placement_admin_semester_scheduling_path, params: params.merge(override_conflicts: "1")
    end
    assert_redirected_to admin_semester_scheduling_path
    assert_match "已确认覆盖 2 条教师/教室冲突", flash[:notice]
    created = SemesterKlass.where(semester_id: @next.id).order(:id).last
    assert_not_equal blocking_class.id, created.id
    assert_equal blocking_class.id, blocking_class.reload.id
    reservation.reload
    assert_equal created.id, reservation.semester_klass_id
    props = Ahoy::Event.where(name: "安置预留学员").last.properties.with_indifferent_access
    assert_equal 2, props[:override_conflicts].size
    assert_equal %w[classroom teacher],
      props[:override_conflicts].map { |conflict| conflict.with_indifferent_access[:type] }.sort
  end

  test "placement excludes generated reservations and rejects them from preview selection" do
    pending_reservation = create_reservation(student: students(:student_7_2), source_klass: @source_math)
    generated_reservation = create_reservation(
      student: students(:student_7_3), source_klass: @source_math,
      semester_klass: @target_math, teacher: @teacher_math1
    )
    key = pending_reservation.group_key_string
    params = {
      reservation_ids: [ pending_reservation.id, generated_reservation.id ],
      groups: {
        key => {
          target_type: "new", grade_id: @grade7.id, genre: "TG", phase: "1",
          times: "2", teacher_id: @teacher_math1.id, classroom_id: @classroom2.id,
          time_slot_id: @slot2.id, day_type: "sunday"
        }
      }
    }

    post preview_placement_admin_semester_scheduling_path, params: params
    assert_response :success
    assert_match "该预留已分班（当前归属：#{@target_math.name}），不参与安置", response.body
    assert_select "[data-placement-preview-reservation='#{generated_reservation.id}']", count: 0
    assert_select "[data-placement-preview-reservation='#{pending_reservation.id}']"

    assert_difference -> { SemesterKlass.count }, 1 do
      post batch_placement_admin_semester_scheduling_path, params: params
    end
    assert_redirected_to admin_semester_scheduling_path
    created = SemesterKlass.where(semester_id: @next.id).order(:id).last
    assert_equal created.id, pending_reservation.reload.semester_klass_id
    assert_equal @target_math.id, generated_reservation.reload.semester_klass_id
    assert_not KlassStudent.active.exists?(semester_klass_id: created.id, student_id: students(:student_7_3).id)
    props = Ahoy::Event.where(name: "安置预留学员").last.properties.with_indifferent_access
    assert_equal 1, props[:placed_count]
    assert_equal [ pending_reservation.id ], props[:reservation_ids]
  end

  test "grade director placement is limited to genre grade and visible reservations without name leak" do
    director = create_grade_director
    allowed_reservation = create_reservation(
      student: students(:student_7_2), source_klass: @source_math
    )
    sign_in_as director
    key = allowed_reservation.group_key_string
    jy_params = {
      reservation_ids: [ allowed_reservation.id ],
      groups: {
        key => {
          target_type: "new", grade_id: @grade7.id, genre: "JY", phase: "1",
          times: "2", teacher_id: @teacher_math1.id, classroom_id: @classroom2.id,
          time_slot_id: @slot2.id, day_type: "sunday"
        }
      }
    }
    assert_no_difference -> { SemesterKlass.count } do
      post preview_placement_admin_semester_scheduling_path, params: jy_params
    end
    assert_response :success
    assert_match "无权操作该班型的班级", response.body

    grade_params = jy_params.deep_merge(
      groups: { key => { genre: "TG", grade_id: @grade8.id } }
    )
    post preview_placement_admin_semester_scheduling_path, params: grade_params
    assert_response :success
    assert_match "无权操作该年级的班级", response.body

    hidden_source = create_klass(
      semester: @current, grade: @grade8, subject: @math, teacher: @teacher_math2,
      seq: 1, genre: "TG", times: 2
    )
    hidden_reservation = create_reservation(
      student: students(:student_8_1), grade: @grade8, source_klass: hidden_source
    )
    post preview_placement_admin_semester_scheduling_path,
      params: { reservation_ids: [ hidden_reservation.id ], groups: {} }
    assert_response :success
    assert_match "预留 ##{hidden_reservation.id} 无权限安置", response.body
    assert_no_match hidden_source.name, response.body
    assert_no_match students(:student_8_1).identity_label, response.body

    assert_no_difference -> { SemesterKlass.count } do
      post batch_placement_admin_semester_scheduling_path,
        params: { reservation_ids: [ hidden_reservation.id ], groups: {} }
    end
    assert_response :unprocessable_entity
    assert_nil hidden_reservation.reload.semester_klass_id

    tg_params = jy_params.deep_merge(groups: { key => { genre: "TG" } })
    assert_difference -> { SemesterKlass.count }, 1 do
      post batch_placement_admin_semester_scheduling_path, params: tg_params
    end
    assert_redirected_to admin_semester_scheduling_path
    created = SemesterKlass.where(semester_id: @next.id).order(:id).last
    assert_equal director.id, created.created_by_id
    assert_equal director.id, created.grade_director_id
    assert_equal allowed_reservation.id, Reservation.find(allowed_reservation.id).id
    assert_equal created.id, allowed_reservation.reload.semester_klass_id
  end

  test "same-batch new placement classes mutually conflict, block by default and record ahoy details on override" do
    source_a = create_klass(
      semester: @current, grade: @grade7, subject: @math, teacher: @teacher_math1,
      seq: 110, genre: "JY", phase: 1, times: 2
    )
    source_b = create_klass(
      semester: @current, grade: @grade8, subject: @math, teacher: @teacher_math1,
      seq: 111, genre: "JY", phase: 1, times: 2
    )
    reservation_a = create_reservation(student: students(:student_7_1), source_klass: source_a)
    reservation_b = create_reservation(
      student: students(:student_8_1), grade: @grade8, source_klass: source_b
    )
    group_fields = lambda do |grade|
      {
        target_type: "new", grade_id: grade.id, genre: "JY", phase: "1", times: "2",
        teacher_id: @teacher_math1.id, classroom_id: @classroom1.id,
        time_slot_id: @slot1.id, day_type: "saturday"
      }
    end
    preview_params = {
      reservation_ids: [ reservation_a.id, reservation_b.id ],
      groups: {
        reservation_a.group_key_string => group_fields.call(@grade7),
        reservation_b.group_key_string => group_fields.call(@grade8)
      }
    }

    post preview_placement_admin_semester_scheduling_path, params: preview_params
    assert_response :success
    assert_match "新建班教师 / 教室冲突（班级级）", response.body
    assert_match "已知晓，仍然保存", response.body
    assert_select "input[name='override_conflicts']", count: 1
    assert_match "存在 2 条教师 / 教室冲突", flash[:alert].to_s
    assert_not SemesterKlass.exists?(semester: @next, grade: @grade7, subject: @math, genre: "JY")
    assert_not SemesterKlass.exists?(semester: @next, grade: @grade8, subject: @math, genre: "JY")

    assert_no_difference -> { SemesterKlass.count } do
      post batch_placement_admin_semester_scheduling_path, params: preview_params
    end
    assert_response :unprocessable_entity
    assert_nil reservation_a.reload.semester_klass_id
    assert_nil reservation_b.reload.semester_klass_id

    override_params = preview_params.merge(override_conflicts: "1")
    assert_difference -> { SemesterKlass.count }, 2 do
      assert_difference -> { Ahoy::Event.where(name: "安置预留学员").count }, 1 do
        post batch_placement_admin_semester_scheduling_path, params: override_params
      end
    end
    assert_redirected_to admin_semester_scheduling_path
    assert_match "已确认覆盖 2 条教师/教室冲突", flash[:notice].to_s
    created_a = SemesterKlass.find_by!(semester: @next, grade: @grade7, subject: @math, genre: "JY", source_semester_klass_id: nil)
    created_b = SemesterKlass.find_by!(semester: @next, grade: @grade8, subject: @math, genre: "JY", source_semester_klass_id: nil)
    [ created_a, created_b ].each do |created|
      assert_equal @teacher_math1.id, created.teacher_id
      assert_equal @classroom1.id, created.classroom_id
      assert_equal @slot1.id, created.time_slot_id
      assert_equal "saturday", created.day_type
    end
    assert_equal created_a.id, reservation_a.reload.semester_klass_id
    assert_equal created_b.id, reservation_b.reload.semester_klass_id
    props = Ahoy::Event.where(name: "安置预留学员").last.properties.with_indifferent_access
    assert_equal 2, props[:placed_count]
    assert_equal 0, props[:conflict_count]
    assert_equal 2, props[:override_conflicts].size
    details = props[:override_conflicts].map { |detail| detail.with_indifferent_access }
    assert_equal %w[classroom teacher], details.map { |detail| detail[:type] }.sort
    assert details.all? { |detail| detail[:klass_name].present? && detail[:candidate_klass_name].present? }
    assert details.all? { |detail| detail[:candidate_klass_id].to_i < 0 }
    assert details.all? { |detail| detail[:klass_id].to_i < 0 }
    assert_not_equal details[0][:klass_id], details[0][:candidate_klass_id]
  end

  test "grade director copied placement dropdown hides unauthorized genre options and server hard blocks forged copied choice" do
    director = create_grade_director
    reservation = create_reservation(student: students(:student_7_2), source_klass: @source_math)
    allowed_copied = create_klass(
      semester: @next, grade: @grade7, subject: @math, teacher: @teacher_math2,
      seq: 5, genre: "TG", phase: 1, times: 2, classroom: @classroom1,
      time_slot: @slot1, day_type: "saturday", source_semester_klass: @source_math
    )
    unauthorized_copied = create_klass(
      semester: @next, grade: @grade7, subject: @math, teacher: @teacher_math1,
      seq: 6, genre: "JY", phase: 1, times: 2, classroom: @classroom2,
      time_slot: @slot2, day_type: "sunday", source_semester_klass: @source_math
    )
    sign_in_as director
    key = reservation.group_key_string

    get admin_semester_scheduling_path, params: { step: "placement" }
    assert_response :success
    assert_select "select[name='groups[#{key}][klass_id]'] option[value='#{allowed_copied.id}']", count: 1
    assert_select "select[name='groups[#{key}][klass_id]'] option[value='#{unauthorized_copied.id}']", count: 0
    assert_no_match unauthorized_copied.name, response.body
    assert_match @teacher_math2.name, response.body

    forged_params = {
      reservation_ids: [ reservation.id ],
      groups: { key => { target_type: "copied", klass_id: unauthorized_copied.id } }
    }
    assert_no_difference -> { SemesterKlass.count } do
      post preview_placement_admin_semester_scheduling_path, params: forged_params
    end
    assert_response :success
    assert_match "无权操作该班型的班级", response.body
    assert_nil reservation.reload.semester_klass_id

    assert_no_difference [ "SemesterKlass.count", "KlassStudent.count" ] do
      post batch_placement_admin_semester_scheduling_path, params: forged_params
    end
    assert_response :unprocessable_entity
    assert_nil reservation.reload.semester_klass_id
  end

  test "placement rejects cross campus and cross semester reservation ids with not found" do
    other_campus = Campuse.create!(school: @school, name: "合成安置外校区", score_entry_pin: "7654")
    students(:student_7_4).update_columns(campuse_id: other_campus.id)
    cross_campus_reservation = create_reservation(
      student: students(:student_7_4), source_klass: @source_math
    )
    other_semester = Semester.create!(
      campuse: @campuse, name: "合成安置其他学期", seq: 9, calendar_type: "weekend"
    )
    other_semester_reservation = create_reservation(
      student: students(:student_7_5), semester: other_semester, source_klass: @source_math
    )

    [ cross_campus_reservation, other_semester_reservation ].each do |reservation|
      post preview_placement_admin_semester_scheduling_path,
        params: { reservation_ids: [ reservation.id ], groups: {} }
      assert_response :not_found
      assert_no_match reservation.student.identity_label, response.body
    end
  end

  test "manager is scoped to authorized grades while saving threshold succeeds" do
    sign_in_as @manager
    visible_source = create_klass(
      semester: @current, grade: @grade8, subject: @math, teacher: @teacher_math2,
      seq: 1, genre: "TG", times: 2
    )
    KlassStudent.create!(student: students(:student_8_1), semester_klass: visible_source, status: "in")

    get admin_semester_scheduling_path
    assert_response :success
    assert_select "tr[data-pool-row][data-klass-id='#{visible_source.id}']"
    assert_select "tr[data-pool-row][data-klass-id='#{@source_math.id}']", count: 0

    patch update_threshold_admin_semester_scheduling_path, params: { threshold: 65 }
    assert_redirected_to admin_semester_scheduling_path
    assert_equal 65, @campuse.reload.reserve_rate_threshold

    create_reservation(student: students(:student_7_1), source_klass: @source_math)
    post preview_copy_admin_semester_scheduling_path,
      params: { source_klass_ids: [ @source_math.id ] }
    assert_response :success
    assert_match "无权复制该班级（不在授权年级范围）", response.body
    assert_no_match @source_math.name, response.body

    assert_no_difference -> { SemesterKlass.count } do
      post batch_copy_admin_semester_scheduling_path,
        params: { source_klass_ids: [ @source_math.id ] }
    end
    assert_response :unprocessable_entity
  end

  private
    def create_klass(semester:, grade:, subject:, teacher:, seq:, genre: "TG", phase: 1,
                     times: 3, campuse: @campuse, **attrs)
      klass = SemesterKlass.create!(
        {
          campuse: semester.campuse, semester: semester, grade: grade, subject: subject,
          teacher: teacher, seq: seq, genre: genre, phase: phase, times: times
        }.merge(attrs)
      )
      if campuse.id != semester.campuse_id
        klass.update_columns(campuse_id: campuse.id)
        klass.reload
      end
      klass
    end

    def create_reservation(student:, subject: @math, grade: @grade7, source_klass:,
                           semester: @next, genre: "TG", paid: false,
                           semester_klass: nil, teacher: nil)
      Reservation.create!(
        student: student, semester: semester, subject: subject, grade: grade,
        source_semester: source_klass.semester, source_semester_klass: source_klass,
        genre: genre, paid: paid, semester_klass: semester_klass, teacher: teacher
      )
    end

    def hidden_form_params(selector)
      fields = css_select("#{selector} input[type='hidden']").filter_map do |input|
        name = input["name"]
        next if name.blank?
        [ name, input["value"].to_s ]
      end
      query = fields.map { |name, value| "#{Rack::Utils.escape(name)}=#{Rack::Utils.escape(value)}" }.join("&")
      Rack::Utils.parse_nested_query(query)
    end

    def create_grade_director
      user = User.create!(name: "排课主任#{User.count}", password: "password")
      UserCampuse.create!(
        user: user, campuse: @campuse, role: "grade_director",
        grade_ids: [ @grade7.id ], genre_ids: [ "TG" ]
      )
      user
    end
end
