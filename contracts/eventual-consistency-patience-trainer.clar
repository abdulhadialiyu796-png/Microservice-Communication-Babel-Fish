;; title: eventual-consistency-patience-trainer
;; version: 1.0.0
;; summary: Teaches developers and users to accept eventual consistency in distributed systems
;; description: A training system that manages education modules, tracks user progress,
;;              and builds patience for distributed system behaviors

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-training-incomplete (err u105))
(define-constant err-insufficient-patience (err u106))

;; Patience level thresholds
(define-constant patience-novice u0)
(define-constant patience-intermediate u5)
(define-constant patience-advanced u15)
(define-constant patience-master u30)

;; Data Variables
(define-data-var total-training-modules uint u0)
(define-data-var total-users uint u0)
(define-data-var system-active bool true)

;; Data Maps

;; Training module registry
(define-map training-modules
  { module-id: (string-ascii 64) }
  {
    title: (string-utf8 256),
    description: (string-utf8 512),
    duration-minutes: uint,
    difficulty-level: uint,
    created-at: uint,
    active: bool,
    completion-count: uint
  }
)

;; User training progress
(define-map user-progress
  { user: principal, module-id: (string-ascii 64) }
  {
    started-at: uint,
    completed-at: (optional uint),
    attempts: uint,
    patience-score: uint,
    status: (string-ascii 20)
  }
)

;; User patience levels
(define-map user-patience-level
  { user: principal }
  {
    total-completions: uint,
    patience-points: uint,
    rank: (string-ascii 20),
    last-training: uint,
    certified: bool
  }
)

;; Training achievements
(define-map user-achievements
  { user: principal, achievement-id: (string-ascii 64) }
  {
    earned-at: uint,
    module-id: (string-ascii 64),
    description: (string-utf8 256)
  }
)

;; Module prerequisites
(define-map module-prerequisites
  { module-id: (string-ascii 64) }
  {
    required-patience: uint,
    prerequisite-modules: (list 5 (string-ascii 64))
  }
)

;; Public Functions

;; Register a new training module
(define-public (register-training-module 
                 (module-id (string-ascii 64))
                 (title (string-utf8 256))
                 (description (string-utf8 512))
                 (duration uint)
                 (difficulty uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> duration u0) err-invalid-input)
    (asserts! (<= difficulty u5) err-invalid-input)
    (asserts! (is-none (map-get? training-modules { module-id: module-id })) err-already-exists)
    
    (map-set training-modules
      { module-id: module-id }
      {
        title: title,
        description: description,
        duration-minutes: duration,
        difficulty-level: difficulty,
        created-at: stacks-block-height,
        active: true,
        completion-count: u0
      }
    )
    (var-set total-training-modules (+ (var-get total-training-modules) u1))
    (ok true)
  )
)

;; Start training for a module
(define-public (start-training (module-id (string-ascii 64)))
  (let
    (
      (module-data (unwrap! (map-get? training-modules { module-id: module-id }) err-not-found))
      (user-data (default-to 
                   { total-completions: u0, patience-points: u0, rank: "novice", 
                     last-training: u0, certified: false }
                   (map-get? user-patience-level { user: tx-sender })))
      (existing-progress (map-get? user-progress { user: tx-sender, module-id: module-id }))
    )
    (asserts! (get active module-data) err-invalid-input)
    (asserts! (var-get system-active) err-unauthorized)
    (asserts! (is-none existing-progress) err-already-exists)
    
    (map-set user-progress
      { user: tx-sender, module-id: module-id }
      {
        started-at: stacks-block-height,
        completed-at: none,
        attempts: u1,
        patience-score: u0,
        status: "in-progress"
      }
    )
    
    (if (is-eq (get total-completions user-data) u0)
      (begin
        (var-set total-users (+ (var-get total-users) u1))
        (map-set user-patience-level
          { user: tx-sender }
          {
            total-completions: u0,
            patience-points: u0,
            rank: "novice",
            last-training: stacks-block-height,
            certified: false
          }
        )
      )
      true
    )
    (ok true)
  )
)

