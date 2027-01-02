# 重建一套覆盖全部功能的演示数据（会清空现有业务数据）。
# 运行：bin/rails db:seed
# 演示账号：admin（超级管理员）、manager（管理员）、user7~user9（7~9 年级提高/精英班年级主任）、
# user7s~user9s（7~9 年级创/兴/超班年级主任），密码均为 password。

abort "db/seeds.rb 会清空业务数据，仅用于本地与测试环境。" if Rails.env.production?

rng = Random.new(20261117)

puts "清空现有数据…"
[
  ActiveStorage::Attachment, ActiveStorage::VariantRecord, ActiveStorage::Blob,
  ActionText::RichText,
  GradeDirectorAuditLog, GradeDirectorScope, GradeDirectorSyncRun,
  Attendance, MakeupAttendance, Reservation, KlassStudent, Course, SemesterKlass,
  Classroom, TimeSlot,
  CommunicationNote, StudentReferral, StudentExclusion, StudentMerge, Guardian, Student, Teacher, GradeSubject,
  DaySchool, ExamScore, ExamRecord, ExamFullScore, ExamGradeCurrent, Exam, SemesterCalendarEntry, Semester,
  UserCampuse, McpCall, McpToken, Session, Ahoy::Event, Ahoy::Visit, User,
  Subject, Grade,
  Campuse, School
].each(&:delete_all)

def term_name(date)
  season = case date.month
  when 1..2 then "寒假"
  when 3..7 then "春季"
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
campuse = school.campuses.create!(name: "城东校区")

current_start = Date.today.beginning_of_month - 2.months
current_end = (current_start + 3.months).end_of_month
previous_end = current_start - 1.day
previous_start = (current_start - 5.months).beginning_of_month
oldest_end = previous_start - 1.day
oldest_start = (previous_start - 5.months).beginning_of_month
future_start = current_end + 1.day
future_end = (future_start + 2.months) - 1.day

# 日期只用来生成演示用的学期名称与课次日期，不再写入学期表；学期/年级/科目按校区各自独立
term_starts = [ oldest_start, previous_start, current_start, future_start ]
semesters = term_starts.each_with_index.map do |start_date, index|
  name = term_name(start_date)
  calendar_type = name.match?(/寒|暑/) ? "daily" : "weekend"
  campuse.semesters.create!(name:, seq: index + 1, current: index == 2, calendar_type:)
end
current_semester = semesters[2]

# 校历与课次日期公式对齐：周末学期录入 16 个周六班日期，暑寒学期一期 / 二期各自连排（二期错开半个月）
semesters.each_with_index do |semester, index|
  start_date = term_starts[index]
  16.times do |i|
    if semester.daily?
      semester.semester_calendar_entries.create!(seq: i + 1, day_type: "phase1", date: start_date + i)
      semester.semester_calendar_entries.create!(seq: i + 1, day_type: "phase2", date: start_date + 16 + i)
    else
      semester.semester_calendar_entries.create!(seq: i + 1, day_type: "saturday", date: start_date + ((i + 1) * 7).days)
    end
  end
end

puts "创建年级、科目与教师…"
grades = (7..9).map { |level| campuse.grades.create!(level:, name: "#{level}年级") }
grades_by_level = grades.index_by(&:level)
subjects = { "数学" => "MATH", "英语" => "ENG", "物理" => "PHY", "化学" => "CHEM" }.to_h do |name, code|
  [ name, campuse.subjects.create!(name:, code:) ]
end
curriculum = {
  grades_by_level[7] => %w[数学 英语],
  grades_by_level[8] => %w[数学 英语 物理],
  grades_by_level[9] => %w[数学 英语 物理 化学]
}.transform_values { |names| names.map { |name| subjects[name] } }
[ current_semester, semesters[3] ].each do |semester|
  # 当前学期与下学期都配置年级科目，切换到下学期排班/生成班级时课次有默认值
  curriculum.each do |grade, subject_list|
    subject_list.each { |subject| GradeSubject.create!(campuse:, semester:, grade:, subject:, times: 16) }
  end
end

day_schools = %w[一中 二中 三中].map { |name| campuse.day_schools.create!(name:) }

