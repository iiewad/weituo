module Admin::DashboardsHelper
  def grade_director_overview_drawer_id(section, student)
    "gd-overview-#{section.key}-student-#{student.id}"
  end

  def grade_director_overview_drawer_frame_id(section, student)
    "gd-overview-#{section.key}-frame-#{student.id}"
  end
end
