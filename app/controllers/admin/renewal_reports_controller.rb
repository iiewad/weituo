class Admin::RenewalReportsController < AdminController
  def index
    @report = renewal_report
    @semesters = Current.campuse.semesters.order(seq: :desc)
    # 全部学期时上部汇总卡回落到当前学期；预留明细仍需选择具体学期
    @summary_report = @report.semester ? @report : RenewalReport.new(
      campuse: Current.campuse, semester: Current.semester, grade_ids: allowed_grade_ids
    )
    @summary = @summary_report.summary

    @grade_report = grade_report
    @grade_rows = @grade_report.rows
    @grade_groups = @grade_report.semester_groups
    @grade_summary = @grade_report.summary
  end

  def export
    if semester
      report = renewal_report
      send_data RenewalSheet.new(
        report:,
        grade_report:,
        grade_filter_summary: "学期：#{semester.name}"
      ).to_xlsx,
        filename: "续报统计总表-#{semester.name}-#{Current.campuse.name}.xlsx",
        type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        disposition: "attachment"
    else
      report = grade_report
      send_data GradeReportSheet.new(
        rows: report.rows,
        summary: report.summary,
        campuse: Current.campuse,
        filter_summary: "全部学期"
      ).to_xlsx,
        filename: "年级报表-#{Current.campuse.name}.xlsx",
        type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        disposition: "attachment"
    end
  end

  private
    def renewal_report
      RenewalReport.new(campuse: Current.campuse, semester:, grade_ids: allowed_grade_ids)
    end

    def grade_report
      GradeReport.new(
        campuse: Current.campuse, grade_ids: allowed_grade_ids,
        semester_id: semester&.id
      )
    end

    # 页面首次进入默认当前学期；选择「全部学期」时 semester 为 nil，只展示年级报表
    def semester
      return @semester if defined?(@semester)

      @semester = if params.key?(:semester_id)
        if params[:semester_id] == "all"
          nil
        else
          Current.campuse.semesters.find_by(id: params[:semester_id]) || Current.semester
        end
      else
        Current.semester
      end
    end
end
