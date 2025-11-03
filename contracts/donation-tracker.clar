;; Donation Tracker
;; Transparent donation management with impact measurement and automated tax receipts

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-campaign-closed (err u104))
(define-constant err-goal-met (err u105))
(define-constant err-insufficient-funds (err u106))
(define-constant err-already-exists (err u107))

;; Data Variables
(define-data-var campaign-nonce uint u0)
(define-data-var donation-nonce uint u0)
(define-data-var receipt-nonce uint u0)

;; Campaign status
(define-constant status-active u1)
(define-constant status-goal-met u2)
(define-constant status-completed u3)
(define-constant status-closed u4)

;; Data Maps

;; Campaign information
(define-map campaigns
    uint
    {
        organization: principal,
        name: (string-ascii 100),
        description: (string-ascii 256),
        goal-amount: uint,
        raised-amount: uint,
        start-date: uint,
        end-date: uint,
        status: uint,
        beneficiary-count: uint
    }
)

;; Donation records
(define-map donations
    uint
    {
        campaign-id: uint,
        donor: principal,
        amount: uint,
        donated-at: uint,
        message: (optional (string-ascii 256)),
        anonymous: bool
    }
)

;; Campaign balances
(define-map campaign-balances
    uint
    uint
)

;; Fund allocation tracking
(define-map allocations
    { campaign-id: uint, category: (string-ascii 50) }
    {
        amount: uint,
        description: (string-ascii 256),
        allocated-at: uint
    }
)

;; Impact metrics
(define-map impact-metrics
    { campaign-id: uint, metric: (string-ascii 50) }
    {
        value: uint,
        description: (string-ascii 256),
        updated-at: uint
    }
)

;; Tax receipts
(define-map tax-receipts
    uint
    {
        donation-id: uint,
        donor: principal,
        amount: uint,
        campaign-id: uint,
        issued-at: uint,
        receipt-number: (string-ascii 50)
    }
)

;; Donor history tracking
(define-map donor-total-donations
    principal
    uint
)

;; Campaign milestones
(define-map milestones
    { campaign-id: uint, milestone-id: uint }
    {
        description: (string-ascii 256),
        target-amount: uint,
        reached: bool,
        reached-at: (optional uint)
    }
)

;; Read-only functions

(define-read-only (get-campaign (campaign-id uint))
    (map-get? campaigns campaign-id)
)

(define-read-only (get-donation (donation-id uint))
    (map-get? donations donation-id)
)

(define-read-only (get-campaign-balance (campaign-id uint))
    (default-to u0 (map-get? campaign-balances campaign-id))
)

(define-read-only (get-allocation (campaign-id uint) (category (string-ascii 50)))
    (map-get? allocations { campaign-id: campaign-id, category: category })
)

(define-read-only (get-impact-metric (campaign-id uint) (metric (string-ascii 50)))
    (map-get? impact-metrics { campaign-id: campaign-id, metric: metric })
)

(define-read-only (get-tax-receipt (receipt-id uint))
    (map-get? tax-receipts receipt-id)
)

(define-read-only (get-donor-total (donor principal))
    (default-to u0 (map-get? donor-total-donations donor))
)

(define-read-only (get-milestone (campaign-id uint) (milestone-id uint))
    (map-get? milestones { campaign-id: campaign-id, milestone-id: milestone-id })
)

(define-read-only (get-current-campaign-nonce)
    (var-get campaign-nonce)
)

;; Private functions

(define-private (increment-campaign-nonce)
    (let ((current (var-get campaign-nonce)))
        (var-set campaign-nonce (+ current u1))
        current
    )
)

(define-private (increment-donation-nonce)
    (let ((current (var-get donation-nonce)))
        (var-set donation-nonce (+ current u1))
        current
    )
)

(define-private (increment-receipt-nonce)
    (let ((current (var-get receipt-nonce)))
        (var-set receipt-nonce (+ current u1))
        current
    )
)

;; Public functions

;; Create fundraising campaign
(define-public (create-campaign
    (name (string-ascii 100))
    (description (string-ascii 256))
    (goal-amount uint)
    (end-date uint)
)
    (let
        (
            (campaign-id (increment-campaign-nonce))
            (current-height stacks-block-height)
        )
        (asserts! (> goal-amount u0) err-invalid-amount)
        (asserts! (> end-date current-height) err-campaign-closed)
        
        ;; Create campaign
        (map-set campaigns campaign-id {
            organization: tx-sender,
            name: name,
            description: description,
            goal-amount: goal-amount,
            raised-amount: u0,
            start-date: current-height,
            end-date: end-date,
            status: status-active,
            beneficiary-count: u0
        })
        
        ;; Initialize balance
        (map-set campaign-balances campaign-id u0)
        
        (ok campaign-id)
    )
)

