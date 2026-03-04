;; title: distributed-transaction-apologizer
;; version: 1.0.0
;; summary: Manages communication with users when distributed transactions enter uncertain states
;; description: Handles transaction state tracking, automated user notifications, and apology
;;              management for quantum states in distributed systems

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-state (err u203))
(define-constant err-invalid-input (err u204))
(define-constant err-unauthorized (err u205))
(define-constant err-transaction-finalized (err u206))

;; Transaction states
(define-constant state-pending "pending")
(define-constant state-committed "committed")
(define-constant state-rolled-back "rolled-back")
(define-constant state-quantum "quantum")
(define-constant state-investigating "investigating")
(define-constant state-resolved "resolved")

;; Apology severity levels
(define-constant severity-low u1)
(define-constant severity-medium u2)
(define-constant severity-high u3)
(define-constant severity-critical u4)

;; Data Variables
(define-data-var total-transactions uint u0)
(define-data-var total-apologies-sent uint u0)
(define-data-var quantum-transaction-count uint u0)
(define-data-var system-operational bool true)

;; Data Maps

;; Transaction records
(define-map transactions
  { tx-id: uint }
  {
    user: principal,
    amount: uint,
    initiated-at: uint,
    last-updated: uint,
    state: (string-ascii 20),
    description: (string-utf8 256),
    attempts: uint,
    finalized: bool
  }
)

;; Apology records
(define-map apologies
  { tx-id: uint, apology-id: uint }
  {
    user: principal,
    sent-at: uint,
    severity: uint,
    message: (string-utf8 512),
    template-id: (string-ascii 64),
    acknowledged: bool,
    acknowledged-at: (optional uint)
  }
)

;; User notification preferences
(define-map user-preferences
  { user: principal }
  {
    notify-on-pending: bool,
    notify-on-quantum: bool,
    notify-on-resolution: bool,
    max-daily-notifications: uint,
    last-notification: uint
  }
)

;; Apology templates
(define-map apology-templates
  { template-id: (string-ascii 64) }
  {
    name: (string-utf8 128),
    message: (string-utf8 512),
    severity: uint,
    active: bool,
    usage-count: uint
  }
)

;; Transaction state history
(define-map transaction-history
  { tx-id: uint, version: uint }
  {
    state: (string-ascii 20),
    changed-at: uint,
    changed-by: principal,
    reason: (string-utf8 256)
  }
)

;; Resolution tracking
(define-map resolutions
  { tx-id: uint }
  {
    resolved-at: uint,
    resolver: principal,
    final-state: (string-ascii 20),
    resolution-notes: (string-utf8 512),
    user-satisfied: bool
  }
)

;; Public Functions

;; Record a new transaction
(define-public (record-transaction
                 (user principal)
                 (amount uint)
                 (description (string-utf8 256)))
  (let
    (
      (tx-id (+ (var-get total-transactions) u1))
    )
    (asserts! (var-get system-operational) err-unauthorized)
    (asserts! (> amount u0) err-invalid-input)
    
    (map-set transactions
      { tx-id: tx-id }
      {
        user: user,
        amount: amount,
        initiated-at: stacks-block-height,
        last-updated: stacks-block-height,
        state: state-pending,
        description: description,
        attempts: u1,
        finalized: false
      }
    )
    
    (map-set transaction-history
      { tx-id: tx-id, version: u1 }
      {
        state: state-pending,
        changed-at: stacks-block-height,
        changed-by: tx-sender,
        reason: u"Transaction initiated"
      }
    )
    
    (var-set total-transactions tx-id)
    (ok tx-id)
  )
)

;; Update transaction state
(define-public (update-transaction-state
                 (tx-id uint)
                 (new-state (string-ascii 20))
                 (reason (string-utf8 256)))
  (let
    (
      (tx-data (unwrap! (map-get? transactions { tx-id: tx-id }) err-not-found))
      (version (get-next-version tx-id))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (get finalized tx-data)) err-transaction-finalized)
    (asserts! (is-valid-state new-state) err-invalid-state)
    
    (map-set transactions
      { tx-id: tx-id }
      (merge tx-data {
        state: new-state,
        last-updated: stacks-block-height,
        attempts: (+ (get attempts tx-data) u1)
      })
    )
    
    (map-set transaction-history
      { tx-id: tx-id, version: version }
      {
        state: new-state,
        changed-at: stacks-block-height,
        changed-by: tx-sender,
        reason: reason
      }
    )
    
    (if (is-eq new-state state-quantum)
      (var-set quantum-transaction-count (+ (var-get quantum-transaction-count) u1))
      true
    )
    
    (ok true)
  )
)

