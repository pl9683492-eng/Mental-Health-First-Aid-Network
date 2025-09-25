;; Mental Health Resource Hub Contract
;; Accessible therapy matching and sliding-scale treatment coordination
;; No cross-contract calls or trait usage

;; ----------------
;; Constants
;; ----------------
(define-constant ERR_UNAUTHORIZED u200)
(define-constant ERR_NOT_FOUND u201)
(define-constant ERR_ALREADY_EXISTS u202)
(define-constant ERR_INVALID_INPUT u203)
(define-constant ERR_INACTIVE u204)

(define-constant contract-owner tx-sender)

;; ----------------
;; Data Variables
;; ----------------
(define-data-var provider-id-counter uint u0)
(define-data-var client-id-counter uint u0)
(define-data-var match-id-counter uint u0)
(define-data-var program-id-counter uint u0)

;; ----------------
;; Data Maps
;; ----------------
;; Providers directory
(define-map providers
  { provider-id: uint }
  {
    user: principal,
    name: (string-ascii 100),
    license: (string-ascii 80),
    specializations: (string-ascii 160),
    modalities: (string-ascii 120),
    languages: (string-ascii 80),
    accepts-sliding-scale: bool,
    base-fee: uint, ;; micro-STX
    availability: (string-ascii 100),
    rating: uint,
    active: bool
  }
)

;; Clients seeking therapy
(define-map clients
  { client-id: uint }
  {
    user: principal,
    nickname: (string-ascii 80),
    preferences: (string-ascii 160),
    language: (string-ascii 80),
    budget: uint, ;; micro-STX per session
    urgency: uint, ;; 1..5
    accessibility-needs: (string-ascii 160),
    active: bool
  }
)

;; Sliding-scale programs
(define-map programs
  { program-id: uint }
  {
    program-name: (string-ascii 100),
    criteria: (string-ascii 200),
    max-discount: uint, ;; percent 0..100
    funder: (string-ascii 120),
    active: bool
  }
)

;; Therapy matches
(define-map therapy-matches
  { match-id: uint }
  {
    client-id: uint,
    provider-id: uint,
    created-at: uint,
    status: (string-ascii 20), ;; proposed, accepted, declined, completed
    discount-percent: uint,
    notes: (string-ascii 200)
  }
)

;; Session records for outcomes
(define-map session-records
  { match-id: uint, session-id: uint }
  {
    occurred-at: uint,
    duration-mins: uint,
    client-feedback: (string-ascii 160),
    provider-notes: (string-ascii 160),
    progress-score: uint ;; 0..100 subjective scale
  }
)

;; ----------------
;; Public functions
;; ----------------

;; Register a provider
(define-public (register-provider (name (string-ascii 100))
                                 (license (string-ascii 80))
                                 (specializations (string-ascii 160))
                                 (modalities (string-ascii 120))
                                 (languages (string-ascii 80))
                                 (accepts-sliding-scale bool)
                                 (base-fee uint)
                                 (availability (string-ascii 100)))
  (let ((pid (+ (var-get provider-id-counter) u1)))
    (asserts! (> (len name) u0) (err ERR_INVALID_INPUT))
    (map-set providers { provider-id: pid }
      {
        user: tx-sender,
        name: name,
        license: license,
        specializations: specializations,
        modalities: modalities,
        languages: languages,
        accepts-sliding-scale: accepts-sliding-scale,
        base-fee: base-fee,
        availability: availability,
        rating: u5,
        active: true
      }
    )
    (var-set provider-id-counter pid)
    (ok pid)
  )
)

;; Update provider availability and fee (self)
(define-public (update-provider (provider-id uint)
                               (availability (string-ascii 100))
                               (base-fee uint)
                               (active bool))
  (let ((p (unwrap! (map-get? providers { provider-id: provider-id }) (err ERR_NOT_FOUND))))
    (asserts! (is-eq (get user p) tx-sender) (err ERR_UNAUTHORIZED))
    (map-set providers { provider-id: provider-id }
      (merge p { availability: availability, base-fee: base-fee, active: active })
    )
    (ok true)
  )
)

;; Register a client
(define-public (register-client (nickname (string-ascii 80))
                               (preferences (string-ascii 160))
                               (language (string-ascii 80))
                               (budget uint)
                               (urgency uint)
                               (accessibility-needs (string-ascii 160)))
  (let ((cid (+ (var-get client-id-counter) u1)))
    (asserts! (> (len nickname) u0) (err ERR_INVALID_INPUT))
    (asserts! (and (>= urgency u1) (<= urgency u5)) (err ERR_INVALID_INPUT))
    (map-set clients { client-id: cid }
      {
        user: tx-sender,
        nickname: nickname,
        preferences: preferences,
        language: language,
        budget: budget,
        urgency: urgency,
        accessibility-needs: accessibility-needs,
        active: true
      }
    )
    (var-set client-id-counter cid)
    (ok cid)
  )
)

;; Create a sliding-scale program (owner)
(define-public (create-program (program-name (string-ascii 100))
                              (criteria (string-ascii 200))
                              (max-discount uint)
                              (funder (string-ascii 120)))
  (let ((pr (+ (var-get program-id-counter) u1)))
    (asserts! (is-eq tx-sender contract-owner) (err ERR_UNAUTHORIZED))
    (asserts! (<= max-discount u100) (err ERR_INVALID_INPUT))
    (map-set programs { program-id: pr }
      { program-name: program-name, criteria: criteria, max-discount: max-discount, funder: funder, active: true }
    )
    (var-set program-id-counter pr)
    (ok pr)
  )
)

