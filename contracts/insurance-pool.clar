;; title: insurance-pool
;; version: 1.0.0
;; summary: Insurance Pool Contract for HealthFund - Manages member enrollment and premium collection
;; description: This contract handles the core insurance pool functionality including member management,
;;              premium collection, coverage tier management, and pool balance maintenance.

;; Constants
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_ALREADY_ENROLLED (err u101))
(define-constant ERR_INVALID_TIER (err u102))
(define-constant ERR_INSUFFICIENT_PAYMENT (err u103))
(define-constant ERR_MEMBER_NOT_FOUND (err u104))
(define-constant ERR_PAYMENT_OVERDUE (err u105))
(define-constant ERR_INVALID_AMOUNT (err u106))
(define-constant ERR_POOL_SUSPENDED (err u107))
(define-constant ERR_MINIMUM_AGE (err u108))
(define-constant ERR_MAXIMUM_AGE (err u109))
(define-constant ERR_RESERVE_INSUFFICIENT (err u110))

(define-constant CONTRACT_OWNER tx-sender)
(define-constant MIN_AGE u18)
(define-constant MAX_AGE u75)
(define-constant GRACE_PERIOD u720) ;; 30 days in blocks
(define-constant RESERVE_RATIO u20) ;; 20% of pool balance kept in reserves

;; Coverage Tier Constants
(define-constant TIER_BASIC "basic")
(define-constant TIER_STANDARD "standard")
(define-constant TIER_PREMIUM "premium")
(define-constant TIER_PLATINUM "platinum")

;; Premium amounts (in microSTX)
(define-constant BASIC_PREMIUM u5000000) ;; 50 STX
(define-constant STANDARD_PREMIUM u10000000) ;; 100 STX
(define-constant PREMIUM_PREMIUM u20000000) ;; 200 STX
(define-constant PLATINUM_PREMIUM u40000000) ;; 400 STX

;; Coverage limits (in microSTX)
(define-constant BASIC_COVERAGE u500000000) ;; 5,000 STX
(define-constant STANDARD_COVERAGE u1500000000) ;; 15,000 STX
(define-constant PREMIUM_COVERAGE u5000000000) ;; 50,000 STX
(define-constant PLATINUM_COVERAGE u10000000000) ;; 100,000 STX

;; Deductibles (in microSTX)
(define-constant BASIC_DEDUCTIBLE u50000000) ;; 500 STX
(define-constant STANDARD_DEDUCTIBLE u30000000) ;; 300 STX
(define-constant PREMIUM_DEDUCTIBLE u10000000) ;; 100 STX
(define-constant PLATINUM_DEDUCTIBLE u5000000) ;; 50 STX

;; Data Variables
(define-data-var contract-owner principal CONTRACT_OWNER)
(define-data-var pool-active bool true)
(define-data-var total-members uint u0)
(define-data-var pool-balance uint u0)
(define-data-var reserve-balance uint u0)
(define-data-var total-premiums-collected uint u0)
(define-data-var total-claims-paid uint u0)
(define-data-var next-member-id uint u1)

;; Data Maps

;; Member registry with enrollment and coverage information
(define-map members 
  { member: principal }
  {
    member-id: uint,
    name: (string-ascii 50),
    age: uint,
    coverage-tier: (string-ascii 20),
    monthly-premium: uint,
    coverage-limit: uint,
    deductible: uint,
    enrollment-date: uint,
    last-premium-payment: uint,
    next-payment-due: uint,
    total-premiums-paid: uint,
    active: bool,
    claims-this-year: uint,
    lifetime-claims: uint
  }
)

;; Premium payment history
(define-map premium-payments 
  { member: principal, payment-id: uint }
  {
    amount: uint,
    payment-date: uint,
    payment-period: uint, ;; which month this payment covers
    late-fee: uint,
    payment-method: (string-ascii 20)
  }
)

;; Coverage tier definitions
(define-map coverage-tiers 
  { tier: (string-ascii 20) }
  {
    monthly-premium: uint,
    annual-coverage-limit: uint,
    deductible: uint,
    description: (string-ascii 100),
    active: bool
  }
)

;; Pool statistics by tier
(define-map tier-statistics 
  { tier: (string-ascii 20) }
  {
    member-count: uint,
    total-premiums: uint,
    total-claims: uint,
    average-age: uint,
    risk-score: uint
  }
)

;; Premium payment tracking
(define-map payment-counters 
  { member: principal }
  {
    next-payment-id: uint,
    total-payments: uint,
    missed-payments: uint,
    last-payment-block: uint
  }
)

