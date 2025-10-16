;; title: claim-processor
;; version: 1.0.0
;; summary: Claim Processor Contract for HealthFund - Handles medical claim submission and processing
;; description: This contract manages the submission, validation, review, and payout of medical claims
;;              with automated processing rules and community-based review mechanisms.

;; Constants
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_CLAIM_NOT_FOUND (err u201))
(define-constant ERR_INVALID_AMOUNT (err u202))
(define-constant ERR_MEMBER_NOT_ELIGIBLE (err u203))
(define-constant ERR_CLAIM_ALREADY_PROCESSED (err u204))
(define-constant ERR_INSUFFICIENT_COVERAGE (err u205))
(define-constant ERR_INVALID_CATEGORY (err u206))
(define-constant ERR_REVIEWER_NOT_AUTHORIZED (err u207))
(define-constant ERR_CLAIM_EXPIRED (err u208))
(define-constant ERR_DUPLICATE_CLAIM (err u209))
(define-constant ERR_INVALID_PROVIDER (err u210))
(define-constant ERR_APPEAL_DEADLINE_PASSED (err u211))

(define-constant CONTRACT_OWNER tx-sender)
(define-constant MAX_CLAIM_AMOUNT u50000000000) ;; 500,000 STX max claim
(define-constant MIN_CLAIM_AMOUNT u100000) ;; 1 STX minimum claim
(define-constant CLAIM_EXPIRY_PERIOD u4320) ;; 180 days in blocks
(define-constant REVIEW_PERIOD u1440) ;; 60 days for review
(define-constant APPEAL_PERIOD u720) ;; 30 days to appeal
(define-constant AUTO_APPROVE_THRESHOLD u1000000) ;; 10 STX - auto-approve below this

;; Claim Categories
(define-constant CATEGORY_EMERGENCY "emergency-care")
(define-constant CATEGORY_HOSPITAL "hospital-services")
(define-constant CATEGORY_OUTPATIENT "outpatient-care")
(define-constant CATEGORY_PRESCRIPTION "prescription-meds")
(define-constant CATEGORY_PREVENTIVE "preventive-care")
(define-constant CATEGORY_DENTAL "dental-care")
(define-constant CATEGORY_MENTAL_HEALTH "mental-health")

;; Claim Status
(define-constant STATUS_SUBMITTED "submitted")
(define-constant STATUS_UNDER_REVIEW "under-review")
(define-constant STATUS_APPROVED "approved")
(define-constant STATUS_REJECTED "rejected")
(define-constant STATUS_PAID "paid")
(define-constant STATUS_APPEALED "appealed")
(define-constant STATUS_EXPIRED "expired")

;; Review Status
(define-constant REVIEW_PENDING "pending")
(define-constant REVIEW_APPROVED "approved")
(define-constant REVIEW_REJECTED "rejected")
(define-constant REVIEW_NEEDS_MEDICAL "needs-medical-review")

;; Data Variables
(define-data-var contract-owner principal CONTRACT_OWNER)
(define-data-var claims-processor-active bool true)
(define-data-var next-claim-id uint u1)
(define-data-var total-claims-submitted uint u0)
(define-data-var total-claims-approved uint u0)
(define-data-var total-claims-paid uint u0)
(define-data-var total-amount-paid uint u0)
(define-data-var next-review-id uint u1)

;; Data Maps

;; Main claims registry
(define-map claims 
  { claim-id: uint }
  {
    claimant: principal,
    category: (string-ascii 30),
    amount: uint,
    description: (string-ascii 200),
    provider: (string-ascii 100),
    service-date: (string-ascii 20),
    submission-date: uint,
    status: (string-ascii 30),
    approved-amount: uint,
    rejection-reason: (optional (string-ascii 300)),
    reviewer: (optional principal),
    review-date: (optional uint),
    payment-date: (optional uint),
    appeal-deadline: uint,
    priority: uint, ;; 1=low, 2=medium, 3=high, 4=emergency
    requires-medical-review: bool
  }
)

;; Claim reviews and approvals
(define-map claim-reviews 
  { claim-id: uint, reviewer: principal }
  {
    review-id: uint,
    review-decision: (string-ascii 20),
    approved-amount: uint,
    review-notes: (string-ascii 300),
    review-date: uint,
    medical-reviewer: bool,
    final-review: bool
  }
)

