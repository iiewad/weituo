class Campuse < ApplicationRecord
  belongs_to :school

  # 删除校区时级联删除全部下属资源；声明顺序即删除顺序，须满足外键约束：
  # 班级依赖教师，学员依赖日校，所以先删班级、学员，再删教师、日校；
  # 年级科目配置 / 预留率规则依赖学期/年级/科目，须先于它们删除；学期删除会带走预留记录
  has_many :reserve_rate_rules, dependent: :destroy
  has_many :semester_klasses, dependent: :destroy
  has_many :students, dependent: :destroy
  has_many :student_exclusions, dependent: :destroy
  has_many :teachers, dependent: :destroy
  has_many :day_schools, dependent: :destroy
  has_many :classrooms, dependent: :destroy
  has_many :time_slots, dependent: :destroy
  has_many :user_campuses, dependent: :destroy
  has_many :users, through: :user_campuses
  has_many :grade_subjects, dependent: :destroy
  has_many :exams, dependent: :destroy
  has_many :semesters, dependent: :destroy
  has_many :grades, dependent: :destroy
  has_many :subjects, dependent: :destroy

  validates :reserve_min_attendances, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  # 学期交替排课：预留在班学员占比达标阈值（百分比整数 0-100），默认 50%
  validates :reserve_rate_threshold, numericality: {
    only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 100
  }
  # 成绩收集页的校区固定口令：4-8 位数字，留空表示关闭收集；改口令即让已打开的平板失效
  validates :score_entry_pin, format: { with: /\A\d{4,8}\z/, message: "需为 4-8 位数字" },
    allow_blank: true, uniqueness: { message: "已被其他校区使用" }

  def history_semesters
    Semester.history(id)
  end

  def current_semester
    Semester.current(id)
  end
end
