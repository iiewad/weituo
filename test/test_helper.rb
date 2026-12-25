ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require_relative "test_helpers/session_test_helper"
require_relative "test_helpers/cache_test_helper"
require_relative "test_helpers/captcha_test_helper"

module ActiveSupport
  class TestCase
    include CacheTestHelper
    include CaptchaTestHelper

    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...

    # 学员批量导入只保留 Excel；测试里仍用 CSV 文本构造行数据，走同一套 import_rows。
    def import_students_text(campuse_id, text, **options)
      rows = text.to_s.split("\n").map { |line| Student.normalize_import_row(line.split(",", -1)) }
      Student.import_rows(campuse_id, rows, **options)
    end

    # 模拟初始部署：清空校区及其全部业务数据。
    # 带数据的校区/学期已被删除保护拦截，这里按外键顺序 delete_all（与 db/seeds.rb 清库同口径，
    # 保留 school / user / session，登录态不受影响）。
    def remove_all_campuses
      [
        GradeDirectorAuditLog, GradeDirectorScope, GradeDirectorSyncRun,
        Attendance, MakeupAttendance, Reservation, KlassStudent, Course, SemesterKlass,
        Classroom, TimeSlot,
        CommunicationNote, StudentReferral, StudentExclusion, Guardian, Student, Teacher, GradeSubject,
        DaySchool, ExamScore, ExamRecord, ExamFullScore, ExamGradeCurrent, Exam, SemesterCalendarEntry, Semester,
        UserCampuse, McpCall, McpToken, Grade, Subject, Campuse
      ].each(&:delete_all)
    end

    # 构造「校区还没有学期」场景：学期及其归属数据被锁定保护删不掉，
    # 测试里按外键顺序 delete_all 绕过回调（保留学员主档，仅解除入学学期引用）。
    def remove_semesters(campuse)
      Student.where(campuse_id: campuse.id).update_all(in_semester_id: nil)
      semester_ids = Semester.where(campuse_id: campuse.id).pluck(:id)
      exam_ids = Exam.where(semester_id: semester_ids).pluck(:id)
      klass_ids = SemesterKlass.where(semester_id: semester_ids).pluck(:id)
      course_ids = Course.where(semester_klass_id: klass_ids).pluck(:id)
      Attendance.where(course_id: course_ids).delete_all
      MakeupAttendance.where(semester_klass_id: klass_ids).delete_all
      KlassStudent.where(semester_klass_id: klass_ids).delete_all
      Course.where(id: course_ids).delete_all
      Reservation.where(semester_id: semester_ids).delete_all
      StudentExclusion.where(semester_id: semester_ids).delete_all
      CommunicationNote.where(semester_id: semester_ids).delete_all
      ExamScore.where(exam_record_id: ExamRecord.where(exam_id: exam_ids).select(:id)).delete_all
      ExamRecord.where(exam_id: exam_ids).delete_all
      ExamFullScore.where(exam_id: exam_ids).delete_all
      ExamGradeCurrent.where(exam_id: exam_ids).delete_all
      Exam.where(id: exam_ids).delete_all
      SemesterKlass.where(id: klass_ids).delete_all
      SemesterCalendarEntry.where(semester_id: semester_ids).delete_all
      GradeSubject.where(semester_id: semester_ids).delete_all
      Semester.where(id: semester_ids).delete_all
    end
  end
end