teacher_names = %w[张伟 王芳 李娜 刘洋 陈静 杨磊 赵敏 黄强]
teachers = {}
subjects.each_with_index do |(_subject_name, subject), subject_index|
  2.times do |n|
    name = teacher_names[(subject_index * 2 + n) % teacher_names.size]
    teacher = campuse.teachers.create!(
      name:,
      phone: format("137%08d", subject_index * 10 + n + 1),
      subject:
    )
    (teachers[subject.id] ||= []) << teacher
  end
end

puts "创建账号与校区授权…"
all_grade_ids = grades.map(&:id)
admin = User.create!(name: "admin", password: "password")
UserCampuse.create!(user: admin, school:, campuse:, role: "admin", grade_ids: all_grade_ids)

manager = User.create!(name: "manager", password: "password")
UserCampuse.create!(user: manager, school:, campuse:, role: "manager", grade_ids: all_grade_ids)

directors_by_grade = {}
grades.each do |grade|
  main_director = User.create!(name: "user#{grade.level}", password: "password")
  UserCampuse.create!(
    user: main_director, school:, campuse:, role: "grade_director",
    grade_ids: [ grade.id ], genre_ids: %w[TG JY]
  )
  special_director = User.create!(name: "user#{grade.level}s", password: "password")
  UserCampuse.create!(
    user: special_director, school:, campuse:, role: "grade_director",
    grade_ids: [ grade.id ], genre_ids: %w[XZ XQ CC]
  )
  directors_by_grade[grade.id] = [ main_director, special_director ]
end
user7 = directors_by_grade[grades_by_level[7].id].first

puts "创建学员与监护人…"
surnames = %w[张 王 李 赵 刘 陈 杨 黄 周 吴 徐 孙 马 朱 胡 郭 何 高 林 罗 郑 梁 谢 宋 唐 许 韩 冯 邓 曹]
given_names = %w[子涵 雨轩 一凡 欣怡 浩然 思远 佳琪 明哲 梓萱 俊杰 诗涵 天佑 嘉怡 承泽 若曦 博文 雅宁 奕辰 可欣 睿泽]
name_pool = surnames.product(given_names).map(&:join).shuffle(random: rng)
students_by_grade = {}
newcomers_by_grade = {}

grades.each do |grade|
  pool = 80.times.map do |index|
    name = name_pool.shift
    student = campuse.students.create!(
      name:,
      gender: index.even? ? "male" : "female",
      birthday: Date.new(2021 - grade.level, (index % 12) + 1, (index % 27) + 1),
      phone: format("138%08d", grade.level * 1_000 + index),
      grade:,
      layer: "#{(index % 5) + 1}层",
      in_semester: semesters.first,
      day_school: day_schools[index % day_schools.size],
      day_school_class_name: "#{grade.level}年级#{(index % 6) + 1}班",
      remark: (index % 7).zero? ? "家长要求每节课后反馈学习情况" : nil
    )
    Guardian.create!(
      student:,
      name: "#{name[0]}建国",
      phone: format("139%08d", grade.level * 1_000 + index),
      relationship: "父亲"
    )
    if index.even?
      Guardian.create!(
        student:,
        name: "#{name[0]}丽华",
        phone: format("136%08d", grade.level * 1_000 + index),
        relationship: "母亲"
      )
    end
    student
  end
  students_by_grade[grade.id] = pool

  newcomers_by_grade[grade.id] = 6.times.map do |index|
    name = name_pool.shift
    student = campuse.students.create!(
      name:,
      gender: index.even? ? "male" : "female",
      birthday: Date.new(2021 - grade.level, (index % 12) + 1, (index % 27) + 1),
      phone: format("135%08d", grade.level * 100 + index),
      grade:,
      layer: "#{(index % 5) + 1}层",
      in_semester: current_semester,
      day_school: day_schools[(index + 1) % day_schools.size],
      day_school_class_name: "#{grade.level}年级#{(index % 6) + 1}班"
    )
    Guardian.create!(
      student:,
      name: "#{student.name[0]}建国",
      phone: format("134%08d", grade.level * 100 + index),
      relationship: "父亲"
    )
    student
  end
end

puts "创建推荐关系…"
grades.each_with_index do |grade, grade_index|
  referrer_grade = grade_index.zero? ? grade : grades[grade_index - 1]
  referrer_pool = students_by_grade[referrer_grade.id]
  students_by_grade[grade.id].first(3).each_with_index do |student, index|
    referrer = referrer_pool[(index + 4) % referrer_pool.size]
    next if referrer == student

    StudentReferral.create!(referrer:, referred: student)
  end
