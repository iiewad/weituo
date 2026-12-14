require "digest"

module SeedImporter
  # 为班级生成确定性的合成学员：每班 10-20 名，人数/姓名/性别由班级稳定键哈希决定，
  # 与数据库自增 id 无关，重复重建结果一致；供 seeds 合成段与 real_autumn 导入器共用。
  module StudentFiller
    MIN_SIZE = 10
    MAX_SIZE = 20
    # 导入器生成学员的备注标记：重跑导入前据此清理上一轮生成、且已无在班记录的学员
    IMPORT_REMARK = "课表导入学员"

    SURNAMES = %w[
      张 王 李 赵 刘 陈 杨 黄 周 吴 徐 孙 马 朱 胡 郭 何 高 林 罗
      郑 梁 谢 宋 唐 许 韩 冯 邓 曹 沈 韦 蒋 傅 钟 卢 汪 戴 崔 任
    ].freeze
    GIVEN_CHARS = %w[
      子 涵 雨 轩 一 凡 欣 怡 浩 然 思 远 佳 琪 明 哲 梓 萱 俊 杰
      诗 天 佑 嘉 承 泽 若 曦 博 文 雅 宁 奕 辰 可 睿 宇 航 志 强
    ].freeze

    module_function

    # 班级稳定键：不依赖自增 id，重建后同一业务班得到同一人数与同一批学员
    def stable_key(campuse:, semester:, grade:, subject:, genre:, seq:, phase:)
      [ campuse.name, semester.name, grade.level, subject&.name, genre, seq, phase ].join("|")
    end

    def klass_key(klass)
      stable_key(
        campuse: klass.campuse, semester: klass.semester, grade: klass.grade,
        subject: klass.subject, genre: klass.genre, seq: klass.seq, phase: klass.phase
      )
    end

    def target_size(key)
      MIN_SIZE + Digest::MD5.hexdigest(key)[0, 8].to_i(16) % (MAX_SIZE - MIN_SIZE + 1)
    end

    # 把班级补足到目标人数；已有在班学员已达到目标时不动，返回本次新建人数。
    def fill!(klass, remark: nil)
      key = klass_key(klass)
      target = target_size(key)
      existing = klass.klass_students.active.count
      missing = target - existing
      return 0 if missing <= 0

      missing.times do |offset|
        student = build_student(klass, key, existing + offset, remark:)
        KlassStudent.create!(semester_klass: klass, student:, status: :in)
      end
      missing
    end

    # 清理导入器上一轮生成、且当前没有任何在班记录的学员（班级重建后其入班记录已级联删除）；
    # 有其他班在班记录的一律保留，避免误删被复用到别处的学员。
    def purge_imported!(campuse)
      scope = Student.where(campuse_id: campuse.id, remark: IMPORT_REMARK)
      in_class_ids = KlassStudent.active.where(student_id: scope.select(:id)).distinct.pluck(:student_id)
      scope.where.not(id: in_class_ids).find_each(&:destroy!)
    end

    def build_student(klass, key, index, remark: nil)
      seed = Digest::MD5.hexdigest("#{key}|#{index}")
      given = "#{GIVEN_CHARS[seed[0, 8].to_i(16) % GIVEN_CHARS.size]}#{GIVEN_CHARS[seed[8, 8].to_i(16) % GIVEN_CHARS.size]}"
      klass.campuse.students.create!(
        name: "#{SURNAMES[seed[16, 8].to_i(16) % SURNAMES.size]}#{given}",
        gender: index.even? ? "male" : "female",
        birthday: Date.new(2021 - klass.grade.level, (index % 12) + 1, (index % 27) + 1),
        phone: format("199%08d", seed[0, 8].to_i(16) % 100_000_000),
        grade: klass.grade,
        layer: "#{(index % 5) + 1}层",
        remark:
      )
    end
  end
end
