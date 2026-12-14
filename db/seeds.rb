# 重建一套覆盖全部功能的演示数据（会清空现有业务数据）。
# 运行：bin/rails db:seed
# 演示账号：admin / user1 / user2 / user3 / director（年级主任），密码均为 password；pending 为未授权账号。

abort "db/seeds.rb 会清空业务数据，仅用于本地与测试环境。" if Rails.env.production?

rng = Random.new(20261117)

puts "清空现有数据…"
[
  ActiveStorage::Attachment, ActiveStorage::VariantRecord, ActiveStorage::Blob,
  ActionText::RichText,
  GradeDirectorAuditLog, GradeDirectorScope, GradeDirectorSyncRun,
  Attendance, Reservation, KlassStudent, Course, SemesterKlass,
  CommunicationNote, StudentReferral, StudentExclusion, Guardian, Student, Teacher, GradeSubject,
  DaySchool, ExamScore, ExamRecord, Exam, SemesterCalendarEntry, Semester,
  UserCampuse, McpCall, McpToken, Session, User,
  Subject, Grade, Classroom, TimeSlot,
  Campuse, School
].each(&:delete_all)

def term_name(date)
  season = case date.month
  when 1..2 then "寒假"
  when 3..6 then "春季"
  when 7..8 then "暑期"
  else "秋季"
  end
  "#{date.year} #{season}学期"
end

def attendance_status(klass_student_status, course_index, student_index, rng)
  if klass_student_status == "out"
    return course_index < 2 ? "normal" : "quit"
  end
  return course_index < 3 ? "normal" : "transfer" if klass_student_status == "transfer"
  return %w[normal normal normal normal absent personal_leave sick_leave filled][student_index % 8] if course_index.zero?

  roll = rng.rand
  if roll < 0.82 then "normal"
  elsif roll < 0.88 then "absent"
  elsif roll < 0.92 then "personal_leave"
  elsif roll < 0.96 then "sick_leave"
  else "filled"
  end
end

puts "创建学校、校区与学期…"
school = School.create!(name: "维拓教育")
campuses = [
  school.campuses.create!(name: "城东校区"),
  school.campuses.create!(name: "城西校区")
]

# 固定演示学年：春 → 暑 → 秋（当前）→ 寒，覆盖今天所在的秋季学期
year = Date.current.year
term_starts = [
  Date.new(year, 3, 1),
  Date.new(year, 7, 1),
  Date.new(year, 9, 1),
  Date.new(year + 1, 1, 1)
]
future_start = term_starts[3]
semesters_by = campuses.to_h do |campuse|
  [ campuse.id, term_starts.each_with_index.map { |start_date, index|
      name = term_name(start_date)
      calendar_type = name.match?(/寒|暑/) ? "daily" : "weekend"
      campuse.semesters.create!(name:, seq: index + 1, current: index == 2, calendar_type:)
  } ]
end
current_semester_by = semesters_by.transform_values { |list| list[2] }

# 校历与课次日期公式对齐：周末学期录入 16 个周六班日期，暑寒学期按天连排
semesters_by.each_value do |semesters|
  semesters.each_with_index do |semester, index|
    start_date = term_starts[index]
    16.times do |i|
      if semester.daily?
        semester.semester_calendar_entries.create!(seq: i + 1, day_type: "all", date: start_date + i)
      else
        semester.semester_calendar_entries.create!(seq: i + 1, day_type: "saturday", date: start_date + ((i + 1) * 7).days)
      end
    end
  end
end

puts "创建时段与教室…"
time_slots_by = {}
classrooms_by = {}
campuses.each do |campuse|
  time_slots_by[campuse.id] = [
    [ "08:30", "10:00" ], [ "10:10", "11:40" ], [ "13:30", "15:00" ], [ "15:10", "16:40" ]
  ].map { |start_time, end_time| campuse.time_slots.create!(start_time:, end_time:) }
  classrooms_by[campuse.id] = [
    [ "A101", 30 ], [ "A102", 25 ], [ "B201", 40 ], [ "B202", 20 ]
  ].map { |name, capacity| campuse.classrooms.create!(name:, capacity:) }
