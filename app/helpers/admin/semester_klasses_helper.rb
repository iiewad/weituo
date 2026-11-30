module Admin::SemesterKlassesHelper
  # 三个抽屉共用一个按需加载端点；frame id 必须各自唯一，避免 Turbo 命中错误抽屉
  def klass_drawer_frame_id(kind, klass = nil)
    "klass-drawer-frame-#{kind}-#{klass&.id || "new"}"
  end

  def klass_drawer_src(kind, klass = nil)
    drawer_admin_semester_klasses_path(kind:, id: klass&.id)
  end
end
