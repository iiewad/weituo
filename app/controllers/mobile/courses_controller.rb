# 复用 Admin::CoursesController#start 的开课校验与考勤生成，只把回跳换成手机考勤页
class Mobile::CoursesController < Admin::CoursesController
  include MobileFlow

  private
    def course_page_path
      attendance_mobile_semester_klass_path(@sk, course_id: @course&.id)
    end
end
