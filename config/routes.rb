Rails.application.routes.draw do
  root "admin/dashboards#index"

  # 后台任务面板（Mission Control Jobs）：仅超级管理员可访问
  mount MissionControl::Jobs::Engine, at: "/jobs"

  # 远程 MCP：客户在 Agent 中通过 Bearer 令牌做统计报表与运营数据分析（只读）
  post "mcp", to: "mcp#create", as: :mcp
  get "mcp/downloads/:token", to: "mcp_downloads#show", as: :mcp_download, constraints: { token: %r{[^/]+} }
  # 旧的运营入口：合并后仍指向同一套工具，避免已配置的客户端失效
  post "mcp/operations", to: "mcp#create"

  namespace :admin do
    get "guide", to: "guides#show", as: :guide
    post "guide/complete", to: "guides#complete", as: :complete_guide
    # 课程日历：按天 / 周查看当前学期班级的课程安排（只读）
    get "course_calendar", to: "course_calendars#show", as: :course_calendar

    resources :semester_klasses do
      member do
        get :export_attendance
        post :reserve
        # 班级详情「学员名单」抽屉：按勾选或粘贴名单追加学员
        post :add_students
        # 批量编辑表格：单格提交一个字段，turbo_stream 回显整行
        patch :update_field
        # 班级考勤页勾选学员后批量排除本学期预留统计
        post :exclude_students, to: "student_exclusions#create_batch"
      end
      collection do
        get :drawer
        post :copy_create
        # 复制视图批量复制：预览与执行都在页面右侧 drawer（turbo-frame）内完成，不跳页
        post :preview_batch_copy
        post :batch_copy
        get :export_attendances
        patch :update_reserve_setting
      end
      resources :klass_students do
        member do
          put :restore
          put :reinstate
        end
        collection do
          delete :remove_batch
          delete :purge_batch
          put :quit_batch
          put :transfer_batch
        end
      end
      resources :makeup_attendances, only: [ :create, :destroy ]
      resources :courses do
        member do
          put :start, to: "courses#start"
          patch :update_settings
        end
        collection do
          put :start_through, to: "courses#start_through"
          put :sync_calendar, to: "courses#sync_calendar"
        end
        resources :attendances do
          member do
            put :mark
            put :transfer
            # 考勤格浮层按需加载：点击格子才渲染操作卡，避免整表预渲染
            get :card
          end
        end
      end
    end
    resources :teachers, only: [ :index, :create, :update ] do
      member do
        patch :archive
        patch :restore
      end
      collection do
        post :import
      end
    end
    resources :reservations, only: [ :index, :update, :destroy ] do
      member do
        patch :toggle_paid
      end
      collection do
        post :batch_enroll
        post :batch_paid
        # 超级管理员专属的数据修正入口：批量删除预留记录（含已进班）
        delete :batch_destroy
      end
    end
    resources :student_exclusions, only: [ :index, :create ] do
      member do
        patch :approve
        patch :reject
        patch :revoke
      end
    end
    resources :communications, only: [ :index, :create ] do
      member do
        get :edit
        patch :update
        delete :destroy
      end
    end
    # 时间线按学员定位：/admin/communications/:student_id
    get "communications/:student_id", to: "communications#timeline", as: :communication_timeline
    resources :day_schools, only: [ :index, :create, :update, :destroy ] do
      collection do
        post :import
      end
    end
    resources :classrooms, only: [ :index, :create, :update, :destroy ] do
      collection do
        post :import
      end
    end
    resources :time_slots, only: [ :index, :create, :update, :destroy ] do
      collection do
        post :import
      end
    end
    resources :students, only: [ :index, :create, :update, :destroy ] do
      member do
        get :drawer
        get :edit
        get :klass_history
        get :exam_history
        get :communication_history
        patch :restore
      end
      collection do
        post :import
        post :quick_create
        get :template
        get :options
        delete :delete_batch
      end
    end
    resources :student_follow_ups, only: [ :index ]
    resources :student_merges, only: [ :new, :create ] do
      collection { get :preview }
    end
    resources :student_intentions, only: [] do
      collection do
        post :upsert
        post :pre_register
      end
      member { post :convert }
    end
    resources :referrals, only: [ :index ] do
      collection { get :export }
    end
    resources :statistics_reports, only: [ :index ] do
      collection { get :export }
    end
    resources :exams, only: [ :index, :create, :update, :destroy ] do
      collection { patch :update_pin }
      member { patch :activate }
      resource :full_scores, only: [ :show, :update ], controller: "exam_full_scores"
      resources :scores, only: [ :index, :edit, :update ], controller: "exam_scores" do
        collection do
          get :export
          get :import_template
          post :import
        end
        member { get :drawer }
      end
    end
    resources :grade_subjects, only: [ :index ] do
      collection do
        put :sync
      end
    end
    resources :grades, only: [ :create, :update, :destroy ]
    resources :subjects, only: [ :create, :update, :destroy ]
    resources :users, only: [ :index, :create, :update ] do
      collection do
        post :retry_sync
      end
      member do
        patch :archive
        patch :restore
        post :sync_grade_director
      end
    end
    resources :audit_logs, only: [ :index ]
    resources :analytics, only: [ :index ]
    resource :account, only: [ :edit, :update ], controller: "accounts"
    resources :mcp_tokens, only: [ :create, :destroy ]
    resources :semesters, only: [ :index, :create, :update, :destroy ] do
      # 阶段4：超管临时解锁更正（create 解锁 / destroy 重新锁定），仅超级管理员可调用
      member do
        post :unlock, to: "semester_unlocks#create"
        delete :relock, to: "semester_unlocks#destroy"
      end
    end
    # 当前学期切换：结学期检查确认页 + 切换；回退仅超级管理员
    get "semester_switch", to: "semester_switches#new", as: :semester_switch
    post "semester_switch", to: "semester_switches#create", as: :semester_switch_commit
    get "semester_switch/rollback", to: "semester_switches#rollback_new", as: :semester_switch_rollback
    post "semester_switch/rollback", to: "semester_switches#rollback", as: :semester_switch_rollback_commit
    # 校历：每个学期一张上课日期表，?semester_id= 切换；可提前维护未来学期
    resource :semester_calendar, only: [ :show, :update ]
    get "semester_setup", to: "semester_setup#show", as: :semester_setup
    resource :grade_promotion, only: [ :show ] do
      post :execute
    end
    post "semester_setup/create_semester", to: "semester_setup#create_semester", as: :semester_setup_create_semester
    put "semester_setup/sync", to: "semester_setup#sync", as: :semester_setup_sync
    resources :schools, only: [ :index, :update ] do
      resources :campuses do
        member do
          get :switch_thread_campuse
        end
      end
    end
  end
  # 学员成绩收集：平板免登录，凭校区固定口令进入；链接固定不变
  get    "score_entry",              to: "score_entries#show",    as: :score_entry
  post   "score_entry/unlock",       to: "score_entries#unlock",  as: :unlock_score_entry
  get    "score_entry/students/:id", to: "score_entries#student", as: :score_entry_student
  post   "score_entry/students/:id", to: "score_entries#submit",  as: :submit_score_entry_student
  delete "score_entry/session",      to: "score_entries#destroy", as: :score_entry_session

  # 手机端（WeUI）：日常考勤与学员信息，复用同一登录会话与 Current 上下文
  namespace :mobile, path: "m" do
    root "home#index"
    get "login", to: "sessions#new", as: :login
    post "login", to: "sessions#create", as: :login_submit
    delete "logout", to: "sessions#destroy", as: :logout
    patch "context", to: "contexts#update", as: :context

    resources :semester_klasses, only: [ :index ] do
      member { get :attendance }
      resources :courses, only: [] do
        member { put :start }
        resources :attendances, only: [] do
          member { put :mark }
        end
      end
    end

    resources :students, only: [ :index, :new, :create, :show, :edit, :update ] do
      member do
        post :notes
      end
    end
  end

  resource :session
  resources :passwords, param: :token
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  # root "posts#index"
end