;; Pool performance metrics
(define-map pool-metrics 
  { period: uint } ;; block height period
  {
    members-enrolled: uint,
    members-departed: uint,
    premiums-collected: uint,
    claims-processed: uint,
    pool-balance: uint,
    reserve-ratio: uint
  }
)

;; Public Functions

;; Enroll a new member in the insurance pool
(define-public (enroll-member (coverage-tier (string-ascii 20)) 
                              (initial-premium uint)
                              (member-name (string-ascii 50))
                              (age uint))
  (let (
    (member tx-sender)
    (member-id (var-get next-member-id))
    (tier-info (unwrap! (get-tier-info coverage-tier) ERR_INVALID_TIER))
    (required-premium (get monthly-premium tier-info))
  )
    ;; Check pool is active
    (asserts! (var-get pool-active) ERR_POOL_SUSPENDED)
    
    ;; Check member not already enrolled
    (asserts! (is-none (map-get? members { member: member })) ERR_ALREADY_ENROLLED)
    
    ;; Validate age limits
    (asserts! (>= age MIN_AGE) ERR_MINIMUM_AGE)
    (asserts! (<= age MAX_AGE) ERR_MAXIMUM_AGE)
    
    ;; Check valid tier
    (asserts! (is-valid-tier coverage-tier) ERR_INVALID_TIER)
    
    ;; Check sufficient premium payment
    (asserts! (>= initial-premium required-premium) ERR_INSUFFICIENT_PAYMENT)
    
    ;; Enroll member
    (map-set members
      { member: member }
      {
        member-id: member-id,
        name: member-name,
        age: age,
        coverage-tier: coverage-tier,
        monthly-premium: required-premium,
        coverage-limit: (get annual-coverage-limit tier-info),
        deductible: (get deductible tier-info),
        enrollment-date: stacks-block-height,
        last-premium-payment: stacks-block-height,
        next-payment-due: (+ stacks-block-height u720), ;; 30 days
        total-premiums-paid: initial-premium,
        active: true,
        claims-this-year: u0,
        lifetime-claims: u0
      }
    )
    
    ;; Initialize payment counter
    (map-set payment-counters
      { member: member }
      {
        next-payment-id: u1,
        total-payments: u1,
        missed-payments: u0,
        last-payment-block: stacks-block-height
      }
    )
    
    ;; Record first premium payment
    (map-set premium-payments
      { member: member, payment-id: u0 }
      {
        amount: initial-premium,
        payment-date: stacks-block-height,
        payment-period: u1,
        late-fee: u0,
        payment-method: "enrollment"
      }
    )
    
    ;; Update pool statistics
    (var-set total-members (+ (var-get total-members) u1))
    (var-set pool-balance (+ (var-get pool-balance) initial-premium))
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) initial-premium))
    
    ;; Update tier statistics
    (update-tier-statistics coverage-tier age initial-premium)
    
    ;; Update reserve balance
    (update-reserves)
    
    ;; Increment member ID counter
    (var-set next-member-id (+ member-id u1))
    
    (ok member-id)
  )
)

;; Pay monthly premium
(define-public (pay-premium (amount uint))
  (let (
    (member tx-sender)
    (member-data (unwrap! (map-get? members { member: member }) ERR_MEMBER_NOT_FOUND))
    (payment-counter (default-to { next-payment-id: u0, total-payments: u0, missed-payments: u0, last-payment-block: u0 }
                                  (map-get? payment-counters { member: member })))
    (required-premium (get monthly-premium member-data))
    (next-payment-id (get next-payment-id payment-counter))
    (late-fee (calculate-late-fee member (get next-payment-due member-data)))
    (total-amount-due (+ required-premium late-fee))
  )
    ;; Check member is active
    (asserts! (get active member-data) ERR_MEMBER_NOT_FOUND)
    
    ;; Check sufficient payment amount
    (asserts! (>= amount total-amount-due) ERR_INSUFFICIENT_PAYMENT)
    
    ;; Record payment
    (map-set premium-payments
      { member: member, payment-id: next-payment-id }
      {
        amount: amount,
        payment-date: stacks-block-height,
        payment-period: (+ (get total-payments payment-counter) u1),
        late-fee: late-fee,
        payment-method: "regular"
      }
    )
    
    ;; Update member record
    (map-set members
      { member: member }
      (merge member-data
             {
               last-premium-payment: stacks-block-height,
               next-payment-due: (+ stacks-block-height u720),
               total-premiums-paid: (+ (get total-premiums-paid member-data) amount)
             })
    )
    
    ;; Update payment counter
    (map-set payment-counters
      { member: member }
      {
        next-payment-id: (+ next-payment-id u1),
        total-payments: (+ (get total-payments payment-counter) u1),
        missed-payments: (get missed-payments payment-counter),
        last-payment-block: stacks-block-height
      }
    )
    
    ;; Update pool balance
    (var-set pool-balance (+ (var-get pool-balance) amount))
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) amount))
    
    ;; Update reserves
    (update-reserves)
    
    (ok amount)
  )
)

