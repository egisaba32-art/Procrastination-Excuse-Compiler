;; title: motivation-evaporation-index
;; version: 1.0.0
;; summary: Quantifies the half-life of enthusiasm after making a new to-do list
;; description: Smart contract that tracks motivation decay patterns and calculates
;;              the half-life of enthusiasm for productivity tasks

;; traits
;; (no traits used)

;; token definitions
;; (no tokens defined)

;; constants
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_TODO_NOT_FOUND (err u201))
(define-constant ERR_INVALID_MOTIVATION (err u202))
(define-constant ERR_INVALID_INPUT (err u203))
(define-constant ERR_ALREADY_COMPLETED (err u204))
(define-constant ERR_INSUFFICIENT_DATA (err u205))
(define-constant MAX_MOTIVATION u100)
(define-constant MIN_MOTIVATION u0)
(define-constant MAX_DESCRIPTION_LENGTH u200)
(define-constant MOTIVATION_UPDATE_COOLDOWN u3600) ;; 1 hour cooldown between updates
(define-constant HALF_LIFE_CALCULATION_THRESHOLD u2) ;; Need at least 2 data points

;; data vars
(define-data-var next-todo-id uint u1)
(define-data-var total-todos-created uint u0)
(define-data-var total-motivation-updates uint u0)
(define-data-var global-average-half-life uint u0)

;; data maps
(define-map todo-items
  { todo-id: uint }
  {
    creator: principal,
    description: (string-ascii 200),
    initial-motivation: uint,
    current-motivation: uint,
    created-at: uint,
    last-updated: uint,
    completed-at: (optional uint),
    status: (string-ascii 20)
  })

(define-map motivation-records
  { record-id: uint }
  {
    todo-id: uint,
    user: principal,
    motivation-level: uint,
    timestamp: uint,
    decay-rate: uint
  })

(define-map user-motivation-stats
  { user: principal }
  {
    total-todos: uint,
    completed-todos: uint,
    average-initial-motivation: uint,
    average-half-life: uint,
    total-motivation-updates: uint,
    last-activity: uint
  })

(define-map motivation-trends
  { user: principal, period: (string-ascii 20) }
  {
    average-motivation: uint,
    motivation-volatility: uint,
    trend-direction: (string-ascii 20),
    data-points: uint
  })

(define-data-var next-record-id uint u1)

;; public functions

;; Create a new to-do item with initial motivation level
(define-public (create-todo-item (description (string-ascii 200)) (initial-motivation uint))
  (let
    (
      (todo-id (var-get next-todo-id))
      (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR_INVALID_INPUT))
    )
    (asserts! (> (len description) u0) ERR_INVALID_INPUT)
    (asserts! (<= (len description) MAX_DESCRIPTION_LENGTH) ERR_INVALID_INPUT)
    (asserts! (>= initial-motivation MIN_MOTIVATION) ERR_INVALID_MOTIVATION)
    (asserts! (<= initial-motivation MAX_MOTIVATION) ERR_INVALID_MOTIVATION)
    
    (map-set todo-items
      { todo-id: todo-id }
      {
        creator: tx-sender,
        description: description,
        initial-motivation: initial-motivation,
        current-motivation: initial-motivation,
        created-at: current-time,
        last-updated: current-time,
        completed-at: none,
        status: "active"
      })
    
    ;; Record initial motivation entry
    (create-motivation-record todo-id initial-motivation current-time)
    
    (var-set next-todo-id (+ todo-id u1))
    (var-set total-todos-created (+ (var-get total-todos-created) u1))
    
    ;; Update user statistics
    (update-user-motivation-stats tx-sender u1 u0 initial-motivation)
    
    (ok todo-id)
  )
)

;; Update motivation level for a todo item
(define-public (update-motivation-level (todo-id uint) (new-motivation uint))
  (let
    (
      (todo (unwrap! (map-get? todo-items { todo-id: todo-id }) ERR_TODO_NOT_FOUND))
      (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR_INVALID_INPUT))
      (time-since-last-update (- current-time (get last-updated todo)))
    )
    (asserts! (is-eq tx-sender (get creator todo)) ERR_UNAUTHORIZED)
    (asserts! (>= new-motivation MIN_MOTIVATION) ERR_INVALID_MOTIVATION)
    (asserts! (<= new-motivation MAX_MOTIVATION) ERR_INVALID_MOTIVATION)
    (asserts! (is-eq (get status todo) "active") ERR_ALREADY_COMPLETED)
    (asserts! (>= time-since-last-update MOTIVATION_UPDATE_COOLDOWN) ERR_INVALID_INPUT)
    
    (map-set todo-items
      { todo-id: todo-id }
      (merge todo {
        current-motivation: new-motivation,
        last-updated: current-time
      }))
    
    ;; Record motivation update
    (create-motivation-record todo-id new-motivation current-time)
    
    (var-set total-motivation-updates (+ (var-get total-motivation-updates) u1))
    
    (ok {
      previous-motivation: (get current-motivation todo),
      new-motivation: new-motivation,
      time-elapsed: time-since-last-update,
      decay-rate: (calculate-decay-rate (get current-motivation todo) new-motivation time-since-last-update)
    })
  )
)

