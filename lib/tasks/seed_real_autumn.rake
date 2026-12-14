namespace :seed do
  desc "用城东校区 2026 秋季真实课表重建当前学期（默认读 tmp/ 三份 xlsx，可用 TIMETABLE_XLSX / ROSTER_XLSX / CALENDAR_XLSX 覆盖路径）"
  task real_autumn: :environment do
    campuse = Campuse.find_by(name: "城东校区") ||
      abort("未找到城东校区，请先执行 bin/rails db:seed 生成演示数据。")
    semester = campuse.semesters.find_by(current: true) ||
      abort("城东校区没有当前学期，请先在学期管理里设置当前学期。")

    result = SeedImporter::RealAutumn.new(
      campuse:, semester:,
      grades_by_level: campuse.grades.index_by(&:level),
      subjects_by_name: campuse.subjects.index_by(&:name),
      timetable_path: ENV["TIMETABLE_XLSX"].presence,
      roster_path: ENV["ROSTER_XLSX"].presence,
      calendar_path: ENV["CALENDAR_XLSX"].presence,
      logger: Rails.logger
    ).import!

    puts result.report_text
  rescue SeedImporter::RealAutumn::ImportError => e
    abort "真实秋季导入失败：#{e.message}"
  end
end