;; Update member coverage tier
(define-public (change-coverage-tier (new-tier (string-ascii 20)))
  (let (
    (member tx-sender)
    (member-data (unwrap! (map-get? members { member: member }) ERR_MEMBER_NOT_FOUND))
    (new-tier-info (unwrap! (get-tier-info new-tier) ERR_INVALID_TIER))
  )
    ;; Check member is active
    (asserts! (get active member-data) ERR_MEMBER_NOT_FOUND)
    
    ;; Check valid tier
    (asserts! (is-valid-tier new-tier) ERR_INVALID_TIER)
    
    ;; Update member record
    (map-set members
      { member: member }
      (merge member-data
             {
               coverage-tier: new-tier,
               monthly-premium: (get monthly-premium new-tier-info),
               coverage-limit: (get annual-coverage-limit new-tier-info),
               deductible: (get deductible new-tier-info)
             })
    )
    
    (ok true)
  )
)

;; Suspend member (for non-payment)
(define-public (suspend-member (member principal))
  (let (
    (member-data (unwrap! (map-get? members { member: member }) ERR_MEMBER_NOT_FOUND))
  )
    ;; Only contract owner can suspend members
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
    
    ;; Check if payment is overdue
    (asserts! (> stacks-block-height (+ (get next-payment-due member-data) GRACE_PERIOD)) ERR_NOT_AUTHORIZED)
    
    ;; Suspend member
    (map-set members
      { member: member }
      (merge member-data { active: false })
    )
    
    ;; Update total members count
    (var-set total-members (- (var-get total-members) u1))
    
    (ok true)
  )
)

;; Allocate funds for claim payment
(define-public (allocate-claim-funds (amount uint))
  (let (
    (current-balance (var-get pool-balance))
    (reserve-requirement (/ (* current-balance RESERVE_RATIO) u100))
    (available-balance (- current-balance reserve-requirement))
  )
    ;; Only contract owner can allocate funds
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
    
    ;; Check sufficient available funds
    (asserts! (>= available-balance amount) ERR_RESERVE_INSUFFICIENT)
    
    ;; Allocate funds
    (var-set pool-balance (- current-balance amount))
    (var-set total-claims-paid (+ (var-get total-claims-paid) amount))
    
    (ok amount)
  )
)

;; Read-only Functions

;; Get member information
(define-read-only (get-member-info (member principal))
  (map-get? members { member: member })
)

;; Get tier information
(define-read-only (get-tier-info (tier (string-ascii 20)))
  (if (is-eq tier TIER_BASIC)
    (some { monthly-premium: BASIC_PREMIUM, annual-coverage-limit: BASIC_COVERAGE, deductible: BASIC_DEDUCTIBLE, description: "Basic Coverage", active: true })
    (if (is-eq tier TIER_STANDARD)
      (some { monthly-premium: STANDARD_PREMIUM, annual-coverage-limit: STANDARD_COVERAGE, deductible: STANDARD_DEDUCTIBLE, description: "Standard Coverage", active: true })
      (if (is-eq tier TIER_PREMIUM)
        (some { monthly-premium: PREMIUM_PREMIUM, annual-coverage-limit: PREMIUM_COVERAGE, deductible: PREMIUM_DEDUCTIBLE, description: "Premium Coverage", active: true })
        (if (is-eq tier TIER_PLATINUM)
          (some { monthly-premium: PLATINUM_PREMIUM, annual-coverage-limit: PLATINUM_COVERAGE, deductible: PLATINUM_DEDUCTIBLE, description: "Platinum Coverage", active: true })
          none)))))

;; Get payment history for member
(define-read-only (get-payment-history (member principal) (payment-id uint))
  (map-get? premium-payments { member: member, payment-id: payment-id })
)

