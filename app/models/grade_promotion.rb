# 阶段 5：年度升年级批次。替代原 7/1 定时任务，由 admin/manager 在「升年级」页预览并确认执行。
# 每个校区每个学年（7/1 起算）至多一条记录；已执行的批次只读，重复执行被幂等拒绝。
class GradePromotion < ApplicationRecord
  belongs_to :campuse
  belongs_to :actor, class_name: "User", optional: true
  belongs_to :target_semester, class_name: "Semester", optional: true

  validates :academic_year, presence: true,
    uniqueness: { scope: :campuse_id, message: "本学年已执行过升年级" }

  Preview = Struct.new(
    :academic_year, :rows, :promoted_total, :unchanged_total, :held_total,
    :target_semester, :affected_reservations, :affected_pending, keyword_init: true
  )
  Row = Struct.new(:grade, :next_grade, :promotable, :students, :held_ids, keyword_init: true)

  class << self
    def academic_year_start(date = Date.current)
      date.month >= 7 ? Date.new(date.year, 7, 1) : Date.new(date.year - 1, 7, 1)
    end

    def year_label(start_date)
      "#{start_date.year}-#{start_date.year + 1} 学年"
    end

    def for_campuse(campuse, date = Date.current)
      find_by(campuse: campuse, academic_year: academic_year_start(date))
    end

    def executed_for?(campuse, date = Date.current)
      for_campuse(campuse, date)&.executed? || false
    end

    # 年级映射：每个年级指向 level+1 的年级；最高年级/断档映射不到则不动
    def mapping_for(campuse)
      grades = campuse.grades.order(:level).to_a
      by_level = grades.index_by(&:level)
      grades.map { |grade| [ grade, by_level[grade.level.to_i + 1] ] }
    end

    # 预览：目标映射、留级勾选名单、保持不变人数与受影响的下学期预留/预分班
    def preview(campuse, held_ids: [], date: Date.current)
      held_ids = held_ids.map(&:to_i).reject(&:zero?)
      active_by_grade = campuse.students.active.order(:id)
        .select(:id, :name, :grade_id).to_a.group_by(&:grade_id)

      rows = mapping_for(campuse).map do |grade, next_grade|
        students = active_by_grade.fetch(grade.id, [])
        held = next_grade ? students.select { |s| held_ids.include?(s.id) } : []
        Row.new(grade: grade, next_grade: next_grade, promotable: next_grade.present?,
                students: students, held_ids: held.map(&:id))
      end

      affected = affected_counts(campuse, rows, date)
      Preview.new(
        academic_year: academic_year_start(date), rows: rows,
        promoted_total: rows.sum { |row| row.promotable ? row.students.size - row.held_ids.size : 0 },
        unchanged_total: rows.reject(&:promotable).sum { |row| row.students.size } +
          active_by_grade.fetch(nil, []).size,
        held_total: rows.sum { |row| row.held_ids.size },
        **affected
      )
    end

    # 确认执行：升年级 + 建批次记录 + 写审计，同一事务；本学年已执行返回既有批次（幂等）。
    # 并发双击加固：撞 campuse×学年唯一约束时事务整体回滚（学员升级与审计一并撤销），
    # 兜底返回对端已执行批次，审计只写一次。
    def run!(campuse:, actor:, held_ids: [], date: Date.current)
      held_ids = held_ids.map(&:to_i).reject(&:zero?)
      year = academic_year_start(date)
      existing = find_by(campuse: campuse, academic_year: year)
      return existing if existing&.executed?

      preview = preview(campuse, held_ids: held_ids, date: date)
      batch = existing || new(campuse: campuse, academic_year: year)

      transaction do
        details_grades = []
        # 按年级从高到低逐级更新：升到高年级的学员不会被同一批次重复升一级
        preview.rows.reverse_each do |row|
          next unless row.promotable

          count = promote_row!(campuse, row)
          details_grades << { "grade" => row.grade.name, "next" => row.next_grade.name, "count" => count }
        end
        held_names = campuse.students.active.where(id: held_ids).pluck(:id, :name).to_h

        batch.assign_attributes(
          actor: actor, target_semester: preview.target_semester, executed_at: Time.current,
          promoted_count: preview.promoted_total, held_count: preview.held_total,
          unchanged_count: preview.unchanged_total,
          affected_reservations: preview.affected_reservations,
          details: { "grades" => details_grades,
                     "held" => preview.rows.filter_map { |row|
                       row.held_ids.map { |id| { "id" => id, "name" => held_names[id], "grade" => row.grade.name } }
                     }.flatten,
                     "target_semester" => preview.target_semester&.name,
                     "affected_pending" => preview.affected_pending }
        )
        batch.save!

        SemesterAuditLog.create!(
          campuse: campuse, actor: actor, event: "grade_promotion",
          to_semester: preview.target_semester,
          reason: "执行 #{year_label(year)} 升年级：#{preview.promoted_total} 人升入高一年级",
          details: { "action" => "年度升年级执行", "promoted" => preview.promoted_total,
                     "held" => preview.held_total, "unchanged" => preview.unchanged_total,
                     "affected_reservations" => preview.affected_reservations }
        )
      end
      batch
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
      # 对端并发批次已提交才会撞这两个约束；其他校验/约束错误照抛不吞
      # （注意：唯一性用了自定义 message，errors.added?(:taken) 恒为 false，只能按属性判）
      raise unless e.is_a?(ActiveRecord::RecordNotUnique) || e.record.errors[:academic_year].any?
      executed = find_by(campuse: campuse, academic_year: year)
      raise unless executed&.executed?
      executed
    end

    private
      # 升入目标年级时保证同年级同名序号不冲突：目标年级已有学员保留原序号，
      # 升入学员序号空闲则保留、冲突则顺延到目标年级下一个可用序号。
      def promote_row!(campuse, row)
        students = campuse.students.active
          .where(grade_id: row.grade.id).where.not(id: row.held_ids)
          .order(:id).pluck(:id, :name, :name_seq)
        return 0 if students.empty?

        target_grade_id = row.next_grade.id
        names = students.map { |_, name, _| name }.uniq
        used_seqs = Hash.new { |hash, key| hash[key] = {} }
        max_seqs = Hash.new(0)
        campuse.students.where(grade_id: target_grade_id, name: names).pluck(:name, :name_seq).each do |name, seq|
          used_seqs[name][seq] = true
          max_seqs[name] = seq if seq > max_seqs[name]
        end
        students.each { |_, name, seq| max_seqs[name] = seq if seq > max_seqs[name] }

        kept_ids = []
        renumbered = []
        students.each do |id, name, seq|
          new_seq = used_seqs[name][seq] ? max_seqs[name] + 1 : seq
          used_seqs[name][new_seq] = true
          max_seqs[name] = new_seq if new_seq > max_seqs[name]
          if new_seq == seq
            kept_ids << id
          else
            renumbered << [ id, new_seq ]
          end
        end

        if kept_ids.any?
          campuse.students.where(id: kept_ids).update_all(grade_id: target_grade_id, updated_at: Time.current)
        end
        renumbered.each do |id, new_seq|
          campuse.students.where(id: id).update_all(grade_id: target_grade_id, name_seq: new_seq, updated_at: Time.current)
        end
        students.size
      end

      def affected_counts(campuse, rows, date)
        target = Semester.current(campuse.id)&.related_next_semester
        return { target_semester: nil, affected_reservations: 0, affected_pending: 0 } unless target

        promotable_grade_ids = rows.filter_map { |row| row.grade.id if row.promotable }
        excluded_ids = rows.filter_map { |row| row.held_ids.presence && row.held_ids }.flatten
        student_ids = campuse.students.active
          .where(grade_id: promotable_grade_ids).where.not(id: excluded_ids).select(:id)
        scope = Reservation.where(semester: target).where(student_id: student_ids)
        { target_semester: target, affected_reservations: scope.count,
          affected_pending: scope.where(semester_klass_id: nil).count }
      end
  end

  def executed?
    executed_at.present?
  end
end