end

puts "创建年级、科目与教师…"
grades_by = campuses.to_h do |campuse|
  [ campuse.id, (7..9).map { |level| campuse.grades.create!(level:, name: "#{level}年级") } ]
end
subjects_by = campuses.to_h do |campuse|
  [ campuse.id, { "数学" => "MATH", "英语" => "ENG", "物理" => "PHY", "化学" => "CHEM" }.to_h { |name, code|
      [ name, campuse.subjects.create!(name:, code:) ]
  } ]
end
curriculums_by = campuses.to_h do |campuse|
  grades = grades_by[campuse.id]
  subjects = subjects_by[campuse.id]
  [ campuse.id, {
    grades[0] => %w[数学 英语],
    grades[1] => %w[数学 英语 物理],
    grades[2] => %w[数学 英语 物理 化学]
  }.transform_values { |names| names.map { |name| subjects[name] } } ]
end
campuses.each do |campuse|
  # 当前学期与下学期都配置年级科目，切换到下学期排班/生成班级时课次有默认值
  [ current_semester_by[campuse.id], semesters_by[campuse.id][3] ].each do |semester|
    curriculums_by[campuse.id].each do |grade, subject_list|
      subject_list.each { |subject| GradeSubject.create!(campuse:, semester:, grade:, subject:, times: 16) }
    end
  end
end

day_schools = campuses.to_h do |campuse|
  [ campuse.id, %w[一中 二中 三中].map { |name| campuse.day_schools.create!(name:) } ]
end

teacher_names = %w[张伟 王芳 李娜 刘洋 陈静 杨磊 赵敏 黄强 周涛 吴丹 徐晶 孙浩 马丽 朱军 胡雪 郭鹏]
teachers = {}
# 城东当前学期会换成真实秋季课表，记下城东的合成教师，导入后改迁引用并删除
synthetic_teacher_ids = Hash.new { |hash, key| hash[key] = [] }
campuses.each_with_index do |campuse, campus_index|
  subjects_by[campuse.id].each_with_index do |(_subject_name, subject), subject_index|
    2.times do |n|
      name = teacher_names[(campus_index * 8 + subject_index * 2 + n) % teacher_names.size]
      teacher = campuse.teachers.create!(
        name:,
        phone: format("137%08d", campus_index * 100 + subject_index * 10 + n + 1),
        subject:
      )
      synthetic_teacher_ids[campuse.id] << teacher.id
      (teachers[[ campuse.id, subject.id ]] ||= []) << teacher
    end
  end
end

puts "创建账号与校区授权…"
admin = User.create!(name: "admin", password: "password")
campuses.each do |campuse|
  UserCampuse.create!(user: admin, school:, campuse:, role: "admin", grade_ids: grades_by[campuse.id].map(&:id))
end

user1 = User.create!(name: "user1", password: "password")
UserCampuse.create!(user: user1, school:, campuse: campuses[0], role: "manager", grade_ids: grades_by[campuses[0].id].first(2).map(&:id))

user2 = User.create!(name: "user2", password: "password")
UserCampuse.create!(user: user2, school:, campuse: campuses[1], role: "manager", grade_ids: grades_by[campuses[1].id].map(&:id))

user3 = User.create!(name: "user3", password: "password")
UserCampuse.create!(user: user3, school:, campuse: campuses[0], role: "manager", grade_ids: [ grades_by[campuses[0].id][2].id ])

# 年级主任：用于演示排除申请的发起与审批链路
director = User.create!(name: "director", password: "password")
UserCampuse.create!(
  user: director, school:, campuse: campuses[0], role: "grade_director",
  grade_ids: [ grades_by[campuses[0].id].first.id ], genre_ids: [ "TG" ]
)

User.create!(name: "pending", password: "password")