end

puts "创建历史、当前与未来学期的班级…"
genres = %w[TG JY XZ XQ CC]
class_specs = curriculum.flat_map do |grade, subject_list|
  subject_list.flat_map do |subject|
    genres.map { |genre| { grade:, subject:, genre:, seq: 1 } }
  end
end

rosters = {}
classes = []

semesters.each_with_index do |semester, semester_index|
  # 同一学期同学科只允许一个班型在班：按 [学期, 年级, 科目] 记录已被占用的学员
  used_by_subject = Hash.new { |hash, key| hash[key] = Set.new }

  class_specs.each_with_index do |spec, spec_index|
    grade = spec[:grade]
    subject = spec[:subject]
    genre = spec[:genre]
    genre_index = genres.index(genre)
    used_students = used_by_subject[[ semester.id, grade.id, subject.id ]]
    roster_key = [ grade.id, subject.id, genre ]

    # 留一个没有学员的当前学期班级，用于验证空考勤与添加学员流程
    empty_klass = semester == current_semester && grade.level == 9 && subject.name == "化学" && genre == "TG"

    roster = if empty_klass
      rosters[roster_key] = []
    else
      previous = rosters[roster_key] || []
      previous = previous - previous.sample(1, random: rng) if semester_index.positive? && previous.any?
      previous = previous - used_students.to_a
      pool = students_by_grade[grade.id]
      pool += newcomers_by_grade[grade.id] if semester_index >= 2
      target_size = semester_index >= 2 ? (genre_index.zero? ? 18 : 17) : 16
      candidates = pool - used_students.to_a - previous
      fill_count = [ target_size - previous.size, 0 ].max
      roster = (previous + candidates.sample([ fill_count, candidates.size ].min, random: rng)).first(target_size)
      rosters[roster_key] = roster
      used_students.merge(roster)
      roster
    end

    teacher = teachers[subject.id][genre_index % 2]
    times = case semester_index
    when 3 then 8
    when 2 then 12
    else 6
    end
    grade_director = GradeDirectorClassOwnership.owner_for(campuse.id, grade.id, genre)

    sk = SemesterKlass.create!(
      campuse:, semester:, grade:, subject:,
      teacher:, genre:, seq: spec[:seq], times:, grade_director:
    )
    # 给当前学期班级绑定上课日，演示「按校历开课 / 校正」；周末学期按序奇偶分周六 / 周日班
    if semester == current_semester && semester.weekend?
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

puts "创建重名学员实验数据…"
grade7 = grades_by_level[7]
grade8 = grades_by_level[8]
grade9 = grades_by_level[9]

create_duplicate_student = lambda do |name:, grade:, attrs:, guardian_name:, guardian_phone:|
  student = campuse.students.create!(
    name:,
    grade:,
    gender: "male",
    birthday: Date.new(2021 - grade.level, 6, 1),
    phone: nil,
    layer: "2层",
    in_semester: current_semester,
    day_school: day_schools[0],
    day_school_class_name: "#{grade.level}年级1班",
    **attrs
  )
  Guardian.create!(
    student:,
    name: guardian_name,
    phone: guardian_phone,
    relationship: "父亲"
  )
  student
end

klass_for = lambda do |semester:, grade:, subject_name:, genre:|
  SemesterKlass.find_by!(semester:, grade:, subject: subjects.fetch(subject_name), genre:)
end

