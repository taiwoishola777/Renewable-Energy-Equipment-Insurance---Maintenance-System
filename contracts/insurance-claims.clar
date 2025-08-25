;; Insurance Claims Contract
;; Processes insurance claims and revenue protection

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u500))
(define-constant ERR-INVALID-INPUT (err u501))
(define-constant ERR-CLAIM-NOT-FOUND (err u502))
(define-constant ERR-POLICY-NOT-FOUND (err u503))
(define-constant ERR-CLAIM-EXISTS (err u504))

;; Data Variables
(define-data-var next-policy-id uint u1)
(define-data-var next-claim-id uint u1)

;; Data Maps
(define-map insurance-policies
  { policy-id: uint }
  {
    equipment-id: uint,
    policy-holder: principal,
    insurance-provider: (string-ascii 50),
    policy-type: (string-ascii 50),
    coverage-amount: uint,
    premium-amount: uint,
    deductible: uint,
    policy-start: uint,
    policy-end: uint,
    revenue-protection: bool,
    status: (string-ascii 20)
  }
)

(define-map insurance-claims
  { claim-id: uint }
  {
    policy-id: uint,
    equipment-id: uint,
    claim-type: (string-ascii 50),
    incident-date: uint,
    claim-amount: uint,
    claim-description: (string-ascii 200),
    supporting-evidence: (string-ascii 100),
    claimant: principal,
    claim-date: uint,
    status: (string-ascii 20),
    adjuster-notes: (string-ascii 200),
    settlement-amount: uint,
    settlement-date: uint
  }
)

(define-map revenue-protection-claims
  { claim-id: uint }
  {
    equipment-id: uint,
    lost-revenue-period-start: uint,
    lost-revenue-period-end: uint,
    expected-revenue: uint,
    actual-revenue: uint,
    revenue-loss: uint,
    business-interruption-days: uint
  }
)

(define-map equipment-policies
  { equipment-id: uint }
  { policy-ids: (list 20 uint) }
)

(define-map authorized-adjusters
  { adjuster: principal }
  { authorized: bool }
)