puts "创建学员与监护人…"
surnames = %w[张 王 李 赵 刘 陈 杨 黄 周 吴 徐 孙 马 朱 胡 郭 何 高 林 罗 郑 梁 谢 宋 唐 许 韩 冯 邓 曹]
given_names = %w[子涵 雨轩 一凡 欣怡 浩然 思远 佳琪 明哲 梓萱 俊杰 诗涵 天佑 嘉怡 承泽 若曦 博文 雅宁 奕辰 可欣 睿泽]
students_by = {}

campuses.each_with_index do |campuse, campus_index|
  grades_by[campuse.id].each do |grade|
    pool = 24.times.map do |index|
      name = "#{surnames[index % surnames.size]}#{given_names[(index + grade.level + campus_index) % given_names.size]}"
      student = campuse.students.create!(
        name:,
        gender: index.even? ? "male" : "female",
        birthday: Date.new(2021 - grade.level, (index % 12) + 1, (index % 27) + 1),
        phone: format("138%08d", campus_index * 10_000 + grade.level * 1_000 + index),
        grade:,
        layer: "#{(index % 5) + 1}层",
        in_semester: semesters_by[campuse.id].first,
        day_school: day_schools[campuse.id][index % day_schools[campuse.id].size],
        day_school_class_name: "#{grade.level}年级#{(index % 6) + 1}班",
        remark: (index % 7).zero? ? "家长要求每节课后反馈学习情况" : nil
      )
      Guardian.create!(
        student:,
        name: "#{name[0]}建国",
        phone: format("139%08d", campus_index * 10_000 + grade.level * 1_000 + index),
        relationship: "父亲"
      )
      if index.even?
        Guardian.create!(
          student:,
          name: "#{name[0]}丽华",
          phone: format("136%08d", campus_index * 10_000 + grade.level * 1_000 + index),
          relationship: "母亲"
        )
      end
      student
    end
    students_by[[ campuse.id, grade.id ]] = pool
  end
end

# 本学期才入学的学员，用于让新增率不为 0
newcomers_by = {}
campuses.each_with_index do |campuse, campus_index|
  grades_by[campuse.id].each do |grade|
    newcomers_by[[ campuse.id, grade.id ]] = 6.times.map do |index|
      student = campuse.students.create!(
        name: "#{surnames[24 + index]}#{given_names[(index + grade.level) % given_names.size]}",
        gender: index.even? ? "male" : "female",
        birthday: Date.new(2021 - grade.level, (index % 12) + 1, (index % 27) + 1),
        phone: format("135%08d", campus_index * 10_000 + grade.level * 1_000 + index),
        grade:,
        layer: "#{(index % 5) + 1}层",
        in_semester: current_semester_by[campuse.id],
        day_school: day_schools[campuse.id][(index + 1) % day_schools[campuse.id].size],
        day_school_class_name: "#{grade.level}年级#{(index % 6) + 1}班"
      )
      Guardian.create!(
        student:,
        name: "#{student.name[0]}建国",
        phone: format("134%08d", campus_index * 10_000 + grade.level * 1_000 + index),
        relationship: "父亲"
      )
      student
    end
  end
end

puts "创建推荐关系…"
campuses.each do |campuse|
  grades_by[campuse.id].each_with_index do |grade, grade_index|
    referrer_grade = grade_index.zero? ? grade : grades_by[campuse.id][grade_index - 1]
    referrer_pool = students_by[[ campuse.id, referrer_grade.id ]]
    students_by[[ campuse.id, grade.id ]].first(3).each_with_index do |student, index|
      referrer = referrer_pool[(index + 4) % referrer_pool.size]
      next if referrer == student

      StudentReferral.create!(referrer:, referred: student)
    end
  end
end

puts "创建历史、当前与未来学期的班级…"
class_specs_by = curriculums_by.transform_values do |curriculum|
  curriculum.flat_map do |grade, subject_list|
    subject_list.flat_map do |subject|
      specs = [ { grade:, subject:, genre: "TG", seq: 1 } ]
      specs << { grade:, subject:, genre: "JY", seq: 2 } if subject.name == "数学"
      specs
    end
  end
end

