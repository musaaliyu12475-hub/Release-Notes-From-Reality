;; Breaking Change Linter
;; Flags silent breaking changes and drafts migration steps

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-severity (err u202))
(define-constant err-already-exists (err u203))
(define-constant err-empty-description (err u204))
(define-constant err-change-resolved (err u205))
(define-constant err-unauthorized (err u206))

;; Severity levels
(define-constant severity-low "low")
(define-constant severity-medium "medium")
(define-constant severity-high "high")
(define-constant severity-critical "critical")

;; Data Variables
(define-data-var change-count uint u0)
(define-data-var migration-guide-count uint u0)
(define-data-var unresolved-count uint u0)

;; Data Maps
;; Store breaking change information
(define-map breaking-changes
  { change-id: uint }
  {
    description: (string-utf8 500),
    severity: (string-ascii 20),
    affected-module: (string-ascii 100),
    detected-at: uint,
    reporter: principal,
    resolved: bool,
    migration-guide-id: (optional uint),
    commit-hash: (optional (string-ascii 40))
  }
)

;; Store migration guides
(define-map migration-guides
  { guide-id: uint }
  {
    change-id: uint,
    title: (string-utf8 200),
    steps: (string-utf8 2000),
    code-example-before: (string-utf8 500),
    code-example-after: (string-utf8 500),
    estimated-effort: uint,
    created-by: principal,
    approved: bool
  }
)

;; Store API endpoint information for tracking
(define-map tracked-apis
  { api-path: (string-ascii 200) }
  {
    version: uint,
    deprecated: bool,
    deprecation-date: (optional uint),
    replacement-path: (optional (string-ascii 200)),
    last-checked: uint
  }
)

;; Store deprecation warnings
(define-map deprecation-warnings
  { warning-id: uint }
  {
    api-path: (string-ascii 200),
    reason: (string-utf8 300),
    deadline: uint,
    alternative: (string-utf8 300),
    issued-at: uint
  }
)

;; Authorized reporters
(define-map authorized-reporters
  { reporter: principal }
  { authorized: bool }
)

;; Severity statistics
(define-map severity-stats
  { severity: (string-ascii 20) }
  { count: uint }
)

;; Private Functions
(define-private (is-valid-severity (severity (string-ascii 20)))
  (or
    (is-eq severity severity-low)
    (or
      (is-eq severity severity-medium)
      (or
        (is-eq severity severity-high)
        (is-eq severity severity-critical)
      )
    )
  )
)

(define-private (update-severity-stats (severity (string-ascii 20)))
  (let
    (
      (current-count (default-to u0 (get count (map-get? severity-stats { severity: severity }))))
    )
    (map-set severity-stats
      { severity: severity }
      { count: (+ current-count u1) }
    )
    true
  )
)

(define-private (severity-to-priority (severity (string-ascii 20)))
  (if (is-eq severity severity-critical)
    u4
    (if (is-eq severity severity-high)
      u3
      (if (is-eq severity severity-medium)
        u2
        u1
      )
    )
  )
)

;; Read-only Functions
(define-read-only (get-breaking-change (change-id uint))
  (map-get? breaking-changes { change-id: change-id })
)

(define-read-only (get-migration-guide (guide-id uint))
  (map-get? migration-guides { guide-id: guide-id })
)

(define-read-only (get-tracked-api (api-path (string-ascii 200)))
  (map-get? tracked-apis { api-path: api-path })
)

(define-read-only (get-deprecation-warning (warning-id uint))
  (map-get? deprecation-warnings { warning-id: warning-id })
)

(define-read-only (get-total-changes)
  (var-get change-count)
)

(define-read-only (get-unresolved-count)
  (var-get unresolved-count)
)

(define-read-only (get-severity-stats (severity (string-ascii 20)))
  (map-get? severity-stats { severity: severity })
)

(define-read-only (is-authorized-reporter (reporter principal))
  (default-to false (get authorized (map-get? authorized-reporters { reporter: reporter })))
)

(define-read-only (get-change-priority (change-id uint))
  (match (map-get? breaking-changes { change-id: change-id })
    change (ok (severity-to-priority (get severity change)))
    err-not-found
  )
)

;; Public Functions
(define-public (authorize-reporter (reporter principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-reporters { reporter: reporter } { authorized: true }))
  )
)

(define-public (revoke-reporter (reporter principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-reporters { reporter: reporter } { authorized: false }))
  )
)

