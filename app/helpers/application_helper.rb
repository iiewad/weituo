module ApplicationHelper
  # 满分显示成 100 / 105.5 这样的整数优先文本，避免出现 100.0
  def full_score_text(value)
    decimal = value.to_d
    decimal.frac.zero? ? decimal.to_i.to_s : decimal.to_s("F")
  end

  # 班型代码转中文名，忽略无效/已下线的代码
  def genre_labels(codes)
    Array(codes).filter_map { |code| SemesterKlass::GENRE_MAP_REVERSE[code] }
  end

  # 当前校区下当前账号的年级主任班型权限；非年级主任、未选校区或登录页返回空数组。
  def grade_director_genre_labels
    return [] unless Current.user && Current.campuse
    return [] unless Current.user.grade_director_by_campuse_id?(Current.campuse.id)

    genre_labels(Current.user.genre_ids_by_campuse(Current.campuse.id))
  end
end
