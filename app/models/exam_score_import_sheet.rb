# 成绩批量导入模板：按本场考试的收集配置（每个年级收集哪些科目、满分多少）铺开名单，
# 老师填好分数后上传即可批量写入。导入解析按表头名称取列，列顺序可以调整。
class ExamScoreImportSheet
  def initialize(exam:, students:, records:)
    @exam = exam
    @students = students
    @records = records
    @configs = exam.exam_full_scores.includes(:grade, :subject).to_a
    @configured_keys = @configs.map { |row| [ row.grade_id, row.subject_id ] }.to_set
    # 名单里的年级决定模板显示哪些科目的列（筛选单个年级/班级时模板只出现相关科目）
    @roster_grade_ids = @students.map { |student| records[student.id]&.grade_id || student.grade_id }.uniq.compact
    @subjects = import_subjects
    @headers = [ "年级", "姓名", "日校" ] + subject_headers + [ "总分", "年级排名" ]
  end

  def to_xlsx
    package = Axlsx::Package.new
    package.use_shared_strings = true
    workbook = package.workbook
    styles = build_styles(workbook)

    add_import_sheet(workbook, styles)
    add_guide_sheet(workbook, styles)

    package.to_stream.read
  end

  private
    def build_styles(workbook)
      styles = workbook.styles
      {
        header: styles.add_style(
          b: true, bg_color: "F1F5F9",
          alignment: { horizontal: :center, vertical: :center, wrap_text: true },
          **XlsxStyle::BORDER
        ),
        title: styles.add_style(sz: 13, b: true),
        text: styles.add_style(alignment: { vertical: :top }, **XlsxStyle::BORDER),
        muted: styles.add_style(fg_color: "64748B", sz: 10)
      }
    end

    def add_import_sheet(workbook, styles)
      workbook.add_worksheet(name: "成绩导入") do |sheet|
        sheet.add_row(@headers, style: styles[:header])
        sheet.sheet_view.pane do |pane|
          pane.state = :frozen
          pane.top_left_cell = "A2"
          pane.y_split = 1
          pane.active_pane = :bottom_left
        end

        @students.each do |student|
          record = @records[student.id]
          scores = record ? record.exam_scores.index_by(&:subject_id) : {}
          values = [ (record&.grade || student.grade)&.name, student.identity_label, student.day_school&.name ]

          @subjects.each do |subject|
            row = scores[subject.id]
            # 本年级没有收集的科目留空，导入时忽略
            values << (collects?(student, record, subject) ? numeric(row&.score) : nil)
            values << (collects?(student, record, subject) ? row&.subject_rank : nil)
          end

          values << numeric(record&.total_score)
          values << record&.grade_rank
          sheet.add_row(values, style: styles[:text])
        end

        widths = [ 10, 16, 14 ] + Array.new(@subjects.size * 2, 10) + [ 10, 10 ]
        sheet.column_widths(*widths)
      end
    end

    def add_guide_sheet(workbook, styles)
      workbook.add_worksheet(name: "填写说明") do |sheet|
        sheet.add_row([ "成绩批量导入填写说明" ], style: styles[:title])
        sheet.merge_cells("A1:F1")

        lines = [
          "1. 名单已按本场考试的应录学员和收集配置生成，请勿增删「姓名」，也不要在「成绩导入」表的第 1 行以外插入表头。",
          "2. 只填本次考了的科目分数；空白单元格表示不修改该科，已录的分数会保留。至少填一科才会导入该行。",
          "3. 满分一律按「收集配置」带出，无需填写；未配置的科目不收集。",
          "4. 总分、年级排名选填；留空保留原值，填了会覆盖原值。",
          "5. 各科「日校单科排名」由年级管理员按日校口径手工填写：正整数，留空表示不改动已有排名；要清除排名请到成绩修正页清空该科排名后保存。",
          "6. 按「年级 + 姓名」匹配学员；同名学员请使用模板里的「姓名（序号 N）」，也可以补充日校帮助区分。",
          "7. 匹配不到学员、同名多人、分数格式不对（非数字、负数、超过满分）或本年级未配置该科目的行会跳过，导入后在提示里列出。"
        ]
        if @subjects.any?
          lines << "8. 本场考试各年级的收集配置见下方；模板中不属于该学员年级的科目列可以留空。"
        else
          lines << "8. 本场考试本次名单的年级还没有配置收集科目，请先在「收集配置」里填写后再下载模板。"
        end
        lines.each { |line| sheet.add_row([ line ], style: styles[:text]) }

        guide_configs = @roster_grade_ids.any? ? @configs.select { |row| @roster_grade_ids.include?(row.grade_id) } : @configs
        unless guide_configs.empty?
          sheet.add_row([])
          sheet.add_row([ "年级", "科目", "录入满分", "折算满分" ], style: styles[:header])
          guide_configs.sort_by { |row| [ row.grade.level.to_i, row.subject.code.to_s, row.subject.name.to_s ] }.each do |row|
            sheet.add_row(
              [ row.grade.name, row.subject.name, row.full_score.to_s,
                row.converted_full_score&.to_s ],
              style: styles[:text]
            )
          end
        end

        sheet.column_widths(24, 12, 12, 12)
      end
    end

    # 只列名单年级配置过的科目（跨年级取并集）；没有配置则没有科目列
    def import_subjects
      scope = @exam.exam_full_scores
      scope = scope.where(grade_id: @roster_grade_ids) if @roster_grade_ids.any?
      @exam.campuse.subjects.where(id: scope.select(:subject_id)).ordered
    end

    def subject_headers
      @subjects.flat_map do |subject|
        [ "#{subject.name}分数", "#{subject.name}日校单科排名" ]
      end
    end

    def collects?(student, record, subject)
      @configured_keys.include?([ (record&.grade_id || student.grade_id), subject.id ])
    end

    def numeric(value)
      value.nil? ? nil : value.to_f
    end
end
