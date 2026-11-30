# 复用 Admin::AttendancesController#mark 的全部业务校验，只把回跳落点与行 partial 换成手机版
class Mobile::AttendancesController < Admin::AttendancesController
  include MobileFlow

  private
    def attendance_page_path
      attendance_mobile_semester_klass_path(@sk, course_id: @course&.id)
    end

    def attendance_row_partial
      "mobile/attendances/attendance_row"
    end

    def attendance_cell_partial
      nil
    end

    def attendance_flash_partial
      "mobile/shared/flash"
    end
end
