;; EstateDAO - Real Estate Investment DAO Smart Contract
;; Enables fractionalized property ownership and investment through tokenization

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-INVALID-PROPERTY (err u101))
(define-constant ERR-INSUFFICIENT-BALANCE (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-PROPERTY-EXISTS (err u104))
(define-constant ERR-PROPERTY-NOT-ACTIVE (err u105))
(define-constant ERR-INSUFFICIENT-TOKENS (err u106))
(define-constant ERR-PROPOSAL-EXISTS (err u107))
(define-constant ERR-INVALID-PROPOSAL (err u108))
(define-constant ERR-VOTING-CLOSED (err u109))
(define-constant ERR-ALREADY-VOTED (err u110))
(define-constant ERR-NO-DIVIDENDS (err u111))

;; Property status constants
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-SOLD u2)
(define-constant STATUS-MAINTENANCE u3)

;; Proposal status constants
(define-constant PROPOSAL-ACTIVE u1)
(define-constant PROPOSAL-PASSED u2)
(define-constant PROPOSAL-REJECTED u3)

;; Data structures
(define-map properties
  { property-id: uint }
  {
    owner: principal,
    total-value: uint,
    total-tokens: uint,
    available-tokens: uint,
    price-per-token: uint,
    location: (string-ascii 256),
    description: (string-ascii 512),
    status: uint,
    created-at: uint,
    rental-income: uint
  }
)

(define-map property-ownership
  { property-id: uint, investor: principal }
  { tokens-owned: uint }
)

(define-map investor-balances
  { investor: principal }
  { total-invested: uint, total-tokens: uint, unclaimed-dividends: uint }
)

(define-map governance-proposals
  { proposal-id: uint }
  {
    proposer: principal,
    property-id: uint,
    proposal-type: (string-ascii 50),
    description: (string-ascii 512),
    votes-for: uint,
    votes-against: uint,
    total-votes: uint,
    status: uint,
    created-at: uint,
    voting-deadline: uint
  }
)

(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  { vote: bool, tokens-voted: uint }
)

;; Contract variables
(define-data-var next-property-id uint u1)
(define-data-var next-proposal-id uint u1)
(define-data-var total-properties uint u0)
(define-data-var total-dao-value uint u0)
(define-data-var management-fee-rate uint u250) ;; 2.5% in basis points

;; Property management functions
(define-public (register-property 
  (total-value uint)
  (total-tokens uint)
  (location (string-ascii 256))
  (description (string-ascii 512))
)
  (let
    (
      (property-id (var-get next-property-id))
      (price-per-token (/ total-value total-tokens))
    )
    ;; Check authorization
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    ;; Validate inputs
    (asserts! (> total-value u0) ERR-INVALID-AMOUNT)
    (asserts! (> total-tokens u0) ERR-INVALID-AMOUNT)
    ;; Check property doesn't exist
    (asserts! (is-none (map-get? properties {property-id: property-id})) ERR-PROPERTY-EXISTS)
    
    ;; Register the property
    (map-set properties
      { property-id: property-id }
      {
        owner: CONTRACT-OWNER,
        total-value: total-value,
        total-tokens: total-tokens,
        available-tokens: total-tokens,
        price-per-token: price-per-token,
        location: location,
        description: description,
        status: STATUS-ACTIVE,
        created-at: stacks-block-height,
        rental-income: u0
      }
    )
    
    ;; Update contract state
    (var-set next-property-id (+ property-id u1))
    (var-set total-properties (+ (var-get total-properties) u1))
    (var-set total-dao-value (+ (var-get total-dao-value) total-value))
    
    (ok property-id)
  )
)

