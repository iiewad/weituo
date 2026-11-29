class Admin::RenewalReportsController < AdminController
  def index
    @report = renewal_report
    @semesters = Current.campuse.semesters.order(seq: :desc)
    @summary = @report.summary
  end

  def export
    report = renewal_report

    send_data RenewalSheet.new(report:).to_xlsx,
      filename: "续报统计总表-#{report.semester.name}-#{Current.campuse.name}.xlsx",
      type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      disposition: "attachment"
  end

  private
    def renewal_report
      RenewalReport.new(campuse: Current.campuse, semester:, grade_ids: allowed_grade_ids)
    end

    def semester
      @semester ||= Current.campuse.semesters.find_by(id: params[:semester_id]) || Current.semester
    end
end