(define-public (flag-breaking-change
    (description (string-utf8 500))
    (severity (string-ascii 20))
    (affected-module (string-ascii 100))
    (commit-hash (optional (string-ascii 40)))
  )
  (let
    (
      (change-id (+ (var-get change-count) u1))
    )
    ;; Validations
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-reporter tx-sender)) err-unauthorized)
    (asserts! (is-valid-severity severity) err-invalid-severity)
    (asserts! (> (len description) u0) err-empty-description)

    ;; Store breaking change
    (map-set breaking-changes
      { change-id: change-id }
      {
        description: description,
        severity: severity,
        affected-module: affected-module,
        detected-at: stacks-block-height,
        reporter: tx-sender,
        resolved: false,
        migration-guide-id: none,
        commit-hash: commit-hash
      }
    )

    ;; Update counters
    (var-set change-count change-id)
    (var-set unresolved-count (+ (var-get unresolved-count) u1))

    ;; Update severity statistics
    (update-severity-stats severity)

    (ok change-id)
  )
)

(define-public (create-migration-guide
    (change-id uint)
    (title (string-utf8 200))
    (steps (string-utf8 2000))
    (code-before (string-utf8 500))
    (code-after (string-utf8 500))
    (effort uint)
  )
  (let
    (
      (guide-id (+ (var-get migration-guide-count) u1))
      (change-data (unwrap! (map-get? breaking-changes { change-id: change-id }) err-not-found))
    )
    ;; Validations
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-reporter tx-sender)) err-unauthorized)
    (asserts! (> (len title) u0) err-empty-description)
    (asserts! (> (len steps) u0) err-empty-description)

    ;; Create migration guide
    (map-set migration-guides
      { guide-id: guide-id }
      {
        change-id: change-id,
        title: title,
        steps: steps,
        code-example-before: code-before,
        code-example-after: code-after,
        estimated-effort: effort,
        created-by: tx-sender,
        approved: false
      }
    )

    ;; Link guide to breaking change
    (map-set breaking-changes
      { change-id: change-id }
      (merge change-data { migration-guide-id: (some guide-id) })
    )

    (var-set migration-guide-count guide-id)
    (ok guide-id)
  )
)

(define-public (approve-migration-guide (guide-id uint))
  (let
    (
      (guide-data (unwrap! (map-get? migration-guides { guide-id: guide-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get approved guide-data) false) err-already-exists)

    (ok (map-set migration-guides
      { guide-id: guide-id }
      (merge guide-data { approved: true })
    ))
  )
)

(define-public (resolve-breaking-change (change-id uint))
  (let
    (
      (change-data (unwrap! (map-get? breaking-changes { change-id: change-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get resolved change-data) false) err-change-resolved)

    ;; Mark as resolved
    (map-set breaking-changes
      { change-id: change-id }
      (merge change-data { resolved: true })
    )

    ;; Decrement unresolved count
    (var-set unresolved-count (- (var-get unresolved-count) u1))
    (ok true)
  )
)

(define-public (track-api
    (api-path (string-ascii 200))
    (version uint)
  )
  (begin
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-reporter tx-sender)) err-unauthorized)

    (ok (map-set tracked-apis
      { api-path: api-path }
      {
        version: version,
        deprecated: false,
        deprecation-date: none,
        replacement-path: none,
        last-checked: stacks-block-height
      }
    ))
  )
)

(define-public (deprecate-api
    (api-path (string-ascii 200))
    (replacement (optional (string-ascii 200)))
  )
  (let
    (
      (api-data (unwrap! (map-get? tracked-apis { api-path: api-path }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)

    (ok (map-set tracked-apis
      { api-path: api-path }
      (merge api-data {
        deprecated: true,
        deprecation-date: (some stacks-block-height),
        replacement-path: replacement
      })
    ))
  )
)

(define-public (issue-deprecation-warning
    (api-path (string-ascii 200))
    (reason (string-utf8 300))
    (deadline uint)
    (alternative (string-utf8 300))
  )
  (let
    (
      (warning-id (+ (var-get change-count) u1))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-reporter tx-sender)) err-unauthorized)

    (map-set deprecation-warnings
      { warning-id: warning-id }
      {
        api-path: api-path,
        reason: reason,
        deadline: deadline,
        alternative: alternative,
        issued-at: stacks-block-height
      }
    )

    (ok warning-id)
  )
)

;; Initialize contract owner as authorized reporter
(map-set authorized-reporters { reporter: contract-owner } { authorized: true })

;; title: breaking-change-linter
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

