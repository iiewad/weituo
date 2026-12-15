require "test_helper"

class SemesterScheduling::RateQueryTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @source_semester = semesters(:semester_current)
    @target_semester = semesters(:semester_next)
    @math = subjects(:math)
    @teacher = teachers(:math_teacher_1)
  end

  def create_klass(semester:, seq:, genre: "TG", phase: 1, grade: grades(:grade_7),
                   subject: @math, teacher: @teacher, source_semester_klass: nil)
    SemesterKlass.create!(
      campuse: @campuse, semester: semester, grade: grade, subject: subject, teacher: teacher,
      genre: genre, phase: phase, seq: seq, times: 2, source_semester_klass: source_semester_klass
    )
  end

  def enroll(klass, student, status: "in", archived_at: nil)
    KlassStudent.create!(
      semester_klass: klass, student: student, status: status, archived_at: archived_at
    )
  end

  def reserve(student, klass:, paid:, semester_klass: nil, source_semester_klass: nil)
    Reservation.create!(
      student: student, semester: @target_semester, subject: @math, grade: grades(:grade_8),
      genre: "TG", teacher: @teacher, paid: paid, semester_klass: semester_klass,
      source_semester: @source_semester, source_semester_klass: source_semester_klass || klass
    )
  end

  test "computes class-card parity, auxiliary counts and zero-active handling" do
    source_a = create_klass(semester: @source_semester, seq: 10)
    source_b = create_klass(semester: @source_semester, seq: 11)
    source_c = create_klass(semester: @source_semester, seq: 12)
    students = [ students(:student_7_1), students(:student_7_2), students(:student_7_3), students(:student_7_4) ]
    s1, s2, s3, s4 = students
    s5 = students(:student_7_5)
    s6 = students(:student_7_6)

    # A: three active + one archived + one out
    enroll(source_a, s1)
    enroll(source_a, s2)
    enroll(source_a, s3)
    enroll(source_a, s4, archived_at: Time.current)
    enroll(source_a, s6, status: "out")

    # A reservations: s1 linked pending+paid (counts), s2 linked generated unpaid (counts),
    # s3 target-semester math reservation from another source (counts by subject+student only)
    reserve(s1, klass: source_a, paid: true)
    reserve(s2, klass: source_a, paid: false, semester_klass: semester_klasses(:sk_math_n1))
    Reservation.create!(
      student: s3, semester: @target_semester, subject: @math, grade: grades(:grade_8),
      genre: "TG", teacher: @teacher, paid: false, source_semester: nil, source_semester_klass: nil
    )
    # out student reservation does not enter numerator (not active in source class)
    Reservation.create!(
      student: s6, semester: @target_semester, subject: @math, grade: grades(:grade_8),
      genre: "TG", teacher: @teacher, paid: true, source_semester: nil, source_semester_klass: nil
    )

    # B: two active, one math reservation => exactly 50%
    enroll(source_b, s4)
    enroll(source_b, s5)
    reserve(s4, klass: source_b, paid: true)

    # C: only an out enrollment => zero active
    enroll(source_c, students(:student_7_9), status: "out")

    copied = create_klass(
      semester: @target_semester, seq: 20, source_semester_klass: source_a
    )
    enroll(copied, students(:student_7_7))
    enroll(copied, students(:student_7_8))

    results = SemesterScheduling::RateQuery.new(
      campuse: @campuse, source_semester: @source_semester, target_semester: @target_semester,
      klasses: [ source_a, source_b, source_c, copied ], threshold: 50
    ).results

    a = results.fetch(source_a.id)
    assert_equal 3, a.active_count
    assert_equal 3, a.reserved_count
    assert_equal 1.0, a.rate
    assert_equal "100.0%", a.rate_text
    assert a.qualified
    refute a.zero_active?
    refute a.below_threshold?
    # auxiliary columns count reservations linked by source_semester_klass_id only
    assert_equal 1, a.pending_count
    assert_equal 1, a.generated_count
    assert_equal 1, a.paid_count
    assert_equal 2, a.target_reservation_count
    assert_equal copied.id, a.copied_klass_id
    assert_equal copied.name, a.copied_klass_name
    assert_equal 2, a.copied_active_count

    b = results.fetch(source_b.id)
    assert_equal 2, b.active_count
    assert_equal 1, b.reserved_count
    assert_equal "50.0%", b.rate_text
    assert b.qualified, "50% should meet threshold 50 (>= comparison)"
    refute b.below_threshold?
    assert_equal 1, b.pending_count
    assert_equal 1, b.paid_count
    assert_nil b.copied_klass_id

    c = results.fetch(source_c.id)
    assert_equal 0, c.active_count
    assert_equal 0, c.reserved_count
    assert_equal "0.0%", c.rate_text
    assert c.zero_active?
    refute c.qualified
    refute c.below_threshold?, "zero-active classes are excluded from unqualified filter"

    # threshold above raw fraction makes B unqualified even though rounded displays 50.0%
    strict = SemesterScheduling::RateQuery.new(
      campuse: @campuse, source_semester: @source_semester, target_semester: @target_semester,
      klasses: [ source_b ], threshold: 51
    ).fetch(source_b)
    refute strict.qualified
    assert strict.below_threshold?
  end

  test "matches class-card numbers for every source class" do
    source_a = create_klass(semester: @source_semester, seq: 10)
    source_b = create_klass(semester: @source_semester, seq: 11)
    s1, s2, s3 = students(:student_7_1), students(:student_7_2), students(:student_7_3)
    enroll(source_a, s1)
    enroll(source_a, s2)
    enroll(source_b, s2)
    enroll(source_b, s3)

    reserve(s1, klass: source_a, paid: true)
    reserve(s2, klass: source_b, paid: false)

    results = SemesterScheduling::RateQuery.new(
      campuse: @campuse, source_semester: @source_semester, target_semester: @target_semester,
      klasses: [ source_a, source_b ], threshold: 50
    ).results

    [ source_a, source_b ].each do |source|
      active_ids = KlassStudent.active.where(semester_klass_id: source.id, status: "in").pluck(:student_id)
      card_reserved = active_ids.count do |student_id|
        Reservation.exists?(semester_id: @target_semester.id, subject_id: source.subject_id, student_id: student_id)
      end
      result = results.fetch(source.id)
      assert_equal active_ids.size, result.active_count
      assert_equal card_reserved, result.reserved_count
    end
  end

  test "per-class thresholds map overrides the scalar fallback" do
    source_a = create_klass(semester: @source_semester, seq: 30)
    source_b = create_klass(semester: @source_semester, seq: 31)
    s1, s2, s3, s4 = students(:student_7_1), students(:student_7_2), students(:student_7_3), students(:student_7_4)
    enroll(source_a, s1)
    enroll(source_a, s2)
    enroll(source_b, s3)
    enroll(source_b, s4)
    reserve(s1, klass: source_a, paid: true) # A = 50%
    reserve(s3, klass: source_b, paid: true) # B = 50%

    base = SemesterScheduling::RateQuery.new(
      campuse: @campuse, source_semester: @source_semester, target_semester: @target_semester,
      klasses: [ source_a, source_b ], threshold: 60
    ).results
    refute base.fetch(source_a.id).qualified
    refute base.fetch(source_b.id).qualified

    results = SemesterScheduling::RateQuery.new(
      campuse: @campuse, source_semester: @source_semester, target_semester: @target_semester,
      klasses: [ source_a, source_b ], threshold: 60,
      thresholds: { source_a.id => 50 }
    ).results
    assert results.fetch(source_a.id).qualified, "命中 50% 规则后达标"
    refute results.fetch(source_b.id).qualified, "未命中仍按兜底 60%"
  end
end
