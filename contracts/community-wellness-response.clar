;; Community Wellness Response Contract
;; Trained peer counselor dispatch and crisis de-escalation protocols
;; No cross-contract calls or trait usage

;; ----------------
;; Constants
;; ----------------
(define-constant ERR_UNAUTHORIZED u100)
(define-constant ERR_NOT_FOUND u101)
(define-constant ERR_ALREADY_EXISTS u102)
(define-constant ERR_INVALID_INPUT u103)
(define-constant ERR_INACTIVE u104)
(define-constant ERR_CAPACITY u105)
(define-constant ERR_STATUS u106)

(define-constant contract-owner tx-sender)

;; ----------------
;; Data Variables
;; ----------------
(define-data-var responder-id-counter uint u0)
(define-data-var incident-id-counter uint u0)
(define-data-var protocol-id-counter uint u0)
(define-data-var total-dispatches uint u0)
(define-data-var total-resolutions uint u0)

;; ----------------
;; Data Maps
;; ----------------
;; Registered peer responders
(define-map responders
  { responder-id: uint }
  {
    user: principal,
    name: (string-ascii 80),
    languages: (string-ascii 80),
    certifications: (string-ascii 120),
    years-experience: uint,
    availability: (string-ascii 60),
    on-duty: bool,
    rating: uint,        ;; 0..5
    active: bool
  }
)

;; Crisis incidents
(define-map incidents
  { incident-id: uint }
  {
    reporter: principal,
    summary: (string-ascii 200),
    location: (string-ascii 120),
    urgency: uint,       ;; 1..5
    status: (string-ascii 20), ;; open, assigned, resolved, canceled
    assigned-responder: (optional uint),
    created-at: uint,
    resolved-at: uint,
    outcome: (string-ascii 160)
  }
)

;; De-escalation protocols library
(define-map protocols
  { protocol-id: uint }
  {
    title: (string-ascii 80),
    description: (string-ascii 220),
    tags: (string-ascii 120),
    steps: (string-ascii 300),
    version: uint,
    active: bool
  }
)

;; Responder assignment ledger
(define-map assignments
  { incident-id: uint, responder-id: uint }
  {
    assigned-at: uint,
    acknowledged: bool,
    arrival-time: uint,
    notes: (string-ascii 200)
  }
)

;; Training and recertifications
(define-map training-records
  { responder-id: uint, record-id: uint }
  {
    course: (string-ascii 100),
    completion-date: uint,
    provider: (string-ascii 100),
    expiry-date: uint,
    verified: bool
  }
)

;; ----------------
;; Public functions
;; ----------------

;; Register a peer responder
(define-public (register-responder (name (string-ascii 80))
                                  (languages (string-ascii 80))
                                  (certifications (string-ascii 120))
                                  (years-experience uint)
                                  (availability (string-ascii 60)))
  (let ((new-id (+ (var-get responder-id-counter) u1)))
    (asserts! (> (len name) u0) (err ERR_INVALID_INPUT))
    (map-set responders { responder-id: new-id }
      {
        user: tx-sender,
        name: name,
        languages: languages,
        certifications: certifications,
        years-experience: years-experience,
        availability: availability,
        on-duty: false,
        rating: u5,
        active: true
      }
    )
    (var-set responder-id-counter new-id)
    (ok new-id)
  )
)

;; Toggle responder duty status (self)
(define-public (toggle-duty (responder-id uint) (on-duty bool))
  (let ((r (unwrap! (map-get? responders { responder-id: responder-id }) (err ERR_NOT_FOUND))))
    (asserts! (is-eq (get user r) tx-sender) (err ERR_UNAUTHORIZED))
    (asserts! (get active r) (err ERR_INACTIVE))
    (map-set responders { responder-id: responder-id }
      (merge r { on-duty: on-duty })
    )
    (ok on-duty)
  )
)

;; File a new crisis incident
(define-public (report-incident (summary (string-ascii 200))
                               (location (string-ascii 120))
                               (urgency uint))
  (let ((new-id (+ (var-get incident-id-counter) u1))
        (now stacks-block-height))
    (asserts! (> (len summary) u0) (err ERR_INVALID_INPUT))
    (asserts! (and (>= urgency u1) (<= urgency u5)) (err ERR_INVALID_INPUT))
    (map-set incidents { incident-id: new-id }
      {
        reporter: tx-sender,
        summary: summary,
        location: location,
        urgency: urgency,
        status: "open",
        assigned-responder: none,
        created-at: now,
        resolved-at: u0,
        outcome: ""
      }
    )
    (var-set incident-id-counter new-id)
    (ok new-id)
  )
)

;; Assign an on-duty responder (coordinator-only: contract-owner)
(define-public (assign-responder (incident-id uint) (responder-id uint))
  (let ((inc (unwrap! (map-get? incidents { incident-id: incident-id }) (err ERR_NOT_FOUND)))
        (res (unwrap! (map-get? responders { responder-id: responder-id }) (err ERR_NOT_FOUND)))
        (now stacks-block-height))
    (asserts! (is-eq tx-sender contract-owner) (err ERR_UNAUTHORIZED))
    (asserts! (is-eq (get status inc) "open") (err ERR_STATUS))
    (asserts! (and (get active res) (get on-duty res)) (err ERR_INACTIVE))
    (map-set assignments { incident-id: incident-id, responder-id: responder-id }
      { assigned-at: now, acknowledged: false, arrival-time: u0, notes: "" })
    (map-set incidents { incident-id: incident-id }
      (merge inc { status: "assigned", assigned-responder: (some responder-id) })
    )
    (var-set total-dispatches (+ (var-get total-dispatches) u1))
    (ok true)
  )
)

