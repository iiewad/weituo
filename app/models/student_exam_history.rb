# 学员成绩历史：跨考试汇总总分趋势、单科最近成绩与考试明细，供学员管理的「成绩历史」展板使用。
class StudentExamHistory
  MAX_EXAMS = 12

  Row = Struct.new(:exam, :semester, :record, :scores, :total_score, :grade_rank, keyword_init: true)
  Point = Struct.new(:label, :value, keyword_init: true)
  SubjectTrend = Struct.new(
    :subject, :points, :latest_score, :latest_full_score, :trend, keyword_init: true
  )

  attr_reader :student, :limit

  def initialize(student:, limit: MAX_EXAMS)
    @student = student
    @limit = limit
  end

  # 新到旧排序的考试记录；每场的科目按科目排序号排序
  def rows
    @rows ||= records.map do |record|
      Row.new(
        exam: record.exam,
        semester: record.exam.semester,
        record: record,
        scores: record.exam_scores.sort_by { |score| [ score.subject.position.to_i, score.subject.code.to_s, score.subject.name.to_s ] },
        total_score: record.total_score,
        grade_rank: record.grade_rank
      )
    end
  end

  def exams_count
    rows.size
  end

  def limited?
    rows.size >= limit
  end

  def latest_total
    rows.detect { |row| row.total_score.present? }&.total_score
  end

  def best_total
    rows.filter_map(&:total_score).max
  end

  def best_grade_rank
    rows.filter_map(&:grade_rank).min
  end

  # 有总分的考试按时间正序，用于画曲线
  def total_points
    @total_points ||= rows.reverse.filter_map do |row|
      Point.new(label: row.exam.name, value: row.total_score) if row.total_score.present?
    end
  end

  def subject_trends
    @subject_trends ||= subjects.map do |subject|
      points = rows.reverse.filter_map do |row|
        score = row.scores.detect { |item| item.subject_id == subject.id }
        Point.new(label: row.exam.name, value: score.score) if score&.score.present?
      end
      latest = rows.lazy.filter_map do |row|
        row.scores.detect { |item| item.subject_id == subject.id && item.score.present? }
      end.first

      SubjectTrend.new(
        subject: subject, points: points,
        latest_score: latest&.score, latest_full_score: latest&.full_score,
        trend: trend_of(points.map(&:value))
      )
    end
  end

  private
    def records
      @records ||= ExamRecord.where(student_id: student.id)
        .joins(:exam)
        .includes(:exam, exam_scores: :subject)
        .order("exams.created_at DESC, exams.id DESC")
        .limit(limit)
        .to_a
    end

    def subjects
      rows.flat_map(&:scores).map(&:subject).uniq
        .sort_by { |subject| [ subject.position.to_i, subject.code.to_s, subject.name.to_s ] }
    end

    def trend_of(values)
      return nil if values.size < 2

      previous, latest = values.last(2)
      return :up if latest.to_d > previous.to_d
      return :down if latest.to_d < previous.to_d

      :flat
    end
end
