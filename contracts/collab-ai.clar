;; CollabAI - Decentralized AI Co-Creation Platform
;; A comprehensive smart contract for collaborative AI model development and governance

;; ===========================================
;; CONSTANTS
;; ===========================================

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_MODEL_NOT_FOUND (err u101))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u102))
(define-constant ERR_INVALID_AMOUNT (err u103))
(define-constant ERR_VOTING_ENDED (err u104))
(define-constant ERR_VOTING_ACTIVE (err u105))
(define-constant ERR_ALREADY_VOTED (err u106))
(define-constant ERR_INSUFFICIENT_REPUTATION (err u107))
(define-constant ERR_INVALID_DURATION (err u108))
(define-constant ERR_MODEL_EXISTS (err u109))
(define-constant ERR_INACTIVE_MODEL (err u110))

;; Platform constants
(define-constant MIN_PROPOSAL_DURATION u144) ;; ~24 hours in blocks
(define-constant MAX_PROPOSAL_DURATION u1008) ;; ~1 week in blocks
(define-constant MIN_REPUTATION_FOR_PROPOSAL u100)
(define-constant MIN_REPUTATION_FOR_VOTING u10)
(define-constant PLATFORM_FEE_PERCENT u5) ;; 5% platform fee
(define-constant REWARD_DISTRIBUTION_PERCENT u80) ;; 80% goes to contributors

;; Platform admin
(define-constant ADMIN tx-sender)

;; ===========================================
;; DATA STRUCTURES
;; ===========================================

;; Model registry - stores AI model information
(define-map models
  uint ;; model-id
  {
    name: (string-ascii 100),
    description: (string-ascii 500),
    version: (string-ascii 20),
    repository-url: (string-ascii 200),
    creator: principal,
    created-at: uint,
    updated-at: uint,
    total-contributions: uint,
    total-contributors: uint,
    is-active: bool,
    reward-pool: uint,
    governance-threshold: uint
  }
)

;; User profiles and reputation system
(define-map contributors
  principal ;; user address
  {
    total-contributions: uint,
    total-reputation: uint,
    models-created: uint,
    models-contributed: uint,
    proposals-created: uint,
    votes-cast: uint,
    rewards-earned: uint,
    joined-at: uint,
    is-active: bool
  }
)

;; Model contributions tracking
(define-map model-contributions
  { model-id: uint, contributor: principal }
  {
    contribution-count: uint,
    total-reward-earned: uint,
    reputation-earned: uint,
    first-contribution: uint,
    last-contribution: uint,
    contribution-weight: uint
  }
)

;; Governance proposals
(define-map proposals
  uint ;; proposal-id
  {
    model-id: uint,
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposer: principal,
    created-at: uint,
    voting-ends-at: uint,
    votes-for: uint,
    votes-against: uint,
    total-voting-power: uint,
    executed: bool,
    proposal-type: (string-ascii 50)
  }
)

;; Voting records
(define-map votes
  { proposal-id: uint, voter: principal }
  {
    voting-power: uint,
    vote: bool, ;; true = for, false = against
    timestamp: uint
  }
)

;; Model permissions and access control
(define-map model-permissions
  { model-id: uint, user: principal }
  {
    can-contribute: bool,
    can-propose: bool,
    can-vote: bool,
    permission-level: uint, ;; 1=basic, 2=advanced, 3=admin
    granted-by: principal,
    granted-at: uint
  }
)

;; Reward distribution tracking
(define-map reward-distributions
  uint ;; distribution-id
  {
    model-id: uint,
    total-amount: uint,
    distributed-at: uint,
    distribution-type: (string-ascii 50),
    beneficiaries-count: uint
  }
)

;; Platform statistics
(define-data-var total-models uint u0)
(define-data-var total-contributors uint u0)
(define-data-var total-proposals uint u0)
(define-data-var total-rewards-distributed uint u0)
(define-data-var total-distributions uint u0)
(define-data-var platform-revenue uint u0)

;; ===========================================
;; PRIVATE HELPER FUNCTIONS
;; ===========================================

