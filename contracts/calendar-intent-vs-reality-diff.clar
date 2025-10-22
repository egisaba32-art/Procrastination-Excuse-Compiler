;; title: calendar-intent-vs-reality-diff
;; version: 1.0.0
;; summary: Compares planned task start times to actual 'oh-no' moments
;; description: Smart contract that tracks procrastination patterns by comparing
;;              intended task start times with actual execution times

;; traits
;; (no traits used)

;; token definitions
;; (no tokens defined)

;; constants
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_TASK_NOT_FOUND (err u101))
(define-constant ERR_TASK_ALREADY_STARTED (err u102))
(define-constant ERR_INVALID_TIMESTAMP (err u103))
(define-constant ERR_INVALID_INPUT (err u104))
(define-constant ERR_TASK_ALREADY_COMPLETED (err u105))
(define-constant MAX_DESCRIPTION_LENGTH u200)
(define-constant SEVERE_PROCRASTINATION_THRESHOLD u86400) ;; 1 day in seconds
(define-constant MODERATE_PROCRASTINATION_THRESHOLD u3600) ;; 1 hour in seconds

;; data vars
(define-data-var next-task-id uint u1)
(define-data-var total-tasks-created uint u0)
(define-data-var total-procrastination-events uint u0)

;; data maps
(define-map planned-tasks
  { task-id: uint }
  {
    creator: principal,
    description: (string-ascii 200),
    planned-start: uint,
    actual-start: (optional uint),
    completion-time: (optional uint),
    procrastination-score: uint,
    created-at: uint
  })

(define-map user-task-counts
  { user: principal }
  {
    total-tasks: uint,
    completed-tasks: uint,
    procrastinated-tasks: uint,
    average-delay: uint
  })

(define-map procrastination-patterns
  { user: principal, pattern-type: (string-ascii 50) }
  {
    frequency: uint,
    average-severity: uint,
    last-occurrence: uint
  })

;; public functions

;; Plan a new task with intended start time
(define-public (plan-task (description (string-ascii 200)) (planned-start uint))
  (let
    (
      (task-id (var-get next-task-id))
      (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR_INVALID_TIMESTAMP))
    )
    (asserts! (> (len description) u0) ERR_INVALID_INPUT)
    (asserts! (<= (len description) MAX_DESCRIPTION_LENGTH) ERR_INVALID_INPUT)
    (asserts! (> planned-start current-time) ERR_INVALID_TIMESTAMP)
    
    (map-set planned-tasks
      { task-id: task-id }
      {
        creator: tx-sender,
        description: description,
        planned-start: planned-start,
        actual-start: none,
        completion-time: none,
        procrastination-score: u0,
        created-at: current-time
      })
    
    (var-set next-task-id (+ task-id u1))
    (var-set total-tasks-created (+ (var-get total-tasks-created) u1))
    
    ;; Update user task count
    (update-user-task-count tx-sender u1 u0 u0)
    
    (ok task-id)
  )
)

;; Start working on a planned task
(define-public (start-task (task-id uint))
  (let
    (
      (task (unwrap! (map-get? planned-tasks { task-id: task-id }) ERR_TASK_NOT_FOUND))
      (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR_INVALID_TIMESTAMP))
      (planned-time (get planned-start task))
      (procrastination-delay (if (> current-time planned-time) (- current-time planned-time) u0))
      (severity-score (calculate-severity-score procrastination-delay))
    )
    (asserts! (is-eq tx-sender (get creator task)) ERR_UNAUTHORIZED)
    (asserts! (is-none (get actual-start task)) ERR_TASK_ALREADY_STARTED)
    
    (map-set planned-tasks
      { task-id: task-id }
      (merge task {
        actual-start: (some current-time),
        procrastination-score: severity-score
      }))
    
    ;; Track procrastination event if task was delayed
    (if (> procrastination-delay u0)
      (begin
        (var-set total-procrastination-events (+ (var-get total-procrastination-events) u1))
        (update-procrastination-pattern tx-sender procrastination-delay)
      )
      true
    )
    
    (ok {
      started-at: current-time,
      procrastination-delay: procrastination-delay,
      severity-score: severity-score
    })
  )
)

;; Complete a task
(define-public (complete-task (task-id uint))
  (let
    (
      (task (unwrap! (map-get? planned-tasks { task-id: task-id }) ERR_TASK_NOT_FOUND))
      (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR_INVALID_TIMESTAMP))
    )
    (asserts! (is-eq tx-sender (get creator task)) ERR_UNAUTHORIZED)
    (asserts! (is-some (get actual-start task)) ERR_TASK_ALREADY_STARTED)
    (asserts! (is-none (get completion-time task)) ERR_TASK_ALREADY_COMPLETED)
    
    (map-set planned-tasks
      { task-id: task-id }
      (merge task {
        completion-time: (some current-time)
      }))
    
    ;; Update user completion count
    (update-user-task-count tx-sender u0 u1 u0)
    
    (ok current-time)
  )
)

