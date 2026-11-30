# 统计报表：基数 / 实际预留按「统计学期 → 下一学期」计算；
# 纯新 / 拓科 / 回流按下一学期（无下一学期时回落到统计学期）分类，
# 与「暑续秋」口径一致：暑假班看秋季新增，供页面预览与 StatisticsSheet 导出使用。
class StatisticsReport
  GENRE_GROUP = {
    "XQ" => "兴趣/创新班",
    "XZ" => "兴趣/创新班",
    "JY" => "精英班",
    "TG" => "提高班",
    "CC" => "超常班"
  }.freeze

  GENRE_GROUP_ORDER = %w[兴趣/创新班 精英班 提高班 超常班].freeze

  SubjectRow = Struct.new(:grade, :subject, :class_count, :base_count, :reserve_count, keyword_init: true) do
    def reserve_rate
      base_count.to_i.zero? ? 0.0 : reserve_count.to_f / base_count
    end
  end

  GenreRow = Struct.new(:grade, :genre, :class_count, :base_count, :reserve_count, keyword_init: true) do
    def reserve_rate
      base_count.to_i.zero? ? 0.0 : reserve_count.to_f / base_count
    end
  end

  GradeRow = Struct.new(
    :grade, :base_count, :reserve_count, :new_count, :expand_count, :return_count, :active_count,
    keyword_init: true
  ) do
    def new_total_count
      new_count + expand_count + return_count
    end

    def reserve_rate
      base_count.to_i.zero? ? 0.0 : reserve_count.to_f / base_count
    end
  end

  CategoryRow = Struct.new(:key, :label, :count, :grade_counts, :description, keyword_init: true)
  DetailRow = Struct.new(:grade, :entry, keyword_init: true)

  CATEGORIES = [
    [ "new", "纯新", :new_count, "此前任何一季都没有入班记录" ],
    [ "expand", "拓科", :expand_count, "上学期在读，统计学期新增了未学过的学科" ],
    [ "return", "回流", :return_count, "此前上过课，上学期缺席，统计学期回归" ]
  ].freeze

  CATEGORY_TITLES = { "new" => "纯新生", "expand" => "拓科", "return" => "回流" }.freeze

  attr_reader :campuse, :semester, :target_semester, :classification_semester

  def initialize(campuse:, semester:, grade_ids:)
    @campuse = campuse
    @semester = semester
    @grade_ids = Array(grade_ids).map(&:to_i)
    @target_semester = semester&.related_next_semester
    # 新增分类看下一学期（如「暑续秋」看秋季新增）；没有下学期时回落到统计学期
    @classification_semester = @target_semester || semester

    @statement_report = if semester
      StatementReport.new(
        source_klasses, campuse:,
        reserve_min_attendances: campuse.reserve_min_attendances
      )
    end
    # 分类（纯新 / 拓科 / 回流 / 在读）按 classification_semester；预留仍按统计学期 → 下一学期
    if @classification_semester
      @grade_report = GradeReport.new(
        campuse:, grade_ids: @grade_ids, semester_id: @classification_semester.id,
        exclusion_semester_id: semester&.id
      )
    end
  end

  def class_count
    statement_rows.size
  end

  # 基数 / 预留按「人-科」去重：同一学员在同一科目的多个班级（如一期 / 二期）只计一次
  def base_count
    subject_rows.sum(&:base_count)
  end

  def reserve_count
    subject_rows.sum(&:reserve_count)
  end

  def reserve_rate
    base_count.zero? ? 0.0 : reserve_count.to_f / base_count
  end

  def reserved_person_count
    statement_rows.flat_map { |row| Array(row.reserve_ids) }.uniq.size
  end

  # 「占当季比例」分母：分类学期（有下学期时即下学期）的在班人数
  def semester_active_count
    grade_report_rows.sum(&:active_count)
  end

  def new_total_count
    category_rows.sum(&:count)
  end

  def summary
    {
      class_count:, base_count:, reserve_count:, reserve_rate:, reserved_person_count:,
      semester_active_count:, new_total_count:
    }
  end

  # 一行一个「年级 × 科目」；基数 / 预留按人-科去重，同一科目的多个班级不重复计人
  def subject_rows
    @subject_rows ||= group_statement_rows { |sk| [ sk.grade_id, sk.subject_id ] }
      .map { |rows|
        sk = rows.first.semester_klass
        SubjectRow.new(
          grade: sk.grade, subject: sk.subject, class_count: rows.size,
          base_count: rows.flat_map { |row| row.active_ids }.uniq.size,
          reserve_count: rows.flat_map { |row| row.reserve_ids }.uniq.size
        )
      }
      .sort_by { |row| [ row.grade.level, row.subject.name ] }
  end

  # 一行一个「年级 × 班型」；兴趣班与创新班按统计表口径合并
  # 基数 / 预留同样按「人-科目」去重（班型下可能同时有数学、英语等不同科目）
  def genre_rows
    @genre_rows ||= group_statement_rows { |sk| [ sk.grade_id, genre_group(sk.genre) ] }
      .map { |rows|
        sk = rows.first.semester_klass
        GenreRow.new(
          grade: sk.grade, genre: genre_group(sk.genre), class_count: rows.size,
          base_count: student_subject_pairs(rows, :active_ids),
          reserve_count: student_subject_pairs(rows, :reserve_ids)
        )
      }
      .sort_by { |row| [ row.grade.level, genre_order(row.genre) ] }
  end

  def grade_rows
    @grade_rows ||= begin
      source_by_grade = subject_rows.group_by { |row| row.grade.id }
      # 新增 / 拓科 / 回流 / 在读 = 分类学期（有下学期时为下学期）；基数 / 预留 = 统计学期科目班 → 下一学期
      category_by_grade = grade_report_rows.index_by { |row| row.grade.id }
      grades = Grade.where(id: (source_by_grade.keys | category_by_grade.keys)).index_by(&:id)

      (source_by_grade.keys | category_by_grade.keys).filter_map { |grade_id|
        grade = grades[grade_id]
        next unless grade

        source_rows = source_by_grade[grade_id] || []
        category_row = category_by_grade[grade_id]
        GradeRow.new(
          grade:,
          base_count: source_rows.sum(&:base_count),
          reserve_count: source_rows.sum(&:reserve_count),
          new_count: category_row&.new_count.to_i,
          expand_count: category_row&.expand_count.to_i,
          return_count: category_row&.return_count.to_i,
          active_count: category_row&.active_count.to_i
        )
      }.sort_by { |row| row.grade.level }
    end
  end

  def grades
    @grades ||= grade_rows.map(&:grade)
  end

  # 汇总页「各科目汇总」：跨年级按科目合计
  def subject_totals
    @subject_totals ||= subject_rows.group_by(&:subject).map { |subject, rows|
      [ subject, rows.sum(&:base_count), rows.sum(&:reserve_count) ]
    }.sort_by { |subject, _, _| subject.name }
  end

  def genre_totals
    @genre_totals ||= genre_rows.group_by(&:genre).map { |genre, rows|
      [ genre, rows.sum(&:base_count), rows.sum(&:reserve_count) ]
    }.sort_by { |genre, _, _| genre_order(genre) }
  end

  def category_rows
    @category_rows ||= CATEGORIES.map { |key, label, count_method, description|
      grade_counts = grade_report_rows.to_h { |row| [ row.grade.id, row.public_send(count_method) ] }
      CategoryRow.new(
        key:, label:, count: grade_counts.values.sum, grade_counts:, description:
      )
    }
  end

  def category_title(key)
    CATEGORY_TITLES.fetch(key)
  end

  # 明细页名单：保持统计学期的年级顺序，组内按姓名排序
  def detail_entries(key)
    grade_report_rows.flat_map { |row|
      row.public_send("#{key}_students").map { |entry| DetailRow.new(grade: row.grade, entry:) }
    }
  end

  private
    def source_klasses
      SemesterKlass.where(
        campuse_id: campuse.id, semester_id: semester.id, grade_id: @grade_ids
      )
    end

    def statement_rows
      @statement_rows ||= @statement_report&.rows || []
    end

    def grade_report_rows
      @grade_report_rows ||= @grade_report&.rows || []
    end

    def group_statement_rows(&key)
      statement_rows.group_by { |row| key.call(row.semester_klass) }.values
    end

    def student_subject_pairs(rows, ids_method)
      rows.flat_map { |row|
        row.public_send(ids_method).map { |student_id| [ student_id, row.semester_klass.subject_id ] }
      }.uniq.size
    end

    def genre_group(genre)
      GENRE_GROUP[genre] || SemesterKlass::GENRE_MAP_REVERSE[genre] || genre
    end

    def genre_order(genre)
      GENRE_GROUP_ORDER.index(genre) || GENRE_GROUP_ORDER.size
    end
end