;; Complete training module
(define-public (complete-training 
                 (module-id (string-ascii 64))
                 (patience-earned uint))
  (let
    (
      (progress (unwrap! (map-get? user-progress { user: tx-sender, module-id: module-id }) 
                         err-not-found))
      (module-data (unwrap! (map-get? training-modules { module-id: module-id }) err-not-found))
      (user-data (unwrap! (map-get? user-patience-level { user: tx-sender }) err-not-found))
    )
    (asserts! (is-eq (get status progress) "in-progress") err-training-incomplete)
    (asserts! (<= patience-earned u100) err-invalid-input)
    
    ;; Update progress
    (map-set user-progress
      { user: tx-sender, module-id: module-id }
      {
        started-at: (get started-at progress),
        completed-at: (some stacks-block-height),
        attempts: (get attempts progress),
        patience-score: patience-earned,
        status: "completed"
      }
    )
    
    ;; Update user patience level
    (let
      (
        (new-patience (+ (get patience-points user-data) patience-earned))
        (new-completions (+ (get total-completions user-data) u1))
        (new-rank (calculate-rank new-patience))
      )
      (map-set user-patience-level
        { user: tx-sender }
        {
          total-completions: new-completions,
          patience-points: new-patience,
          rank: new-rank,
          last-training: stacks-block-height,
          certified: (>= new-patience patience-master)
        }
      )
    )
    
    ;; Update module completion count
    (map-set training-modules
      { module-id: module-id }
      (merge module-data { completion-count: (+ (get completion-count module-data) u1) })
    )
    
    (ok true)
  )
)

;; Award achievement
(define-public (award-achievement
                 (user principal)
                 (achievement-id (string-ascii 64))
                 (module-id (string-ascii 64))
                 (description (string-utf8 256)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? user-achievements 
                        { user: user, achievement-id: achievement-id })) 
              err-already-exists)
    
    (map-set user-achievements
      { user: user, achievement-id: achievement-id }
      {
        earned-at: stacks-block-height,
        module-id: module-id,
        description: description
      }
    )
    (ok true)
  )
)

;; Set module prerequisites
(define-public (set-prerequisites
                 (module-id (string-ascii 64))
                 (required-patience uint)
                 (prerequisite-list (list 5 (string-ascii 64))))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (map-get? training-modules { module-id: module-id })) err-not-found)
    
    (map-set module-prerequisites
      { module-id: module-id }
      {
        required-patience: required-patience,
        prerequisite-modules: prerequisite-list
      }
    )
    (ok true)
  )
)

;; Toggle system active status
(define-public (toggle-system (active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set system-active active)
    (ok true)
  )
)

;; Read-only Functions

;; Get training module info
(define-read-only (get-training-module (module-id (string-ascii 64)))
  (map-get? training-modules { module-id: module-id })
)

;; Get user progress for a module
(define-read-only (get-user-progress (user principal) (module-id (string-ascii 64)))
  (map-get? user-progress { user: user, module-id: module-id })
)

;; Get user patience level
(define-read-only (get-patience-level (user principal))
  (map-get? user-patience-level { user: user })
)

;; Get achievement
(define-read-only (get-achievement (user principal) (achievement-id (string-ascii 64)))
  (map-get? user-achievements { user: user, achievement-id: achievement-id })
)

;; Get module prerequisites
(define-read-only (get-prerequisites (module-id (string-ascii 64)))
  (map-get? module-prerequisites { module-id: module-id })
)

;; Get statistics
(define-read-only (get-system-stats)
  {
    total-modules: (var-get total-training-modules),
    total-users: (var-get total-users),
    system-active: (var-get system-active)
  }
)

;; Check if user is certified
(define-read-only (is-certified (user principal))
  (match (map-get? user-patience-level { user: user })
    user-data (ok (get certified user-data))
    (ok false)
  )
)

;; Private Functions

;; Calculate rank based on patience points
(define-private (calculate-rank (patience-points uint))
  (if (>= patience-points patience-master)
    "master"
    (if (>= patience-points patience-advanced)
      "advanced"
      (if (>= patience-points patience-intermediate)
        "intermediate"
        "novice"
      )
    )
  )
)
