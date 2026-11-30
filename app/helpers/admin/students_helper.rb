module Admin::StudentsHelper
  def student_drawer_frame_id(student)
    "student-drawer-frame-#{student.id}"
  end
end
