namespace :grade_director do
  desc "按旧 created_by 归属和当前授权回填 semester_klasses.grade_director_id；DRY_RUN=1 只统计不写入"
  task backfill_ownership: :environment do
    dry_run = ENV["DRY_RUN"].present?
    count = GradeDirectorClassOwnership.backfill!(dry_run:)
    action = dry_run ? "可回填" : "已回填"
    puts "#{action} #{count} 个班级的 grade_director_id"
    puts "这是 dry-run，未写入数据库" if dry_run
  end
end