;; Make donation to campaign
(define-public (donate
    (campaign-id uint)
    (amount uint)
    (message (optional (string-ascii 256)))
    (anonymous bool)
)
    (let
        (
            (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
            (donation-id (increment-donation-nonce))
            (current-height stacks-block-height)
            (new-raised (+ (get raised-amount campaign) amount))
        )
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (is-eq (get status campaign) status-active) err-campaign-closed)
        (asserts! (<= current-height (get end-date campaign)) err-campaign-closed)
        
        ;; Transfer donation
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        
        ;; Record donation
        (map-set donations donation-id {
            campaign-id: campaign-id,
            donor: tx-sender,
            amount: amount,
            donated-at: current-height,
            message: message,
            anonymous: anonymous
        })
        
        ;; Update campaign
        (map-set campaigns campaign-id
            (merge campaign {
                raised-amount: new-raised,
                status: (if (>= new-raised (get goal-amount campaign))
                    status-goal-met
                    status-active
                )
            })
        )
        
        ;; Update balance
        (map-set campaign-balances campaign-id
            (+ (get-campaign-balance campaign-id) amount)
        )
        
        ;; Update donor total
        (map-set donor-total-donations tx-sender
            (+ (get-donor-total tx-sender) amount)
        )
        
        ;; Generate tax receipt
        (let ((receipt-id (increment-receipt-nonce)))
            (map-set tax-receipts receipt-id {
                donation-id: donation-id,
                donor: tx-sender,
                amount: amount,
                campaign-id: campaign-id,
                issued-at: current-height,
                receipt-number: (concat "RCP-" (uint-to-ascii receipt-id))
            })
        )
        
        (ok donation-id)
    )
)

;; Allocate funds to spending category
(define-public (allocate-funds
    (campaign-id uint)
    (category (string-ascii 50))
    (amount uint)
    (description (string-ascii 256))
)
    (let
        (
            (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
            (balance (get-campaign-balance campaign-id))
        )
        (asserts! (is-eq (get organization campaign) tx-sender) err-unauthorized)
        (asserts! (<= amount balance) err-insufficient-funds)
        
        ;; Record allocation
        (map-set allocations
            { campaign-id: campaign-id, category: category }
            {
                amount: amount,
                description: description,
                allocated-at: stacks-block-height
            }
        )
        
        ;; Update balance
        (map-set campaign-balances campaign-id (- balance amount))
        
        (ok true)
    )
)

;; Update impact metrics
(define-public (update-impact
    (campaign-id uint)
    (metric (string-ascii 50))
    (value uint)
    (description (string-ascii 256))
)
    (let
        (
            (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
        )
        (asserts! (is-eq (get organization campaign) tx-sender) err-unauthorized)
        
        ;; Update metric
        (map-set impact-metrics
            { campaign-id: campaign-id, metric: metric }
            {
                value: value,
                description: description,
                updated-at: stacks-block-height
            }
        )
        
        (ok true)
    )
)

;; Update beneficiary count
(define-public (update-beneficiaries (campaign-id uint) (count uint))
    (let
        (
            (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
        )
        (asserts! (is-eq (get organization campaign) tx-sender) err-unauthorized)
        
        (map-set campaigns campaign-id
            (merge campaign { beneficiary-count: count })
        )
        
        (ok true)
    )
)

;; Set campaign milestone
(define-public (set-milestone
    (campaign-id uint)
    (milestone-id uint)
    (description (string-ascii 256))
    (target-amount uint)
)
    (let
        (
            (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
        )
        (asserts! (is-eq (get organization campaign) tx-sender) err-unauthorized)
        
        (map-set milestones
            { campaign-id: campaign-id, milestone-id: milestone-id }
            {
                description: description,
                target-amount: target-amount,
                reached: false,
                reached-at: none
            }
        )
        
        (ok true)
    )
)

;; Mark milestone as reached
(define-public (reach-milestone (campaign-id uint) (milestone-id uint))
    (let
        (
            (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
            (milestone (unwrap! (map-get? milestones { campaign-id: campaign-id, milestone-id: milestone-id }) err-not-found))
        )
        (asserts! (is-eq (get organization campaign) tx-sender) err-unauthorized)
        
        (map-set milestones
            { campaign-id: campaign-id, milestone-id: milestone-id }
            (merge milestone {
                reached: true,
                reached-at: (some stacks-block-height)
            })
        )
        
        (ok true)
    )
)

;; Withdraw funds (for organization)
(define-public (withdraw-funds (campaign-id uint) (amount uint))
    (let
        (
            (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
            (balance (get-campaign-balance campaign-id))
        )
        (asserts! (is-eq (get organization campaign) tx-sender) err-unauthorized)
        (asserts! (<= amount balance) err-insufficient-funds)
        
        ;; Transfer funds
        (try! (as-contract (stx-transfer? amount tx-sender (get organization campaign))))
        
        ;; Update balance
        (map-set campaign-balances campaign-id (- balance amount))
        
        (ok true)
    )
)

;; Close campaign
(define-public (close-campaign (campaign-id uint))
    (let
        (
            (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
        )
        (asserts! (is-eq (get organization campaign) tx-sender) err-unauthorized)
        
        (map-set campaigns campaign-id
            (merge campaign { status: status-closed })
        )
        
        (ok true)
    )
)

;; Helper function to convert uint to ascii (simplified)
(define-private (uint-to-ascii (n uint))
    "0" ;; Simplified - in production would convert properly
)

;; title: donation-tracker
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