;; Complete a todo item
(define-public (complete-todo-item (todo-id uint))
  (let
    (
      (todo (unwrap! (map-get? todo-items { todo-id: todo-id }) ERR_TODO_NOT_FOUND))
      (current-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1)) ERR_INVALID_INPUT))
    )
    (asserts! (is-eq tx-sender (get creator todo)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status todo) "active") ERR_ALREADY_COMPLETED)
    
    (map-set todo-items
      { todo-id: todo-id }
      (merge todo {
        completed-at: (some current-time),
        status: "completed"
      }))
    
    ;; Update user completion stats
    (update-user-motivation-stats tx-sender u0 u1 u0)
    
    (ok current-time)
  )
)

;; Archive/cancel a todo item
(define-public (archive-todo-item (todo-id uint))
  (let
    (
      (todo (unwrap! (map-get? todo-items { todo-id: todo-id }) ERR_TODO_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get creator todo)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status todo) "active") ERR_ALREADY_COMPLETED)
    
    (map-set todo-items
      { todo-id: todo-id }
      (merge todo { status: "archived" }))
    
    (ok true)
  )
)

;; Update todo description
(define-public (update-todo-description (todo-id uint) (new-description (string-ascii 200)))
  (let
    (
      (todo (unwrap! (map-get? todo-items { todo-id: todo-id }) ERR_TODO_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get creator todo)) ERR_UNAUTHORIZED)
    (asserts! (> (len new-description) u0) ERR_INVALID_INPUT)
    (asserts! (<= (len new-description) MAX_DESCRIPTION_LENGTH) ERR_INVALID_INPUT)
    (asserts! (is-eq (get status todo) "active") ERR_ALREADY_COMPLETED)
    
    (map-set todo-items
      { todo-id: todo-id }
      (merge todo { description: new-description }))
    
    (ok true)
  )
)

;; read only functions

;; Get todo item details
(define-read-only (get-todo-item (todo-id uint))
  (map-get? todo-items { todo-id: todo-id })
)

;; Calculate motivation half-life for a specific todo
(define-read-only (calculate-half-life (todo-id uint))
  (match (map-get? todo-items { todo-id: todo-id })
    todo
    (let
      (
        (initial-motivation (get initial-motivation todo))
        (current-motivation (get current-motivation todo))
        (time-elapsed (- (get last-updated todo) (get created-at todo)))
      )
      (if (and (> time-elapsed u0) (< current-motivation initial-motivation))
        (let
          (
            (half-initial (/ initial-motivation u2))
            (decay-rate (calculate-decay-rate initial-motivation current-motivation time-elapsed))
          )
          (if (> decay-rate u0)
            (ok (/ u693147 decay-rate)) ;; ln(2) * 1000000 / decay-rate for precision
            ERR_INSUFFICIENT_DATA
          )
        )
        ERR_INSUFFICIENT_DATA
      )
    )
    ERR_TODO_NOT_FOUND
  )
)

;; Get motivation trend analysis for a user
(define-read-only (get-motivation-trend (user principal))
  (let
    (
      (user-stats (default-to
        { total-todos: u0, completed-todos: u0, average-initial-motivation: u0, average-half-life: u0, total-motivation-updates: u0, last-activity: u0 }
        (map-get? user-motivation-stats { user: user })
      ))
    )
    {
      user: user,
      total-todos: (get total-todos user-stats),
      completed-todos: (get completed-todos user-stats),
      completion-rate: (if (> (get total-todos user-stats) u0)
        (/ (* (get completed-todos user-stats) u100) (get total-todos user-stats))
        u0
      ),
      average-initial-motivation: (get average-initial-motivation user-stats),
      average-half-life: (get average-half-life user-stats),
      total-motivation-updates: (get total-motivation-updates user-stats),
      last-activity: (get last-activity user-stats)
    }
  )
)

