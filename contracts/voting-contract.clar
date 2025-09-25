;; Decentralized Voting System Contract
;; Handles voter registration, ballot casting, and vote tallying with complete transparency

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-already-registered (err u101))
(define-constant err-not-registered (err u102))
(define-constant err-election-not-found (err u103))
(define-constant err-election-ended (err u104))
(define-constant err-election-not-started (err u105))
(define-constant err-already-voted (err u106))
(define-constant err-invalid-candidate (err u107))
(define-constant err-election-active (err u108))
(define-constant err-unauthorized (err u109))

;; Data Variables
(define-data-var election-counter uint u0)
(define-data-var total-registered-voters uint u0)

;; Data Maps
(define-map voters
  { voter: principal }
  {
    registered: bool,
    registration-block: uint,
    vote-count: uint
  }
)

(define-map elections
  { election-id: uint }
  {
    title: (string-ascii 100),
    description: (string-ascii 500),
    creator: principal,
    start-block: uint,
    end-block: uint,
    total-votes: uint,
    is-active: bool
  }
)

(define-map candidates
  { election-id: uint, candidate-id: uint }
  {
    name: (string-ascii 50),
    description: (string-ascii 200),
    vote-count: uint
  }
)

(define-map votes
  { election-id: uint, voter: principal }
  {
    candidate-id: uint,
    vote-block: uint,
    timestamp: uint
  }
)

(define-map election-candidates
  { election-id: uint }
  { candidate-count: uint }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-voter-registered (voter principal))
  (default-to false (get registered (map-get? voters { voter: voter })))
)

(define-private (has-voter-voted (election-id uint) (voter principal))
  (is-some (map-get? votes { election-id: election-id, voter: voter }))
)

(define-private (is-election-active (election-id uint))
  (match (map-get? elections { election-id: election-id })
    election
    (and
      (get is-active election)
      (>= stacks-block-height (get start-block election))
      (<= stacks-block-height (get end-block election))
    )
    false
  )
)

(define-private (increment-candidate-votes (election-id uint) (candidate-id uint))
  (match (map-get? candidates { election-id: election-id, candidate-id: candidate-id })
    candidate
    (map-set candidates
      { election-id: election-id, candidate-id: candidate-id }
      (merge candidate { vote-count: (+ (get vote-count candidate) u1) })
    )
    false
  )
)

;; Public Functions

;; Register a new voter
(define-public (register-voter)
  (let
    (
      (voter tx-sender)
      (current-registration (map-get? voters { voter: voter }))
    )
    (asserts! (is-none current-registration) err-already-registered)
    (map-set voters
      { voter: voter }
      {
        registered: true,
        registration-block: stacks-block-height,
        vote-count: u0
      }
    )
    (var-set total-registered-voters (+ (var-get total-registered-voters) u1))
    (ok true)
  )
)

;; Create a new election (only contract owner)
(define-public (create-election (title (string-ascii 100)) (description (string-ascii 500)) (duration-blocks uint))
  (let
    (
      (election-id (+ (var-get election-counter) u1))
      (start-block (+ stacks-block-height u10)) ;; Election starts 10 blocks from now
      (end-block (+ start-block duration-blocks))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (var-set election-counter election-id)
    (map-set elections
      { election-id: election-id }
      {
        title: title,
        description: description,
        creator: tx-sender,
        start-block: start-block,
        end-block: end-block,
        total-votes: u0,
        is-active: true
      }
    )
    (map-set election-candidates
      { election-id: election-id }
      { candidate-count: u0 }
    )
    (ok election-id)
  )
)

;; Add candidate to election (only contract owner)
(define-public (add-candidate (election-id uint) (name (string-ascii 50)) (description (string-ascii 200)))
  (let
    (
      (election (unwrap! (map-get? elections { election-id: election-id }) err-election-not-found))
      (current-candidates (default-to { candidate-count: u0 } (map-get? election-candidates { election-id: election-id })))
      (candidate-id (+ (get candidate-count current-candidates) u1))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (< stacks-block-height (get start-block election)) err-election-active)
    (map-set candidates
      { election-id: election-id, candidate-id: candidate-id }
      {
        name: name,
        description: description,
        vote-count: u0
      }
    )
    (map-set election-candidates
      { election-id: election-id }
      { candidate-count: candidate-id }
    )
    (ok candidate-id)
  )
)

;; Cast a vote
(define-public (cast-vote (election-id uint) (candidate-id uint))
  (let
    (
      (voter tx-sender)
      (election (unwrap! (map-get? elections { election-id: election-id }) err-election-not-found))
      (candidate (unwrap! (map-get? candidates { election-id: election-id, candidate-id: candidate-id }) err-invalid-candidate))
    )
    (asserts! (is-voter-registered voter) err-not-registered)
    (asserts! (is-election-active election-id) err-election-ended)
    (asserts! (not (has-voter-voted election-id voter)) err-already-voted)
    
    ;; Record the vote
    (map-set votes
      { election-id: election-id, voter: voter }
      {
        candidate-id: candidate-id,
        vote-block: stacks-block-height,
        timestamp: stacks-block-height
      }
    )
    
    ;; Update vote counts
    (increment-candidate-votes election-id candidate-id)
    (map-set elections
      { election-id: election-id }
      (merge election { total-votes: (+ (get total-votes election) u1) })
    )
    
    ;; Update voter statistics
    (match (map-get? voters { voter: voter })
      voter-info
      (map-set voters
        { voter: voter }
        (merge voter-info { vote-count: (+ (get vote-count voter-info) u1) })
      )
      false
    )
    
    (ok true)
  )
)

;; End an election (only contract owner)
(define-public (end-election (election-id uint))
  (let
    (
      (election (unwrap! (map-get? elections { election-id: election-id }) err-election-not-found))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (get is-active election) err-election-ended)
    (map-set elections
      { election-id: election-id }
      (merge election { is-active: false })
    )
    (ok true)
  )
)

;; Read-only Functions

;; Get voter information
(define-read-only (get-voter-info (voter principal))
  (map-get? voters { voter: voter })
)

;; Get election information
(define-read-only (get-election-info (election-id uint))
  (map-get? elections { election-id: election-id })
)

;; Get candidate information
(define-read-only (get-candidate-info (election-id uint) (candidate-id uint))
  (map-get? candidates { election-id: election-id, candidate-id: candidate-id })
)

;; Get vote information
(define-read-only (get-vote-info (election-id uint) (voter principal))
  (map-get? votes { election-id: election-id, voter: voter })
)

;; Get election results
(define-read-only (get-election-results (election-id uint))
  (match (map-get? elections { election-id: election-id })
    election
    (ok {
      election-id: election-id,
      title: (get title election),
      total-votes: (get total-votes election),
      is-active: (get is-active election),
      end-block: (get end-block election)
    })
    err-election-not-found
  )
)

;; Get total registered voters
(define-read-only (get-total-registered-voters)
  (var-get total-registered-voters)
)

;; Get current election counter
(define-read-only (get-election-counter)
  (var-get election-counter)
)

;; Check if voter is registered
(define-read-only (is-registered (voter principal))
  (is-voter-registered voter)
)

;; Check if election is currently active
(define-read-only (is-active (election-id uint))
  (is-election-active election-id)
)

;; Get candidate count for election
(define-read-only (get-candidate-count (election-id uint))
  (default-to { candidate-count: u0 } (map-get? election-candidates { election-id: election-id }))
)

;; title: voting-contract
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

