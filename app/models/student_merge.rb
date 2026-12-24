# 重名学员合并记录：被合并档案软删除后，记录其归入的保留学员与迁移明细，兼作审计。
class StudentMerge < ApplicationRecord
  belongs_to :campuse
  belongs_to :source_student, class_name: "Student"
  belongs_to :target_student, class_name: "Student"
  belongs_to :actor, class_name: "User"

  validates :source_student_id, uniqueness: true
  validate :source_differs_from_target

  scope :recent, -> { order(created_at: :desc, id: :desc) }

  # 解析合并来源的最终保留学员（支持 A→B、B→C 连续合并），未合并返回 nil。
  def self.final_target_for(student)
    source_id = student.is_a?(Student) ? student.id : student
    destinations_for([ source_id ])[source_id]
  end

  # 批量解析合并来源 -> 最终保留学员；只返回已合并的学员 id，供列表与抽屉避免 N+1。
  def self.destinations_for(student_ids)
    ids = Array(student_ids).map(&:to_i).uniq
    return {} if ids.empty?

    cache = includes(:target_student).where(source_student_id: ids).index_by(&:source_student_id)
    loaded_ids = Set.new(ids)
    find_merge = lambda do |id|
      return cache[id] if loaded_ids.include?(id)

      loaded_ids << id
      cache[id] = includes(:target_student).find_by(source_student_id: id)
    end

    ids.each_with_object({}) do |source_id, result|
      merge = find_merge.call(source_id)
      next unless merge

      visited = Set.new([ source_id ])
      target = merge.target_student
      while (next_merge = find_merge.call(target.id))
        break if visited.include?(target.id)

        visited << target.id
        target = next_merge.target_student
      end
      result[source_id] = target
    end
  end

  private
    def source_differs_from_target
      return if source_student_id.blank? || source_student_id != target_student_id

      errors.add(:target_student_id, "不能与被合并学员相同")
    end
end