;; Get pool summary
(define-read-only (get-pool-summary)
  {
    total-members: (var-get total-members),
    pool-balance: (var-get pool-balance),
    reserve-balance: (var-get reserve-balance),
    total-premiums-collected: (var-get total-premiums-collected),
    total-claims-paid: (var-get total-claims-paid),
    pool-active: (var-get pool-active),
    contract-owner: (var-get contract-owner)
  }
)

;; Get tier statistics
(define-read-only (get-tier-stats (tier (string-ascii 20)))
  (default-to
    { member-count: u0, total-premiums: u0, total-claims: u0, average-age: u0, risk-score: u0 }
    (map-get? tier-statistics { tier: tier })
  )
)

;; Check if member payment is overdue
(define-read-only (is-payment-overdue (member principal))
  (match (map-get? members { member: member })
    member-data (> stacks-block-height (get next-payment-due member-data))
    false
  )
)

;; Calculate member's current coverage status
(define-read-only (get-coverage-status (member principal))
  (match (map-get? members { member: member })
    member-data
    {
      active: (get active member-data),
      coverage-remaining: (- (get coverage-limit member-data) (get claims-this-year member-data)),
      deductible-remaining: (get deductible member-data),
      payment-status: (if (> stacks-block-height (get next-payment-due member-data)) "overdue" "current"),
      next-payment-due: (get next-payment-due member-data)
    }
    { active: false, coverage-remaining: u0, deductible-remaining: u0, payment-status: "not-enrolled", next-payment-due: u0 }
  )
)

;; Get pool health metrics
(define-read-only (get-pool-health)
  (let (
    (current-balance (var-get pool-balance))
    (reserve-req (/ (* current-balance RESERVE_RATIO) u100))
  )
    {
      solvency-ratio: (if (> (var-get total-claims-paid) u0)
                       (/ (* current-balance u100) (var-get total-claims-paid))
                       u100),
      reserve-ratio: (if (> current-balance u0)
                      (/ (* (var-get reserve-balance) u100) current-balance)
                      u0),
      member-growth-rate: u0, ;; Would calculate based on historical data
      claims-ratio: (if (> (var-get total-premiums-collected) u0)
                     (/ (* (var-get total-claims-paid) u100) (var-get total-premiums-collected))
                     u0)
    }
  )
)

;; Private Functions

;; Check if tier is valid
(define-private (is-valid-tier (tier (string-ascii 20)))
  (or (is-eq tier TIER_BASIC)
      (is-eq tier TIER_STANDARD)
      (is-eq tier TIER_PREMIUM)
      (is-eq tier TIER_PLATINUM)))

;; Calculate late fee based on overdue period
(define-private (calculate-late-fee (member principal) (due-date uint))
  (if (> stacks-block-height due-date)
    (let (
      (overdue-blocks (- stacks-block-height due-date))
      (member-data (unwrap-panic (map-get? members { member: member })))
      (base-premium (get monthly-premium member-data))
    )
      ;; 1% late fee per 24 blocks (approximately 1% per day)
      (/ (* base-premium overdue-blocks) u2400)
    )
    u0))

;; Update tier statistics
(define-private (update-tier-statistics (tier (string-ascii 20)) (member-age uint) (premium-amount uint))
  (let (
    (current-stats (default-to
      { member-count: u0, total-premiums: u0, total-claims: u0, average-age: u0, risk-score: u0 }
      (map-get? tier-statistics { tier: tier })
    ))
    (new-member-count (+ (get member-count current-stats) u1))
    (new-total-premiums (+ (get total-premiums current-stats) premium-amount))
    (new-average-age (/ (+ (* (get average-age current-stats) (get member-count current-stats)) member-age)
                        new-member-count))
  )
    (map-set tier-statistics
      { tier: tier }
      {
        member-count: new-member-count,
        total-premiums: new-total-premiums,
        total-claims: (get total-claims current-stats),
        average-age: new-average-age,
        risk-score: (calculate-risk-score new-average-age new-member-count)
      }
    )
  )
)

;; Calculate risk score for a tier
(define-private (calculate-risk-score (average-age uint) (member-count uint))
  ;; Simple risk calculation based on age and member count
  (let (
    (age-factor (if (> average-age u50) (- average-age u30) u20))
    (diversity-factor (if (> member-count u10) u10 member-count))
  )
    (+ age-factor (- u10 diversity-factor))
  )
)

;; Update pool reserves based on current balance
(define-private (update-reserves)
  (let (
    (current-balance (var-get pool-balance))
    (required-reserves (/ (* current-balance RESERVE_RATIO) u100))
  )
    (var-set reserve-balance required-reserves)
  )
)
