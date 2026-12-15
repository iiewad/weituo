require "test_helper"

class ReserveRateRuleTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @semester = semesters(:semester_current)
    @math = subjects(:math)
    @eng = subjects(:eng)
    @teacher = teachers(:math_teacher_1)
  end

  def create_rule(grade: nil, subject: nil, genre: nil, threshold: 60, campuse: @campuse, semester: @semester)
    ReserveRateRule.create!(campuse: campuse, semester: semester, grade: grade, subject: subject,
      genre: genre, threshold: threshold)
  end

  def new_rule(**attrs)
    ReserveRateRule.new(campuse: @campuse, semester: @semester, **attrs)
  end

  def create_klass(grade: grades(:grade_7), subject: @math, genre: "TG", seq:, semester: @semester)
    teacher = subject == @eng ? teachers(:eng_teacher_1) : @teacher
    SemesterKlass.create!(campuse: @campuse, semester: semester, grade: grade, subject: subject,
      teacher: teacher, genre: genre, phase: 1, seq: seq, times: 2)
  end

  test "threshold and genre validations" do
    assert create_rule(threshold: 0).persisted?
    assert create_rule(threshold: 100, genre: "JY").persisted?

    refute_predicate new_rule(threshold: 101), :valid?
    refute_predicate new_rule(threshold: -1), :valid?
    refute_predicate new_rule(threshold: nil), :valid?
    refute_predicate new_rule(threshold: 60, genre: "XX"), :valid?
  end

  test "same dimension combination is unique including nil dimensions" do
    create_rule(grade: grades(:grade_7), subject: @math, genre: "TG", threshold: 60)
    duplicate = new_rule(grade: grades(:grade_7), subject: @math, genre: "TG", threshold: 70)
    refute duplicate.valid?
    assert duplicate.errors[:grade_id].any?

    # 全通配组合同样只允许一条
    create_rule
    refute_predicate new_rule(threshold: 55), :valid?

    # 不同学期不冲突
    assert create_rule(semester: semesters(:semester_previous)).persisted?
  end

  test "dimensions must belong to the same campuse" do
    other_campuse = Campuse.create!(school: schools(:school_1), name: "阈值规则测试校区")
    foreign_grade = Grade.create!(campuse: other_campuse, level: 7, name: "七年级")
    rule = ReserveRateRule.new(campuse: @campuse, semester: @semester, grade: foreign_grade, threshold: 60)
    refute rule.valid?
    assert rule.errors[:grade_id].any?
  end

  test "threshold_map picks the most specific matching rule" do
    create_rule(threshold: 40)
    create_rule(grade: grades(:grade_7), threshold: 70)
    create_rule(grade: grades(:grade_7), subject: @math, threshold: 80)
    create_rule(grade: grades(:grade_7), subject: @math, genre: "TG", threshold: 90)

    full_hit = create_klass(seq: 91)
    genre_miss = create_klass(seq: 92, genre: "JY")
    subject_miss = create_klass(seq: 93, subject: @eng)
    grade_miss = create_klass(seq: 94, grade: grades(:grade_8))

    map = ReserveRateRule.threshold_map(
      campuse: @campuse, semester: @semester,
      klasses: [ full_hit, genre_miss, subject_miss, grade_miss ]
    )
    assert_equal 90, map[full_hit.id]
    assert_equal 80, map[genre_miss.id]
    assert_equal 70, map[subject_miss.id]
    assert_equal 40, map[grade_miss.id]
  end

  test "threshold_map omits classes without any match and stays empty without rules" do
    klass = create_klass(seq: 95, grade: grades(:grade_8))
    create_rule(grade: grades(:grade_7), threshold: 65)
    map = ReserveRateRule.threshold_map(campuse: @campuse, semester: @semester, klasses: [ klass ])
    refute map.key?(klass.id)

    no_rules = create_klass(seq: 96, semester: semesters(:semester_previous))
    assert_empty ReserveRateRule.threshold_map(campuse: @campuse, semester: no_rules.semester, klasses: [ no_rules ])
    assert_empty ReserveRateRule.threshold_map(campuse: @campuse, semester: nil, klasses: [ klass ])
    assert_empty ReserveRateRule.threshold_map(campuse: @campuse, semester: @semester, klasses: [])
  end
end
