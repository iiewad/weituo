require "test_helper"
require "logger"

class SeedImporter::RealAutumnImportTest < ActiveSupport::TestCase
  Importer = SeedImporter::RealAutumn

  test "build_plan 完成别名补充、班型回退、重复单元格识别与统计" do
    importer = Importer.new(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grades_by_level: {}, subjects_by_name: {},
      timetable_rows: timetable_rows, roster_rows: roster_rows,
      calendar_sessions: fake_sessions, logger: Logger.new(IO::NULL)
    )

    plan = importer.build_plan

    assert_equal 5, plan.stats[:classes]
    assert_equal 5, plan.stats[:saturday_classes]
    assert_equal 0, plan.stats[:sunday_classes]
    assert_equal 85, plan.stats[:courses]
    assert_equal 2, plan.stats[:teachers]
    assert_equal 1, plan.stats[:roster_teachers]
    assert_equal 1, plan.stats[:supplement_teachers]
    assert_equal 3, plan.stats[:time_slots]
    assert_equal 2, plan.stats[:classrooms]
    assert_equal 34, plan.stats[:calendar_entries]
    assert_equal({ "TG" => 2, "JY" => 3 }, plan.stats[:genre_counts])
    assert_equal({ 7 => 4, 9 => 1 }, plan.stats[:grade_counts])

    supplement = plan.teachers.find(&:supplement)
    assert_equal [ "化学", "李" ], [ supplement.subject_name, supplement.name ]
    assert_equal [ 9 ], supplement.grade_levels
    assert_equal [ "TG" ], supplement.genres

    assert_equal 1, plan.duplicates.size
    assert_equal 2, plan.duplicates.first[:cell_refs].size
    assert_equal "saturday", plan.duplicates.first[:weekday]
    assert_includes plan.duplicates.first[:raw], "七数精"
    assert_includes plan.warnings, "名单无 化学 李，作为课表补充教师"
    assert(plan.warnings.any? { |warning| warning.include?("无班型") && warning.include?("九化") })

    jy_seqs = plan.units.select { |unit| unit.genre == "JY" }.map(&:seq).sort
    assert_equal [ 1, 2, 3 ], jy_seqs
    assert(plan.units.none? { |unit| unit.seq.to_s.include?("4") })
  end

  test "Persister 重建班级与校历、同步配置并保持幂等" do
    campuse = campuses(:campuse_1)
    semester = semesters(:semester_current)
    plan = Importer::Plan.new(
      units: persist_units, teachers: persist_teacher_specs, sessions: fake_sessions,
      splits: [], multi_teacher_cells: [], duplicates: [], warnings: [], stats: {}
    )
    persister = Importer::Persister.new(campuse:, semester:, plan:, logger: Logger.new(IO::NULL))

    stats = persister.call

    assert_equal 3, stats[:classes]
    assert_equal 51, stats[:courses]
    assert_equal 34, stats[:calendar_entries]
    assert_equal 17, stats[:saturday_sessions]
    assert_equal 17, stats[:sunday_sessions]
    assert_equal 14, stats[:real_time_slots]
    assert_equal 3, stats[:time_slots_parsed]
    assert_equal 11, stats[:time_slots_base]
    assert_empty stats[:time_slots_overlap]
    assert_equal 3, stats[:time_slots_added].size
    assert_equal 11, stats[:time_slots_base_only].size
    assert_empty stats[:unmatched_time_slots]
    assert_equal 2, stats[:real_classrooms]
    assert stats[:students].between?(30, 60)
    assert_equal 0, stats[:attendances]
    assert_equal 51, stats[:started_courses] + stats[:planned_courses]

    student_sizes = SemesterKlass.where(semester_id: semester.id)
      .map { |klass| klass.klass_students.active.count }
    assert_equal 3, student_sizes.size
    assert(student_sizes.all? { |size| size.between?(10, 20) }, "每班应为 10-20 名学员：#{student_sizes}")
    assert_equal stats[:students], student_sizes.sum
    assert_equal student_sizes.min, stats[:student_min]
    assert_equal student_sizes.max, stats[:student_max]
    assert_equal stats[:students], stats[:student_grade_counts].values.sum
    assert_equal 3, semester.semester_klasses.count
    assert_equal 1, campuse.time_slots.where(start_time: "08:30", end_time: "10:00").count
    math_tg = SemesterKlass.find_by!(semester:, grade_id: grades(:grade_7).id, subject_id: subjects(:math).id, genre: "TG")
    assert_equal 17, math_tg.courses.count
    assert_equal Date.current - 10.weeks, math_tg.courses.find_by(seq: 1).start_date
    assert_equal 11, math_tg.courses.where.not(start_date: nil).count
    assert_equal 6, math_tg.courses.where(start_date: nil).count
    assert_equal 30, campuse.classrooms.find_by!(name: "教室1").capacity
    assert_nil campuse.classrooms.find_by!(name: "教室2").capacity
    assert_equal [ 17 ], GradeSubject.where(campuse:, semester:).distinct.pluck(:times)

    teacher = campuse.teachers.find_by!(subject: subjects(:math), name: "张")
    assert_equal [ grades(:grade_7).id ], teacher.grade_ids
    assert_equal [ "TG" ], teacher.genre_ids
    supplement = campuse.teachers.find_by!(subject: subjects(:math), name: "补")
    assert_equal [ grades(:grade_9).id ], supplement.grade_ids
    assert_equal [ "XQ" ], supplement.genre_ids

    first_class_ids = semester.semester_klasses.order(:id).pluck(:id)
    first_student_count = campuse.students.count
    second_stats = persister.call

    assert_equal 3, second_stats[:classes]
    assert_equal 51, second_stats[:courses]
    assert_equal 34, second_stats[:calendar_entries]
    assert_equal stats[:students], second_stats[:students]
    assert_equal stats[:student_min], second_stats[:student_min]
    assert_equal stats[:student_max], second_stats[:student_max]
    assert_equal first_student_count, campuse.students.count, "幂等重跑不应累积导入学员"
    second_sizes = SemesterKlass.where(semester_id: semester.id)
      .map { |klass| klass.klass_students.active.count }
    assert_equal student_sizes.sort, second_sizes.sort
    assert_equal 3, semester.semester_klasses.count
    refute_equal first_class_ids, semester.semester_klasses.order(:id).pluck(:id)
    assert_equal 1, campuse.classrooms.where(name: "教室1").count
    assert_equal 1, campuse.teachers.where(subject: subjects(:math), name: "张").count
  end

  test "缺少真实数据文件时报错" do
    importer = Importer.new(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grades_by_level: {}, subjects_by_name: {},
      timetable_path: Rails.root.join("tmp/does-not-exist.xlsx").to_s,
      roster_path: Rails.root.join("tmp/does-not-exist-roster.xlsx").to_s,
      calendar_path: Rails.root.join("tmp/does-not-exist-calendar.xlsx").to_s,
      logger: Logger.new(IO::NULL)
    )

    assert_raises(Importer::ImportError) { importer.build_plan }
  end

  private
    def timetable_rows
      [
        [ "2026秋季周六课表" ],
        [ "时段", "教室1", "教室2" ],
        [ "08:30-10:00", "七数提1（王）", "七数精（王）" ],
        [ "10:10-11:40", "七数精（王）", "九化（李）" ],
        [ "13:30-15:00", "七数（王）", "" ]
      ]
    end

    def roster_rows
      [
        [ "教师任课情况明细" ],
        [ "姓名", "科目", nil, nil, nil, nil, nil ],
        [ nil, nil, "七", "八", "九", "提高", "精英" ],
        [ "王", "数学", "1", "", "", "1", "1" ]
      ]
    end

    def fake_sessions
      start = Date.current - 10.weeks
      (1..Importer::TOTAL_SESSIONS).flat_map do |seq|
        saturday = start + (seq - 1).weeks
        [
          Importer::Session.new(seq:, day_type: "saturday", date: saturday, source: "测试", note: nil),
          Importer::Session.new(seq:, day_type: "sunday", date: saturday + 1.day, source: "测试", note: nil)
        ]
      end
    end

    def persist_units
      [
        persist_unit,
        persist_unit(
          cell_ref: "C4", weekday: "sunday", phase: 2, grade_level: 8, subject_name: "英语",
          genre: "JY", teacher_tag: "王", teacher_name: "王", room_name: "教室2", room_capacity: nil,
          start_time: "10:10", end_time: "11:40", raw: "八英精1（王）"
        ),
        persist_unit(
          cell_ref: "B5", grade_level: 9, genre: "XQ", teacher_tag: "补", teacher_name: "补",
          supplement_teacher: true, start_time: "13:30", end_time: "15:00", raw: "九数兴1（补）"
        )
      ]
    end

    def persist_unit(overrides = {})
      Importer::Unit.new({
        weekday: "saturday", phase: 1, cell_ref: "B3", room_name: "教室1", room_capacity: 30,
        grade_level: 7, subject_name: "数学", genre: "TG", seq: 1, seq_hint: 1,
        teacher_tag: "张", teacher_name: "张", secondary_tags: [], supplement_teacher: false,
        start_time: "08:30", end_time: "10:00", time_source: "row", raw: "七数提1（张）"
      }.merge(overrides))
    end

    def persist_teacher_specs
      [
        Importer::TeacherSpec.new(subject_name: "数学", name: "张", grade_levels: [ 7 ], genres: [ "TG" ], supplement: false),
        Importer::TeacherSpec.new(subject_name: "英语", name: "王", grade_levels: [ 8 ], genres: [ "JY" ], supplement: false),
        Importer::TeacherSpec.new(subject_name: "数学", name: "补", grade_levels: [ 9 ], genres: [ "XQ" ], supplement: true)
      ]
    end
end