;; Send apology to user
(define-public (send-apology
                 (tx-id uint)
                 (template-id (string-ascii 64))
                 (custom-message (optional (string-utf8 512))))
  (let
    (
      (tx-data (unwrap! (map-get? transactions { tx-id: tx-id }) err-not-found))
      (template (unwrap! (map-get? apology-templates { template-id: template-id }) err-not-found))
      (apology-id (+ (var-get total-apologies-sent) u1))
      (final-message (default-to (get message template) custom-message))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get active template) err-invalid-input)
    
    (map-set apologies
      { tx-id: tx-id, apology-id: apology-id }
      {
        user: (get user tx-data),
        sent-at: stacks-block-height,
        severity: (get severity template),
        message: final-message,
        template-id: template-id,
        acknowledged: false,
        acknowledged-at: none
      }
    )
    
    (map-set apology-templates
      { template-id: template-id }
      (merge template { usage-count: (+ (get usage-count template) u1) })
    )
    
    (var-set total-apologies-sent apology-id)
    (ok apology-id)
  )
)

;; User acknowledges apology
(define-public (acknowledge-apology (tx-id uint) (apology-id uint))
  (let
    (
      (apology (unwrap! (map-get? apologies { tx-id: tx-id, apology-id: apology-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get user apology)) err-unauthorized)
    (asserts! (not (get acknowledged apology)) err-already-exists)
    
    (map-set apologies
      { tx-id: tx-id, apology-id: apology-id }
      (merge apology {
        acknowledged: true,
        acknowledged-at: (some stacks-block-height)
      })
    )
    (ok true)
  )
)

;; Create apology template
(define-public (create-apology-template
                 (template-id (string-ascii 64))
                 (name (string-utf8 128))
                 (message (string-utf8 512))
                 (severity uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= severity severity-critical) err-invalid-input)
    (asserts! (is-none (map-get? apology-templates { template-id: template-id })) err-already-exists)
    
    (map-set apology-templates
      { template-id: template-id }
      {
        name: name,
        message: message,
        severity: severity,
        active: true,
        usage-count: u0
      }
    )
    (ok true)
  )
)

;; Set user notification preferences
(define-public (set-notification-preferences
                 (notify-pending bool)
                 (notify-quantum bool)
                 (notify-resolution bool)
                 (max-daily uint))
  (begin
    (map-set user-preferences
      { user: tx-sender }
      {
        notify-on-pending: notify-pending,
        notify-on-quantum: notify-quantum,
        notify-on-resolution: notify-resolution,
        max-daily-notifications: max-daily,
        last-notification: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Resolve transaction
(define-public (resolve-transaction
                 (tx-id uint)
                 (final-state (string-ascii 20))
                 (notes (string-utf8 512))
                 (user-satisfied bool))
  (let
    (
      (tx-data (unwrap! (map-get? transactions { tx-id: tx-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (get finalized tx-data)) err-transaction-finalized)
    
    (map-set transactions
      { tx-id: tx-id }
      (merge tx-data {
        state: state-resolved,
        finalized: true,
        last-updated: stacks-block-height
      })
    )
    
    (map-set resolutions
      { tx-id: tx-id }
      {
        resolved-at: stacks-block-height,
        resolver: tx-sender,
        final-state: final-state,
        resolution-notes: notes,
        user-satisfied: user-satisfied
      }
    )
    (ok true)
  )
)

;; Toggle system operational status
(define-public (toggle-system (operational bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set system-operational operational)
    (ok true)
  )
)

;; Read-only Functions

;; Get transaction details
(define-read-only (get-transaction (tx-id uint))
  (map-get? transactions { tx-id: tx-id })
)

;; Get apology details
(define-read-only (get-apology (tx-id uint) (apology-id uint))
  (map-get? apologies { tx-id: tx-id, apology-id: apology-id })
)

;; Get apology template
(define-read-only (get-template (template-id (string-ascii 64)))
  (map-get? apology-templates { template-id: template-id })
)

;; Get user preferences
(define-read-only (get-user-preferences (user principal))
  (map-get? user-preferences { user: user })
)

;; Get transaction history
(define-read-only (get-transaction-history (tx-id uint) (version uint))
  (map-get? transaction-history { tx-id: tx-id, version: version })
)

;; Get resolution
(define-read-only (get-resolution (tx-id uint))
  (map-get? resolutions { tx-id: tx-id })
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    total-transactions: (var-get total-transactions),
    total-apologies: (var-get total-apologies-sent),
    quantum-transactions: (var-get quantum-transaction-count),
    operational: (var-get system-operational)
  }
)

;; Check if transaction is in quantum state
(define-read-only (is-quantum-state (tx-id uint))
  (match (map-get? transactions { tx-id: tx-id })
    tx-data (ok (is-eq (get state tx-data) state-quantum))
    (ok false)
  )
)

;; Private Functions

;; Validate state transition
(define-private (is-valid-state (state (string-ascii 20)))
  (or
    (is-eq state state-pending)
    (or
      (is-eq state state-committed)
      (or
        (is-eq state state-rolled-back)
        (or
          (is-eq state state-quantum)
          (or
            (is-eq state state-investigating)
            (is-eq state state-resolved)
          )
        )
      )
    )
  )
)

;; Get next version number for history
(define-private (get-next-version (tx-id uint))
  (+ (count-history-entries tx-id) u1)
)

;; Count history entries (simplified - returns attempt count as proxy)
(define-private (count-history-entries (tx-id uint))
  (match (map-get? transactions { tx-id: tx-id })
    tx-data (get attempts tx-data)
    u0
  )
)
