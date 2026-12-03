namespace :ai_test do
  desc "创建/重置供 AI 自动化测试使用的多权限账号（幂等，需先执行 db:seed）"
  task create_accounts: :environment do
    if Rails.env.production? && ENV["ALLOW_AI_TEST_ACCOUNTS"] != "1"
      abort "拒绝在生产环境创建测试账号；如确需创建，请设置 ALLOW_AI_TEST_ACCOUNTS=1。"
    end

    school = School.order(:id).first
    abort "未找到学校，请先执行 bin/rails db:seed 生成演示数据。" unless school

    campuses = school.campuses.order(:id).to_a
    abort "未找到校区，请先执行 bin/rails db:seed 生成演示数据。" if campuses.empty?

    east = campuses.first
    west = campuses[1] || east
    password = "password"
    accounts = []

    grade_ids = lambda do |campuse, levels|
      levels.map do |level|
        campuse.grades.find_by(level:)&.id || abort("校区 #{campuse.name} 缺少 #{level} 年级，请先执行 bin/rails db:seed。")
      end
    end

    upsert = lambda do |name:, grants:, archived: false|
      user = User.find_or_initialize_by(name:)
      user.password = password if user.new_record?
      user.guide_completed_at ||= Time.current unless archived
      user.archived_at = archived ? Time.current : nil
      user.save!

      user.user_campuses.destroy_all
      grants.each do |grant|
        user.user_campuses.create!(
          campuse: grant[:campuse], role: grant[:role],
          grade_ids: grant[:grade_ids], genre_ids: grant[:genre_ids]
        )
      end

      accounts << { name: name, grants: grants, archived: archived }
      user
    end

    upsert.call(
      name: "ai_admin",
      grants: campuses.map { |campuse| { campuse: campuse, role: "admin", grade_ids: grade_ids.call(campuse, [ 7, 8, 9 ]), genre_ids: [] } }
    )
    upsert.call(
      name: "ai_manager",
      grants: [ { campuse: east, role: "manager", grade_ids: grade_ids.call(east, [ 7, 8, 9 ]), genre_ids: [] } ]
    )
    upsert.call(
      name: "ai_manager_limited",
      grants: [ { campuse: east, role: "manager", grade_ids: grade_ids.call(east, [ 8 ]), genre_ids: [] } ]
    )
    upsert.call(
      name: "ai_manager_genre",
      grants: [ { campuse: west, role: "manager", grade_ids: grade_ids.call(west, [ 7 ]), genre_ids: [ "JY" ] } ]
    )
    upsert.call(
      name: "ai_director",
      grants: [ { campuse: east, role: "grade_director", grade_ids: grade_ids.call(east, [ 9 ]), genre_ids: [ "TG" ] } ]
    )
    upsert.call(name: "ai_pending", grants: [])
    upsert.call(
      name: "ai_archived",
      grants: [ { campuse: west, role: "manager", grade_ids: grade_ids.call(west, [ 7 ]), genre_ids: [] } ],
      archived: true
    )

    puts "AI 测试账号已就绪（密码统一为 #{password}）："
    accounts.each do |account|
      if account[:grants].empty?
        puts format("  %-20s 无校区授权（登录会被退回登录页）", account[:name])
        next
      end

      detail = account[:grants].map do |grant|
        grades = Grade.where(id: grant[:grade_ids]).order(:level).pluck(:name).join("、")
        genres = grant[:genre_ids].filter_map { |code| SemesterKlass::GENRE_MAP_REVERSE[code] }
        range = [ "年级：#{grades}", ("班型：#{genres.join("、")}" if genres.any?) ].compact.join("；")
        "#{grant[:campuse].name} / #{UserCampuse::ROLES[grant[:role].to_sym]} / #{range}"
      end.join("；")
      suffix = account[:archived] ? "（已存档）" : ""
      puts format("  %-20s %s%s", account[:name], detail, suffix)
    end
    puts "登录地址：/session/new（手机端 /m/login）。"
  end
end