;; Update task description
(define-public (update-task-description (task-id uint) (new-description (string-ascii 200)))
  (let
    (
      (task (unwrap! (map-get? planned-tasks { task-id: task-id }) ERR_TASK_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get creator task)) ERR_UNAUTHORIZED)
    (asserts! (> (len new-description) u0) ERR_INVALID_INPUT)
    (asserts! (<= (len new-description) MAX_DESCRIPTION_LENGTH) ERR_INVALID_INPUT)
    (asserts! (is-none (get completion-time task)) ERR_TASK_ALREADY_COMPLETED)
    
    (map-set planned-tasks
      { task-id: task-id }
      (merge task { description: new-description }))
    
    (ok true)
  )
)

;; read only functions

;; Get task details
(define-read-only (get-task (task-id uint))
  (map-get? planned-tasks { task-id: task-id })
)

;; Get procrastination delta for a specific task
(define-read-only (get-procrastination-delta (task-id uint))
  (match (map-get? planned-tasks { task-id: task-id })
    task
    (match (get actual-start task)
      actual-time
      (let
        (
          (planned-time (get planned-start task))
          (delay (if (> actual-time planned-time) (- actual-time planned-time) u0))
        )
        (ok {
          task-id: task-id,
          planned-start: planned-time,
          actual-start: actual-time,
          procrastination-delay: delay,
          severity-score: (get procrastination-score task)
        })
      )
      ERR_TASK_NOT_FOUND
    )
    ERR_TASK_NOT_FOUND
  )
)

;; Analyze procrastination patterns for a user
(define-read-only (analyze-pattern (user principal))
  (let
    (
      (user-stats (default-to
        { total-tasks: u0, completed-tasks: u0, procrastinated-tasks: u0, average-delay: u0 }
        (map-get? user-task-counts { user: user })
      ))
    )
    {
      user: user,
      total-tasks: (get total-tasks user-stats),
      completed-tasks: (get completed-tasks user-stats),
      procrastinated-tasks: (get procrastinated-tasks user-stats),
      average-delay: (get average-delay user-stats),
      procrastination-rate: (if (> (get total-tasks user-stats) u0)
        (/ (* (get procrastinated-tasks user-stats) u100) (get total-tasks user-stats))
        u0
      )
    }
  )
)

;; Get severity score based on delay
(define-read-only (get-severity-score (delay uint))
  (calculate-severity-score delay)
)

;; Get global statistics
(define-read-only (get-global-stats)
  {
    total-tasks-created: (var-get total-tasks-created),
    total-procrastination-events: (var-get total-procrastination-events),
    next-task-id: (var-get next-task-id),
    procrastination-rate: (if (> (var-get total-tasks-created) u0)
      (/ (* (var-get total-procrastination-events) u100) (var-get total-tasks-created))
      u0
    )
  }
)

;; Check if user owns task
(define-read-only (is-task-owner (task-id uint) (user principal))
  (match (map-get? planned-tasks { task-id: task-id })
    task (is-eq user (get creator task))
    false
  )
)

;; private functions

;; Calculate severity score based on procrastination delay
(define-private (calculate-severity-score (delay uint))
  (if (>= delay SEVERE_PROCRASTINATION_THRESHOLD)
    u3  ;; Severe procrastination
    (if (>= delay MODERATE_PROCRASTINATION_THRESHOLD)
      u2  ;; Moderate procrastination
      (if (> delay u0)
        u1  ;; Mild procrastination
        u0  ;; No procrastination
      )
    )
  )
)

;; Update user task count statistics
(define-private (update-user-task-count (user principal) (new-tasks uint) (completed-tasks uint) (procrastinated-tasks uint))
  (let
    (
      (current-stats (default-to
        { total-tasks: u0, completed-tasks: u0, procrastinated-tasks: u0, average-delay: u0 }
        (map-get? user-task-counts { user: user })
      ))
    )
    (map-set user-task-counts
      { user: user }
      {
        total-tasks: (+ (get total-tasks current-stats) new-tasks),
        completed-tasks: (+ (get completed-tasks current-stats) completed-tasks),
        procrastinated-tasks: (+ (get procrastinated-tasks current-stats) procrastinated-tasks),
        average-delay: (get average-delay current-stats)
      })
  )
)

;; Update procrastination pattern tracking
(define-private (update-procrastination-pattern (user principal) (delay uint))
  (let
    (
      (pattern-key (get-pattern-type delay))
      (current-pattern (default-to
        { frequency: u0, average-severity: u0, last-occurrence: u0 }
        (map-get? procrastination-patterns { user: user, pattern-type: pattern-key })
      ))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (new-frequency (+ (get frequency current-pattern) u1))
      (severity (calculate-severity-score delay))
    )
    (map-set procrastination-patterns
      { user: user, pattern-type: pattern-key }
      {
        frequency: new-frequency,
        average-severity: (if (> new-frequency u1)
          (/ (+ (* (get average-severity current-pattern) (- new-frequency u1)) severity) new-frequency)
          severity
        ),
        last-occurrence: current-time
      })
  )
)

;; Get pattern type based on delay duration
(define-private (get-pattern-type (delay uint))
  (if (>= delay SEVERE_PROCRASTINATION_THRESHOLD)
    "severe-delay"
    (if (>= delay MODERATE_PROCRASTINATION_THRESHOLD)
      "moderate-delay"
      "mild-delay"
    )
  )
)