;; Match client to provider (simple compatibility heuristic)
(define-public (create-match (client-id uint)
                            (provider-id uint)
                            (notes (string-ascii 200)))
  (let ((c (unwrap! (map-get? clients { client-id: client-id }) (err ERR_NOT_FOUND)))
        (p (unwrap! (map-get? providers { provider-id: provider-id }) (err ERR_NOT_FOUND)))
        (mid (+ (var-get match-id-counter) u1))
        (now stacks-block-height))
    (asserts! (and (get active c) (get active p)) (err ERR_INACTIVE))
    ;; optional: ensure language compatibility
    (let ((discount (calculate-discount (get budget c) (get base-fee p) (get accepts-sliding-scale p))))
      (map-set therapy-matches { match-id: mid }
        {
          client-id: client-id,
          provider-id: provider-id,
          created-at: now,
          status: "proposed",
          discount-percent: discount,
          notes: notes
        }
      )
    )
    (var-set match-id-counter mid)
    (ok mid)
  )
)

;; Update match status (client or provider)
(define-public (update-match-status (match-id uint) (new-status (string-ascii 20)))
  (let ((m (unwrap! (map-get? therapy-matches { match-id: match-id }) (err ERR_NOT_FOUND)))
        (c (unwrap! (map-get? clients { client-id: (get client-id m) }) (err ERR_NOT_FOUND)))
        (p (unwrap! (map-get? providers { provider-id: (get provider-id m) }) (err ERR_NOT_FOUND))))
    (asserts! (or (is-eq tx-sender (get user c)) (is-eq tx-sender (get user p))) (err ERR_UNAUTHORIZED))
    (map-set therapy-matches { match-id: match-id }
      (merge m { status: new-status })
    )
    (ok true)
  )
)

;; Record a session outcome (provider)
(define-public (record-session (match-id uint)
                              (session-id uint)
                              (duration-mins uint)
                              (client-feedback (string-ascii 160))
                              (provider-notes (string-ascii 160))
                              (progress-score uint))
  (let ((m (unwrap! (map-get? therapy-matches { match-id: match-id }) (err ERR_NOT_FOUND)))
        (p (unwrap! (map-get? providers { provider-id: (get provider-id m) }) (err ERR_NOT_FOUND)))
        (now stacks-block-height))
    (asserts! (is-eq tx-sender (get user p)) (err ERR_UNAUTHORIZED))
    (asserts! (and (>= progress-score u0) (<= progress-score u100)) (err ERR_INVALID_INPUT))
    (map-set session-records { match-id: match-id, session-id: session-id }
      {
        occurred-at: now,
        duration-mins: duration-mins,
        client-feedback: client-feedback,
        provider-notes: provider-notes,
        progress-score: progress-score
      }
    )
    (ok true)
  )
)

;; Adjust provider rating after completion (client)
(define-public (rate-provider (match-id uint) (new-rating uint))
  (let ((m (unwrap! (map-get? therapy-matches { match-id: match-id }) (err ERR_NOT_FOUND)))
        (c (unwrap! (map-get? clients { client-id: (get client-id m) }) (err ERR_NOT_FOUND)))
        (p (unwrap! (map-get? providers { provider-id: (get provider-id m) }) (err ERR_NOT_FOUND))))
    (asserts! (is-eq tx-sender (get user c)) (err ERR_UNAUTHORIZED))
    (asserts! (and (>= new-rating u0) (<= new-rating u5)) (err ERR_INVALID_INPUT))
    (let ((updated (min u5 (max u0 (/ (+ (* (get rating p) u4) new-rating) u5)))))
      (map-set providers { provider-id: (get provider-id m) }
        (merge p { rating: updated })
      )
    )
    (ok true)
  )
)

;; ----------------
;; Read-only functions
;; ----------------
(define-read-only (get-provider (provider-id uint))
  (map-get? providers { provider-id: provider-id })
)

(define-read-only (get-client (client-id uint))
  (map-get? clients { client-id: client-id })
)

(define-read-only (get-program (program-id uint))
  (map-get? programs { program-id: program-id })
)

(define-read-only (get-match (match-id uint))
  (map-get? therapy-matches { match-id: match-id })
)

(define-read-only (get-session (match-id uint) (session-id uint))
  (map-get? session-records { match-id: match-id, session-id: session-id })
)

(define-read-only (get-system-stats)
  {
    providers: (var-get provider-id-counter),
    clients: (var-get client-id-counter),
    matches: (var-get match-id-counter),
    programs: (var-get program-id-counter)
  }
)

;; ----------------
;; Private helpers
;; ----------------
(define-private (min (a uint) (b uint)) (if (< a b) a b))
(define-private (max (a uint) (b uint)) (if (> a b) a b))

;; Very simple discount calculator
(define-private (calculate-discount (client-budget uint) (base-fee uint) (sliding bool))
  (if (and sliding (> base-fee u0))
      (let ((ratio (if (> client-budget base-fee) u0 (min u100 (/ (* (- base-fee client-budget) u100) base-fee)))))
        (min ratio u60)) ;; cap discount at 60%
      u0))
