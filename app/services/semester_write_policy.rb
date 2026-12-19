# 学年学期写入锁的统一判定：状态由 seq 与校区当前学期实时推导，不依赖 Current 与数据库列。
# - current：当前学期（运营类操作唯一可写）
# - historical：seq < 当前学期 seq 的归档锁定学期（只读）
# - preparing：当前学期的下一学期（仅开学准备类操作可写）
# - future：更晚的未来学期（只读）
class SemesterWritePolicy
  class Denied < StandardError
    attr_reader :semester, :requirement, :record

    def initialize(semester, requirement: :operational, message: nil, record: nil)
      @semester = semester
      @requirement = requirement
      @record = record
      super(message || SemesterWritePolicy.message_for(semester, requirement: requirement))
    end
  end

  class << self
    def status_for(semester)
      return nil if semester.blank?

      current = Semester.effective_current(semester.campuse_id)
      return :future if current.nil?
      return :current if semester.id == current.id
      return :historical if semester.seq < current.seq

      next_semester = current.related_next_semester
      return :preparing if next_semester.present? && semester.id == next_semester.id

      :future
    end

    def current?(semester)
      status_for(semester) == :current
    end

    def operational?(semester)
      current?(semester)
    end

    def historical?(semester)
      status_for(semester) == :historical
    end

    def locked?(semester)
      historical?(semester)
    end

    def preparing?(semester)
      status_for(semester) == :preparing
    end

    def future?(semester)
      status_for(semester) == :future
    end

    def preparable?(semester)
      %i[current preparing].include?(status_for(semester))
    end

    def allows?(semester, requirement = :operational)
      case requirement.to_sym
      when :operational then operational?(semester)
      when :preparation, :preparable then preparable?(semester)
      else false
      end
    end

    def allow!(semester, requirement: :operational, message: nil, record: nil)
      return true if allows?(semester, requirement)

      raise Denied.new(semester, requirement: requirement, message: message, record: record)
    end

    def message_for(semester, requirement: :operational)
      case status_for(semester)
      when :historical
        "该学期已归档锁定，仅可查看，不能修改"
      when :preparing
        "下学期仅支持准备类操作（开班、复制、预留、校历与年级科目配置），不能执行该操作"
      when :future
        if requirement.to_sym == :preparation
          "未来学期只读，仅当前学期和下学期支持准备操作"
        else
          "未来学期只读，仅当前学期支持该操作"
        end
      when :current
        ""
      else
        "该学期不可操作"
      end
    end
  end
end