;; Investment functions
(define-public (invest-in-property (property-id uint) (token-amount uint))
  (let
    (
      (property (unwrap! (map-get? properties {property-id: property-id}) ERR-INVALID-PROPERTY))
      (investment-cost (* token-amount (get price-per-token property)))
      (current-ownership (default-to {tokens-owned: u0} 
        (map-get? property-ownership {property-id: property-id, investor: tx-sender})))
      (current-balance (default-to {total-invested: u0, total-tokens: u0, unclaimed-dividends: u0}
        (map-get? investor-balances {investor: tx-sender})))
    )
    ;; Validate property is active
    (asserts! (is-eq (get status property) STATUS-ACTIVE) ERR-PROPERTY-NOT-ACTIVE)
    ;; Validate token availability
    (asserts! (>= (get available-tokens property) token-amount) ERR-INSUFFICIENT-TOKENS)
    ;; Validate amount
    (asserts! (> token-amount u0) ERR-INVALID-AMOUNT)
    
    ;; Transfer STX from investor
    (try! (stx-transfer? investment-cost tx-sender (as-contract tx-sender)))
    
    ;; Update property ownership
    (map-set property-ownership
      { property-id: property-id, investor: tx-sender }
      { tokens-owned: (+ (get tokens-owned current-ownership) token-amount) }
    )
    
    ;; Update property available tokens
    (map-set properties
      { property-id: property-id }
      (merge property { available-tokens: (- (get available-tokens property) token-amount) })
    )
    
    ;; Update investor balance
    (map-set investor-balances
      { investor: tx-sender }
      {
        total-invested: (+ (get total-invested current-balance) investment-cost),
        total-tokens: (+ (get total-tokens current-balance) token-amount),
        unclaimed-dividends: (get unclaimed-dividends current-balance)
      }
    )
    
    (ok token-amount)
  )
)

;; Token transfer function
(define-public (transfer-tokens (property-id uint) (recipient principal) (token-amount uint))
  (let
    (
      (sender-ownership (unwrap! (map-get? property-ownership {property-id: property-id, investor: tx-sender}) ERR-INSUFFICIENT-TOKENS))
      (recipient-ownership (default-to {tokens-owned: u0}
        (map-get? property-ownership {property-id: property-id, investor: recipient})))
      (property (unwrap! (map-get? properties {property-id: property-id}) ERR-INVALID-PROPERTY))
    )
    ;; Validate token ownership
    (asserts! (>= (get tokens-owned sender-ownership) token-amount) ERR-INSUFFICIENT-TOKENS)
    ;; Validate amount
    (asserts! (> token-amount u0) ERR-INVALID-AMOUNT)
    
    ;; Update sender ownership
    (map-set property-ownership
      { property-id: property-id, investor: tx-sender }
      { tokens-owned: (- (get tokens-owned sender-ownership) token-amount) }
    )
    
    ;; Update recipient ownership
    (map-set property-ownership
      { property-id: property-id, investor: recipient }
      { tokens-owned: (+ (get tokens-owned recipient-ownership) token-amount) }
    )
    
    (ok token-amount)
  )
)

;; Dividend distribution functions
(define-public (distribute-rental-income (property-id uint) (total-income uint))
  (let
    (
      (property (unwrap! (map-get? properties {property-id: property-id}) ERR-INVALID-PROPERTY))
      (management-fee (/ (* total-income (var-get management-fee-rate)) u10000))
      (distributable-income (- total-income management-fee))
    )
    ;; Check authorization
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    ;; Validate amount
    (asserts! (> total-income u0) ERR-INVALID-AMOUNT)
    
    ;; Update property rental income
    (map-set properties
      { property-id: property-id }
      (merge property { rental-income: (+ (get rental-income property) distributable-income) })
    )
    
    ;; Transfer management fee to contract owner
    (try! (as-contract (stx-transfer? management-fee tx-sender CONTRACT-OWNER)))
    
    (ok distributable-income)
  )
)

(define-public (claim-dividends (property-id uint))
  (let
    (
      (property (unwrap! (map-get? properties {property-id: property-id}) ERR-INVALID-PROPERTY))
      (ownership (unwrap! (map-get? property-ownership {property-id: property-id, investor: tx-sender}) ERR-INSUFFICIENT-TOKENS))
      (total-distributed-tokens (- (get total-tokens property) (get available-tokens property)))
      (ownership-percentage (/ (* (get tokens-owned ownership) u10000) total-distributed-tokens))
      (dividend-amount (/ (* (get rental-income property) ownership-percentage) u10000))
    )
    ;; Validate dividends available
    (asserts! (> dividend-amount u0) ERR-NO-DIVIDENDS)
    
    ;; Transfer dividends to investor
    (try! (as-contract (stx-transfer? dividend-amount tx-sender tx-sender)))
    
    ;; Reset rental income for the property (simplified distribution)
    (map-set properties
      { property-id: property-id }
      (merge property { rental-income: (- (get rental-income property) dividend-amount) })
    )
    
    (ok dividend-amount)
  )
)

