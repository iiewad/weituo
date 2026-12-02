# 学员「管理人」归属（动态计算，不落库）：
#   1. 当前学期有在班（status=in、未归档）报名时，只在在班班里取班型最高的一条，
#      退掉一个高级班型后自然后退到剩余的最高班型；
#   2. 当前学期全部退课 / 转出（没有在班报名）时，取该学期历史班里班型最高的一条，
#      即退课前的管理人；
#   3. 当前学期没有任何报名记录时，回退到最近一个有报名记录的往期学期，规则相同；
#   4. 任何学期都没有报名记录（新录入、尚未入班）时，归属到录入人（students.created_by_id），
#      前提是录入人仍是本校区该年级的管理人（年级主任 / 管理员）。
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

    assignments = {}
    if top.any?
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

      assignments = top.to_h do |student_id, (grade_id, genre)|
        [ student_id, lookup[[ grade_id.to_i, genre ]] ]
      end.compact
    end

    # 从未入班的学员没有班级可归属，管理归属记在录入人名下；
    # 有班级但最高班型没有对应管理人时仍视为未分配，不拿录入人顶替。
    never_enrolled_ids = ids - rows.map(&:first)
    assignments.merge!(creator_assignments(never_enrolled_ids, campuse:)) if never_enrolled_ids.any?

    assignments
  end

  # 录入人只在仍持有本校区该年级的管理授权时才接手，避免管理员录入的学员
  # 从「未分配管理人」里消失、却又选不到具体管理人。
  def self.creator_assignments(student_ids, campuse:)
    rows = Student.where(id: student_ids, campuse_id: campuse.id)
      .where.not(created_by_id: nil)
      .pluck(:id, :grade_id, :created_by_id)
    return {} if rows.empty?

    grants = UserCampuse.student_managers
      .where(campuse_id: campuse.id, user_id: rows.map(&:last).uniq)
      .joins(:user).where(users: { archived_at: nil })
      .includes(:user)
      .index_by(&:user_id)

    rows.each_with_object({}) do |(student_id, grade_id, creator_id), memo|
      grant = grants[creator_id]
      next if grant.nil? || grade_id.blank?
      next unless Array(grant.grade_ids).map(&:to_i).include?(grade_id.to_i)

      memo[student_id] = grant.user
    end
  end
  private_class_method :creator_assignments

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
        KlassStudent.arel_table[:status].eq(in_status),
        "semester_klasses.id"
      )
  end
  private_class_method :enrollment_rows
end