# 7 年级「欧阳明轩」：可成功合并的一对（保留方在班、被合并方仅上学期有班，空字段可补全且有字段差异）
mergeable_target = create_duplicate_student.call(
  name: "欧阳明轩", grade: grade7,
  attrs: {
    phone: "13800007001", birthday: Date.new(2013, 3, 15),
    day_school_class_name: "7年级1班"
  },
  guardian_name: "欧阳建国", guardian_phone: "13900007001"
)
mergeable_source = create_duplicate_student.call(
  name: "欧阳明轩", grade: grade7,
  attrs: {
    phone: "13800007002", birthday: Date.new(2013, 5, 20), layer: "3层",
    in_semester: semesters[1], day_school: day_schools[1], day_school_class_name: "7年级2班",
    address: "实验路 1 号", remark: "重名合并实验：待合并档案（可补全住址、备注）"
  },
  guardian_name: "欧阳丽华", guardian_phone: "13900007002"
)
KlassStudent.create!(
  semester_klass: klass_for.call(semester: current_semester, grade: grade7, subject_name: "数学", genre: "TG"),
  student: mergeable_target, status: "in"
)
KlassStudent.create!(
  semester_klass: klass_for.call(semester: semesters[1], grade: grade7, subject_name: "数学", genre: "TG"),
  student: mergeable_source, status: "in"
)
CommunicationNote.create!(
  student: mergeable_source, campuse:, author: admin, happened_at: 6.days.ago.change(hour: 10),
  channel: "phone", note_type: "home_school",
  student_issue: "合并实验：被合并档案的历史沟通记录",
  parent_feedback: "家长确认周末可补课",
  school_plan: "两周后回访",
  score: 2, semester: current_semester, guardian: mergeable_source.guardians.first
)

# 7 年级「司马雨桐」：双方在同一当前学期班级，合并会因班级报名冲突被阻止
conflict_target = create_duplicate_student.call(
  name: "司马雨桐", grade: grade7,
  attrs: { phone: "13800007011", birthday: Date.new(2013, 7, 7), layer: "1层", remark: "重名冲突实验 A" },
  guardian_name: "司马建国", guardian_phone: "13900007011"
)
conflict_source = create_duplicate_student.call(
  name: "司马雨桐", grade: grade7,
  attrs: { phone: "13800007012", birthday: Date.new(2013, 8, 8), layer: "4层", remark: "重名冲突实验 B" },
  guardian_name: "司马丽华", guardian_phone: "13900007012"
)
conflict_klass = klass_for.call(semester: current_semester, grade: grade7, subject_name: "英语", genre: "TG")
KlassStudent.create!(semester_klass: conflict_klass, student: conflict_target, status: "in")
KlassStudent.create!(semester_klass: conflict_klass, student: conflict_source, status: "in")

# 8 年级「上官子墨」：3 份在册档案可做选择与链式合并，另有 1 份已合并并软删除的来源档案
chain_target = create_duplicate_student.call(
  name: "上官子墨", grade: grade8,
  attrs: {
    phone: "13800008001", birthday: Date.new(2014, 2, 10),
    address: "保留地址 1 号", remark: "链式合并保留档案"
  },
  guardian_name: "上官建国", guardian_phone: "13900008001"
)
chain_middle = create_duplicate_student.call(
  name: "上官子墨", grade: grade8,
  attrs: {
    phone: "13800008002", layer: "3层",
    day_school: day_schools[2], day_school_class_name: "8年级3班",
    address: "候选地址 2 号", remark: "链式合并中间档案"
  },
  guardian_name: "上官丽华", guardian_phone: "13900008002"
)
chain_source = create_duplicate_student.call(
  name: "上官子墨", grade: grade8,
  attrs: {
    phone: "13800008003", birthday: Date.new(2014, 8, 8), gender: "female", layer: "5层",
    day_school: nil, day_school_class_name: nil,
    address: "候选地址 3 号", remark: "从未入班，可用于链式合并实验"
  },
  guardian_name: "上官秀英", guardian_phone: "13900008003"
)
chain_deleted = create_duplicate_student.call(
  name: "上官子墨", grade: grade8,
  attrs: { phone: "13800008004", remark: "已合并历史档案（软删除示例）" },
  guardian_name: "上官秀兰", guardian_phone: "13900008004"
)
chain_deleted.soft_delete!
StudentMerge.create!(
  campuse:, source_student: chain_deleted, target_student: chain_target, actor: admin,
  details: {
    "filled_fields" => [],
    "moves" => [],
    "referral_actions" => [],
    "guardian_note" => "演示用已合并档案"
  }
)
KlassStudent.create!(
  semester_klass: klass_for.call(semester: current_semester, grade: grade8, subject_name: "数学", genre: "TG"),
  student: chain_target, status: "in"
)
KlassStudent.create!(
  semester_klass: klass_for.call(semester: current_semester, grade: grade8, subject_name: "英语", genre: "JY"),
  student: chain_middle, status: "in"
)