rosters = {}
# 同一学期同学科只允许一个班型在班：按 [校区, 学期, 年级, 科目] 记录已被占用的学员
subject_roster_used = Hash.new { |hash, key| hash[key] = Set.new }
classes = []

campuses.each do |campuse|
  semesters_by[campuse.id].each_with_index do |semester, semester_index|
    class_specs_by[campuse.id].each_with_index do |spec, spec_index|
      pool = students_by[[ campuse.id, spec[:grade].id ]]
      key = [ campuse.id, spec[:grade].id, spec[:subject].id, spec[:genre] ]
      roster = rosters[key] ||= pool.rotate(spec_index * 3).first(13 + (spec_index % 4))

      if semester_index.positive?
        leavers = roster.sample(1, random: rng)
        additions = (pool - roster).sample(2, random: rng)
        roster = ((roster - leavers) + additions).first(18)
        rosters[key] = roster
      end

      if semester_index >= 2
        newcomers = newcomers_by[[ campuse.id, spec[:grade].id ]]
        roster = (roster + newcomers.sample(2, random: rng)).uniq
        rosters[key] = roster
      end

      # 留一个没有学员的当前学期班级，用于验证空考勤与添加学员流程
      if semester == current_semester_by[campuse.id] && campuse == campuses[1] && spec[:grade] == grades_by[campuse.id][2] && spec[:subject].name == "化学"
        roster = []
      end

      # 同学期同科目只能在一个班型：剔除已被其它班型占用的学员，并从剩余学员中补足人数
      subject_key = [ campuse.id, semester.id, spec[:grade].id, spec[:subject].id ]
      used = subject_roster_used[subject_key]
      target_size = roster.size
      roster = roster - used.to_a
      fill = (pool - used.to_a - roster).sample([ target_size - roster.size, 0 ].max, random: rng)
      roster = roster + fill
      rosters[key] = roster
      used.merge(roster)

      teacher = teachers[[ campuse.id, spec[:subject].id ]][spec[:genre] == "JY" ? 1 : 0]
      times = case semester_index
      when 3 then 8
      when 2 then 16
      else 6
      end
      # 默认时段/教室；当前学期留空各一个班，用于日历「未设置时段 / 未设置教室」兜底
      time_slot = time_slots_by[campuse.id][spec_index % 4]
      classroom = classrooms_by[campuse.id][spec_index % 4]
      if semester == current_semester_by[campuse.id] && campuse == campuses[1]
        time_slot = nil if spec_index == 1
        classroom = nil if spec_index == 2
      end

      sk = SemesterKlass.create!(
        campuse:, semester:, grade: spec[:grade], subject: spec[:subject],
        teacher:, genre: spec[:genre], seq: spec[:seq], times:, time_slot:, classroom:
      )
      # 给当前学期班级绑定上课日，演示「按校历开课 / 校正」；周末学期按序奇偶分周六 / 周日班
      # 留一个当前学期班级不绑定上课日，验证「未排期」边界
      if semester == current_semester_by[campuse.id] && semester.weekend? && !(campuse == campuses[1] && spec_index == 3)
        sk.update_column(:day_type, spec_index.even? ? "saturday" : "sunday")
      end

      roster.each_with_index do |student, index|
        status = if semester_index >= 1 && index == roster.size - 1
          "out"
        elsif semester_index >= 2 && index == roster.size - 2 && (spec_index % 3).zero?
          "transfer"
        else
          "in"
        end
        KlassStudent.create!(semester_klass: sk, student:, status:)
      end

      classes << [ sk, semester_index ]
    end
  end
end

puts "排课并生成考勤…"
attendance_rows = []

