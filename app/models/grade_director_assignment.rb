# 学员「管理人」归属（动态计算，不落库）：
#   1. 当前学期有在班（status=in、未归档）报名时，只在在班班里取班型最高的一条，
#      退掉一个高级班型后自然后退到剩余的最高班型；
#   2. 当前学期全部退课 / 转出（没有在班报名）时，取该学期历史班里班型最高的一条，
#      即退课前的管理人；
#   3. 当前学期没有任何报名记录时，回退到最近一个有报名记录的往期学期，规则相同。
# 再按班级的「年级 + 班型」匹配管理员或年级主任的授权；匹配不到即视为未分配。
class GradeDirectorAssignment
  # 返回 { student_id => User }，没有对应管理人的学员不出现在结果里
  def self.for_students(student_ids, campuse:, semester:)
    ids = Array(student_ids).compact.uniq
    return {} if ids.empty? || campuse.blank? || semester.blank?

    rows = enrollment_rows(ids, campuse:, semesters: [ semester.id ])

    # 当前学期完全没有报名记录的学员，再往前找最近一个有记录的学期。
    missing_ids = ids - rows.map(&:first)
    if missing_ids.any?
      previous_semesters = campuse.semesters.where("seq < ?", semester.seq).select(:id)
      rows += enrollment_rows(missing_ids, campuse:, semesters: previous_semesters)
    end
    return {} if rows.empty?

    # 同一学员按「学期 seq 倒序 → 在班优先 → 班型等级倒序 → 班级年级等于学员年级优先 → 班级 id」
    # 稳定排序，第一条即归属班级（跨学期回退自然落到最近一个有记录的学期）。
    # 同一最高班型可能在多个年级的班级出现（例如升级后旧班仍在读），优先当前年级的管理人。
    top = {}
    rows.sort_by do |student_id, student_grade_id, seq, grade_id, genre, in_class, semester_klass_id|
      [
        student_id,
        -seq,
        -in_class,
        -(SemesterKlass::GENRE_RANK[genre] || -1),
        grade_id == student_grade_id ? 0 : 1,
        semester_klass_id
      ]
    end.each do |student_id, _student_grade_id, _seq, grade_id, genre, _in_class, _semester_klass_id|
      top[student_id] ||= [ grade_id, genre ]
    end

    lookup = {}
    UserCampuse.student_managers.where(campuse_id: campuse.id)
      .joins(:user).where(users: { archived_at: nil })
      .includes(:user).each do |user_campuse|
        Array(user_campuse.grade_ids).map(&:to_i).each do |grade_id|
          Array(user_campuse.genre_ids).each do |genre|
            lookup[[ grade_id, genre ]] ||= user_campuse.user
          end
        end
      end

    top.to_h do |student_id, (grade_id, genre)|
      [ student_id, lookup[[ grade_id.to_i, genre ]] ]
    end.compact
  end

  # 只取未归档报名的原始行，in_class 用于「在班优先」：1 = in，0 = 退课 / 转出。
  def self.enrollment_rows(student_ids, campuse:, semesters:)
    in_status = KlassStudent.statuses.fetch("in")

    KlassStudent.active
      .joins(:student, semester_klass: :semester)
      .where(student_id: student_ids)
      .where(semester_klasses: { campuse_id: campuse.id, semester_id: semesters })
      .pluck(
        "klass_students.student_id",
        "students.grade_id",
        "semesters.seq",
        "semester_klasses.grade_id",
        "semester_klasses.genre",
        Arel.sql("klass_students.status = #{in_status}"),
        "semester_klasses.id"
      )
  end
  private_class_method :enrollment_rows
end
