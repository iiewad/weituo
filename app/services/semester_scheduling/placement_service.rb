module SemesterScheduling
  # 预留表批量生成 / 加入班级复用的分组班级设置、建班与入班逻辑；
  # 现有 batch_enroll / 预留生成班级的外部行为、文案与测试保持不变。
  class PlacementService
    class << self
      def configured_times(semester, grade, subject, campuse: nil)
        campuse ||= Current.campuse
        campuse.grade_subjects.find_by(
          semester_id: semester.id, grade_id: grade.id, subject_id: subject.id
        )&.times || 16
      end

      # 读取弹窗里该分组自定义的班级信息，缺省时回退到预留本身的取值（现有 batch_enroll 行为）
      def klass_settings_for(sample, settings: {}, campuse: nil)
        campuse ||= Current.campuse
        settings = {} if settings.blank?
        grade = campuse.grades.find_by(id: settings[:grade_id]) || sample.grade
        genre = settings[:genre].presence_in(SemesterKlass::GENRE_MAP.values) || sample.genre
        phase = settings[:phase].to_i
        phase = sample.phase unless SemesterKlass::PHASE_PREFIX.key?(phase)
        times = settings[:times].to_i
        times = configured_times(sample.semester, grade, sample.subject, campuse: campuse) if times <= 0
        teacher = campuse.teachers.active.find_by(id: settings[:teacher_id], subject_id: sample.subject_id)
        teacher ||= sample.teacher unless sample.teacher&.archived?
        teacher = nil if teacher && !teacher.covers?(grade.id, genre)

        { grade: grade, genre: genre, phase: phase, times: times, teacher: teacher }
      end

      def create_klass_for(campuse:, user:, semester:, grade:, subject:, genre:, phase:, teacher:,
                           times: nil, classroom: nil, time_slot: nil, day_type: nil,
                           source_semester_klass: nil, seq: nil)
        times ||= configured_times(semester, grade, subject, campuse: campuse)
        seq ||= SemesterKlass.next_seq(
          campuse_id: campuse.id, semester_id: semester.id,
          grade_id: grade.id, subject_id: subject.id, genre: genre, phase: phase
        )
        SemesterKlass.create!(
          semester: semester, campuse: campuse, grade: grade, subject: subject,
          teacher: teacher, genre: genre, phase: phase, created_by: user,
          grade_director: GradeDirectorClassOwnership.owner_for(campuse.id, grade.id, genre),
          seq: seq, times: times, classroom: classroom, time_slot: time_slot,
          day_type: day_type, source_semester_klass: source_semester_klass
        )
      end

      # 学员年级与班级年级一致才可进班：未升级跳过并保持待分班；同学期已在同科目其他班仍加入并提醒；
      # 与同学期其他班时段冲突的也一并加入，返回冲突名单供黄色警告提示，请后续手动调整。
      # 返回 [已加入, 年级不符跳过, 同科目重复加入, 时段冲突已加入, 未能加入]
      def enroll(klass, reservations)
        enrolled = 0
        grade_skipped = 0
        subject_conflicts = []
        conflict_labels = []
        failed = 0
        reservations.each do |reservation|
          if reservation.student.grade_id != klass.grade_id
            grade_skipped += 1
            next
          end

          student = reservation.student
          conflict_names = ScheduleConflict.conflicting_klass_names(student, klass)
          conflict = student.enrolled_in_same_subject?(klass)
          unless student.join_klass(klass, course_seq: 1)
            failed += 1
            next
          end

          subject_conflicts << student.identity_label if conflict
          conflict_labels << "#{student.identity_label}（#{conflict_names.join("、")}）" if conflict_names.any?
          reservation.update!(semester_klass_id: klass.id, teacher: klass.teacher)
          enrolled += 1
        end
        [ enrolled, grade_skipped, subject_conflicts, conflict_labels, failed ]
      end
    end
  end
end