;; Governance functions
(define-public (create-proposal 
  (property-id uint)
  (proposal-type (string-ascii 50))
  (description (string-ascii 512))
  (voting-period uint)
)
  (let
    (
      (proposal-id (var-get next-proposal-id))
      (voting-deadline (+ stacks-block-height voting-period))
    )
    ;; Validate property exists
    (asserts! (is-some (map-get? properties {property-id: property-id})) ERR-INVALID-PROPERTY)
    ;; Validate voting period
    (asserts! (> voting-period u0) ERR-INVALID-AMOUNT)
    ;; Check proposal doesn't exist
    (asserts! (is-none (map-get? governance-proposals {proposal-id: proposal-id})) ERR-PROPOSAL-EXISTS)
    
    ;; Create proposal
    (map-set governance-proposals
      { proposal-id: proposal-id }
      {
        proposer: tx-sender,
        property-id: property-id,
        proposal-type: proposal-type,
        description: description,
        votes-for: u0,
        votes-against: u0,
        total-votes: u0,
        status: PROPOSAL-ACTIVE,
        created-at: stacks-block-height,
        voting-deadline: voting-deadline
      }
    )
    
    ;; Update next proposal ID
    (var-set next-proposal-id (+ proposal-id u1))
    
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote bool))
  (let
    (
      (proposal (unwrap! (map-get? governance-proposals {proposal-id: proposal-id}) ERR-INVALID-PROPOSAL))
      (property-id (get property-id proposal))
      (ownership (unwrap! (map-get? property-ownership {property-id: property-id, investor: tx-sender}) ERR-INSUFFICIENT-TOKENS))
      (voting-power (get tokens-owned ownership))
    )
    ;; Validate proposal is active
    (asserts! (is-eq (get status proposal) PROPOSAL-ACTIVE) ERR-VOTING-CLOSED)
    ;; Validate voting deadline
    (asserts! (<= stacks-block-height (get voting-deadline proposal)) ERR-VOTING-CLOSED)
    ;; Check if already voted
    (asserts! (is-none (map-get? proposal-votes {proposal-id: proposal-id, voter: tx-sender})) ERR-ALREADY-VOTED)
    ;; Validate voting power
    (asserts! (> voting-power u0) ERR-INSUFFICIENT-TOKENS)
    
    ;; Record vote
    (map-set proposal-votes
      { proposal-id: proposal-id, voter: tx-sender }
      { vote: vote, tokens-voted: voting-power }
    )
    
    ;; Update proposal votes
    (if vote
      (map-set governance-proposals
        { proposal-id: proposal-id }
        (merge proposal {
          votes-for: (+ (get votes-for proposal) voting-power),
          total-votes: (+ (get total-votes proposal) voting-power)
        })
      )
      (map-set governance-proposals
        { proposal-id: proposal-id }
        (merge proposal {
          votes-against: (+ (get votes-against proposal) voting-power),
          total-votes: (+ (get total-votes proposal) voting-power)
        })
      )
    )
    
    (ok voting-power)
  )
)

;; Read-only functions
(define-read-only (get-property-info (property-id uint))
  (map-get? properties {property-id: property-id})
)

(define-read-only (get-investor-ownership (property-id uint) (investor principal))
  (map-get? property-ownership {property-id: property-id, investor: investor})
)

(define-read-only (get-investor-balance (investor principal))
  (map-get? investor-balances {investor: investor})
)

(define-read-only (get-proposal-info (proposal-id uint))
  (map-get? governance-proposals {proposal-id: proposal-id})
)

(define-read-only (get-vote-info (proposal-id uint) (voter principal))
  (map-get? proposal-votes {proposal-id: proposal-id, voter: voter})
)

(define-read-only (get-dao-stats)
  {
    total-properties: (var-get total-properties),
    total-dao-value: (var-get total-dao-value),
    next-property-id: (var-get next-property-id),
    next-proposal-id: (var-get next-proposal-id),
    management-fee-rate: (var-get management-fee-rate)
  }
)

(define-read-only (calculate-roi (property-id uint) (investor principal))
  (match (map-get? property-ownership {property-id: property-id, investor: investor})
    ownership
    (match (map-get? properties {property-id: property-id})
      property
      (let
        (
          (tokens-owned (get tokens-owned ownership))
          (investment-cost (* tokens-owned (get price-per-token property)))
          (current-value (* tokens-owned (get price-per-token property)))
          (rental-share (/ (* (get rental-income property) tokens-owned) (get total-tokens property)))
        )
        (some {
          investment-cost: investment-cost,
          current-value: current-value,
          rental-income-share: rental-share,
          total-return: (+ current-value rental-share)
        })
      )
      none
    )
    none
  )
)

;; title: estate-dao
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