# 9 年级「端木星辰」：两份都未入班，可从「未入班学员跟进」的重名检查实验合并与迁移沟通记录
followup_source = create_duplicate_student.call(
  name: "端木星辰", grade: grade9,
  attrs: {
    phone: "13800009001", birthday: Date.new(2012, 4, 4),
    day_school: day_schools[1], day_school_class_name: "9年级2班",
    address: "未入班档案 A", remark: "未入班重名实验 A"
  },
  guardian_name: "端木建国", guardian_phone: "13900009001"
)
followup_target = create_duplicate_student.call(
  name: "端木星辰", grade: grade9,
  attrs: {
    phone: "13800009002", layer: "4层",
    day_school: day_schools[2], day_school_class_name: "9年级3班",
    remark: "未入班重名实验 B"
  },
  guardian_name: "端木丽华", guardian_phone: "13900009002"
)
CommunicationNote.create!(
  student: followup_source, campuse:, author: admin, happened_at: 2.days.ago.change(hour: 15),
  channel: "wechat", note_type: "sales", intention: "interested",
  student_issue: "合并实验：未入班重名档案（有意向）",
  parent_feedback: "家长希望先试听再决定",
  school_plan: "本周安排试听",
  semester: current_semester, guardian: followup_source.guardians.first
)

# 9 年级「宇文浩然」：一份当前在班、一份从未入班，可从在班列表实验合并与空字段补全
grade9_target = create_duplicate_student.call(
  name: "宇文浩然", grade: grade9,
  attrs: { phone: "13800009011", birthday: Date.new(2012, 9, 9), address: "保留档案地址" },
  guardian_name: "宇文建国", guardian_phone: "13900009011"
)
grade9_source = create_duplicate_student.call(
  name: "宇文浩然", grade: grade9,
  attrs: {
    phone: "13800009012", layer: "3层", in_semester: semesters[1],
    day_school: day_schools[1], day_school_class_name: "9年级2班",
    address: "来源档案地址（不覆盖保留方）",
    remark: "在班重名实验：被合并档案（补全备注）"
  },
  guardian_name: "宇文丽华", guardian_phone: "13900009012"
)
KlassStudent.create!(
  semester_klass: klass_for.call(semester: current_semester, grade: grade9, subject_name: "数学", genre: "TG"),
  student: grade9_target, status: "in"
)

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
      course.update_column(:start_date, date) if date <= Date.today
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
def seed_reservations(classes, rng, source_index:, target_semester:)
  created = 0
  generated = 0

  classes.select { |_sk, semester_index| semester_index == source_index }.each_with_index do |(sk, _semester_index), class_index|
    students = sk.klass_students.where(status: "in").includes(:student).map(&:student)
    next if students.empty?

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
current_count, current_generated = seed_reservations(classes, rng, source_index: 1, target_semester: current_semester)
next_count, next_generated = seed_reservations(classes, rng, source_index: 2, target_semester: semesters[3])

puts "创建特殊学员排除记录…"
exclusion_grade = grades_by_level[7]
exclusion_pool = students_by_grade[exclusion_grade.id]
current_exclusion_semester = current_semester
previous_exclusion_semester = semesters[1]
future_exclusion_semester = semesters[3]