classes.each do |sk, semester_index|
  courses = sk.courses.order(:seq).to_a

  case semester_index
  when 0, 1
    courses.each_with_index do |course, index|
      course.update_column(:start_date, term_starts[semester_index] + ((index + 1) * 7).days)
    end
  when 2
    courses.each_with_index do |course, index|
      date = term_starts[semester_index] + ((index + 1) * 7).days
      course.update_column(:start_date, date) if index < 12 && date <= Date.today
    end
  end

  klass_students = sk.klass_students.to_a
  courses.select { |course| course.start_date.present? }.each_with_index do |course, course_index|
    klass_students.each_with_index do |klass_student, student_index|
      status = attendance_status(klass_student.status, course_index, student_index, rng)
      attendance_rows << {
        course_id: course.id,
        klass_student_id: klass_student.id,
        status: Attendance.statuses[status]
      }
    end
  end
end

attendance_rows.each_slice(1_000) { |rows| Attendance.insert_all(rows) }

# 从来源学期的班级学员生成目标学期预留；每 5 个班留一组已生成状态，每 4 个班留一组教师待定
def seed_reservations(classes, rng, source_index:, target_semester_by:)
  created = 0
  generated = 0

  classes.select { |_sk, semester_index| semester_index == source_index }.each_with_index do |(sk, _semester_index), class_index|
    students = sk.klass_students.where(status: "in").includes(:student).map(&:student)
    next if students.empty?

    target_semester = target_semester_by[sk.campuse.id]
    next_grade = sk.campuse.grades.find_by(level: sk.grade.level + 1) || sk.grade
    target_klass = if (class_index % 5).zero?
      SemesterKlass.find_by(campuse: sk.campuse, semester: target_semester, grade: next_grade, subject: sk.subject, genre: sk.genre)
    end
    teacher = target_klass&.teacher || (class_index % 4 == 3 ? nil : sk.teacher)

    students.sample([ students.size, 4 ].min, random: rng).each do |student|
      reservation = Reservation.find_or_initialize_by(
        student_id: student.id, semester_id: target_semester.id, subject_id: sk.subject_id
      )
      next if reservation.persisted?

      reservation.assign_attributes(
        grade: next_grade, genre: sk.genre, teacher:,
        source_semester: sk.semester, source_semester_klass: sk, semester_klass: target_klass
      )
      next unless reservation.save

      created += 1
      generated += 1 if target_klass
    end
  end

  [ created, generated ]
end

puts "创建预留记录…"
# 上学期 → 当前学期：默认进入预留表即可看到上学期登记的待分班数据
# 当前学期 → 下学期：切换学期后查看/演示生成班级
current_count, current_generated = seed_reservations(classes, rng, source_index: 1, target_semester_by: current_semester_by)
next_count, next_generated = seed_reservations(classes, rng, source_index: 2,
  target_semester_by: semesters_by.transform_values { |list| list[3] })

puts "创建特殊学员排除记录…"
exclusion_campuse = campuses[0]
exclusion_grade = grades_by[exclusion_campuse.id].first
exclusion_pool = students_by[[ exclusion_campuse.id, exclusion_grade.id ]]
current_exclusion_semester = current_semester_by[exclusion_campuse.id]
previous_exclusion_semester = semesters_by[exclusion_campuse.id][1]
future_exclusion_semester = semesters_by[exclusion_campuse.id][3]

create_exclusion = lambda do |semester:, student:, status:, requested_by:, reason:,
                             reviewed_by: nil, review_note: nil, revoked_by: nil, revoke_note: nil|
  StudentExclusion.create!(
    campuse: exclusion_campuse, semester:, student:, status:, requested_by:, reason:,
    reviewed_by:, reviewed_at: reviewed_by ? Time.current : nil, review_note:,
    revoked_by:, revoked_at: revoked_by ? Time.current : nil, revoke_note:
  )
end

