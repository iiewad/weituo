# 成绩收集导出：按在班名单铺开，未录学员保留空行，方便老师核对和留档
class ExamScoreSheet
  def initialize(exam:, students:, records:, subjects:)
    @exam = exam
    @students = students
    @records = records
    @subjects = subjects
    # 配了第二个满分的科目，多导出「折算分 / 折算满分」两列
    @converted_subject_ids = exam.exam_full_scores.where.not(converted_full_score: nil).pluck(:subject_id).to_set
    # 勾选了记排名的科目，多导出「单科排名」一列
    @ranked_subject_ids = exam.exam_full_scores.where(ranked: true).pluck(:subject_id).to_set
    @headers = [ "年级", "姓名", "日校" ] + subject_headers +
      [ "总分", "年级排名", "录入时间" ]
  end

  def to_xlsx
    package = Axlsx::Package.new
    package.use_shared_strings = true
    workbook = package.workbook

    workbook.add_worksheet(name: "成绩") do |sheet|
      styles = build_styles(workbook)
      XlsxStyle.merged_row(sheet, "#{@exam.name} · #{@exam.semester.name} · 成绩收集", styles[:title], @headers.size)
      XlsxStyle.merged_row(sheet, "校区：#{@exam.campuse.name}　应录：#{@students.size} 人　导出时间：#{Time.current.strftime("%Y-%m-%d %H:%M")}",
        styles[:value], @headers.size)
      sheet.add_row(@headers, style: styles[:header])

      @students.each do |student|
        record = @records[student.id]
        scores = record ? record.exam_scores.index_by(&:subject_id) : {}

        values = [ (record&.grade || student.grade)&.name, student.name, student.day_school&.name ]
        @subjects.each do |subject|
          row = scores[subject.id]
          values << numeric(row&.score)
          values << numeric(row&.full_score)
          if converted_subject?(subject)
            values << numeric(row&.converted_score)
            values << numeric(row&.converted_full_score)
          end
          values << row&.subject_rank if ranked_subject?(subject)
        end
        values << numeric(record&.total_score)
        values << record&.grade_rank
        values << record&.updated_at&.strftime("%Y-%m-%d %H:%M")

        sheet.add_row(values, style: styles[:row])
      end

      decorate(sheet)
    end

    package.to_stream.read
  end

  private
    def build_styles(workbook)
      styles = workbook.styles

      {
        title: styles.add_style(sz: 14, b: true, alignment: { vertical: :center }, **XlsxStyle::BORDER),
        value: styles.add_style(fg_color: "475569", **XlsxStyle::BORDER),
        header: styles.add_style(
          b: true, bg_color: "F1F5F9",
          alignment: { horizontal: :center, vertical: :center, wrap_text: true },
          **XlsxStyle::BORDER
        ),
        row: styles.add_style(alignment: { horizontal: :center }, **XlsxStyle::BORDER)
      }
    end

    def decorate(sheet)
      sheet.sheet_view.show_grid_lines = false
      sheet.sheet_view.pane do |pane|
        pane.state = :frozen
        pane.top_left_cell = "A4"
        pane.y_split = 3
        pane.active_pane = :bottom_left
      end
      widths = @subjects.flat_map do |subject|
        Array.new(2 + (converted_subject?(subject) ? 2 : 0) + (ranked_subject?(subject) ? 1 : 0), 9)
      end
      sheet.column_widths(*[ 8, 14, 14 ] + widths + [ 8, 8, 16 ])
    end

    def subject_headers
      @subjects.flat_map do |subject|
        [ "#{subject.name}分数", "#{subject.name}满分" ] +
          (converted_subject?(subject) ? [ "#{subject.name}折算分", "#{subject.name}折算满分" ] : []) +
          (ranked_subject?(subject) ? [ "#{subject.name}单科排名" ] : [])
      end
    end

    def converted_subject?(subject)
      @converted_subject_ids.include?(subject.id)
    end

    def ranked_subject?(subject)
      @ranked_subject_ids.include?(subject.id)
    end

    def numeric(value)
      value.nil? ? nil : value.to_f
    end
end