create_exclusion = lambda do |semester:, student:, status:, requested_by:, reason:,
                             reviewed_by: nil, review_note: nil, revoked_by: nil, revoke_note: nil|
  StudentExclusion.create!(
    campuse:, semester:, student:, status:, requested_by:, reason:,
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
user7_managed_student_ids = KlassStudent.active.joins(:semester_klass)
  .where(semester_klasses: { campuse:, semester: current_exclusion_semester, grade_id: exclusion_grade.id, genre: %w[TG JY] })
  .pluck(:student_id).uniq
pending_student = Student.where(id: user7_managed_student_ids).where.not(id: exclusion_pool[0].id).order(:id).first || exclusion_pool[1]
create_exclusion.call(
  semester: current_exclusion_semester, student: pending_student, status: "pending",
  requested_by: user7,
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
  requested_by: user7, reviewed_by: manager, review_note: "材料不足，请补充说明后重新提交",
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

in_class_ids = KlassStudent.active.joins(:semester_klass)
  .where(semester_klasses: { semester_id: current_semester.id, campuse_id: campuse.id }, status: "in")
  .distinct.pluck(:student_id)
roster = Student.where(id: in_class_ids).order(:id).to_a
student_managers = GradeDirectorAssignment.for_students(roster.map(&:id), campuse:, semester: current_semester)

roster.each_with_index do |student, index|
  next if index % 4 == 3

  authors = [ admin, manager, student_managers[student.id] ].compact.uniq

  (1 + (index % 3)).times do |note_index|
    channel, issue, feedback, plan = communication_templates[(index + note_index) % communication_templates.size]
    days_ago = index % 3 == 2 ? rng.rand(40..90) : rng.rand(0..25)
    happened_at = days_ago.days.ago.change(min: rng.rand(0..59))
    author = authors[(index + note_index) % authors.size]

    CommunicationNote.create!(
      student:, campuse:, author:, happened_at:, channel:,
      student_issue: issue, parent_feedback: feedback, school_plan: plan,
      score: ((index + note_index) % 5) + 1,
      semester: days_ago > 30 ? previous_exclusion_semester : current_semester,
      guardian: student.guardians.order(:id).first
    )
  end
end

# 退课学员的历史记录：不在台账名单里，但能从学员列表的「沟通」抽屉进入时间线查看
leaver_ids = KlassStudent.active.joins(:semester_klass)
  .where(semester_klasses: { semester_id: current_semester.id, campuse_id: campuse.id }, status: "out")
  .distinct.pluck(:student_id)
Student.where(id: leaver_ids).order(:id).first(3).each_with_index do |student, index|
  channel, issue, feedback, plan = communication_templates[(index + 2) % communication_templates.size]
  CommunicationNote.create!(
    student:, campuse:, author: [ admin, manager ][index % 2],
    happened_at: rng.rand(45..80).days.ago, channel:,
    student_issue: "退课前沟通：#{issue}", parent_feedback: feedback, school_plan: plan,
    score: ((index + 2) % 5) + 1, semester: previous_exclusion_semester,
    guardian: student.guardians.order(:id).first
  )
end

puts "创建周测与成绩…"
# 当前学期安排 3 场周测，最后一场设为 7~9 年级当前考试；最后一场故意留部分未录，方便体验补录与成绩表「—」
weekly_exam_specs = [
  { name: "第 1 次周测", days_ago: 21, missing_ratio: 0.02 },
  { name: "第 2 次周测", days_ago: 14, missing_ratio: 0.05 },
  { name: "第 3 次周测", days_ago: 7, missing_ratio: 0.22 }
]
full_score_settings = {
  "数学" => { full_score: 100, converted_full_score: 120 },
  "英语" => { full_score: 100, converted_full_score: 120 },
  "物理" => { full_score: 100, converted_full_score: nil },
  "化学" => { full_score: 100, converted_full_score: nil }
}
score_configs_by_grade = curriculum.to_h do |grade, subject_list|
  configs = subject_list.map do |subject|
    full_score_settings.fetch(subject.name).merge(subject:)
  end
  [ grade.id, configs ]
end

score_student_ids = KlassStudent.active.joins(:semester_klass)
  .where(semester_klasses: { semester_id: current_semester.id, campuse_id: campuse.id })
  .distinct.pluck(:student_id)
score_students_by_grade = Student.where(id: score_student_ids).order(:id).group_by(&:grade_id)

weekly_exams = []
now = Time.current
weekly_exam_specs.each do |spec|
  exam = Exam.create!(
    campuse:, semester: current_semester, name: spec[:name], exam_type: "weekly",
    grade_ids: grades.map(&:id), created_by: admin
  )
  exam.exam_full_scores.delete_all
  score_configs_by_grade.each do |grade_id, configs|
    configs.each do |config|
      exam.exam_full_scores.create!(
        grade_id:, subject: config[:subject], full_score: config[:full_score],
        converted_full_score: config[:converted_full_score]
      )
    end
  end
  weekly_exams << exam
end

weekly_exams.each_with_index do |exam, exam_index|
  spec = weekly_exam_specs[exam_index]
  record_rows = []
  score_rows_by_student = {}

  score_students_by_grade.each do |grade_id, grade_students|
    configs = score_configs_by_grade.fetch(grade_id)
    grade_scores = {}

    grade_students.each do |student|
      scores = {}
      configs.each do |config|
        next if rng.rand < spec[:missing_ratio]

        scores[config[:subject].id] = rng.rand(52..config[:full_score])
      end
      grade_scores[student.id] = scores if scores.any?
    end

    subject_ranks = Hash.new { |hash, key| hash[key] = {} }
    configs.each do |config|
      subject_id = config[:subject].id
      ranked = grade_scores.filter_map do |student_id, scores|
        [ student_id, scores[subject_id] ] if scores.key?(subject_id)
      end.sort_by { |_student_id, score| -score }
      ranked.each_with_index { |(student_id, _score), index| subject_ranks[student_id][subject_id] = index + 1 }
    end

    total_scores = grade_scores.to_h { |student_id, scores| [ student_id, scores.values.sum ] }
    grade_ranks = {}
    total_scores.sort_by { |_student_id, total| -total }
      .each_with_index { |(student_id, _total), index| grade_ranks[student_id] = index + 1 }

    grade_scores.each do |student_id, scores|
      record_rows << {
        exam_id: exam.id, student_id:, grade_id:,
        total_score: total_scores[student_id], grade_rank: grade_ranks[student_id],
        created_at: now, updated_at: now
      }
      score_rows_by_student[student_id] = configs.filter_map do |config|
        score = scores[config[:subject].id]
        next unless score

        converted_full_score = config[:converted_full_score]
        {
          subject_id: config[:subject].id, score:, full_score: config[:full_score],
          converted_score: converted_full_score ? (score * converted_full_score / config[:full_score].to_f).round(2) : nil,
          converted_full_score:, subject_rank: subject_ranks[student_id][config[:subject].id],
          created_at: now, updated_at: now
        }
      end
    end
  end

  ExamRecord.insert_all(record_rows)
  record_ids = ExamRecord.where(exam_id: exam.id).pluck(:student_id, :id).to_h
  score_rows = score_rows_by_student.flat_map do |student_id, rows|
    rows.map { |row| row.merge(exam_record_id: record_ids.fetch(student_id)) }
  end
  score_rows.each_slice(1_000) { |slice| ExamScore.insert_all(slice) }
end

weekly_exams.last.activate!

puts <<~SUMMARY
  种子数据已生成：
    学校 #{School.count} 所 / 校区 #{Campuse.count} 个 / 学期 #{Semester.count} 个
    年级 #{Grade.count} 个 / 科目 #{Subject.count} 个 / 教师 #{Teacher.count} 名
    学员 #{Student.count} 名 / 监护人 #{Guardian.count} 名 / 推荐关系 #{StudentReferral.count} 条
    班级 #{SemesterKlass.count} 个 / 课次 #{Course.count} 节 / 考勤 #{Attendance.count} 条
    周测 #{Exam.where(exam_type: "weekly").count} 场 / 成绩单 #{ExamRecord.count} 条 / 科目成绩 #{ExamScore.count} 条
    预留 #{Reservation.count} 条（当前学期 #{current_count} 条、已生成 #{current_generated} 条；下学期 #{next_count} 条、已生成 #{next_generated} 条）
    特殊学员排除 #{StudentExclusion.count} 条（已通过 #{StudentExclusion.approved.count} 条 · 待审批 #{StudentExclusion.pending.count} 条）
    家校沟通记录 #{CommunicationNote.count} 条（近 30 天 #{CommunicationNote.where("happened_at >= ?", 30.days.ago).count} 条）
  账号：admin（超级管理员）、manager（管理员）、user7/user8/user9（7/8/9 年级提高/精英班主任）、
        user7s/user8s/user9s（7/8/9 年级创/兴/超班主任），密码均为 password。
  提示：当前学期的预留表已有上学期登记的待分班数据；另有指向 #{term_name(future_start)}（下学期）的预留，在预留表可查看并生成班级；历史学期已锁定只读；排除审核页可体验发起、审批与撤销；沟通台账可按「仅看近 30 天未沟通」筛出待回访学员。
  周测与成绩：当前学期已生成 3 场周测（最后一场为 7~9 年级当前考试，部分学员尚未录入），班级详情可切换「成绩表」查看本班周测分数。
  重名实验数据：7 年级「欧阳明轩」（成功合并）、「司马雨桐」（同班冲突）；8 年级「上官子墨」（链式合并 + 已合并示例）；9 年级「端木星辰」（未入班，从跟进页实验）、「宇文浩然」（在班 + 未入班）。
SUMMARY