# 当前学期：已通过的排除会影响该学期统计报表；待审批的只显示审批中标记
create_exclusion.call(
  semester: current_exclusion_semester, student: exclusion_pool[0], status: "approved",
  requested_by: admin, reviewed_by: admin, review_note: "管理员发起，直接生效",
  reason: "<div><strong>长期请假</strong>：已与家长确认本学期不参与续报统计。</div><div>后续返校再恢复计入。</div>"
)
create_exclusion.call(
  semester: current_exclusion_semester, student: exclusion_pool[1], status: "pending",
  requested_by: director,
  reason: "<div>内部子女，<em>暂不纳入</em>预留口径，等待管理员审批。</div>"
)
# 历史学期：同一学员跨学期排除记录，便于在学员详情查看各学期记录
create_exclusion.call(
  semester: previous_exclusion_semester, student: exclusion_pool[0], status: "approved",
  requested_by: admin, reviewed_by: admin, review_note: "管理员发起，直接生效",
  reason: "<div>上学期长期请假，<strong>仅该学期</strong>不参与统计。</div>"
)
create_exclusion.call(
  semester: previous_exclusion_semester, student: exclusion_pool[2], status: "rejected",
  requested_by: director, reviewed_by: admin, review_note: "材料不足，请补充说明后重新提交",
  reason: "<div>情况说明不充分，申请驳回。</div>"
)
# 未来学期：已撤销的排除，演示撤销后恢复参与计算
create_exclusion.call(
  semester: future_exclusion_semester, student: exclusion_pool[3], status: "revoked",
  requested_by: admin, reviewed_by: admin, review_note: "管理员发起，直接生效",
  revoked_by: admin, revoke_note: "误操作已撤销，恢复参与统计",
  reason: "<div>误登记的排除记录，已撤销。</div>"
)

puts "创建家校沟通记录…"
# 台账名单是「当前学期在班」学员：给大部分在班学员造 1–3 条记录，
# 每 4 人留 1 人从未沟通（台账里显示「未沟通」），另给少量退课学员补历史记录演示跨学期时间线。
communication_templates = [
  [ "wechat", "本月出勤与作业完成情况有下滑", "家长表示会每天检查作业打卡", "每天作业打卡，两周后回访" ],
  [ "phone", "近期连续两次缺勤", "家长确认是校内活动冲突", "安排周末补课并同步课堂重点" ],
  [ "meeting", "阶段测评成绩波动较大", "家长希望了解薄弱科目", "制定下一阶段学习计划并跟踪" ],
  [ "other", "课堂注意力不集中", "家长反映近期作息不规律", "调整座位并每日反馈课堂状态" ],
  [ "wechat", "课后练习完成质量一般", "家长表示会配合督促", "布置分层练习，下次课前检查" ],
  [ "phone", "沟通续报意向", "家长希望先看期末成绩再决定", "成绩出来后再次回访确认" ]
]

campuses.each_with_index do |campuse, campus_index|
  semester = current_semester_by[campuse.id]
  previous_semester = semesters_by[campuse.id][1]
  in_class_ids = KlassStudent.active.joins(:semester_klass)
    .where(semester_klasses: { semester_id: semester.id, campuse_id: campuse.id }, status: "in")
    .distinct.pluck(:student_id)
  roster = Student.where(id: in_class_ids).order(:id).to_a
  managers = campus_index.zero? ? [ admin, user1 ] : [ admin, user2 ]
  director_grade_id = campus_index.zero? ? grades_by[campuse.id].first.id : nil

  roster.each_with_index do |student, index|
    next if index % 4 == 3

    (1 + (index % 3)).times do |note_index|
      channel, issue, feedback, plan = communication_templates[(index + note_index) % communication_templates.size]
      days_ago = index % 3 == 2 ? rng.rand(40..90) : rng.rand(0..25)
      happened_at = days_ago.days.ago.change(min: rng.rand(0..59))
      author = if director_grade_id && student.grade_id == director_grade_id && note_index.zero?
        director
      else
        managers[(index + note_index) % managers.size]
      end

      CommunicationNote.create!(
        student:, campuse:, author:, happened_at:, channel:,
        student_issue: issue, parent_feedback: feedback, school_plan: plan,
        score: ((index + note_index) % 5) + 1,
        semester: days_ago > 30 ? previous_semester : semester,
        guardian: student.guardians.order(:id).first
      )
    end
  end

  # 退课学员的历史记录：不在台账名单里，但能从学员列表的「沟通」抽屉进入时间线查看
  leaver_ids = KlassStudent.active.joins(:semester_klass)
    .where(semester_klasses: { semester_id: semester.id, campuse_id: campuse.id }, status: "out")
    .distinct.pluck(:student_id)
  Student.where(id: leaver_ids).order(:id).first(3).each_with_index do |student, index|
    channel, issue, feedback, plan = communication_templates[(index + 2) % communication_templates.size]
    CommunicationNote.create!(
      student:, campuse:, author: managers[index % managers.size],
      happened_at: rng.rand(45..80).days.ago, channel:,
      student_issue: "退课前沟通：#{issue}", parent_feedback: feedback, school_plan: plan,
      score: ((index + 2) % 5) + 1, semester: previous_semester,
      guardian: student.guardians.order(:id).first
    )
  end
