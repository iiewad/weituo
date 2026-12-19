class Campuse < ApplicationRecord
  belongs_to :school

  # 守卫必须声明在所有 dependent: :destroy 关联之前（回调按声明顺序执行），
  # 否则会先级联删子表才被拦截，错误也落在子记录上。
  before_destroy :ensure_destroyable

  # 只有完全空白的校区允许删除；带任何学期或业务数据的校区由 before_destroy 拦截。
  # 关联声明顺序保留以兼容空白校区级联清理用户授权等附属记录：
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
  # 成绩收集页的校区固定口令：4-8 位数字，留空表示关闭收集；改口令即让已打开的平板失效
  validates :score_entry_pin, format: { with: /\A\d{4,8}\z/, message: "需为 4-8 位数字" },
    allow_blank: true, uniqueness: { message: "已被其他校区使用" }

  def history_semesters
    Semester.history(id)
  end

  def current_semester
    Semester.current(id)
  end

  def has_business_data?
    semesters.exists? || students.exists? || semester_klasses.exists? || exams.exists? ||
      student_exclusions.exists? || teachers.exists? || day_schools.exists? ||
      classrooms.exists? || time_slots.exists? || grade_subjects.exists? ||
      grades.exists? || subjects.exists?
  end

  private
    def ensure_destroyable
      return unless has_business_data?

      errors.add(:base, "该校区下仍有学期或学员、班级等业务数据，不能删除")
      throw :abort
    end
end
