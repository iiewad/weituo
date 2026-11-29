# 年级主任班级归属异步任务的执行记录：用户管理页展示最近状态，失败后可一键重试。
# 任务本身仍由 Solid Queue 执行；这张表只保存本次执行的目标与结果，开发/测试环境也能查到。
class GradeDirectorSyncRun < ApplicationRecord
  JOB_TYPES = {
    "assignment" => "班级归属分配",
    "cleanup" => "班级归属清理"
  }.freeze

  STATUSES = {
    "pending" => "排队中",
    "running" => "执行中",
    "succeeded" => "已完成",
    "failed" => "失败"
  }.freeze

  belongs_to :user
  belongs_to :actor, class_name: "User", optional: true

  validates :job_type, inclusion: { in: JOB_TYPES.keys }
  validates :status, inclusion: { in: STATUSES.keys }

  scope :recent, -> { order(created_at: :desc, id: :desc) }

  # 统一入口：先落执行记录再入队，页面能立即看到「排队中」。
  def self.enqueue!(user:, job_type:, params: {}, actor: Current.user)
    run = create!(user:, job_type:, status: "pending", params:, actor:)
    run.enqueue_later!
    run
  end

  def job_type_label
    JOB_TYPES.fetch(job_type, job_type)
  end

  def status_label
    STATUSES.fetch(status, status)
  end

  def failed?
    status == "failed"
  end

  def enqueue_later!
    job_class.perform_later(id)
  end

  # 失败重试：沿用原任务参数新建一条记录，保留失败历史。
  def retry!
    self.class.enqueue!(user:, job_type:, params: params || {}, actor: Current.user)
  end

  def start!
    update!(status: "running", started_at: Time.current, error_message: nil)
  end

  def succeed!
    update!(status: "succeeded", finished_at: Time.current, error_message: nil)
  end

  def fail!(error)
    update!(
      status: "failed",
      finished_at: Time.current,
      error_message: "#{error.class}: #{error.message}".truncate(500)
    )
  end

  private
    def job_class
      job_type == "cleanup" ? GradeDirectorClassCleanupJob : GradeDirectorClassAssignmentJob
    end
end
