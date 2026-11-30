# 班级预留报表：按班级统计「统计学期在班」且「下一学期同科目班上课达到最少次数」的学员。
# 口径与统计报表一致：按人数去重，阈值取校区 reserve_min_attendances。
class StatementReport
  Entry = Struct.new(:student_id, :name, :detail, keyword_init: true)
  RosterEntry = Struct.new(:name, :tags, keyword_init: true)

  Row = Struct.new(
    :semester_klass, :active_count, :reserve_count, :unreserved_count,
    :active_students, :reserve_students, :unreserved_students, :active_ids, :reserve_ids,
    keyword_init: true
  ) do
    def reserve_rate
      rate(reserve_count)
    end

    def unreserved_rate
      rate(unreserved_count)
    end

    private
      def rate(count)
        active_count.zero? ? 0.0 : (count.to_f / active_count).round(4)
      end
  end

  def initialize(semester_klasses, campuse:, reserve_min_attendances: nil, grade_director_id: nil, apply_exclusions: true)
    @semester_klasses = semester_klasses.to_a
    @campuse = campuse
    @grade_director_id = grade_director_id
    @apply_exclusions = apply_exclusions
    @reserve_min_attendances = (reserve_min_attendances || campuse.reserve_min_attendances).to_i
    @semesters = campuse.semesters.to_a
    @semesters_by_id = @semesters.index_by(&:id)
    build_semester_index
  end

  def rows
    @rows ||= begin
      load_student_data
      @semester_klasses.map { |semester_klass| build_row(semester_klass) }
    end
  end

  def summary
    current_rows = rows
    active = current_rows.sum(&:active_count)
    reserve = current_rows.sum(&:reserve_count)
    {
      class_count: current_rows.size,
      active_count: active,
      reserve_count: reserve,
      reserve_rate: active.zero? ? 0.0 : (reserve.to_f / active).round(4)
    }
  end

  private
    def build_semester_index
      @next_semester_ids = {}

      @semesters.each do |semester|
        @next_semester_ids[semester.id] = @semesters.select { |other|
          other.seq > semester.seq
        }.min_by(&:seq)&.id
      end
    end

    # 一次取回本校区所有未移出的报名，避免逐班级查询学员。
    # grade_director_id 用于年级主任：当前班和下学期班都只看自己归属的班。
    def load_student_data
      @excluded_student_ids_by_semester = @apply_exclusions ? StudentExclusion.approved_student_ids_by_semester(@campuse.id) : {}
      @active_student_ids = Hash.new { |hash, key| hash[key] = [] }
      @semester_students = Hash.new { |hash, key| hash[key] = Set.new }
      @student_semester_classes = Hash.new { |hash, key| hash[key] = [] }
      @semester_subject_student_ids = Hash.new { |hash, key| hash[key] = [] }
      @student_semester_subject_classes = Hash.new { |hash, key| hash[key] = [] }
      # 非在班报名（退课 / 转出）也记录下来，仅用于「未预留原因」文案，不参与预留判定
      @semester_subject_enrolled_keys = Set.new
      klass_scope = SemesterKlass.where(campuse_id: @campuse.id)
      if @grade_director_id
        klass_scope = klass_scope.where(
          id: SemesterKlass.owned_by_grade_director(@grade_director_id).select(:id)
        )
      end
      @class_details = klass_scope.includes(:grade, :subject, :teacher).index_by(&:id)

      KlassStudent.active.joins(:semester_klass)
        .where(semester_klasses: { id: klass_scope.select(:id) })
        .pluck(
          "semester_klasses.semester_id",
          "semester_klasses.subject_id",
          "klass_students.semester_klass_id",
          "klass_students.student_id",
          "klass_students.status"
        ).each do |semester_id, subject_id, semester_klass_id, student_id, status|
          @semester_subject_enrolled_keys << [ semester_id, subject_id, student_id ]
          next unless status == "in"

          @active_student_ids[semester_klass_id] << student_id
          @semester_students[semester_id] << student_id
          @student_semester_classes[[ semester_id, student_id ]] << semester_klass_id
          @semester_subject_student_ids[[ semester_id, subject_id ]] << student_id
          @student_semester_subject_classes[[ semester_id, subject_id, student_id ]] << semester_klass_id
        end

      @student_info = Student.where(id: @active_student_ids.values.flatten.uniq)
        .includes(:day_school)
        .index_by(&:id)

      # 下一学期同科目班的实际出勤次数，用于「至少上课 N 次才计入预留」。
      # 只统计本报告班级对应的下一学期班级，避免拉入无关学期的出勤。
      next_semester_ids = @semester_klasses.filter_map { |sk| @next_semester_ids[sk.semester_id] }.uniq.to_set
      class_ids = @student_semester_subject_classes.each_with_object([]) do |(key, ids), memo|
        memo.concat(ids) if next_semester_ids.include?(key.first)
      end.uniq
      @study_counts = Attendance
        .joins(:klass_student)
        .where(status: %w[normal filled], klass_students: { semester_klass_id: class_ids })
        .group("klass_students.semester_klass_id", "klass_students.student_id")
        .count

      # 已登记预留表、但尚未排入下学期班级的学员：未预留原因要区分「未报」与「待分班」。
      reservations = Reservation.where(student_id: @student_info.keys)
      if @grade_director_id
        reservations = reservations.joins(:source_semester_klass)
          .where(semester_klasses: { id: klass_scope.select(:id) })
      end
      @reserved_keys = reservations.pluck(:semester_id, :subject_id, :student_id).to_set
    end

    def study_count(student_id, semester_id, subject_id)
      return 0 if semester_id.blank?

      @student_semester_subject_classes[[ semester_id, subject_id, student_id ]]
        .uniq
        .sum { |class_id| @study_counts[[ class_id, student_id ]].to_i }
    end

    def build_row(semester_klass)
      excluded_ids = @excluded_student_ids_by_semester[semester_klass.semester_id] || Set.new
      active_ids = @active_student_ids[semester_klass.id].uniq
        .reject { |student_id| excluded_ids.include?(student_id) }

      next_semester_id = @next_semester_ids[semester_klass.semester_id]
      # 新口径：下一学期同科目班在班，且实际上课达到校区设置的最少次数
      next_subject_ids = next_semester_id ? @semester_subject_student_ids[[ next_semester_id, semester_klass.subject_id ]].uniq : []
      reserve_ids = (active_ids & next_subject_ids).select do |student_id|
        study_count(student_id, next_semester_id, semester_klass.subject_id) >= @reserve_min_attendances
      end
      unreserved_ids = active_ids - reserve_ids

      Row.new(
        semester_klass:,
        active_count: active_ids.size,
        reserve_count: reserve_ids.size,
        unreserved_count: unreserved_ids.size,
        active_students: roster_entries(active_ids, reserve_ids),
        reserve_students: reserve_entries(reserve_ids, next_semester_id, semester_klass.subject_id),
        unreserved_students: unreserved_entries(unreserved_ids, next_semester_id, semester_klass.subject_id),
        active_ids: active_ids,
        reserve_ids:
      )
    end

    # 在班名单附带该学员在本班的预留标签，便于对照
    def roster_entries(ids, reserve_ids)
      entries = ids.filter_map { |id|
        student = @student_info[id]
        next unless student

        tags = [ reserve_ids.include?(id) ? "预留" : "未预留" ]

        RosterEntry.new(name: student.identity_label, tags:)
      }

      # 未预留学员排在名单前面，便于一眼看到需要跟进的学员
      entries.sort_by { |entry| [ entry.tags.include?("未预留") ? 0 : 1, entry.name ] }
    end

    def unreserved_entries(ids, next_semester_id, subject_id)
      next_semester = @semesters_by_id[next_semester_id]

      ids.filter_map { |id|
        student = @student_info[id]
        next unless student

        in_next = @student_semester_subject_classes[[ next_semester_id, subject_id, id ]].present?
        enrolled_next = @semester_subject_enrolled_keys.include?([ next_semester_id, subject_id, id ])
        detail = if next_semester_id.blank?
          "暂无下学期"
        elsif in_next
          "下学期同科目班已上 #{study_count(id, next_semester_id, subject_id)} 次，未达 #{@reserve_min_attendances} 次"
        elsif enrolled_next
          "下学期同科目班已退课 / 转出"
        elsif @reserved_keys.include?([ next_semester_id, subject_id, id ])
          "已登记预留，待分班"
        else
          "下学期（#{next_semester&.name}）未报同科目"
        end

        Entry.new(student_id: id, name: student.identity_label, detail:)
      }.sort_by(&:name)
    end

    def reserve_entries(ids, next_semester_id, subject_id)
      next_semester = @semesters_by_id[next_semester_id]

      ids.filter_map { |id|
        student = @student_info[id]
        next unless student

        class_ids = @student_semester_subject_classes[[ next_semester_id, subject_id, id ]].uniq
        labels = class_ids.map { |class_id|
          semester_klass = @class_details[class_id]
          "#{semester_klass.name}(#{semester_klass.teacher.name})"
        }.uniq

        detail = if labels.any?
          "下学期（#{next_semester&.name}）：#{labels.join("、")} · 已上 #{study_count(id, next_semester_id, subject_id)} 次"
        else
          "下学期暂无同科目班级"
        end

        Entry.new(student_id: id, name: student.identity_label, detail:)
      }.sort_by(&:name)
    end
end