;; Responder acknowledges assignment
(define-public (acknowledge-assignment (incident-id uint) (responder-id uint))
  (let ((r (unwrap! (map-get? responders { responder-id: responder-id }) (err ERR_NOT_FOUND)))
        (as (unwrap! (map-get? assignments { incident-id: incident-id, responder-id: responder-id }) (err ERR_NOT_FOUND))))
    (asserts! (is-eq (get user r) tx-sender) (err ERR_UNAUTHORIZED))
    (map-set assignments { incident-id: incident-id, responder-id: responder-id }
      (merge as { acknowledged: true })
    )
    (ok true)
  )
)

;; Record arrival and de-escalation notes
(define-public (record-arrival (incident-id uint) (responder-id uint) (notes (string-ascii 200)))
  (let ((r (unwrap! (map-get? responders { responder-id: responder-id }) (err ERR_NOT_FOUND)))
        (as (unwrap! (map-get? assignments { incident-id: incident-id, responder-id: responder-id }) (err ERR_NOT_FOUND)))
        (now stacks-block-height))
    (asserts! (is-eq (get user r) tx-sender) (err ERR_UNAUTHORIZED))
    (map-set assignments { incident-id: incident-id, responder-id: responder-id }
      (merge as { arrival-time: now, notes: notes })
    )
    (ok true)
  )
)

;; Resolve an incident with outcome and rating update
(define-public (resolve-incident (incident-id uint)
                                (outcome (string-ascii 160))
                                (responder-id uint)
                                (responder-rating uint))
  (let ((inc (unwrap! (map-get? incidents { incident-id: incident-id }) (err ERR_NOT_FOUND)))
        (res (unwrap! (map-get? responders { responder-id: responder-id }) (err ERR_NOT_FOUND)))
        (now stacks-block-height))
    (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (get reporter inc))) (err ERR_UNAUTHORIZED))
    (asserts! (is-eq (get status inc) "assigned") (err ERR_STATUS))
    (asserts! (and (>= responder-rating u0) (<= responder-rating u5)) (err ERR_INVALID_INPUT))
    ;; Close incident
    (map-set incidents { incident-id: incident-id }
      (merge inc { status: "resolved", resolved-at: now, outcome: outcome })
    )
    ;; Simple rolling rating update (clamped 0..5)
    (let ((new-rating (min u5 (max u0 (/ (+ (* (get rating res) u4) responder-rating) u5)))))
      (map-set responders { responder-id: responder-id }
        (merge res { rating: new-rating })
      )
    )
    (var-set total-resolutions (+ (var-get total-resolutions) u1))
    (ok true)
  )
)

;; Add a de-escalation protocol (owner)
(define-public (add-protocol (title (string-ascii 80))
                            (description (string-ascii 220))
                            (tags (string-ascii 120))
                            (steps (string-ascii 300)))
  (let ((pid (+ (var-get protocol-id-counter) u1)))
    (asserts! (is-eq tx-sender contract-owner) (err ERR_UNAUTHORIZED))
    (asserts! (> (len title) u0) (err ERR_INVALID_INPUT))
    (map-set protocols { protocol-id: pid }
      { title: title, description: description, tags: tags, steps: steps, version: u1, active: true }
    )
    (var-set protocol-id-counter pid)
    (ok pid)
  )
)

;; Update a protocol (owner)
(define-public (update-protocol (protocol-id uint)
                               (title (string-ascii 80))
                               (description (string-ascii 220))
                               (tags (string-ascii 120))
                               (steps (string-ascii 300))
                               (active bool))
  (let ((p (unwrap! (map-get? protocols { protocol-id: protocol-id }) (err ERR_NOT_FOUND))))
    (asserts! (is-eq tx-sender contract-owner) (err ERR_UNAUTHORIZED))
    (map-set protocols { protocol-id: protocol-id }
      (merge p {
        title: title,
        description: description,
        tags: tags,
        steps: steps,
        version: (+ (get version p) u1),
        active: active
      })
    )
    (ok true)
  )
)

;; Cancel an incident (reporter or owner)
(define-public (cancel-incident (incident-id uint))
  (let ((inc (unwrap! (map-get? incidents { incident-id: incident-id }) (err ERR_NOT_FOUND))))
    (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (get reporter inc))) (err ERR_UNAUTHORIZED))
    (asserts! (or (is-eq (get status inc) "open") (is-eq (get status inc) "assigned")) (err ERR_STATUS))
    (map-set incidents { incident-id: incident-id }
      (merge inc { status: "canceled" })
    )
    (ok true)
  )
)

;; ----------------
;; Read-only functions
;; ----------------
(define-read-only (get-responder (responder-id uint))
  (map-get? responders { responder-id: responder-id })
)

(define-read-only (get-incident (incident-id uint))
  (map-get? incidents { incident-id: incident-id })
)

(define-read-only (get-protocol (protocol-id uint))
  (map-get? protocols { protocol-id: protocol-id })
)

(define-read-only (get-assignment (incident-id uint) (responder-id uint))
  (map-get? assignments { incident-id: incident-id, responder-id: responder-id })
)

(define-read-only (get-stats)
  {
    responders: (var-get responder-id-counter),
    incidents: (var-get incident-id-counter),
    protocols: (var-get protocol-id-counter),
    total-dispatches: (var-get total-dispatches),
    total-resolutions: (var-get total-resolutions)
  }
)

;; ----------------
;; Private helpers
;; ----------------
(define-private (min (a uint) (b uint)) (if (< a b) a b))
(define-private (max (a uint) (b uint)) (if (> a b) a b))
