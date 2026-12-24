require "test_helper"

class StudentMergeServiceTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @grade = grades(:grade_7)
    @actor = users(:one)
  end

  test "candidates_for returns active same campus grade name students excluding target and merged sources" do
    target = create_student(name: "候选测试")
    candidate = create_student(name: "候选测试")
    merged = create_student(name: "候选测试")
    StudentMerge.create!(campuse: @campuse, source_student: merged, target_student: target, actor: @actor)
    create_student(name: "候选测试", grade: grades(:grade_8))
    deleted = create_student(name: "候选测试")
    deleted.soft_delete!
    other_campuse = Campuse.create!(name: "候选第二校区", school: @campuse.school)
    Student.create!(name: "候选测试", campuse: other_campuse)

    result = StudentMergeService.candidates_for(target, scope: Student.where(campuse_id: @campuse.id))

    assert_equal [ candidate ], result.to_a
    assert_empty StudentMergeService.candidates_for(deleted, scope: Student.where(campuse_id: @campuse.id))
  end

  test "preview rejects ineligible pairs" do
    source, target = create_pair(name: "资格测试")
    other_grade = create_student(name: "资格测试", grade: grades(:grade_8))
    other_name = create_student(name: "另一个名字")

    assert_includes preview_for(source, source).invalid_reasons, "不能合并同一位学员"
    assert_includes preview_for(other_grade, target).invalid_reasons, "只能合并同校区同年级同名的学员"
    assert_includes preview_for(other_name, target).invalid_reasons, "只能合并同校区同年级同名的学员"

    other_campuse = Campuse.create!(name: "资格第二校区", school: @campuse.school)
    cross_campus = Student.create!(name: "资格测试", campuse: other_campuse, grade: @grade)
    assert_includes preview_for(cross_campus, target).invalid_reasons, "不能跨校区合并学员"

    source.soft_delete!
    assert_includes preview_for(source, target).invalid_reasons, "被合并学员已删除，不能合并"
    source.update_column(:deleted_at, nil)
    target.soft_delete!
    assert_includes preview_for(source, target).invalid_reasons, "保留学员已删除，不能合并"
  end

  test "preview rejects students already merged" do
    source, target = create_pair(name: "已合并测试")
    other = create_student(name: "已合并测试")
    StudentMerge.create!(campuse: @campuse, source_student: source, target_student: other, actor: @actor)

    assert_includes preview_for(source, target).invalid_reasons, "该学员已合并至其他学员，不能再次合并"

    target_merged_source = create_student(name: "已合并测试")
    StudentMerge.create!(
      campuse: @campuse, source_student: target_merged_source, target_student: create_student(name: "已合并测试"),
      actor: @actor
    )
    assert_includes preview_for(create_student(name: "已合并测试"), target_merged_source).invalid_reasons,
      "保留学员已合并，不能作为保留方"
  end

  test "preview plans field filling and keeps existing target values" do
    day_school = day_schools(:one)
    source, target = create_pair(
      name: "字段测试",
      target_attrs: { phone: "111" },
      source_attrs: {
        phone: "222", birthday: Date.new(2010, 5, 1), gender: "female", layer: "提高",
        in_semester: semesters(:semester_current), day_school: day_school,
        day_school_class_name: "三中 1 班", address: "幸福路", remark: "备注", created_by: @actor
      }
    )

    preview = preview_for(source, target)

    assert preview.valid?
    assert preview.mergeable?
    labels = preview.fields_to_fill.map { |field| field[:label] }
    assert_includes labels, "生日"
    assert_includes labels, "性别"
    assert_includes labels, "日校"
    assert_includes labels, "日校班级"
    assert_includes labels, "分层"
    assert_includes labels, "入学学期"
    assert_includes labels, "住址"
    assert_includes labels, "备注"
    assert_includes labels, "录入人"
    assert_not_includes labels, "电话"
    phone_diff = preview.field_differences.find { |difference| difference[:field] == :phone }
    assert_equal "111", phone_diff[:target]
    assert_equal "222", phone_diff[:source]

    target_name_seq = target.name_seq
    source_name_seq = source.name_seq
    result = StudentMergeService.merge!(source: source, target: target, actor: @actor)

    assert_equal :ok, result.status
    assert_equal "合并成功", result.message
    target.reload
    assert_equal "111", target.phone
    assert_equal Date.new(2010, 5, 1), target.birthday
    assert_equal "female", target.gender
    assert_equal "提高", target.layer
    assert_equal semesters(:semester_current), target.in_semester
    assert_equal day_school, target.day_school
    assert_equal "三中 1 班", target.day_school_class_name
    assert_equal "幸福路", target.address
    assert_equal "备注", target.remark
    assert_equal @actor, target.created_by
    assert_equal target_name_seq, target.name_seq
    source.reload
    assert source.deleted?
    assert_equal source_name_seq, source.name_seq
    assert_equal "字段测试", source.name
    assert_equal @actor, result.merge_record.actor
    assert_includes result.merge_record.details["filled_fields"], "生日"
    assert result.merge_record.details["moves"].any? { |move| move["label"] == "班级报名" }
  end

  test "day school class is only copied when schools match" do
    day_school = day_schools(:one)
    source, target = create_pair(
      name: "日校同校测试",
      target_attrs: { day_school: day_school },
      source_attrs: { day_school: day_school, day_school_class_name: "1 班" }
    )
    preview = preview_for(source, target)
    assert_includes preview.fields_to_fill.map { |field| field[:label] }, "日校班级"
    assert StudentMergeService.merge!(source: source, target: target, actor: @actor).ok?
    assert_equal "1 班", target.reload.day_school_class_name

    source, target = create_pair(
      name: "日校差异测试",
      target_attrs: { day_school: day_school, day_school_class_name: "1 班" },
      source_attrs: { day_school: day_school, day_school_class_name: "2 班" }
    )
    preview = preview_for(source, target)
    difference = preview.field_differences.find { |field| field[:field] == :day_school_class_name }
    assert_equal "1 班", difference[:target]
    assert_equal "2 班", difference[:source]
    assert_not_includes preview.fields_to_fill.map { |field| field[:label] }, "日校班级"
    assert StudentMergeService.merge!(source: source, target: target, actor: @actor).ok?
    assert_equal "1 班", target.reload.day_school_class_name
  end

  test "day school class is not copied across different schools" do
    first_school = day_schools(:one)
    other_school = DaySchool.create!(campuse: @campuse, name: "日校测试二中")
    source, target = create_pair(
      name: "日校异校测试",
      target_attrs: { day_school: first_school },
      source_attrs: { day_school: other_school, day_school_class_name: "2 班" }
    )

    preview = preview_for(source, target)

    assert preview.field_differences.any? { |field| field[:field] == :day_school_id }
    assert_not_includes preview.fields_to_fill.map { |field| field[:label] }, "日校班级"
    assert StudentMergeService.merge!(source: source, target: target, actor: @actor).ok?
    target.reload
    assert_equal first_school, target.day_school
    assert_nil target.day_school_class_name
  end

  test "merge migrates all related records and guardians without deduplication" do
    source, target = create_pair(name: "关联迁移测试")
    source_guardian = Guardian.create!(student: source, name: "妈妈", phone: "13900000001", relationship: "母亲")
    target_guardian = Guardian.create!(student: target, name: "爸爸", phone: "13900000002", relationship: "父亲")

    klass = semester_klasses(:sk_math_2)
    source_course = klass.courses.find_by!(seq: 1)
    klass_student = KlassStudent.create!(semester_klass: klass, student: source, status: "in")
    attendance = Attendance.create!(course: source_course, klass_student: klass_student, status: "normal")

    exam_record = ExamRecord.create!(exam: exams(:exam_current), student: source, grade: grades(:grade_7))
    exam_score = ExamScore.create!(exam_record: exam_record, subject: subjects(:math), score: 90, full_score: 100)
    note = CommunicationNote.create!(
      student: source, campuse: @campuse, semester: semesters(:semester_current),
      guardian: source_guardian, exam_record: exam_record, happened_at: 1.day.ago,
      channel: "phone", student_issue: "学生情况", parent_feedback: "", school_plan: ""
    )

    host_klass = semester_klasses(:sk_math_3)
    host_course = host_klass.courses.find_by!(seq: 1)
    makeup = MakeupAttendance.new(
      student_id: source.id, semester_klass_id: host_klass.id, course_id: host_course.id,
      source_semester_klass_id: klass.id, source_course_id: source_course.id
    )
    makeup.save!(validate: false)

    reservation = Reservation.create!(
      student: source, semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_7), genre: "TG"
    )
    intention = StudentIntention.create!(
      student: source, campuse: @campuse, source_semester: semesters(:semester_current),
      target_semester: semesters(:semester_next), subject: subjects(:math), intention: "continue"
    )
    exclusion = StudentExclusion.create!(
      campuse: @campuse, semester: semesters(:semester_previous), student: source,
      status: "pending", reason: "特殊情况", requested_by: @actor
    )
    referrer = create_student(name: "推荐人甲", grade: grades(:grade_8))
    referred = create_student(name: "被推荐人甲", grade: grades(:grade_8))
    received = StudentReferral.create!(referrer: referrer, referred: source)
    given = StudentReferral.create!(referrer: source, referred: referred)

    preview = preview_for(source, target)
    assert preview.mergeable?, preview.conflicts.inspect
    assert_equal 2, preview.referral_actions.size

    result = StudentMergeService.merge!(source: source, target: target, actor: @actor)

    assert_equal :ok, result.status
    assert_equal 2, target.reload.guardians.count
    assert_equal target.id, source_guardian.reload.student_id
    assert_equal target.id, target_guardian.reload.student_id

    assert_equal target.id, klass_student.reload.student_id
    assert_equal klass_student.id, attendance.reload.klass_student_id
    assert_equal 1, Attendance.joins(:klass_student).where(klass_students: { student_id: target.id }).count

    assert_equal target.id, note.reload.student_id
    assert_equal source_guardian.id, note.guardian_id
    assert_equal exam_record.id, note.exam_record_id
    assert_equal target.id, exam_record.reload.student_id
    assert_equal exam_record.id, exam_score.reload.exam_record_id

    makeup.reload
    assert_equal target.id, makeup.student_id
    assert_equal klass.id, makeup.source_semester_klass_id
    assert_equal source_course.id, makeup.source_course_id
    assert_equal host_course.id, makeup.course_id

    assert_equal target.id, reservation.reload.student_id
    assert_equal target.id, intention.reload.student_id
    assert_equal target.id, exclusion.reload.student_id
    assert_equal target.id, received.reload.referred_id
    assert_equal target.id, given.reload.referrer_id
    assert_not StudentReferral.exists?(referred_id: source.id)
    assert_equal target.id, referred.reload.received_referral.referrer_id

    source.reload
    assert source.deleted?
    assert_equal result.merge_record, source.merge_as_source
    assert_equal [ result.merge_record ], target.reload.merges_as_target.to_a
    assert_equal target, StudentMerge.final_target_for(source)
    destinations = StudentMerge.destinations_for([ source.id, target.id ])
    assert_equal target.id, destinations[source.id].id
    assert_equal @actor.id, result.merge_record.actor_id
  end

  test "conflict in klass students including archived records blocks merge" do
    source, target = create_pair(name: "班级冲突测试")
    KlassStudent.create!(semester_klass: semester_klasses(:sk_math_2), student: source, status: "in")
    archived = KlassStudent.create!(semester_klass: semester_klasses(:sk_math_2), student: target, status: "out")
    archived.archive!

    conflict = blocked_conflict(source, target, :klass_students)

    assert conflict[:items].any? { |item| item.include?(semester_klasses(:sk_math_2).name) }
  end

  test "conflict in exam records blocks merge" do
    source, target = create_pair(name: "成绩冲突测试")
    ExamRecord.create!(exam: exams(:exam_current), student: source)
    ExamRecord.create!(exam: exams(:exam_current), student: target)

    conflict = blocked_conflict(source, target, :exam_records)

    assert conflict[:items].first.include?("期中考试")
  end

  test "conflict in makeup attendances blocks merge" do
    source, target = create_pair(name: "补课冲突测试")
    host_klass = semester_klasses(:sk_math_3)
    host_course = host_klass.courses.find_by!(seq: 1)
    create_makeup(student: source, semester_klass: host_klass, course: host_course)
    create_makeup(student: target, semester_klass: host_klass, course: host_course)

    conflict = blocked_conflict(source, target, :makeup_attendances)

    assert_includes conflict[:items].first, "同一课次均有补课登记"
  end

  test "makeup attendance into the other student's active class blocks merge" do
    source, target = create_pair(name: "补课在班冲突测试")
    host_klass = semester_klasses(:sk_math_3)
    host_course = host_klass.courses.find_by!(seq: 1)
    create_makeup(student: source, semester_klass: host_klass, course: host_course)
    KlassStudent.create!(semester_klass: host_klass, student: target, status: "in")

    conflict = blocked_conflict(source, target, :makeup_attendances)

    assert conflict[:items].any? { |item| item.include?("被合并学员的补课班级已是保留学员在班班级") }

    source2, target2 = create_pair(name: "补课在班冲突测试二")
    source_klass = semester_klasses(:sk_math_2)
    source_course = source_klass.courses.find_by!(seq: 1)
    create_makeup(student: target2, semester_klass: source_klass, course: source_course)
    KlassStudent.create!(semester_klass: source_klass, student: source2, status: "in")

    conflict = blocked_conflict(source2, target2, :makeup_attendances)
    assert conflict[:items].any? { |item| item.include?("保留学员的补课班级是被合并学员在班班级") }
  end

  test "conflict in reservations, intentions and active exclusions blocks merge" do
    source, target = create_pair(name: "预留冲突测试")
    Reservation.create!(
      student: source, semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_7), genre: "TG"
    )
    Reservation.create!(
      student: target, semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_7), genre: "TG"
    )

    conflict = blocked_conflict(source, target, :reservations)
    assert conflict[:items].first.include?("数学")

    source.update_column(:deleted_at, nil)
    Reservation.where(student_id: [ source.id, target.id ]).delete_all
    StudentIntention.create!(
      student: source, campuse: @campuse, source_semester: semesters(:semester_current),
      target_semester: semesters(:semester_next), subject: subjects(:math), intention: "continue"
    )
    StudentIntention.create!(
      student: target, campuse: @campuse, source_semester: semesters(:semester_current),
      target_semester: semesters(:semester_next), subject: subjects(:math), intention: "continue"
    )

    conflict = blocked_conflict(source, target, :student_intentions)
    assert conflict[:items].first.include?("数学")

    StudentIntention.where(student_id: [ source.id, target.id ]).delete_all
    StudentExclusion.create!(
      campuse: @campuse, semester: semesters(:semester_current), student: source,
      status: "pending", reason: "原因", requested_by: @actor
    )
    StudentExclusion.create!(
      campuse: @campuse, semester: semesters(:semester_current), student: target,
      status: "approved", reason: "原因", requested_by: @actor,
      reviewed_by: @actor, reviewed_at: Time.current
    )

    conflict = blocked_conflict(source, target, :student_exclusions)
    assert conflict[:items].first.include?(semesters(:semester_current).name)
  end

  test "rejected and revoked exclusions do not block merge" do
    source, target = create_pair(name: "排除不冲突测试")
    StudentExclusion.create!(
      campuse: @campuse, semester: semesters(:semester_current), student: source,
      status: "rejected", reason: "原因", requested_by: @actor,
      reviewed_by: @actor, reviewed_at: Time.current, review_note: "驳回"
    )
    StudentExclusion.create!(
      campuse: @campuse, semester: semesters(:semester_current), student: target,
      status: "revoked", reason: "原因", requested_by: @actor,
      revoked_by: @actor, revoked_at: Time.current
    )

    preview = preview_for(source, target)
    assert preview.mergeable?, preview.conflicts.inspect
    assert StudentMergeService.merge!(source: source, target: target, actor: @actor).ok?
    assert_equal 2, StudentExclusion.where(student_id: target.id).count
  end

  test "referral conflicts block merge" do
    source, target = create_pair(name: "推荐冲突测试")
    referrer_one = create_student(name: "推荐人乙", grade: grades(:grade_8))
    referrer_two = create_student(name: "推荐人丙", grade: grades(:grade_8))
    StudentReferral.create!(referrer: referrer_one, referred: source)
    StudentReferral.create!(referrer: referrer_two, referred: target)
    conflict = blocked_conflict(source, target, :student_referrals)
    assert conflict[:items].any? { |item| item.include?("双方均已有推荐人") }

    StudentReferral.where(referred_id: [ source.id, target.id ]).delete_all
    StudentReferral.create!(referrer: target, referred: source)
    conflict = blocked_conflict(source, target, :student_referrals)
    assert conflict[:items].any? { |item| item.include?("被合并学员由保留学员推荐") }

    StudentReferral.where(referred_id: [ source.id, target.id ]).delete_all
    StudentReferral.create!(referrer: source, referred: target)
    conflict = blocked_conflict(source, target, :student_referrals)
    assert conflict[:items].any? { |item| item.include?("保留学员由被合并学员推荐") }
  end

  test "merge rechecks conflicts at submit time and blocks" do
    source, target = create_pair(name: "提交时冲突测试")
    preview = preview_for(source, target)
    assert preview.mergeable?

    ExamRecord.create!(exam: exams(:exam_current), student: source)
    ExamRecord.create!(exam: exams(:exam_current), student: target)

    result = StudentMergeService.merge!(source: source, target: target, actor: @actor)

    assert_equal :blocked, result.status
    assert_not result.ok?
    assert result.preview.conflicts.any? { |conflict| conflict[:key] == :exam_records }
    assert_nil source.reload.deleted_at
    assert_not StudentMerge.exists?(source_student_id: source.id)
  end

  test "chained merges resolve final destination" do
    first, middle = create_pair(name: "链式合并测试")
    last = create_student(name: "链式合并测试")

    assert StudentMergeService.merge!(source: first, target: middle, actor: @actor).ok?
    assert_equal [ last ], StudentMergeService.candidates_for(middle, scope: Student.where(campuse_id: @campuse.id)).to_a
    assert StudentMergeService.merge!(source: middle, target: last, actor: @actor).ok?

    assert_equal last, StudentMerge.final_target_for(first)
    assert_equal last, StudentMerge.final_target_for(middle)
    destinations = StudentMerge.destinations_for([ first.id, middle.id, last.id ])
    assert_equal({ first.id => last, middle.id => last }, destinations)
  end

  test "merging the same source again is rejected" do
    source, target = create_pair(name: "重复合并测试")
    other = create_student(name: "重复合并测试")
    assert StudentMergeService.merge!(source: source, target: target, actor: @actor).ok?

    result = StudentMergeService.merge!(source: source.reload, target: other, actor: @actor)

    assert_equal :invalid, result.status
    assert_includes result.message, "已删除"
    assert_equal 1, StudentMerge.where(source_student_id: source.id).count
  end

  private
    def create_student(name: "重名测试", grade: @grade, campuse: @campuse, **attrs)
      Student.create!(name: name, campuse: campuse, grade: grade, **attrs)
    end

    def create_pair(name:, target_attrs: {}, source_attrs: {})
      target = create_student(name: name, **target_attrs)
      source = create_student(name: name, **source_attrs)
      [ source, target ]
    end

    def preview_for(source, target)
      StudentMergeService.preview(source: source, target: target)
    end

    def create_makeup(student:, semester_klass:, course:)
      record = MakeupAttendance.new(
        student_id: student.id, semester_klass_id: semester_klass.id, course_id: course.id,
        source_semester_klass_id: semester_klass.id
      )
      record.save!(validate: false)
      record
    end

    def blocked_conflict(source, target, key)
      preview = preview_for(source, target)
      assert preview.valid?, preview.invalid_reasons.inspect
      conflict = preview.conflicts.find { |item| item[:key] == key }
      assert conflict, "expected #{key} conflict, got #{preview.conflicts.inspect}"
      assert_not preview.mergeable?

      result = StudentMergeService.merge!(source: source, target: target, actor: @actor)
      assert_equal :blocked, result.status
      assert_nil source.reload.deleted_at
      assert_not StudentMerge.exists?(source_student_id: source.id)
      conflict
    end
end
