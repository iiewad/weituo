# 成绩批量导入：读取按「收集配置」生成的模板，按「年级 + 姓名」匹配学员，
# 只更新表格里填了分数的科目（未填的科目和总分/排名保留原值），复用 ExamScoreSubmission 的口径校验。
# 日校单科排名只在单元格填写时写入，留空表示不改动已有排名。
class ExamScoreImport
  attr_reader :failures

  def initialize(exam:, file:, students:)
    @exam = exam
    @file = file
    @students = students
    @failures = []
    @created = 0
    @updated = 0
    @skipped = 0
  end

  # 返回 { created:, updated:, skipped:, failures: [ "第 N 行……", ... ] }
  def call
    rows = spreadsheet_rows
    return result if rows.nil?

    header = rows.shift.map { |value| value.to_s.strip }
    @name_col = header.index("姓名")
    unless @name_col
      @failures << "第 1 行：未找到「姓名」列，请使用成绩导入模板"
      return result
    end

    load_columns(header)
    return result if @column_error

    index_students
    rows.each_with_index { |row, index| import_row(row, index + 2) }

    result
  end

  private
    def result
      { created: @created, updated: @updated, skipped: @skipped, failures: @failures }
    end

    def spreadsheet_rows
      spreadsheet = Roo::Spreadsheet.open(@file.path, extension: :xlsx)
      rows = spreadsheet.sheet(0).to_a
      rows.empty? ? nil : rows
    end

    def load_columns(header)
      @grade_col = header.index("年级")
      @day_school_col = header.index("日校")
      @total_col = header.index("总分")
      @rank_col = header.index("年级排名")
      subjects_by_name = @exam.campuse.subjects.index_by(&:name)
      @score_columns = header.each_with_index.filter_map do |label, index|
        match = label.match(/\A(.+?)分数\z/)
        next if match.nil?

        name = match[1].strip
        subject = subjects_by_name[name]
        next if subject.nil?

        { subject: subject, score: index, full: header.index("#{name}满分"),
          rank: header.index("#{name}日校单科排名") }
      end

      if @score_columns.empty?
        @column_error = "第 1 行：未找到分数列，请使用成绩导入模板"
        @failures << @column_error
      end
    end

    def index_students
      @students_by_name = @students.group_by(&:name)
      @records_by_student = ExamRecord.where(exam: @exam, student_id: @students.map(&:id))
        .includes(:exam_scores).index_by(&:student_id)
      @grade_names = Grade.where(campuse_id: @exam.campuse_id).pluck(:id, :name).to_h
    end

    def import_row(row, row_number)
      return if row.all? { |value| value.to_s.strip.blank? }

      name = cell(row, @name_col)
      return if name.blank?

      filled = @score_columns.any? { |column| cell(row, column[:score]).present? }
      return unless filled

      student = find_student(row, name)
      unless student
        skip(row_number, name, @lookup_error)
        return
      end

      record = @records_by_student[student.id]
      scores = score_rows(row, student, record)
      if scores.empty?
        skip(row_number, name, "所填科目未在本年级的收集配置中")
        return
      end

      submission = ExamScoreSubmission.new(
        exam: @exam, student: student, rows: scores,
        total_score: cell(row, @total_col).presence || record&.total_score,
        grade_rank: rank_value(row, @rank_col) || record&.grade_rank,
        replace_missing: false
      )

      if submission.save
        record ? @updated += 1 : @created += 1
      else
        skip(row_number, name, submission.errors.join("；"))
      end
    end

    def find_student(row, raw_name)
      @lookup_error = nil
      text = raw_name.to_s.strip
      # 先按整名匹配（姓名本身可能带数字）；没有再用「姓名 + 重名序号」的写法
      candidates = @students_by_name[text] || []
      if candidates.empty?
        name, seq = parse_name(text)
        candidates = @students_by_name[name] || []
        candidates = candidates.select { |student| student.name_seq == seq } if seq
      end
      return nil if candidates.empty?

      grade_name = cell(row, @grade_col)
      if grade_name.present?
        candidates = candidates.select { |student| grade_matches?(student, grade_name) }
      end
      return nil if candidates.empty?

      day_school_name = cell(row, @day_school_col)
      if day_school_name.present?
        candidates = candidates.select { |student| student.day_school&.name == day_school_name }
      end

      return candidates.first if candidates.one?

      @lookup_error = "同名学员有多人，请补充重名序号或日校"
      nil
    end

    # 成绩单有年级快照：学员升年级后，模板仍可能按录入时的年级显示
    def grade_matches?(student, grade_name)
      student.grade&.name == grade_name ||
        @grade_names[@records_by_student[student.id]&.grade_id] == grade_name
    end

    # 姓名可带重名序号：模板写作「张三（序号 2）」，也兼容「张三2」
    def parse_name(raw)
      text = raw.to_s.strip
      match = text.match(/\A(.*?)（序号\s*(\d+)）\z/)
      return [ match[1].strip, match[2].to_i ] if match

      Student.split_trailing_digits(text)
    end

    # 单科排名是年级管理员在日校口径下手工录入的名次：只有填了分数且填了排名才写入，
    # 空着表示不改动已有排名（批量导入只改表格里明确填写的部分）
    def score_rows(row, student, record)
      score_grade_id = record&.grade_id || student.grade_id
      collected_ids = if @exam.full_scores_configured?
        @exam.exam_full_scores.where(grade_id: score_grade_id).pluck(:subject_id).to_set
      end

      @score_columns.each_with_object({}) do |column, scores|
        subject = column[:subject]
        score = cell(row, column[:score])
        next if score.blank?
        next if collected_ids && !collected_ids.include?(subject.id)

        values = { score: score }
        values[:full_score] = cell(row, column[:full]) unless @exam.full_scores_configured?
        rank = rank_value(row, column[:rank])
        values[:subject_rank] = rank if rank.present?
        scores[subject.id] = values
      end
    end

    def skip(row_number, name, reason = nil)
      reason ||= "名单中没有匹配的学员（年级 / 姓名 / 日校不一致）"
      @skipped += 1
      @failures << "第 #{row_number} 行 #{name}：#{reason}"
    end

    # Excel 可能把名次存成 12.0 这样的数值，先还原成整数文本再交给 ExamScoreSubmission 校验
    def rank_value(row, column)
      raw = cell(row, column)
      return nil if raw.blank?

      number = BigDecimal(raw, exception: false)
      number && number.frac.zero? ? number.to_i.to_s : raw
    end

    def cell(row, index)
      return nil if index.nil?

      row[index].to_s.strip
    end
end
