# 年级主任授权的「校区 + 年级 + 班型」唯一槽位，由 UserCampuse 的 JSON 授权同步而来。
# 唯一索引保证并发保存时同一槽位只会落到一个主任；业务查询仍以 user_campuses 的 JSON 为准。
class GradeDirectorScope < ApplicationRecord
  belongs_to :user_campuse
  belongs_to :campuse
  belongs_to :grade

  validates :genre, presence: true, inclusion: { in: SemesterKlass::GENRE_MAP.values }
  validates :grade_id, uniqueness: { scope: [ :campuse_id, :genre ] }
end