;; Calculate voting power based on reputation and contribution history
(define-private (calculate-voting-power (user principal) (model-id uint))
  (let (
    (contributor-info (default-to 
      { total-contributions: u0, total-reputation: u0, models-created: u0, 
        models-contributed: u0, proposals-created: u0, votes-cast: u0, 
        rewards-earned: u0, joined-at: u0, is-active: true }
      (map-get? contributors user)))
    (model-contribution (default-to
      { contribution-count: u0, total-reward-earned: u0, reputation-earned: u0,
        first-contribution: u0, last-contribution: u0, contribution-weight: u0 }
      (map-get? model-contributions { model-id: model-id, contributor: user })))
  )
    ;; Voting power = base reputation + model-specific contribution weight
    (+ (get total-reputation contributor-info)
       (get contribution-weight model-contribution))
  )
)

;; Check if user has sufficient reputation for action
(define-private (has-sufficient-reputation (user principal) (min-reputation uint))
  (let (
    (contributor-info (map-get? contributors user))
  )
    (match contributor-info
      info (>= (get total-reputation info) min-reputation)
      false
    )
  )
)

;; Update contributor statistics
(define-private (update-contributor-stats (user principal) (reputation-gain uint))
  (let (
    (current-info (default-to
      { total-contributions: u0, total-reputation: u0, models-created: u0,
        models-contributed: u0, proposals-created: u0, votes-cast: u0,
        rewards-earned: u0, joined-at: stacks-block-height, is-active: true }
      (map-get? contributors user)))
  )
    (map-set contributors user
      (merge current-info {
        total-reputation: (+ (get total-reputation current-info) reputation-gain)
      })
    )
    (ok true)
  )
)

;; Calculate reward distribution for contributors
(define-private (calculate-contributor-reward 
  (model-id uint) 
  (contributor principal) 
  (total-reward uint))
  (let (
    (model-info (unwrap! (map-get? models model-id) u0))
    (contribution-info (default-to
      { contribution-count: u0, total-reward-earned: u0, reputation-earned: u0,
        first-contribution: u0, last-contribution: u0, contribution-weight: u0 }
      (map-get? model-contributions { model-id: model-id, contributor: contributor })))
    (total-contributions (get total-contributions model-info))
  )
    (if (> total-contributions u0)
      (/ (* total-reward (get contribution-weight contribution-info)) total-contributions)
      u0
    )
  )
)

