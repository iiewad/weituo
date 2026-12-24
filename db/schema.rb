# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_24_120000) do
  create_table "action_text_rich_texts", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.string "name", null: false
    t.text "body", size: :long
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["record_type", "record_id", "name"], name: "index_action_text_rich_texts_uniqueness", unique: true
  end

  create_table "active_storage_attachments", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "ahoy_events", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "visit_id"
    t.bigint "user_id"
    t.string "name"
    t.json "properties"
    t.datetime "time"
    t.index ["name", "time"], name: "index_ahoy_events_on_name_and_time"
    t.index ["user_id"], name: "index_ahoy_events_on_user_id"
    t.index ["visit_id"], name: "index_ahoy_events_on_visit_id"
  end

  create_table "ahoy_visits", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.string "visit_token"
    t.string "visitor_token"
    t.bigint "user_id"
    t.string "ip"
    t.text "user_agent"
    t.text "referrer"
    t.string "referring_domain"
    t.text "landing_page"
    t.string "browser"
    t.string "os"
    t.string "device_type"
    t.string "country"
    t.string "region"
    t.string "city"
    t.float "latitude"
    t.float "longitude"
    t.string "utm_source"
    t.string "utm_medium"
    t.string "utm_term"
    t.string "utm_content"
    t.string "utm_campaign"
    t.string "app_version"
    t.string "os_version"
    t.string "platform"
    t.datetime "started_at"
    t.index ["user_id"], name: "index_ahoy_visits_on_user_id"
    t.index ["visit_token"], name: "index_ahoy_visits_on_visit_token", unique: true
    t.index ["visitor_token", "started_at"], name: "index_ahoy_visits_on_visitor_token_and_started_at"
  end

  create_table "attendances", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "course_id", null: false
    t.bigint "klass_student_id"
    t.integer "status", default: 1, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "marked_by_id"
    t.bigint "transfer_target_klass_id"
    t.string "status_before_transfer"
    t.index ["course_id", "klass_student_id"], name: "index_attendances_on_course_id_and_klass_student_id", unique: true
    t.index ["klass_student_id", "status"], name: "index_attendances_on_klass_student_id_and_status"
    t.index ["klass_student_id"], name: "index_attendances_on_klass_student_id"
    t.index ["marked_by_id"], name: "index_attendances_on_marked_by_id"
    t.index ["transfer_target_klass_id"], name: "index_attendances_on_transfer_target_klass_id"
  end

  create_table "campuses", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.string "name", null: false
    t.bigint "school_id", null: false
    t.integer "reserve_min_attendances", default: 4, null: false
    t.string "score_entry_pin"
    t.index ["school_id"], name: "index_campuses_on_school_id"
  end

  create_table "classrooms", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.string "name", null: false
    t.integer "capacity"
    t.string "remark"
    t.bigint "campuse_id", null: false
    t.index ["campuse_id"], name: "index_classrooms_on_campuse_id"
  end

  create_table "communication_notes", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "student_id", null: false
    t.bigint "campuse_id", null: false
    t.bigint "semester_id", null: false
    t.bigint "author_id"
    t.bigint "guardian_id"
    t.datetime "happened_at", null: false
    t.string "channel", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "student_issue", null: false
    t.text "parent_feedback", null: false
    t.text "school_plan", null: false
    t.integer "score"
    t.bigint "exam_record_id"
    t.string "note_type", default: "home_school", null: false
    t.string "intention"
    t.index ["author_id"], name: "index_communication_notes_on_author_id"
    t.index ["campuse_id", "happened_at"], name: "index_communication_notes_on_campuse_id_and_happened_at"
    t.index ["campuse_id", "note_type", "happened_at"], name: "index_communication_notes_on_campuse_type_happened_at"
    t.index ["campuse_id"], name: "index_communication_notes_on_campuse_id"
    t.index ["exam_record_id"], name: "index_communication_notes_on_exam_record_id"
    t.index ["guardian_id"], name: "index_communication_notes_on_guardian_id"
    t.index ["semester_id"], name: "index_communication_notes_on_semester_id"
    t.index ["student_id", "happened_at"], name: "index_communication_notes_on_student_id_and_happened_at"
    t.index ["student_id"], name: "index_communication_notes_on_student_id"
  end

  create_table "courses", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "semester_klass_id"
    t.integer "seq", null: false
    t.date "start_date"
    t.bigint "classroom_id"
    t.bigint "time_slot_id"
    t.index ["classroom_id"], name: "index_courses_on_classroom_id"
    t.index ["semester_klass_id", "seq"], name: "index_courses_on_semester_klass_id_and_seq", unique: true
    t.index ["time_slot_id"], name: "index_courses_on_time_slot_id"
  end

  create_table "day_schools", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "campuse_id", null: false
    t.string "name"
    t.index ["campuse_id"], name: "index_day_schools_on_campuse_id"
  end

  create_table "exam_full_scores", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "exam_id", null: false
    t.bigint "grade_id", null: false
    t.bigint "subject_id", null: false
    t.decimal "full_score", precision: 6, scale: 2, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "converted_full_score", precision: 6, scale: 2
    t.index ["exam_id", "grade_id", "subject_id"], name: "index_exam_full_scores_on_exam_id_and_grade_id_and_subject_id", unique: true
    t.index ["exam_id"], name: "index_exam_full_scores_on_exam_id"
    t.index ["grade_id"], name: "index_exam_full_scores_on_grade_id"
    t.index ["subject_id"], name: "index_exam_full_scores_on_subject_id"
  end

  create_table "exam_grade_currents", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "campuse_id", null: false
    t.bigint "grade_id", null: false
    t.bigint "exam_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campuse_id", "grade_id"], name: "index_exam_grade_currents_on_campuse_id_and_grade_id", unique: true
    t.index ["campuse_id"], name: "index_exam_grade_currents_on_campuse_id"
    t.index ["exam_id"], name: "index_exam_grade_currents_on_exam_id"
    t.index ["grade_id"], name: "index_exam_grade_currents_on_grade_id"
  end

  create_table "exam_records", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "exam_id", null: false
    t.bigint "student_id", null: false
    t.bigint "grade_id"
    t.integer "grade_rank"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "total_score", precision: 6, scale: 2
    t.index ["exam_id", "student_id"], name: "index_exam_records_on_exam_id_and_student_id", unique: true
    t.index ["exam_id"], name: "index_exam_records_on_exam_id"
    t.index ["grade_id"], name: "index_exam_records_on_grade_id"
    t.index ["student_id"], name: "index_exam_records_on_student_id"
  end

  create_table "exam_scores", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "exam_record_id", null: false
    t.bigint "subject_id", null: false
    t.decimal "score", precision: 6, scale: 2
    t.decimal "full_score", precision: 6, scale: 2
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "converted_score", precision: 6, scale: 2
    t.decimal "converted_full_score", precision: 6, scale: 2
    t.integer "subject_rank"
    t.index ["exam_record_id", "subject_id"], name: "index_exam_scores_on_exam_record_id_and_subject_id", unique: true
    t.index ["exam_record_id"], name: "index_exam_scores_on_exam_record_id"
    t.index ["subject_id"], name: "index_exam_scores_on_subject_id"
  end

  create_table "exams", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "campuse_id", null: false
    t.bigint "semester_id", null: false
    t.string "name", null: false
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.json "grade_ids"
    t.index ["campuse_id", "semester_id"], name: "index_exams_on_campuse_id_and_semester_id"
    t.index ["campuse_id"], name: "index_exams_on_campuse_id"
    t.index ["campuse_id"], name: "index_exams_on_campuse_id_and_current"
    t.index ["created_by_id"], name: "index_exams_on_created_by_id"
    t.index ["semester_id"], name: "index_exams_on_semester_id"
  end

  create_table "grade_director_audit_logs", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.string "event", null: false
    t.bigint "actor_id"
    t.bigint "user_id", null: false
    t.bigint "campuse_id", null: false
    t.bigint "grade_id"
    t.string "genre"
    t.bigint "semester_klass_id"
    t.json "details"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_grade_director_audit_logs_on_actor_id"
    t.index ["campuse_id"], name: "index_grade_director_audit_logs_on_campuse_id"
    t.index ["event", "created_at"], name: "index_grade_director_audit_logs_on_event_and_created_at"
    t.index ["semester_klass_id"], name: "index_grade_director_audit_logs_on_semester_klass_id"
    t.index ["user_id", "created_at"], name: "index_grade_director_audit_logs_on_user_id_and_created_at"
    t.index ["user_id"], name: "index_grade_director_audit_logs_on_user_id"
  end

  create_table "grade_director_scopes", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "user_campuse_id", null: false
    t.bigint "campuse_id", null: false
    t.bigint "grade_id", null: false
    t.string "genre", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campuse_id", "grade_id", "genre"], name: "index_grade_director_scopes_on_slot", unique: true
    t.index ["campuse_id"], name: "index_grade_director_scopes_on_campuse_id"
    t.index ["grade_id"], name: "index_grade_director_scopes_on_grade_id"
    t.index ["user_campuse_id"], name: "index_grade_director_scopes_on_user_campuse_id"
  end

  create_table "grade_director_sync_runs", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "job_type", null: false
    t.string "status", default: "pending", null: false
    t.json "params"
    t.text "error_message"
    t.datetime "started_at"
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "actor_id"
    t.index ["actor_id"], name: "index_grade_director_sync_runs_on_actor_id"
    t.index ["status", "created_at"], name: "index_grade_director_sync_runs_on_status_and_created_at"
    t.index ["user_id"], name: "index_grade_director_sync_runs_on_user_id"
  end

  create_table "grade_promotions", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "campuse_id", null: false
    t.date "academic_year", null: false
    t.bigint "actor_id"
    t.bigint "target_semester_id"
    t.datetime "executed_at"
    t.integer "promoted_count", default: 0, null: false
    t.integer "held_count", default: 0, null: false
    t.integer "unchanged_count", default: 0, null: false
    t.integer "affected_reservations", default: 0, null: false
    t.json "details"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_grade_promotions_on_actor_id"
    t.index ["campuse_id", "academic_year"], name: "index_grade_promotions_on_campuse_id_and_academic_year", unique: true
    t.index ["campuse_id"], name: "index_grade_promotions_on_campuse_id"
    t.index ["target_semester_id"], name: "index_grade_promotions_on_target_semester_id"
  end

  create_table "grade_subjects", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "grade_id", null: false
    t.bigint "subject_id", null: false
    t.bigint "semester_id", null: false
    t.integer "times", default: 16, null: false
    t.bigint "campuse_id", null: false
    t.index ["campuse_id", "semester_id", "grade_id", "subject_id"], name: "index_grade_subjects_on_campuse_semester_grade_subject", unique: true
    t.index ["grade_id"], name: "index_grade_subjects_on_grade_id"
    t.index ["semester_id"], name: "index_grade_subjects_on_semester_id"
    t.index ["subject_id"], name: "index_grade_subjects_on_subject_id"
  end

  create_table "grades", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.integer "level", null: false
    t.string "name", null: false
    t.bigint "campuse_id", null: false
    t.index ["campuse_id", "level"], name: "index_grades_on_campuse_id_and_level", unique: true
    t.index ["campuse_id", "name"], name: "index_grades_on_campuse_id_and_name", unique: true
  end

  create_table "guardians", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.string "name"
    t.string "phone", null: false
    t.string "relationship"
    t.bigint "student_id", null: false
    t.string "occupation"
    t.index ["student_id"], name: "index_guardians_on_student_id"
  end

  create_table "klass_students", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "semester_klass_id"
    t.integer "status", default: 1
    t.bigint "student_id", null: false
    t.datetime "archived_at"
    t.bigint "transfer_source_klass_id"
    t.integer "transfer_in_seq"
    t.index ["archived_at"], name: "index_klass_students_on_archived_at"
    t.index ["semester_klass_id", "student_id"], name: "index_klass_students_on_semester_klass_id_and_student_id", unique: true
    t.index ["student_id", "status", "archived_at"], name: "index_klass_students_on_student_id_and_status_and_archived_at"
    t.index ["student_id"], name: "index_klass_students_on_student_id"
    t.index ["transfer_source_klass_id"], name: "index_klass_students_on_transfer_source_klass_id"
  end

  create_table "makeup_attendances", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "semester_klass_id", null: false
    t.bigint "course_id", null: false
    t.bigint "student_id", null: false
    t.bigint "source_semester_klass_id", null: false
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "source_course_id"
    t.index ["course_id", "student_id"], name: "index_makeup_attendances_on_course_id_and_student_id", unique: true
    t.index ["course_id"], name: "index_makeup_attendances_on_course_id"
    t.index ["created_by_id"], name: "index_makeup_attendances_on_created_by_id"
    t.index ["semester_klass_id", "student_id"], name: "index_makeup_attendances_on_semester_klass_id_and_student_id"
    t.index ["semester_klass_id"], name: "index_makeup_attendances_on_semester_klass_id"
    t.index ["source_course_id"], name: "index_makeup_attendances_on_source_course_id"
    t.index ["source_semester_klass_id", "source_course_id"], name: "idx_on_source_semester_klass_id_source_course_id_56f408cbcc"
    t.index ["source_semester_klass_id"], name: "index_makeup_attendances_on_source_semester_klass_id"
    t.index ["student_id"], name: "index_makeup_attendances_on_student_id"
  end

  create_table "mcp_calls", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "mcp_token_id"
    t.string "tool", null: false
    t.string "status", null: false
    t.integer "duration_ms"
    t.text "error_message"
    t.datetime "created_at", null: false
    t.index ["created_at"], name: "index_mcp_calls_on_created_at"
    t.index ["mcp_token_id"], name: "index_mcp_calls_on_mcp_token_id"
  end

  create_table "mcp_tokens", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "campuse_id", null: false
    t.string "name", null: false
    t.string "token_digest", null: false
    t.string "token_prefix", null: false
    t.datetime "last_used_at"
    t.datetime "expires_at"
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campuse_id"], name: "index_mcp_tokens_on_campuse_id"
    t.index ["token_digest"], name: "index_mcp_tokens_on_token_digest", unique: true
    t.index ["user_id", "campuse_id"], name: "index_mcp_tokens_on_user_id_and_campuse_id"
    t.index ["user_id"], name: "index_mcp_tokens_on_user_id"
  end

  create_table "reservations", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "student_id", null: false
    t.bigint "semester_id", null: false
    t.bigint "subject_id", null: false
    t.bigint "grade_id", null: false
    t.bigint "teacher_id"
    t.string "genre", null: false
    t.bigint "source_semester_klass_id"
    t.bigint "semester_klass_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "source_semester_id"
    t.boolean "paid", default: false, null: false
    t.index ["grade_id"], name: "index_reservations_on_grade_id"
    t.index ["semester_id"], name: "index_reservations_on_semester_id"
    t.index ["semester_klass_id"], name: "index_reservations_on_semester_klass_id"
    t.index ["source_semester_id"], name: "index_reservations_on_source_semester_id"
    t.index ["source_semester_klass_id"], name: "index_reservations_on_source_semester_klass_id"
    t.index ["student_id", "semester_id", "subject_id"], name: "index_reservations_on_student_semester_subject", unique: true
    t.index ["student_id"], name: "index_reservations_on_student_id"
    t.index ["subject_id"], name: "index_reservations_on_subject_id"
    t.index ["teacher_id"], name: "index_reservations_on_teacher_id"
  end

  create_table "schools", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.string "name", null: false
  end

  create_table "semester_audit_logs", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "campuse_id", null: false
    t.bigint "actor_id", null: false
    t.string "event", null: false
    t.bigint "from_semester_id"
    t.bigint "to_semester_id"
    t.text "reason"
    t.json "details"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_semester_audit_logs_on_actor_id"
    t.index ["campuse_id", "created_at"], name: "index_semester_audit_logs_on_campuse_id_and_created_at"
    t.index ["campuse_id"], name: "index_semester_audit_logs_on_campuse_id"
    t.index ["from_semester_id"], name: "index_semester_audit_logs_on_from_semester_id"
    t.index ["to_semester_id"], name: "index_semester_audit_logs_on_to_semester_id"
  end

  create_table "semester_calendar_entries", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "semester_id", null: false
    t.integer "seq", null: false
    t.string "day_type", null: false
    t.date "date", null: false
    t.string "note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["semester_id", "seq", "day_type"], name: "idx_semester_calendar_entries_unique", unique: true
    t.index ["semester_id"], name: "index_semester_calendar_entries_on_semester_id"
  end

  create_table "semester_klasses", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "campuse_id"
    t.datetime "created_at", null: false
    t.string "genre"
    t.bigint "grade_id", null: false
    t.bigint "semester_id", null: false
    t.integer "seq"
    t.bigint "subject_id"
    t.bigint "teacher_id"
    t.integer "times", null: false
    t.datetime "updated_at", null: false
    t.integer "phase", default: 1, null: false
    t.bigint "created_by_id"
    t.bigint "grade_director_id"
    t.bigint "source_semester_klass_id"
    t.bigint "classroom_id"
    t.bigint "time_slot_id"
    t.string "day_type"
    t.index ["campuse_id", "semester_id"], name: "index_semester_klasses_on_campuse_id_and_semester_id"
    t.index ["classroom_id"], name: "index_semester_klasses_on_classroom_id"
    t.index ["created_by_id"], name: "index_semester_klasses_on_created_by_id"
    t.index ["grade_director_id"], name: "index_semester_klasses_on_grade_director_id"
    t.index ["grade_id"], name: "fk_rails_bdc752021b"
    t.index ["semester_id", "campuse_id", "grade_id", "subject_id", "genre", "seq", "phase"], name: "index_semester_klasses_on_business_key", unique: true
    t.index ["source_semester_klass_id"], name: "index_semester_klasses_on_source_semester_klass_id"
    t.index ["subject_id"], name: "fk_rails_9c09232f85"
    t.index ["teacher_id"], name: "index_semester_klasses_on_teacher_id"
    t.index ["time_slot_id"], name: "index_semester_klasses_on_time_slot_id"
  end

  create_table "semesters", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.string "name", null: false
    t.integer "seq"
    t.boolean "current", default: false, null: false
    t.bigint "campuse_id", null: false
    t.string "calendar_type", default: "weekend", null: false
    t.virtual "current_campuse_id", type: :bigint, as: "if((`current` = 1),`campuse_id`,NULL)", stored: true
    t.datetime "unlocked_at"
    t.string "unlock_reason"
    t.bigint "unlock_actor_id"
    t.index ["campuse_id", "seq"], name: "index_semesters_on_campuse_id_and_seq", unique: true
    t.index ["current_campuse_id"], name: "index_semesters_one_current_per_campuse", unique: true
    t.index ["unlock_actor_id"], name: "index_semesters_on_unlock_actor_id"
  end

  create_table "sessions", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "ip_address"
    t.datetime "updated_at", null: false
    t.text "user_agent"
    t.bigint "user_id", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "student_exclusions", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "campuse_id", null: false
    t.bigint "semester_id", null: false
    t.bigint "student_id", null: false
    t.string "status", default: "pending", null: false
    t.bigint "requested_by_id", null: false
    t.bigint "reviewed_by_id"
    t.datetime "reviewed_at"
    t.text "review_note"
    t.bigint "revoked_by_id"
    t.datetime "revoked_at"
    t.text "revoke_note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.virtual "active_semester_id", type: :bigint, as: "(case when (`status` in (_utf8mb4'pending',_utf8mb4'approved')) then `semester_id` end)"
    t.virtual "active_student_id", type: :bigint, as: "(case when (`status` in (_utf8mb4'pending',_utf8mb4'approved')) then `student_id` end)"
    t.index ["active_semester_id", "active_student_id"], name: "idx_on_active_semester_id_active_student_id_d02630a0e3", unique: true
    t.index ["campuse_id", "semester_id", "student_id", "status"], name: "idx_on_campuse_id_semester_id_student_id_status_419648fee5"
    t.index ["campuse_id"], name: "index_student_exclusions_on_campuse_id"
    t.index ["requested_by_id"], name: "index_student_exclusions_on_requested_by_id"
    t.index ["reviewed_by_id"], name: "index_student_exclusions_on_reviewed_by_id"
    t.index ["revoked_by_id"], name: "index_student_exclusions_on_revoked_by_id"
    t.index ["semester_id", "status", "created_at"], name: "idx_on_semester_id_status_created_at_45a72bcc6b"
    t.index ["semester_id"], name: "index_student_exclusions_on_semester_id"
    t.index ["student_id"], name: "index_student_exclusions_on_student_id"
  end

  create_table "student_intentions", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "student_id", null: false
    t.bigint "campuse_id", null: false
    t.bigint "source_semester_id", null: false
    t.bigint "target_semester_id", null: false
    t.bigint "subject_id", null: false
    t.string "intention", default: "pending", null: false
    t.string "note"
    t.bigint "updated_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campuse_id"], name: "index_student_intentions_on_campuse_id"
    t.index ["source_semester_id"], name: "index_student_intentions_on_source_semester_id"
    t.index ["student_id", "target_semester_id", "subject_id"], name: "index_student_intentions_on_student_target_subject", unique: true
    t.index ["student_id"], name: "index_student_intentions_on_student_id"
    t.index ["subject_id"], name: "index_student_intentions_on_subject_id"
    t.index ["target_semester_id"], name: "index_student_intentions_on_target_semester_id"
    t.index ["updated_by_id"], name: "index_student_intentions_on_updated_by_id"
  end

  create_table "student_merges", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "campuse_id", null: false
    t.bigint "source_student_id", null: false
    t.bigint "target_student_id", null: false
    t.bigint "actor_id", null: false
    t.json "details"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_student_merges_on_actor_id"
    t.index ["campuse_id", "created_at"], name: "index_student_merges_on_campuse_id_and_created_at"
    t.index ["campuse_id"], name: "index_student_merges_on_campuse_id"
    t.index ["source_student_id"], name: "index_student_merges_on_source_student_id", unique: true
    t.index ["target_student_id"], name: "index_student_merges_on_target_student_id"
  end

  create_table "student_referrals", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "referrer_id", null: false
    t.bigint "referred_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["referred_id"], name: "index_student_referrals_on_referred_id", unique: true
    t.index ["referrer_id"], name: "index_student_referrals_on_referrer_id"
  end

  create_table "students", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.date "birthday"
    t.bigint "campuse_id", null: false
    t.datetime "created_at", null: false
    t.bigint "day_school_id"
    t.string "gender"
    t.bigint "grade_id"
    t.string "layer"
    t.string "name", null: false
    t.string "phone"
    t.datetime "updated_at", null: false
    t.text "remark"
    t.integer "name_seq", default: 1, null: false
    t.string "address"
    t.datetime "deleted_at"
    t.bigint "in_semester_id"
    t.string "day_school_class_name"
    t.bigint "created_by_id"
    t.index ["campuse_id", "grade_id", "deleted_at"], name: "index_students_on_campuse_id_and_grade_id_and_deleted_at"
    t.index ["campuse_id", "grade_id", "name", "name_seq"], name: "idx_on_campuse_id_grade_id_name_name_seq_9ea8b48a45", unique: true
    t.index ["campuse_id"], name: "index_students_on_campuse_id"
    t.index ["created_by_id"], name: "index_students_on_created_by_id"
    t.index ["day_school_id"], name: "index_students_on_day_school_id"
    t.index ["grade_id"], name: "index_students_on_grade_id"
    t.index ["in_semester_id"], name: "index_students_on_in_semester_id"
  end

  create_table "subjects", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.string "code", null: false
    t.string "name", null: false
    t.bigint "campuse_id", null: false
    t.integer "position", default: 0, null: false
    t.index ["campuse_id", "code"], name: "index_subjects_on_campuse_id_and_code", unique: true
    t.index ["campuse_id", "name"], name: "index_subjects_on_campuse_id_and_name", unique: true
  end

  create_table "teachers", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "campuse_id", null: false
    t.string "name", null: false
    t.string "phone"
    t.bigint "subject_id", null: false
    t.datetime "archived_at"
    t.date "entry_date"
    t.json "grade_ids"
    t.json "genre_ids"
    t.index ["campuse_id"], name: "index_teachers_on_campuse_id"
    t.index ["subject_id"], name: "index_teachers_on_subject_id"
  end

  create_table "time_slots", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.time "start_time", null: false
    t.time "end_time", null: false
    t.bigint "campuse_id", null: false
    t.index ["campuse_id", "start_time", "end_time"], name: "index_time_slots_on_campuse_id_and_start_time_and_end_time", unique: true
  end

  create_table "user_campuses", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "campuse_id", null: false
    t.datetime "created_at", null: false
    t.json "grade_ids"
    t.string "role", default: ""
    t.bigint "school_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.json "genre_ids"
    t.index ["campuse_id"], name: "index_user_campuses_on_campuse_id"
    t.index ["school_id"], name: "index_user_campuses_on_school_id"
    t.index ["user_id", "campuse_id"], name: "index_user_campuses_on_user_id_and_campuse_id", unique: true
    t.index ["user_id"], name: "index_user_campuses_on_user_id"
  end

  create_table "users", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.string "password_digest", null: false
    t.datetime "updated_at", null: false
    t.datetime "guide_completed_at"
    t.datetime "archived_at"
    t.index ["name"], name: "index_users_on_name", unique: true
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "attendances", "courses"
  add_foreign_key "attendances", "klass_students"
  add_foreign_key "attendances", "semester_klasses", column: "transfer_target_klass_id", on_delete: :nullify
  add_foreign_key "attendances", "users", column: "marked_by_id", on_delete: :nullify
  add_foreign_key "campuses", "schools"
  add_foreign_key "classrooms", "campuses"
  add_foreign_key "communication_notes", "campuses"
  add_foreign_key "communication_notes", "exam_records", on_delete: :nullify
  add_foreign_key "communication_notes", "guardians"
  add_foreign_key "communication_notes", "semesters"
  add_foreign_key "communication_notes", "students"
  add_foreign_key "communication_notes", "users", column: "author_id", on_delete: :nullify
  add_foreign_key "courses", "classrooms"
  add_foreign_key "courses", "semester_klasses"
  add_foreign_key "courses", "time_slots"
  add_foreign_key "day_schools", "campuses"
  add_foreign_key "exam_full_scores", "exams", on_delete: :cascade
  add_foreign_key "exam_full_scores", "grades", on_delete: :cascade
  add_foreign_key "exam_full_scores", "subjects", on_delete: :cascade
  add_foreign_key "exam_grade_currents", "campuses", on_delete: :cascade
  add_foreign_key "exam_grade_currents", "exams", on_delete: :cascade
  add_foreign_key "exam_grade_currents", "grades", on_delete: :cascade
  add_foreign_key "exam_records", "exams", on_delete: :cascade
  add_foreign_key "exam_records", "grades", on_delete: :nullify
  add_foreign_key "exam_records", "students", on_delete: :cascade
  add_foreign_key "exam_scores", "exam_records", on_delete: :cascade
  add_foreign_key "exam_scores", "subjects"
  add_foreign_key "exams", "campuses"
  add_foreign_key "exams", "semesters", on_delete: :cascade
  add_foreign_key "exams", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "grade_director_audit_logs", "campuses", on_delete: :cascade
  add_foreign_key "grade_director_audit_logs", "semester_klasses", on_delete: :nullify
  add_foreign_key "grade_director_audit_logs", "users", column: "actor_id", on_delete: :nullify
  add_foreign_key "grade_director_audit_logs", "users", on_delete: :cascade
  add_foreign_key "grade_director_scopes", "campuses", on_delete: :cascade
  add_foreign_key "grade_director_scopes", "grades", on_delete: :cascade
  add_foreign_key "grade_director_scopes", "user_campuses", on_delete: :cascade
  add_foreign_key "grade_director_sync_runs", "users"
  add_foreign_key "grade_director_sync_runs", "users", column: "actor_id", on_delete: :nullify
  add_foreign_key "grade_promotions", "campuses"
  add_foreign_key "grade_promotions", "semesters", column: "target_semester_id"
  add_foreign_key "grade_promotions", "users", column: "actor_id"
  add_foreign_key "grade_subjects", "campuses"
  add_foreign_key "grade_subjects", "grades"
  add_foreign_key "grade_subjects", "semesters"
  add_foreign_key "grade_subjects", "subjects"
  add_foreign_key "grades", "campuses"
  add_foreign_key "guardians", "students"
  add_foreign_key "klass_students", "semester_klasses"
  add_foreign_key "klass_students", "semester_klasses", column: "transfer_source_klass_id", on_delete: :nullify
  add_foreign_key "klass_students", "students"
  add_foreign_key "makeup_attendances", "courses", column: "source_course_id", on_delete: :cascade
  add_foreign_key "makeup_attendances", "courses", on_delete: :cascade
  add_foreign_key "makeup_attendances", "semester_klasses", column: "source_semester_klass_id", on_delete: :cascade
  add_foreign_key "makeup_attendances", "semester_klasses", on_delete: :cascade
  add_foreign_key "makeup_attendances", "students", on_delete: :cascade
  add_foreign_key "makeup_attendances", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "mcp_calls", "mcp_tokens"
  add_foreign_key "mcp_tokens", "campuses"
  add_foreign_key "mcp_tokens", "users"
  add_foreign_key "reservations", "grades"
  add_foreign_key "reservations", "semester_klasses", column: "source_semester_klass_id", on_delete: :nullify
  add_foreign_key "reservations", "semester_klasses", on_delete: :nullify
  add_foreign_key "reservations", "semesters"
  add_foreign_key "reservations", "semesters", column: "source_semester_id", on_delete: :nullify
  add_foreign_key "reservations", "students"
  add_foreign_key "reservations", "subjects"
  add_foreign_key "reservations", "teachers"
  add_foreign_key "semester_audit_logs", "campuses"
  add_foreign_key "semester_audit_logs", "semesters", column: "from_semester_id"
  add_foreign_key "semester_audit_logs", "semesters", column: "to_semester_id"
  add_foreign_key "semester_audit_logs", "users", column: "actor_id"
  add_foreign_key "semester_calendar_entries", "semesters"
  add_foreign_key "semester_klasses", "campuses"
  add_foreign_key "semester_klasses", "classrooms"
  add_foreign_key "semester_klasses", "grades"
  add_foreign_key "semester_klasses", "semester_klasses", column: "source_semester_klass_id", on_delete: :nullify
  add_foreign_key "semester_klasses", "semesters"
  add_foreign_key "semester_klasses", "subjects"
  add_foreign_key "semester_klasses", "teachers"
  add_foreign_key "semester_klasses", "time_slots"
  add_foreign_key "semester_klasses", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "semester_klasses", "users", column: "grade_director_id", on_delete: :nullify
  add_foreign_key "semesters", "campuses"
  add_foreign_key "semesters", "users", column: "unlock_actor_id"
  add_foreign_key "sessions", "users"
  add_foreign_key "student_exclusions", "campuses"
  add_foreign_key "student_exclusions", "semesters"
  add_foreign_key "student_exclusions", "students", on_delete: :cascade
  add_foreign_key "student_exclusions", "users", column: "requested_by_id"
  add_foreign_key "student_exclusions", "users", column: "reviewed_by_id", on_delete: :nullify
  add_foreign_key "student_exclusions", "users", column: "revoked_by_id", on_delete: :nullify
  add_foreign_key "student_intentions", "campuses"
  add_foreign_key "student_intentions", "semesters", column: "source_semester_id"
  add_foreign_key "student_intentions", "semesters", column: "target_semester_id"
  add_foreign_key "student_intentions", "students"
  add_foreign_key "student_intentions", "subjects"
  add_foreign_key "student_intentions", "users", column: "updated_by_id"
  add_foreign_key "student_merges", "campuses"
  add_foreign_key "student_merges", "students", column: "source_student_id"
  add_foreign_key "student_merges", "students", column: "target_student_id"
  add_foreign_key "student_merges", "users", column: "actor_id"
  add_foreign_key "student_referrals", "students", column: "referred_id"
  add_foreign_key "student_referrals", "students", column: "referrer_id"
  add_foreign_key "students", "campuses"
  add_foreign_key "students", "day_schools"
  add_foreign_key "students", "grades"
  add_foreign_key "students", "semesters", column: "in_semester_id", on_delete: :nullify
  add_foreign_key "students", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "subjects", "campuses"
  add_foreign_key "teachers", "campuses"
  add_foreign_key "teachers", "subjects"
  add_foreign_key "time_slots", "campuses"
  add_foreign_key "user_campuses", "campuses"
  add_foreign_key "user_campuses", "schools"
  add_foreign_key "user_campuses", "users"
end