end

puts "导入城东校区 2026 秋季真实课表…"
east_campuse = campuses[0]
east_semester = current_semester_by[east_campuse.id]
begin
  result = SeedImporter::RealAutumn.new(
    campuse: east_campuse, semester: east_semester,
    grades_by_level: grades_by[east_campuse.id].index_by(&:level),
    subjects_by_name: subjects_by[east_campuse.id],
    logger: Rails.logger
  ).import!
  puts result.report_text

  # 城东档案统一为真实课表的 25 位教师：其他学期班级与预留改挂真实教师，再删除合成教师
  removed_ids = synthetic_teacher_ids[east_campuse.id]
  real_pools = east_campuse.teachers.active.where.not(id: removed_ids).group_by(&:subject_id)
  SemesterKlass.where(campuse_id: east_campuse.id).where.not(semester_id: east_semester.id).order(:id).each do |klass|
    pool = real_pools[klass.subject_id]
    klass.update_column(:teacher_id, pool[klass.id % pool.size].id) if pool.present?
  end
  Reservation.joins(:student)
    .where(students: { campuse_id: east_campuse.id }, reservations: { teacher_id: removed_ids })
    .order(:id).each do |reservation|
    pool = real_pools[reservation.subject_id]
    reservation.update_column(:teacher_id, pool[reservation.id % pool.size].id) if pool.present?
  end
  Teacher.where(id: removed_ids).delete_all
  puts "城东其他学期班级与预留已改挂真实教师，合成教师已删除 #{removed_ids.size} 位。"
rescue SeedImporter::RealAutumn::ImportError => e
  warn "真实秋季导入未执行：#{e.message}"
  warn "已保留城东合成秋季数据；把三份 xlsx 放到 tmp/ 后重跑 bin/rails db:seed 即可。"
end

puts <<~SUMMARY
  种子数据已生成：
    学校 #{School.count} 所 / 校区 #{Campuse.count} 个 / 学期 #{Semester.count} 个
    年级 #{Grade.count} 个 / 科目 #{Subject.count} 个 / 教师 #{Teacher.count} 名
    学员 #{Student.count} 名 / 监护人 #{Guardian.count} 名 / 推荐关系 #{StudentReferral.count} 条
    班级 #{SemesterKlass.count} 个 / 课次 #{Course.count} 节 / 考勤 #{Attendance.count} 条
    预留 #{Reservation.count} 条（当前学期 #{current_count} 条、已生成 #{current_generated} 条；下学期 #{next_count} 条、已生成 #{next_generated} 条）
    特殊学员排除 #{StudentExclusion.count} 条（已通过 #{StudentExclusion.approved.count} 条 · 待审批 #{StudentExclusion.pending.count} 条）
    家校沟通记录 #{CommunicationNote.count} 条（近 30 天 #{CommunicationNote.where("happened_at >= ?", 30.days.ago).count} 条）
  账号：admin、user1、user2、user3、director（密码 password）；pending 为未授权账号。
  提示：当前学期的预留表已有上学期登记的待分班数据；另有指向 #{term_name(future_start)} 的预留，在顶栏切换学期后可查看并生成班级；排除审核页可体验发起、审批与撤销；沟通台账可按「仅看近 30 天未沟通」筛出待回访学员。
SUMMARY