;; Medical providers registry
(define-map medical-providers 
  { provider-id: (string-ascii 50) }
  {
    name: (string-ascii 100),
    license-number: (string-ascii 50),
    verified: bool,
    registration-date: uint,
    total-claims-processed: uint,
    average-claim-amount: uint,
    approval-rate: uint
  }
)

;; Authorized claim reviewers
(define-map claim-reviewers 
  { reviewer: principal }
  {
    authorized: bool,
    medical-reviewer: bool,
    total-reviews: uint,
    accurate-reviews: uint,
    reputation-score: uint,
    specialization: (string-ascii 50)
  }
)

;; Claim appeals
(define-map claim-appeals 
  { claim-id: uint }
  {
    appellant: principal,
    appeal-reason: (string-ascii 300),
    appeal-date: uint,
    appeal-status: (string-ascii 20),
    appeal-reviewer: (optional principal),
    appeal-decision: (optional (string-ascii 200)),
    appeal-resolution-date: (optional uint)
  }
)

;; Claim processing statistics by category
(define-map category-statistics 
  { category: (string-ascii 30) }
  {
    total-claims: uint,
    total-amount-claimed: uint,
    total-amount-approved: uint,
    average-processing-time: uint,
    approval-rate: uint,
    fraud-incidents: uint
  }
)

;; Daily claim processing limits (fraud prevention)
(define-map daily-limits 
  { claimant: principal, date: uint }
  {
    claims-submitted: uint,
    total-amount-claimed: uint,
    last-submission: uint
  }
)

;; Duplicate claim detection
(define-map claim-fingerprints 
  { fingerprint: (buff 32) }
  {
    claim-id: uint,
    claimant: principal,
    amount: uint,
    submission-date: uint
  }
)

;; Public Functions

;; Submit a new medical claim
(define-public (submit-claim (category (string-ascii 30))
                             (amount uint)
                             (description (string-ascii 200))
                             (provider (string-ascii 100))
                             (service-date (string-ascii 20)))
  (let (
    (claimant tx-sender)
    (claim-id (var-get next-claim-id))
    (today-block (/ stacks-block-height u144)) ;; Rough daily blocks
    (claim-fingerprint (hash160 (concat (concat (unwrap-panic (to-consensus-buff? claimant))
                                               (unwrap-panic (to-consensus-buff? amount)))
                                       (unwrap-panic (to-consensus-buff? category)))))
    (priority (determine-claim-priority category amount))
  )
    ;; Check processor is active
    (asserts! (var-get claims-processor-active) ERR_NOT_AUTHORIZED)
    
    ;; Validate claim amount
    (asserts! (and (>= amount MIN_CLAIM_AMOUNT) (<= amount MAX_CLAIM_AMOUNT)) ERR_INVALID_AMOUNT)
    
    ;; Validate category
    (asserts! (is-valid-category category) ERR_INVALID_CATEGORY)
    
    ;; Check for duplicate claims
    (asserts! (is-none (map-get? claim-fingerprints { fingerprint: claim-fingerprint })) ERR_DUPLICATE_CLAIM)
    
    ;; Check daily limits (fraud prevention)
    (unwrap! (check-daily-limits claimant today-block amount) ERR_NOT_AUTHORIZED)
    
    ;; Create claim record
    (map-set claims
      { claim-id: claim-id }
      {
        claimant: claimant,
        category: category,
        amount: amount,
        description: description,
        provider: provider,
        service-date: service-date,
        submission-date: stacks-block-height,
        status: STATUS_SUBMITTED,
        approved-amount: u0,
        rejection-reason: none,
        reviewer: none,
        review-date: none,
        payment-date: none,
        appeal-deadline: (+ stacks-block-height CLAIM_EXPIRY_PERIOD),
        priority: priority,
        requires-medical-review: (requires-medical-review-check category amount)
      }
    )
    
    ;; Record claim fingerprint
    (map-set claim-fingerprints
      { fingerprint: claim-fingerprint }
      {
        claim-id: claim-id,
        claimant: claimant,
        amount: amount,
        submission-date: stacks-block-height
      }
    )
    
    ;; Update daily limits
    (update-daily-limits claimant today-block amount)
    
    ;; Update statistics
    (var-set total-claims-submitted (+ (var-get total-claims-submitted) u1))
    (var-set next-claim-id (+ claim-id u1))
    
    ;; Update category statistics
    (update-category-stats category amount u0 u0)
    
    ;; Auto-approve small claims or route for review
    (if (and (< amount AUTO_APPROVE_THRESHOLD) 
             (is-eq category CATEGORY_PREVENTIVE))
      (begin
        (auto-approve-claim claim-id)
        (ok { claim-id: claim-id, status: "auto-approved" })
      )
      (begin
        (route-for-review claim-id)
        (ok { claim-id: claim-id, status: "submitted-for-review" })
      )
    )
  )
)