;; Authorization Functions
(define-public (authorize-adjuster (adjuster principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (ok (map-set authorized-adjusters { adjuster: adjuster } { authorized: true }))
  )
)

;; Policy Management
(define-public (create-insurance-policy
  (equipment-id uint)
  (insurance-provider (string-ascii 50))
  (policy-type (string-ascii 50))
  (coverage-amount uint)
  (premium-amount uint)
  (deductible uint)
  (policy-start uint)
  (policy-end uint)
  (revenue-protection bool))
  (let
    (
      (policy-id (var-get next-policy-id))
      (current-policies (default-to { policy-ids: (list) }
        (map-get? equipment-policies { equipment-id: equipment-id })))
    )
    (asserts! (> coverage-amount u0) ERR-INVALID-INPUT)
    (asserts! (> premium-amount u0) ERR-INVALID-INPUT)
    (asserts! (< policy-start policy-end) ERR-INVALID-INPUT)

    ;; Create policy
    (map-set insurance-policies
      { policy-id: policy-id }
      {
        equipment-id: equipment-id,
        policy-holder: tx-sender,
        insurance-provider: insurance-provider,
        policy-type: policy-type,
        coverage-amount: coverage-amount,
        premium-amount: premium-amount,
        deductible: deductible,
        policy-start: policy-start,
        policy-end: policy-end,
        revenue-protection: revenue-protection,
        status: "active"
      }
    )

    ;; Update equipment policies
    (map-set equipment-policies
      { equipment-id: equipment-id }
      { policy-ids: (unwrap! (as-max-len?
          (append (get policy-ids current-policies) policy-id) u20)
        ERR-INVALID-INPUT) }
    )

    (var-set next-policy-id (+ policy-id u1))
    (ok policy-id)
  )
)

;; Claims Processing
(define-public (file-insurance-claim
  (policy-id uint)
  (claim-type (string-ascii 50))
  (incident-date uint)
  (claim-amount uint)
  (claim-description (string-ascii 200))
  (supporting-evidence (string-ascii 100)))
  (let
    (
      (policy (unwrap! (map-get? insurance-policies { policy-id: policy-id }) ERR-POLICY-NOT-FOUND))
      (claim-id (var-get next-claim-id))
    )
    (asserts! (is-eq tx-sender (get policy-holder policy)) ERR-NOT-AUTHORIZED)
    (asserts! (< incident-date block-height) ERR-INVALID-INPUT)
    (asserts! (> claim-amount u0) ERR-INVALID-INPUT)
    (asserts! (<= claim-amount (get coverage-amount policy)) ERR-INVALID-INPUT)

    (map-set insurance-claims
      { claim-id: claim-id }
      {
        policy-id: policy-id,
        equipment-id: (get equipment-id policy),
        claim-type: claim-type,
        incident-date: incident-date,
        claim-amount: claim-amount,
        claim-description: claim-description,
        supporting-evidence: supporting-evidence,
        claimant: tx-sender,
        claim-date: block-height,
        status: "filed",
        adjuster-notes: "",
        settlement-amount: u0,
        settlement-date: u0
      }
    )

    (var-set next-claim-id (+ claim-id u1))
    (ok claim-id)
  )
)

;; Revenue Protection Claims
(define-public (file-revenue-protection-claim
  (claim-id uint)
  (lost-revenue-period-start uint)
  (lost-revenue-period-end uint)
  (expected-revenue uint)
  (actual-revenue uint))
  (let
    (
      (claim (unwrap! (map-get? insurance-claims { claim-id: claim-id }) ERR-CLAIM-NOT-FOUND))
      (policy (unwrap! (map-get? insurance-policies { policy-id: (get policy-id claim) }) ERR-POLICY-NOT-FOUND))
      (revenue-loss (if (> expected-revenue actual-revenue)
                      (- expected-revenue actual-revenue) u0))
      (interruption-days (/ (- lost-revenue-period-end lost-revenue-period-start) u24))
    )
    (asserts! (is-eq tx-sender (get claimant claim)) ERR-NOT-AUTHORIZED)
    (asserts! (get revenue-protection policy) ERR-NOT-AUTHORIZED)
    (asserts! (< lost-revenue-period-start lost-revenue-period-end) ERR-INVALID-INPUT)

    (ok (map-set revenue-protection-claims
      { claim-id: claim-id }
      {
        equipment-id: (get equipment-id claim),
        lost-revenue-period-start: lost-revenue-period-start,
        lost-revenue-period-end: lost-revenue-period-end,
        expected-revenue: expected-revenue,
        actual-revenue: actual-revenue,
        revenue-loss: revenue-loss,
        business-interruption-days: interruption-days
      }
    ))
  )
)

;; Claim Adjustment
(define-public (adjust-claim
  (claim-id uint)
  (settlement-amount uint)
  (adjuster-notes (string-ascii 200))
  (new-status (string-ascii 20)))
  (let
    (
      (claim (unwrap! (map-get? insurance-claims { claim-id: claim-id }) ERR-CLAIM-NOT-FOUND))
      (policy (unwrap! (map-get? insurance-policies { policy-id: (get policy-id claim) }) ERR-POLICY-NOT-FOUND))
      (is-authorized (default-to { authorized: false }
        (map-get? authorized-adjusters { adjuster: tx-sender })))
      (net-settlement (if (> settlement-amount (get deductible policy))
                        (- settlement-amount (get deductible policy))
                        u0))
    )
    (asserts! (get authorized is-authorized) ERR-NOT-AUTHORIZED)
    (asserts! (<= settlement-amount (get claim-amount claim)) ERR-INVALID-INPUT)

    (ok (map-set insurance-claims
      { claim-id: claim-id }
      (merge claim {
        status: new-status,
        adjuster-notes: adjuster-notes,
        settlement-amount: net-settlement,
        settlement-date: (if (is-eq new-status "settled") block-height u0)
      })
    ))
  )
)

;; Read Functions
(define-read-only (get-insurance-policy (policy-id uint))
  (map-get? insurance-policies { policy-id: policy-id })
)

(define-read-only (get-insurance-claim (claim-id uint))
  (map-get? insurance-claims { claim-id: claim-id })
)

(define-read-only (get-revenue-protection-claim (claim-id uint))
  (map-get? revenue-protection-claims { claim-id: claim-id })
)

(define-read-only (get-equipment-policies (equipment-id uint))
  (map-get? equipment-policies { equipment-id: equipment-id })
)

(define-read-only (calculate-claim-payout (claim-id uint))
  (match (map-get? insurance-claims { claim-id: claim-id })
    claim
    (match (map-get? insurance-policies { policy-id: (get policy-id claim) })
      policy
      (let
        (
          (gross-settlement (get settlement-amount claim))
          (deductible (get deductible policy))
          (net-payout (if (> gross-settlement deductible)
                        (- gross-settlement deductible)
                        u0))
        )
        (some {
          gross-settlement: gross-settlement,
          deductible: deductible,
          net-payout: net-payout,
          coverage-remaining: (- (get coverage-amount policy) gross-settlement)
        })
      )
      none
    )
    none
  )
)

(define-read-only (get-policy-utilization (policy-id uint))
  (match (map-get? insurance-policies { policy-id: policy-id })
    policy
    (some {
      coverage-amount: (get coverage-amount policy),
      premium-amount: (get premium-amount policy),
      utilization-ratio: u0 ;; Would need to calculate from claims history
    })
    none
  )
)
