class GradeReport
  Entry = Struct.new(:student_id, :name, :detail, :subjects, :added_subjects, keyword_init: true)
  RosterEntry = Struct.new(:name, :tags, keyword_init: true)

  Row = Struct.new(
    :semester, :grade, :active_count, :new_count, :expand_count, :return_count,
    :active_students, :new_students, :expand_students, :return_students,
    keyword_init: true
  ) do
    def new_rate
      rate(new_count)
    end

    def expand_rate
      rate(expand_count)
    end

    def return_rate
      rate(return_count)
    end

    private
      def rate(count)
        active_count.to_i.zero? ? 0.0 : (count.to_f / active_count).round(4)
      end
  end

  TAG_ORDER = { "新增" => 0, "回流" => 1, "拓科" => 2, "延续" => 3 }.freeze

  def initialize(campuse:, grade_ids:, semester_id: nil, apply_exclusions: true, exclusion_semester_id: nil)
    @campuse = campuse
    @grade_ids = grade_ids
    @apply_exclusions = apply_exclusions
    @exclusion_semester_id = exclusion_semester_id&.to_i
    @semester_filter = semester_id&.to_i
    @semesters = campuse.semesters.to_a.sort_by(&:seq)
    @semesters_by_id = @semesters.index_by(&:id)
    build_semester_index
  end

  def rows
    @rows ||= begin
      load_student_data
      build_rows
    end
  end

  # [[semester, 该学期各行, 小计行], ...]，学期按 seq 倒序
  def semester_groups
    @semester_groups ||= rows.group_by(&:semester).map { |semester, group_rows|
      [ semester, group_rows, totals_row(semester, group_rows) ]
    }
  end

  # 只返回报表分类口径的学员 id 集合，不构造明细条目（班级列表分类率用）
  def category_student_ids
    @category_student_ids ||= begin
      load_semester_data
      @grades_by_id = Grade.where(id: @grade_ids).index_by(&:id)
      category_ids = { new: Set.new, expand: Set.new, return: Set.new }
      target_semesters.each do |semester|
        @grades_by_id.each_key do |grade_id|
          next unless @semester_grade_students.key?([ semester.id, grade_id ])

          classification = classify_cohort(semester, @grades_by_id[grade_id])
          category_ids[:new].merge(classification[:new_ids])
          category_ids[:expand].merge(classification[:expand_ids])
          category_ids[:return].merge(classification[:return_ids])
        end
      end
      category_ids
    end
  end

  def summary
    {
      semester_count: semester_groups.size,
      active_count: rows.sum(&:active_count),
      new_count: rows.sum(&:new_count),
      expand_count: rows.sum(&:expand_count),
      return_count: rows.sum(&:return_count)
    }
  end

  private
    def build_semester_index
      @history_semester_ids = {}
      @previous_semester_id = {}

      @semesters.each do |semester|
        earlier = @semesters.select { |other| other.seq < semester.seq }
        @history_semester_ids[semester.id] = earlier.map(&:id)
        @previous_semester_id[semester.id] = earlier.max_by(&:seq)&.id
      end
    end

    # 一次取回本校区所有在班报名：历史判定需要跨年级数据，行展示再按授权年级过滤
    def load_student_data
      load_semester_data
      @grades_by_id = Grade.where(id: @grade_ids).index_by(&:id)
      @student_info = Student.where(id: @semester_students.each_value.flat_map(&:to_a).uniq)
        .includes(:day_school)
        .index_by(&:id)
      @subject_names = Subject.pluck(:id, :name).to_h
    end

    def load_semester_data
      @excluded_student_ids_by_semester = @apply_exclusions ? StudentExclusion.approved_student_ids_by_semester(@campuse.id) : {}
      # 概览按统计学期剔除：分类学期的数据也用统计学期的排除名单
      @excluded_override = @excluded_student_ids_by_semester[@exclusion_semester_id] || Set.new if @exclusion_semester_id
      @semester_grade_students = Hash.new { |hash, key| hash[key] = [] }
      @semester_students = Hash.new { |hash, key| hash[key] = Set.new }
      @student_semester_subjects = Hash.new { |hash, key| hash[key] = Set.new }

      KlassStudent.active.joins(:semester_klass)
        .where(semester_klasses: { campuse_id: @campuse.id }, status: "in")
        .pluck(
          "semester_klasses.semester_id",
          "semester_klasses.grade_id",
          "semester_klasses.subject_id",
          "klass_students.student_id"
        ).each do |semester_id, grade_id, subject_id, student_id|
          @semester_grade_students[[ semester_id, grade_id ]] << student_id
          @semester_students[semester_id] << student_id
          @student_semester_subjects[[ semester_id, student_id ]] << subject_id
        end
    end

    def target_semesters
      @semesters.select { |semester|
        @semester_filter.nil? || semester.id == @semester_filter
      }.sort_by { |semester| -semester.seq }
    end

    def build_rows
      target_semesters.flat_map { |semester|
        grade_ids = @semester_grade_students.keys.filter_map { |(semester_id, grade_id)|
          grade_id if semester_id == semester.id && @grades_by_id.key?(grade_id)
        }.uniq
        grade_ids.sort_by { |grade_id| @grades_by_id[grade_id].level }
          .map { |grade_id| build_row(semester, @grades_by_id[grade_id]) }
      }
    end

    def build_row(semester, grade)
      classification = classify_cohort(semester, grade)
      cohort_ids = classification[:cohort_ids]
      new_ids = classification[:new_ids]
      expand_ids = classification[:expand_ids]
      return_ids = classification[:return_ids]
      previous_id = classification[:previous_id]

      Row.new(
        semester:,
        grade:,
        active_count: cohort_ids.size,
        new_count: new_ids.size,
        expand_count: expand_ids.size,
        return_count: return_ids.size,
        active_students: roster_entries(cohort_ids, new_ids, expand_ids, return_ids),
        new_students: new_entries(new_ids, semester.id),
        expand_students: expand_entries(expand_ids, semester.id, previous_id),
        return_students: return_entries(return_ids, semester.id, previous_id)
      )
    end

    def classify_cohort(semester, grade)
      excluded_ids = @excluded_override || @excluded_student_ids_by_semester[semester.id] || Set.new
      cohort_ids = @semester_grade_students[[ semester.id, grade.id ]].uniq
        .reject { |student_id| excluded_ids.include?(student_id) }
      history_ids = @history_semester_ids[semester.id].reduce(Set.new) { |acc, id|
        acc.merge(@semester_students[id])
      }
      previous_id = @previous_semester_id[semester.id]
      previous_ids = previous_id ? @semester_students[previous_id] : Set.new

      new_ids = []
      return_ids = []
      expand_ids = []

      cohort_ids.each do |student_id|
        if !history_ids.include?(student_id)
          new_ids << student_id
        elsif !previous_ids.include?(student_id)
          return_ids << student_id
        elsif expand?(student_id, semester.id, previous_id)
          expand_ids << student_id
        end
      end

      {
        cohort_ids:, new_ids:, expand_ids:, return_ids:, previous_id:
      }
    end

    # 拓科：上学期有入班记录，且本学期出现上学期没学过的科目（换科也算）
    def expand?(student_id, semester_id, previous_id)
      (@student_semester_subjects[[ semester_id, student_id ]] - @student_semester_subjects[[ previous_id, student_id ]]).any?
    end

    def totals_row(semester, group_rows)
      Row.new(
        semester:,
        grade: nil,
        active_count: group_rows.sum(&:active_count),
        new_count: group_rows.sum(&:new_count),
        expand_count: group_rows.sum(&:expand_count),
        return_count: group_rows.sum(&:return_count),
        active_students: [], new_students: [], expand_students: [], return_students: []
      )
    end

    def roster_entries(ids, new_ids, expand_ids, return_ids)
      entries = ids.filter_map { |id|
        student = @student_info[id]
        next unless student

        tags = [ tag_for(id, new_ids, expand_ids, return_ids) ]
        RosterEntry.new(name: student.identity_label, tags:)
      }

      entries.sort_by { |entry| [ TAG_ORDER.fetch(entry.tags.first, 9), entry.name ] }
    end

    def tag_for(id, new_ids, expand_ids, return_ids)
      return "新增" if new_ids.include?(id)
      return "拓科" if expand_ids.include?(id)
      return "回流" if return_ids.include?(id)

      "延续"
    end

    def new_entries(ids, semester_id)
      ids.filter_map { |id|
        student = @student_info[id]
        next unless student

        detail = [
          @semesters_by_id[student.in_semester_id]&.name&.then { |name| "入学 #{name}" },
          student.day_school&.name,
          "历史学期无入班记录"
        ].compact.join(" · ")

        Entry.new(
          student_id: id, name: student.identity_label, detail:,
          subjects: subject_labels(@student_semester_subjects[[ semester_id, id ]]),
          added_subjects: []
        )
      }.sort_by(&:name)
    end

    def expand_entries(ids, semester_id, previous_id)
      previous_name = @semesters_by_id[previous_id]&.name

      ids.filter_map { |id|
        student = @student_info[id]
        next unless student

        previous_subjects = @student_semester_subjects[[ previous_id, id ]]
        current_subjects = @student_semester_subjects[[ semester_id, id ]]
        added = subject_labels(current_subjects - previous_subjects)
        continued = subject_labels(current_subjects & previous_subjects)

        detail = [
          "上学期（#{previous_name}）：#{subject_labels(previous_subjects).join("、")}",
          ("延续：#{continued.join("、")}" if continued.any?),
          "新增科目：#{added.join("、")}"
        ].compact.join(" · ")

        Entry.new(
          student_id: id, name: student.identity_label, detail:,
          subjects: subject_labels(current_subjects), added_subjects: added
        )
      }.sort_by(&:name)
    end

    def return_entries(ids, semester_id, previous_id)
      previous_name = @semesters_by_id[previous_id]&.name

      ids.filter_map { |id|
        student = @student_info[id]
        next unless student

        latest = @history_semester_ids[semester_id]
          .map { |sid| @semesters_by_id[sid] }
          .compact
          .select { |semester| @semester_students[semester.id].include?(id) }
          .max_by(&:seq)

        latest_subjects = latest ? @student_semester_subjects[[ latest.id, id ]] : Set.new
        current_subjects = @student_semester_subjects[[ semester_id, id ]]
        detail = if latest
          subjects = subject_labels(latest_subjects).join("、")
          "上学期（#{previous_name}）未入班 · 最近入班：#{latest.name}（#{subjects}）"
        else
          "上学期（#{previous_name}）未入班"
        end

        Entry.new(
          student_id: id, name: student.identity_label, detail:,
          subjects: subject_labels(current_subjects),
          added_subjects: subject_labels(current_subjects)
        )
      }.sort_by(&:name)
    end

    def subject_labels(subject_ids)
      subject_ids.map { |id| @subject_names[id] || "未知科目" }
    end
end