;; Review and approve/reject a claim
(define-public (review-claim (claim-id uint) 
                             (decision (string-ascii 20))
                             (approved-amount uint)
                             (review-notes (string-ascii 300)))
  (let (
    (reviewer tx-sender)
    (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
    (reviewer-data (unwrap! (map-get? claim-reviewers { reviewer: reviewer }) ERR_REVIEWER_NOT_AUTHORIZED))
    (review-id (var-get next-review-id))
  )
    ;; Check reviewer is authorized
    (asserts! (get authorized reviewer-data) ERR_REVIEWER_NOT_AUTHORIZED)
    
    ;; Check claim is not already processed
    (asserts! (or (is-eq (get status claim-data) STATUS_SUBMITTED)
                  (is-eq (get status claim-data) STATUS_UNDER_REVIEW)) ERR_CLAIM_ALREADY_PROCESSED)
    
    ;; Check claim hasn't expired
    (asserts! (< stacks-block-height (get appeal-deadline claim-data)) ERR_CLAIM_EXPIRED)
    
    ;; Validate decision
    (asserts! (or (is-eq decision REVIEW_APPROVED)
                  (is-eq decision REVIEW_REJECTED)
                  (is-eq decision REVIEW_NEEDS_MEDICAL)) ERR_INVALID_AMOUNT)
    
    ;; If approving, validate approved amount
    (if (is-eq decision REVIEW_APPROVED)
      (asserts! (<= approved-amount (get amount claim-data)) ERR_INVALID_AMOUNT)
      true
    )
    
    ;; Record review
    (map-set claim-reviews
      { claim-id: claim-id, reviewer: reviewer }
      {
        review-id: review-id,
        review-decision: decision,
        approved-amount: approved-amount,
        review-notes: review-notes,
        review-date: stacks-block-height,
        medical-reviewer: (get medical-reviewer reviewer-data),
        final-review: true
      }
    )
    
    ;; Update claim status based on decision
    (let (
      (new-status (if (is-eq decision REVIEW_APPROVED) STATUS_APPROVED
                    (if (is-eq decision REVIEW_REJECTED) STATUS_REJECTED STATUS_UNDER_REVIEW)))
      (rejection-reason (if (is-eq decision REVIEW_REJECTED) (some review-notes) none))
    )
      (map-set claims
        { claim-id: claim-id }
        (merge claim-data
               {
                 status: new-status,
                 approved-amount: (if (is-eq decision REVIEW_APPROVED) approved-amount u0),
                 rejection-reason: rejection-reason,
                 reviewer: (some reviewer),
                 review-date: (some stacks-block-height),
                 appeal-deadline: (+ stacks-block-height APPEAL_PERIOD)
               })
      )
    )
    
    ;; Update reviewer statistics
    (map-set claim-reviewers
      { reviewer: reviewer }
      (merge reviewer-data
             {
               total-reviews: (+ (get total-reviews reviewer-data) u1),
               reputation-score: (+ (get reputation-score reviewer-data) u5)
             })
    )
    
    ;; Update global statistics if approved
    (if (is-eq decision REVIEW_APPROVED)
      (var-set total-claims-approved (+ (var-get total-claims-approved) u1))
      true
    )
    
    ;; Increment review ID
    (var-set next-review-id (+ review-id u1))
    
    (ok review-id)
  )
)

;; Process claim payment (after approval)
(define-public (process-payment (claim-id uint))
  (let (
    (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
    (approved-amount (get approved-amount claim-data))
  )
    ;; Only contract owner can process payments
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
    
    ;; Check claim is approved
    (asserts! (is-eq (get status claim-data) STATUS_APPROVED) ERR_CLAIM_ALREADY_PROCESSED)
    
    ;; Check there's an approved amount
    (asserts! (> approved-amount u0) ERR_INVALID_AMOUNT)
    
    ;; Update claim status to paid
    (map-set claims
      { claim-id: claim-id }
      (merge claim-data
             {
               status: STATUS_PAID,
               payment-date: (some stacks-block-height)
             })
    )
    
    ;; Update payment statistics
    (var-set total-claims-paid (+ (var-get total-claims-paid) u1))
    (var-set total-amount-paid (+ (var-get total-amount-paid) approved-amount))
    
    ;; In real implementation, this would transfer funds to claimant
    ;; For now, we just record the payment
    
    (ok approved-amount)
  )
)

;; Appeal a rejected claim
(define-public (appeal-claim (claim-id uint) (appeal-reason (string-ascii 300)))
  (let (
    (appellant tx-sender)
    (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
  )
    ;; Check appellant is the claimant
    (asserts! (is-eq appellant (get claimant claim-data)) ERR_NOT_AUTHORIZED)
    
    ;; Check claim was rejected
    (asserts! (is-eq (get status claim-data) STATUS_REJECTED) ERR_CLAIM_ALREADY_PROCESSED)
    
    ;; Check appeal deadline hasn't passed
    (asserts! (< stacks-block-height (get appeal-deadline claim-data)) ERR_APPEAL_DEADLINE_PASSED)
    
    ;; Record appeal
    (map-set claim-appeals
      { claim-id: claim-id }
      {
        appellant: appellant,
        appeal-reason: appeal-reason,
        appeal-date: stacks-block-height,
        appeal-status: "pending",
        appeal-reviewer: none,
        appeal-decision: none,
        appeal-resolution-date: none
      }
    )
    
    ;; Update claim status
    (map-set claims
      { claim-id: claim-id }
      (merge claim-data { status: STATUS_APPEALED })
    )
    
    (ok true)
  )
)

;; Register as a claim reviewer
(define-public (register-reviewer (medical-reviewer bool) (specialization (string-ascii 50)))
  (let (
    (reviewer tx-sender)
  )
    ;; Only contract owner can authorize reviewers initially
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
    
    (map-set claim-reviewers
      { reviewer: reviewer }
      {
        authorized: true,
        medical-reviewer: medical-reviewer,
        total-reviews: u0,
        accurate-reviews: u0,
        reputation-score: u100, ;; Starting reputation
        specialization: specialization
      }
    )
    
    (ok true)
  )
)

;; Read-only Functions

;; Get claim information
(define-read-only (get-claim-info (claim-id uint))
  (map-get? claims { claim-id: claim-id })
)

;; Get claim review information
(define-read-only (get-review-info (claim-id uint) (reviewer principal))
  (map-get? claim-reviews { claim-id: claim-id, reviewer: reviewer })
)

;; Get appeal information
(define-read-only (get-appeal-info (claim-id uint))
  (map-get? claim-appeals { claim-id: claim-id })
)

;; Get reviewer information
(define-read-only (get-reviewer-info (reviewer principal))
  (map-get? claim-reviewers { reviewer: reviewer })
)

;; Get processing statistics
(define-read-only (get-processing-summary)
  {
    total-claims-submitted: (var-get total-claims-submitted),
    total-claims-approved: (var-get total-claims-approved),
    total-claims-paid: (var-get total-claims-paid),
    total-amount-paid: (var-get total-amount-paid),
    approval-rate: (if (> (var-get total-claims-submitted) u0)
                    (/ (* (var-get total-claims-approved) u100) (var-get total-claims-submitted))
                    u0),
    processor-active: (var-get claims-processor-active)
  }
)

;; Get category statistics
(define-read-only (get-category-stats (category (string-ascii 30)))
  (default-to
    { total-claims: u0, total-amount-claimed: u0, total-amount-approved: u0, average-processing-time: u0, approval-rate: u0, fraud-incidents: u0 }
    (map-get? category-statistics { category: category })
  )
)

;; Check if user can submit more claims today
(define-read-only (get-daily-limit-status (claimant principal))
  (let (
    (today-block (/ stacks-block-height u144))
    (limits (default-to { claims-submitted: u0, total-amount-claimed: u0, last-submission: u0 }
                         (map-get? daily-limits { claimant: claimant, date: today-block })))
  )
    {
      claims-submitted-today: (get claims-submitted limits),
      amount-claimed-today: (get total-amount-claimed limits),
      can-submit-more: (< (get claims-submitted limits) u5), ;; Max 5 claims per day
      daily-limit-remaining: (- u500000000 (get total-amount-claimed limits)) ;; Max 5000 STX per day
    }
  )
)

;; Private Functions

;; Check if category is valid
(define-private (is-valid-category (category (string-ascii 30)))
  (or (is-eq category CATEGORY_EMERGENCY)
      (is-eq category CATEGORY_HOSPITAL)
      (is-eq category CATEGORY_OUTPATIENT)
      (is-eq category CATEGORY_PRESCRIPTION)
      (is-eq category CATEGORY_PREVENTIVE)
      (is-eq category CATEGORY_DENTAL)
      (is-eq category CATEGORY_MENTAL_HEALTH)))

;; Determine claim priority based on category and amount
(define-private (determine-claim-priority (category (string-ascii 30)) (amount uint))
  (if (is-eq category CATEGORY_EMERGENCY)
    u4 ;; Emergency - highest priority
    (if (> amount u10000000) ;; > 100 STX
      u3 ;; High priority for large amounts
      (if (or (is-eq category CATEGORY_HOSPITAL)
              (is-eq category CATEGORY_PRESCRIPTION))
        u2 ;; Medium priority
        u1))) ;; Low priority
)

;; Check if claim requires medical review
(define-private (requires-medical-review-check (category (string-ascii 30)) (amount uint))
  (or (> amount u5000000) ;; > 50 STX
      (is-eq category CATEGORY_HOSPITAL)
      (is-eq category CATEGORY_MENTAL_HEALTH)))

;; Auto-approve small preventive care claims
(define-private (auto-approve-claim (claim-id uint))
  (let (
    (claim-data (unwrap-panic (map-get? claims { claim-id: claim-id })))
  )
    (map-set claims
      { claim-id: claim-id }
      (merge claim-data
             {
               status: STATUS_APPROVED,
               approved-amount: (get amount claim-data),
               review-date: (some stacks-block-height)
             })
    )
    (var-set total-claims-approved (+ (var-get total-claims-approved) u1))
  )
)

;; Route claim for manual review
(define-private (route-for-review (claim-id uint))
  (let (
    (claim-data (unwrap-panic (map-get? claims { claim-id: claim-id })))
  )
    (map-set claims
      { claim-id: claim-id }
      (merge claim-data { status: STATUS_UNDER_REVIEW })
    )
  )
)

;; Check daily limits for fraud prevention
(define-private (check-daily-limits (claimant principal) (date uint) (amount uint))
  (let (
    (limits (default-to { claims-submitted: u0, total-amount-claimed: u0, last-submission: u0 }
                         (map-get? daily-limits { claimant: claimant, date: date })))
  )
    ;; Check daily claim limit (max 5 claims per day)
    (asserts! (< (get claims-submitted limits) u5) ERR_NOT_AUTHORIZED)
    ;; Check daily amount limit (max 5000 STX per day)
    (asserts! (<= (+ (get total-amount-claimed limits) amount) u500000000) ERR_NOT_AUTHORIZED)
    (ok true)
  )
)

;; Update daily limits
(define-private (update-daily-limits (claimant principal) (date uint) (amount uint))
  (let (
    (limits (default-to { claims-submitted: u0, total-amount-claimed: u0, last-submission: u0 }
                         (map-get? daily-limits { claimant: claimant, date: date })))
  )
    (map-set daily-limits
      { claimant: claimant, date: date }
      {
        claims-submitted: (+ (get claims-submitted limits) u1),
        total-amount-claimed: (+ (get total-amount-claimed limits) amount),
        last-submission: stacks-block-height
      }
    )
  )
)

;; Update category statistics
(define-private (update-category-stats (category (string-ascii 30)) 
                                       (amount-claimed uint) 
                                       (amount-approved uint) 
                                       (processing-time uint))
  (let (
    (current-stats (default-to
      { total-claims: u0, total-amount-claimed: u0, total-amount-approved: u0, average-processing-time: u0, approval-rate: u0, fraud-incidents: u0 }
      (map-get? category-statistics { category: category })
    ))
  )
    (map-set category-statistics
      { category: category }
      {
        total-claims: (+ (get total-claims current-stats) u1),
        total-amount-claimed: (+ (get total-amount-claimed current-stats) amount-claimed),
        total-amount-approved: (+ (get total-amount-approved current-stats) amount-approved),
        average-processing-time: processing-time, ;; Simplified - would calculate properly
        approval-rate: (if (> (+ (get total-claims current-stats) u1) u0)
                        (/ (* (get total-amount-approved current-stats) u100) (get total-amount-claimed current-stats))
                        u0),
        fraud-incidents: (get fraud-incidents current-stats)
      }
    )
  )
)