;; Validate model data
(define-private (is-valid-model-data 
  (name (string-ascii 100)) 
  (description (string-ascii 500))
  (version (string-ascii 20))
  (repository-url (string-ascii 200)))
  (and
    (> (len name) u0)
    (> (len description) u0)
    (> (len version) u0)
    (> (len repository-url) u0)
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS - MODEL MANAGEMENT
;; ===========================================

;; Create a new AI model
(define-public (create-model 
  (name (string-ascii 100))
  (description (string-ascii 500))
  (version (string-ascii 20))
  (repository-url (string-ascii 200)))
  (let (
    (model-id (+ (var-get total-models) u1))
    (creator tx-sender)
  )
    ;; Validate input data
    (asserts! (is-valid-model-data name description version repository-url) ERR_INVALID_AMOUNT)
    
    ;; Create model entry
    (map-set models model-id {
      name: name,
      description: description,
      version: version,
      repository-url: repository-url,
      creator: creator,
      created-at: stacks-block-height,
      updated-at: stacks-block-height,
      total-contributions: u0,
      total-contributors: u0,
      is-active: true,
      reward-pool: u0,
      governance-threshold: u100
    })
    
    ;; Update creator's profile
    (let (
      (creator-info (default-to
        { total-contributions: u0, total-reputation: u0, models-created: u0,
          models-contributed: u0, proposals-created: u0, votes-cast: u0,
          rewards-earned: u0, joined-at: stacks-block-height, is-active: true }
        (map-get? contributors creator)))
    )
      (map-set contributors creator
        (merge creator-info {
          models-created: (+ (get models-created creator-info) u1),
          total-reputation: (+ (get total-reputation creator-info) u50) ;; Bonus for creating model
        })
      )
    )
    
    ;; Grant creator full permissions
    (map-set model-permissions { model-id: model-id, user: creator } {
      can-contribute: true,
      can-propose: true,
      can-vote: true,
      permission-level: u3,
      granted-by: creator,
      granted-at: stacks-block-height
    })
    
    ;; Update platform statistics
    (var-set total-models model-id)
    (if (is-none (map-get? contributors creator))
      (var-set total-contributors (+ (var-get total-contributors) u1))
      true
    )
    
    (ok model-id)
  )
)

;; Contribute to an existing model
(define-public (contribute-to-model 
  (model-id uint)
  (contribution-description (string-ascii 200))
  (contribution-weight uint))
  (let (
    (contributor tx-sender)
    (model-info (unwrap! (map-get? models model-id) ERR_MODEL_NOT_FOUND))
    (current-contribution (default-to
      { contribution-count: u0, total-reward-earned: u0, reputation-earned: u0,
        first-contribution: u0, last-contribution: u0, contribution-weight: u0 }
      (map-get? model-contributions { model-id: model-id, contributor: contributor })))
  )
    ;; Check if model is active
    (asserts! (get is-active model-info) ERR_INACTIVE_MODEL)
    
    ;; Validate contribution weight
    (asserts! (and (> contribution-weight u0) (<= contribution-weight u1000)) ERR_INVALID_AMOUNT)
    
    ;; Check permissions (for now, allow all contributions)
    ;; In a more advanced version, this could check model-permissions
    
    ;; Update model contribution record
    (map-set model-contributions { model-id: model-id, contributor: contributor }
      (merge current-contribution {
        contribution-count: (+ (get contribution-count current-contribution) u1),
        contribution-weight: (+ (get contribution-weight current-contribution) contribution-weight),
        last-contribution: stacks-block-height,
        first-contribution: (if (is-eq (get first-contribution current-contribution) u0)
                            stacks-block-height
                            (get first-contribution current-contribution))
      })
    )
    
    ;; Update model statistics
    (map-set models model-id
      (merge model-info {
        total-contributions: (+ (get total-contributions model-info) contribution-weight),
        total-contributors: (if (is-eq (get contribution-count current-contribution) u0)
                             (+ (get total-contributors model-info) u1)
                             (get total-contributors model-info)),
        updated-at: stacks-block-height
      })
    )
    
    ;; Update contributor profile
    (let (
      (contributor-info (default-to
        { total-contributions: u0, total-reputation: u0, models-created: u0,
          models-contributed: u0, proposals-created: u0, votes-cast: u0,
          rewards-earned: u0, joined-at: stacks-block-height, is-active: true }
        (map-get? contributors contributor)))
    )
      (map-set contributors contributor
        (merge contributor-info {
          total-contributions: (+ (get total-contributions contributor-info) contribution-weight),
          total-reputation: (+ (get total-reputation contributor-info) (/ contribution-weight u10)),
          models-contributed: (if (is-eq (get contribution-count current-contribution) u0)
                               (+ (get models-contributed contributor-info) u1)
                               (get models-contributed contributor-info))
        })
      )
      
      ;; Update platform contributor count if new contributor
      (if (is-none (map-get? contributors contributor))
        (var-set total-contributors (+ (var-get total-contributors) u1))
        true
      )
    )
    
    (ok true)
  )
)

;; Update model information (only creator or admin)
(define-public (update-model-info
  (model-id uint)
  (new-description (string-ascii 500))
  (new-version (string-ascii 20))
  (new-repository-url (string-ascii 200)))
  (let (
    (model-info (unwrap! (map-get? models model-id) ERR_MODEL_NOT_FOUND))
    (caller tx-sender)
  )
    ;; Check authorization (creator or admin)
    (asserts! (or (is-eq caller (get creator model-info)) (is-eq caller ADMIN)) ERR_UNAUTHORIZED)
    
    ;; Validate input
    (asserts! (and (> (len new-description) u0) 
                   (> (len new-version) u0) 
                   (> (len new-repository-url) u0)) ERR_INVALID_AMOUNT)
    
    ;; Update model information
    (map-set models model-id
      (merge model-info {
        description: new-description,
        version: new-version,
        repository-url: new-repository-url,
        updated-at: stacks-block-height
      })
    )
    
    (ok true)
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS - GOVERNANCE
;; ===========================================

;; Create a governance proposal
(define-public (create-proposal
  (model-id uint)
  (title (string-ascii 100))
  (description (string-ascii 500))
  (voting-duration uint))
  (let (
    (proposal-id (+ (var-get total-proposals) u1))
    (proposer tx-sender)
    (model-info (unwrap! (map-get? models model-id) ERR_MODEL_NOT_FOUND))
  )
    ;; Check if proposer has sufficient reputation
    (asserts! (has-sufficient-reputation proposer MIN_REPUTATION_FOR_PROPOSAL) ERR_INSUFFICIENT_REPUTATION)
    
    ;; Validate voting duration
    (asserts! (and (>= voting-duration MIN_PROPOSAL_DURATION) 
                   (<= voting-duration MAX_PROPOSAL_DURATION)) ERR_INVALID_DURATION)
    
    ;; Validate input data
    (asserts! (and (> (len title) u0) (> (len description) u0)) ERR_INVALID_AMOUNT)
    
    ;; Create proposal
    (map-set proposals proposal-id {
      model-id: model-id,
      title: title,
      description: description,
      proposer: proposer,
      created-at: stacks-block-height,
      voting-ends-at: (+ stacks-block-height voting-duration),
      votes-for: u0,
      votes-against: u0,
      total-voting-power: u0,
      executed: false,
      proposal-type: "model-improvement"
    })
    
    ;; Update proposer statistics
    (let (
      (proposer-info (default-to
        { total-contributions: u0, total-reputation: u0, models-created: u0,
          models-contributed: u0, proposals-created: u0, votes-cast: u0,
          rewards-earned: u0, joined-at: stacks-block-height, is-active: true }
        (map-get? contributors proposer)))
    )
      (map-set contributors proposer
        (merge proposer-info {
          proposals-created: (+ (get proposals-created proposer-info) u1),
          total-reputation: (+ (get total-reputation proposer-info) u20)
        })
      )
    )
    
    ;; Update platform statistics
    (var-set total-proposals proposal-id)
    
    (ok proposal-id)
  )
)

;; Vote on a proposal
(define-public (vote-on-proposal
  (proposal-id uint)
  (vote bool)) ;; true = for, false = against
  (let (
    (voter tx-sender)
    (proposal-info (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
    (voting-power (calculate-voting-power voter (get model-id proposal-info)))
  )
    ;; Check if voting is still active
    (asserts! (< stacks-block-height (get voting-ends-at proposal-info)) ERR_VOTING_ENDED)
    
    ;; Check if user has sufficient reputation to vote
    (asserts! (has-sufficient-reputation voter MIN_REPUTATION_FOR_VOTING) ERR_INSUFFICIENT_REPUTATION)
    
    ;; Check if user hasn't voted already
    (asserts! (is-none (map-get? votes { proposal-id: proposal-id, voter: voter })) ERR_ALREADY_VOTED)
    
    ;; Record vote
    (map-set votes { proposal-id: proposal-id, voter: voter } {
      voting-power: voting-power,
      vote: vote,
      timestamp: stacks-block-height
    })
    
    ;; Update proposal vote counts
    (map-set proposals proposal-id
      (merge proposal-info {
        votes-for: (if vote 
                    (+ (get votes-for proposal-info) voting-power)
                    (get votes-for proposal-info)),
        votes-against: (if (not vote)
                        (+ (get votes-against proposal-info) voting-power)
                        (get votes-against proposal-info)),
        total-voting-power: (+ (get total-voting-power proposal-info) voting-power)
      })
    )
    
    ;; Update voter statistics
    (let (
      (voter-info (default-to
        { total-contributions: u0, total-reputation: u0, models-created: u0,
          models-contributed: u0, proposals-created: u0, votes-cast: u0,
          rewards-earned: u0, joined-at: stacks-block-height, is-active: true }
        (map-get? contributors voter)))
    )
      (map-set contributors voter
        (merge voter-info {
          votes-cast: (+ (get votes-cast voter-info) u1),
          total-reputation: (+ (get total-reputation voter-info) u5) ;; Small reward for voting
        })
      )
    )
    
    (ok true)
  )
)

;; Execute a proposal (can be called by anyone after voting ends)
(define-public (execute-proposal (proposal-id uint))
  (let (
    (proposal-info (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
  )
    ;; Check if voting has ended
    (asserts! (>= stacks-block-height (get voting-ends-at proposal-info)) ERR_VOTING_ACTIVE)
    
    ;; Check if not already executed
    (asserts! (not (get executed proposal-info)) ERR_UNAUTHORIZED)
    
    ;; Mark as executed
    (map-set proposals proposal-id
      (merge proposal-info { executed: true })
    )
    
    ;; For this implementation, we just mark it as executed
    ;; In a real system, this would execute the actual changes
    (ok (> (get votes-for proposal-info) (get votes-against proposal-info)))
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS - REWARDS & DISTRIBUTION
;; ===========================================

;; Distribute rewards to model contributors
(define-public (distribute-rewards 
  (model-id uint)
  (total-amount uint))
  (let (
    (model-info (unwrap! (map-get? models model-id) ERR_MODEL_NOT_FOUND))
    (distribution-id (+ (var-get total-distributions) u1))
    (caller tx-sender)
  )
    ;; Check authorization (model creator or admin)
    (asserts! (or (is-eq caller (get creator model-info)) (is-eq caller ADMIN)) ERR_UNAUTHORIZED)
    
    ;; Check valid amount
    (asserts! (> total-amount u0) ERR_INVALID_AMOUNT)
    
    ;; Calculate platform fee
    (let (
      (platform-fee (/ (* total-amount PLATFORM_FEE_PERCENT) u100))
      (distribution-amount (- total-amount platform-fee))
    )
      ;; Update platform revenue
      (var-set platform-revenue (+ (var-get platform-revenue) platform-fee))
      
      ;; Update model reward pool
      (map-set models model-id
        (merge model-info {
          reward-pool: (+ (get reward-pool model-info) distribution-amount)
        })
      )
      
      ;; Record distribution
      (map-set reward-distributions distribution-id {
        model-id: model-id,
        total-amount: distribution-amount,
        distributed-at: stacks-block-height,
        distribution-type: "contributor-rewards",
        beneficiaries-count: (get total-contributors model-info)
      })
      
      ;; Update platform statistics
      (var-set total-distributions distribution-id)
      (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) distribution-amount))
      
      (ok distribution-id)
    )
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS - READ-ONLY QUERIES
;; ===========================================

;; Get model information
(define-read-only (get-model-info (model-id uint))
  (map-get? models model-id)
)

;; Get contributor information
(define-read-only (get-contributor-info (user principal))
  (map-get? contributors user)
)

;; Get model contribution details
(define-read-only (get-model-contribution (model-id uint) (contributor principal))
  (map-get? model-contributions { model-id: model-id, contributor: contributor })
)

;; Get proposal information
(define-read-only (get-proposal-info (proposal-id uint))
  (map-get? proposals proposal-id)
)

;; Get vote information
(define-read-only (get-vote-info (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-models: (var-get total-models),
    total-contributors: (var-get total-contributors),
    total-proposals: (var-get total-proposals),
    total-rewards-distributed: (var-get total-rewards-distributed),
    platform-revenue: (var-get platform-revenue)
  }
)

;; Get user's voting power for a specific model
(define-read-only (get-voting-power (user principal) (model-id uint))
  (calculate-voting-power user model-id)
)

;; Check if user can perform specific actions
(define-read-only (can-create-proposal (user principal))
  (has-sufficient-reputation user MIN_REPUTATION_FOR_PROPOSAL)
)

(define-read-only (can-vote (user principal))
  (has-sufficient-reputation user MIN_REPUTATION_FOR_VOTING)
)