;; Suggest intervention based on motivation levels
(define-read-only (suggest-intervention (todo-id uint))
  (match (map-get? todo-items { todo-id: todo-id })
    todo
    (let
      (
        (current-motivation (get current-motivation todo))
        (initial-motivation (get initial-motivation todo))
        (motivation-ratio (if (> initial-motivation u0) 
          (/ (* current-motivation u100) initial-motivation) 
          u0))
      )
      (ok {
        todo-id: todo-id,
        current-motivation: current-motivation,
        motivation-ratio: motivation-ratio,
        intervention-needed: (< motivation-ratio u50),
        suggested-action: (get-intervention-suggestion motivation-ratio),
        urgency-level: (get-urgency-level motivation-ratio)
      })
    )
    ERR_TODO_NOT_FOUND
  )
)

;; Get global motivation statistics
(define-read-only (get-global-motivation-stats)
  {
    total-todos-created: (var-get total-todos-created),
    total-motivation-updates: (var-get total-motivation-updates),
    global-average-half-life: (var-get global-average-half-life),
    next-todo-id: (var-get next-todo-id)
  }
)

;; Check if user owns todo
(define-read-only (is-todo-owner (todo-id uint) (user principal))
  (match (map-get? todo-items { todo-id: todo-id })
    todo (is-eq user (get creator todo))
    false
  )
)

;; Get motivation decay rate
(define-read-only (get-decay-rate (todo-id uint))
  (match (map-get? todo-items { todo-id: todo-id })
    todo
    (let
      (
        (initial (get initial-motivation todo))
        (current (get current-motivation todo))
        (time-elapsed (- (get last-updated todo) (get created-at todo)))
      )
      (ok (calculate-decay-rate initial current time-elapsed))
    )
    ERR_TODO_NOT_FOUND
  )
)

;; private functions

;; Calculate decay rate between two motivation levels
(define-private (calculate-decay-rate (initial uint) (current uint) (time-elapsed uint))
  (if (and (> time-elapsed u0) (> initial u0) (<= current initial))
    (let
      (
        (ratio (/ (* current u1000000) initial)) ;; Use precision multiplier
        (natural-log-ratio (approximate-ln ratio))
      )
      (if (> natural-log-ratio u0)
        u0
        (/ (- u0 natural-log-ratio) time-elapsed)
      )
    )
    u0
  )
)

;; Approximate natural logarithm for decay calculations
(define-private (approximate-ln (x uint))
  ;; Simple approximation of ln(x) for x between 0 and 1000000
  ;; Using Taylor series approximation around 1
  (if (<= x u1000000)
    (let
      (
        (diff (- u1000000 x))
        (term1 (/ diff u1000000))
        (term2 (/ (* diff diff) u2000000000000))
      )
      (- term1 term2)
    )
    u0
  )
)

;; Create a motivation record entry
(define-private (create-motivation-record (todo-id uint) (motivation uint) (timestamp uint))
  (let
    (
      (record-id (var-get next-record-id))
    )
    (map-set motivation-records
      { record-id: record-id }
      {
        todo-id: todo-id,
        user: tx-sender,
        motivation-level: motivation,
        timestamp: timestamp,
        decay-rate: u0
      })
    
    (var-set next-record-id (+ record-id u1))
    record-id
  )
)

;; Update user motivation statistics
(define-private (update-user-motivation-stats (user principal) (new-todos uint) (completed-todos uint) (initial-motivation uint))
  (let
    (
      (current-stats (default-to
        { total-todos: u0, completed-todos: u0, average-initial-motivation: u0, average-half-life: u0, total-motivation-updates: u0, last-activity: u0 }
        (map-get? user-motivation-stats { user: user })
      ))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (new-total (+ (get total-todos current-stats) new-todos))
    )
    (map-set user-motivation-stats
      { user: user }
      {
        total-todos: new-total,
        completed-todos: (+ (get completed-todos current-stats) completed-todos),
        average-initial-motivation: (if (> new-total u0)
          (/ (+ (* (get average-initial-motivation current-stats) (get total-todos current-stats)) 
                (* initial-motivation new-todos)) 
             new-total)
          (get average-initial-motivation current-stats)
        ),
        average-half-life: (get average-half-life current-stats),
        total-motivation-updates: (+ (get total-motivation-updates current-stats) new-todos),
        last-activity: current-time
      })
  )
)

;; Get intervention suggestion based on motivation ratio
(define-private (get-intervention-suggestion (motivation-ratio uint))
  (if (< motivation-ratio u25)
    "urgent-break-and-reassess"
    (if (< motivation-ratio u50)
      "take-short-break"
      (if (< motivation-ratio u75)
        "review-goals"
        "continue-current-approach"
      )
    )
  )
)

;; Get urgency level based on motivation ratio
(define-private (get-urgency-level (motivation-ratio uint))
  (if (< motivation-ratio u25)
    u3  ;; High urgency
    (if (< motivation-ratio u50)
      u2  ;; Medium urgency
      (if (< motivation-ratio u75)
        u1  ;; Low urgency
        u0  ;; No urgency
      )
    )
  )
)

