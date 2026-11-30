require "test_helper"

class StatementReportModelTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    # 这些用例只校验结构一致性，默认把门槛设为 0，避免出勤数据干扰
    @campuse.update!(reserve_min_attendances: 0)
  end

  test "row counts and rates are internally consistent" do
    report = StatementReport.new(SemesterKlass.where(campuse_id: @campuse.id), campuse: @campuse)

    report.rows.each do |row|
      sk = row.semester_klass

      assert_equal sk.current_active_students.count, row.active_count
      assert_equal sk.reserve_students.size, row.reserve_count
      assert_equal row.reserve_count + row.unreserved_count, row.active_count
      assert_equal row.unreserved_students.size, row.unreserved_count

      if row.active_count.positive?
        assert_equal (row.reserve_count.to_f / row.active_count).round(4), row.reserve_rate
      end
    end
  end

  test "computes every row with a fixed number of queries" do
    queries = 0
    test_thread = Thread.current
    # 测试可能并行执行，只统计当前线程发出的查询，避免其他用例的 SQL 混进来
    callback = ->(_name, _start, _finish, _id, payload) {
      if Thread.current == test_thread && !payload[:name].in?([ "SCHEMA", "TRANSACTION" ])
        queries += 1
      end
    }

    rows = ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      StatementReport.new(SemesterKlass.where(campuse_id: @campuse.id), campuse: @campuse).rows
    end

    assert_equal SemesterKlass.where(campuse_id: @campuse.id).count, rows.size
    # 11 次为固定查询（学期、班级、报名、学员、出勤、预留表、排除名单等），新增固定查询时同步调整
    assert_operator queries, :<=, 12, "报表应只做固定次数的查询，实际发出 #{queries} 次"
  end

  test "reserve requires the attendance threshold in the next semester same-subject class" do
    @campuse.update!(reserve_min_attendances: 2)
    current = semester_klasses(:sk_math_2)
    next_class = SemesterKlass.create!(
      campuse: @campuse, subject: subjects(:math), teacher: teachers(:math_teacher_1),
      semester: semesters(:semester_next), grade: grades(:grade_7), genre: "TG", seq: 9, times: 3
    )
    attendee = students(:student_7_1)
    short = students(:student_7_2)
    [ attendee, short ].each { |student| student.join_klass(current) }
    [ attendee, short ].each { |student| student.join_klass(next_class) }

    next_class.courses.order(:seq).limit(2).each(&:start!)
    # 第二位学员只保留 1 次出勤，达不到 2 次门槛
    short_ks = next_class.klass_students.find_by!(student_id: short.id)
    next_class.courses.find_by!(seq: 2).attendances.find_by!(klass_student_id: short_ks.id).destroy!

    row = StatementReport.new(SemesterKlass.where(id: current.id), campuse: @campuse).rows.first

    assert_equal 2, row.active_count
    assert_equal 1, row.reserve_count
    assert_equal [ attendee.identity_label ], row.reserve_students.map(&:name)
    assert_includes row.unreserved_students.map(&:detail).join(" "), "已上 1 次，未达 2 次"
  end

  test "quitting the next semester class does not count as reserved" do
    current = semester_klasses(:sk_math_2)
    next_class = SemesterKlass.create!(
      campuse: @campuse, subject: subjects(:math), teacher: teachers(:math_teacher_1),
      semester: semesters(:semester_next), grade: grades(:grade_7), genre: "TG", seq: 9, times: 2
    )
    quitter = students(:student_7_6)
    stayer = students(:student_7_1)
    [ quitter, stayer ].each { |student| student.join_klass(current) }
    [ quitter, stayer ].each { |student| student.join_klass(next_class) }

    next_class.courses.order(:seq).each(&:start!)
    quitter_ks = next_class.klass_students.find_by!(student_id: quitter.id)
    next_class.courses.last.attendances.find_by!(klass_student_id: quitter_ks.id).mark_quit!
    assert quitter_ks.reload.out?

    row = StatementReport.new(SemesterKlass.where(id: current.id), campuse: @campuse).rows.first

    assert_equal 2, row.active_count
    assert_equal 1, row.reserve_count
    assert_equal [ stayer.identity_label ], row.reserve_students.map(&:name)
  end

  test "unreserved detail tells a quit next-semester enrollment apart from never enrolling" do
    @campuse.update!(reserve_min_attendances: 2)
    current = semester_klasses(:sk_math_2)
    next_class = SemesterKlass.create!(
      campuse: @campuse, subject: subjects(:math), teacher: teachers(:math_teacher_1),
      semester: semesters(:semester_next), grade: grades(:grade_7), genre: "TG", seq: 9, times: 2
    )
    student = students(:student_7_6)
    student.join_klass(current)
    student.join_klass(next_class)
    next_class.courses.order(:seq).each(&:start!)
    ks = next_class.klass_students.find_by!(student_id: student.id)
    next_class.courses.first.attendances.find_by!(klass_student_id: ks.id).mark_quit!
    assert ks.reload.out?

    row = StatementReport.new(SemesterKlass.where(id: current.id), campuse: @campuse).rows.first

    assert_not_includes row.reserve_students.map(&:name), student.identity_label
    assert_includes row.unreserved_students.map(&:detail).join(" "), "下学期同科目班已退课 / 转出"
  end

  test "unreserved detail tells a pending reservation apart from not enrolled" do
    current = semester_klasses(:sk_math_2)
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next), subject: subjects(:math),
      grade: grades(:grade_8), teacher: teachers(:math_teacher_1), genre: "JY", source_semester_klass: current
    )

    row = StatementReport.new(SemesterKlass.where(id: current.id), campuse: @campuse).rows.first

    assert_not_includes row.reserve_students.map(&:name), students(:student_7_1).identity_label
    unreserved = row.unreserved_students.to_h { |entry| [ entry.name, entry.detail ] }
    assert_equal "已登记预留，待分班", unreserved[students(:student_7_1).identity_label]
  end

  test "summary aggregates counts and average rates" do
    report = StatementReport.new(SemesterKlass.where(campuse_id: @campuse.id), campuse: @campuse)
    summary = report.summary

    assert_equal report.rows.size, summary[:class_count]
    assert_equal report.rows.sum(&:active_count), summary[:active_count]
    assert_kind_of Float, summary[:reserve_rate]
  end

  test "approved student exclusions are removed from counts and rosters" do
    @campuse.update!(reserve_min_attendances: 0)
    current = semester_klasses(:sk_math_2)
    next_class = SemesterKlass.create!(
      campuse: @campuse, subject: subjects(:math), teacher: teachers(:math_teacher_1),
      semester: semesters(:semester_next), grade: grades(:grade_7), genre: "TG", seq: 40, times: 1
    )
    excluded = students(:student_7_1)
    kept = students(:student_7_2)
    kept.join_klass(current)
    [ excluded, kept ].each { |student| student.join_klass(next_class) }

    StudentExclusion.create!(
      campuse: @campuse, semester: semesters(:semester_current), student: excluded,
      status: "approved", reason: "特殊学员",
      requested_by: users(:one), reviewed_by: users(:one), reviewed_at: Time.current
    )

    row = StatementReport.new(SemesterKlass.where(id: current.id), campuse: @campuse).rows.first

    assert_equal 1, row.active_count
    assert_equal 1, row.reserve_count
    assert_equal 0, row.unreserved_count
    assert_equal [ kept.identity_label ], row.active_students.map(&:name)
    assert_equal [ kept.identity_label ], row.reserve_students.map(&:name)
  end

  test "approved exclusions only affect their own semester" do
    student = students(:student_7_1)
    StudentExclusion.create!(
      campuse: @campuse, semester: semesters(:semester_previous), student: student,
      status: "approved", reason: "特殊学员",
      requested_by: users(:one), reviewed_by: users(:one), reviewed_at: Time.current
    )

    current_row = StatementReport.new(
      SemesterKlass.where(id: semester_klasses(:sk_math_2).id), campuse: @campuse
    ).rows.first
    previous_row = StatementReport.new(
      SemesterKlass.where(id: semester_klasses(:sk_math_1).id), campuse: @campuse
    ).rows.first

    assert_includes current_row.active_students.map(&:name), student.identity_label
    assert_not_includes previous_row.active_students.map(&:name), student.identity_label
  end

  test "grade_director_id scopes next semester classes" do
    @campuse.update!(reserve_min_attendances: 0)
    owner = User.create!(name: "报表主任", password: "password")
    other = User.create!(name: "其他主任", password: "password")
    current = semester_klasses(:sk_math_2)
    current.update!(grade_director: owner)
    next_class = SemesterKlass.create!(
      campuse: @campuse, subject: subjects(:math), teacher: teachers(:math_teacher_1),
      semester: semesters(:semester_next), grade: grades(:grade_7), genre: "TG",
      seq: 30, times: 1, grade_director: other
    )
    students(:student_7_1).join_klass(next_class)

    unscoped = StatementReport.new(SemesterKlass.where(id: current.id), campuse: @campuse).rows.first
    scoped = StatementReport.new(
      SemesterKlass.where(id: current.id), campuse: @campuse, grade_director_id: owner.id
    ).rows.first

    assert_equal 1, unscoped.active_count
    assert_equal 1, unscoped.reserve_count
    assert_equal 1, scoped.active_count
    assert_equal 0, scoped.reserve_count
  end
end
