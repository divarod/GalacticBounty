;; Galactic Bounty Hunter Guild - Intergalactic Mercenary Competition
;; A decentralized bounty hunting system on Stacks blockchain

;; Contract constants
(define-constant GUILD-MASTER tx-sender)
(define-constant CONTRACT-BOND-FEE u1000000) ;; 1 STX in micro-STX
(define-constant MIN-HUNTERS u2)
(define-constant MAX-HUNTERS u100)
(define-constant GUILD-COMMISSION-RATE u5) ;; 5% guild commission

;; Error constants
(define-constant ERR-NOT-GUILD-MASTER (err u100))
(define-constant ERR-ALREADY-ON-CONTRACT (err u101))
(define-constant ERR-MISSION-ROSTER-FULL (err u102))
(define-constant ERR-INSUFFICIENT-BONDS (err u103))
(define-constant ERR-NOT-ENOUGH-HUNTERS (err u104))
(define-constant ERR-CONTRACT-INACTIVE (err u105))
(define-constant ERR-BOND-TRANSFER-FAILED (err u106))

;; Data variables
(define-data-var mission-sequence uint u0)
(define-data-var contract-active bool false)
(define-data-var bounty-vault uint u0)
(define-data-var hunter-registry uint u0)
(define-data-var elite-hunter principal 'SP000000000000000000002Q6VF78)

;; Data maps
(define-map mission-roster uint (list 100 principal))
(define-map hunter-contracts {mission: uint, mercenary: principal} bool)
(define-map mission-archives uint {elite-hunter: principal, bounty-payout: uint, hunters-deployed: uint, completion-time: uint})

;; Read-only functions
(define-read-only (get-mission-details)
  {
    mission-sequence: (var-get mission-sequence),
    contract-active: (var-get contract-active),
    bounty-vault: (var-get bounty-vault),
    hunter-registry: (var-get hunter-registry),
    bond-fee: CONTRACT-BOND-FEE,
    max-hunters: MAX-HUNTERS
  }
)

(define-read-only (get-deployed-hunters)
  (default-to (list) (map-get? mission-roster (var-get mission-sequence)))
)

(define-read-only (is-hunter-contracted (mercenary principal))
  (default-to false (map-get? hunter-contracts {mission: (var-get mission-sequence), mercenary: mercenary}))
)

(define-read-only (get-mission-record (mission uint))
  (map-get? mission-archives mission)
)

(define-read-only (get-contract-cost)
  CONTRACT-BOND-FEE
)

;; Private functions
(define-private (recruit-hunter (mercenary principal))
  (let ((current-roster (default-to (list) (map-get? mission-roster (var-get mission-sequence)))))
    (begin
      (map-set mission-roster (var-get mission-sequence) (unwrap! (as-max-len? (append current-roster mercenary) u100) (err u999)))
      (ok true)
    )
  )
)

(define-private (select-elite-hunter)
  (let (
    (roster (default-to (list) (map-get? mission-roster (var-get mission-sequence))))
    (total-hunters (var-get hunter-registry))
    (mission-timestamp (default-to u0 (get-block-info? time (- block-height u1))))
    (tactical-advantage block-height)
    (success-probability (+ mission-timestamp tactical-advantage (var-get bounty-vault)))
    (top-position (mod success-probability total-hunters))
  )
    (unwrap-panic (element-at roster top-position))
  )
)

;; Public functions
(define-public (launch-bounty-mission)
  (begin
    (asserts! (is-eq tx-sender GUILD-MASTER) ERR-NOT-GUILD-MASTER)
    (asserts! (not (var-get contract-active)) ERR-CONTRACT-INACTIVE)
    (var-set mission-sequence (+ (var-get mission-sequence) u1))
    (var-set contract-active true)
    (var-set bounty-vault u0)
    (var-set hunter-registry u0)
    (map-set mission-roster (var-get mission-sequence) (list))
    (ok true)
  )
)

(define-public (accept-bounty-contract)
  (let (
    (current-mission (var-get mission-sequence))
    (current-hunters (var-get hunter-registry))
  )
    (asserts! (var-get contract-active) ERR-CONTRACT-INACTIVE)
    (asserts! (< current-hunters MAX-HUNTERS) ERR-MISSION-ROSTER-FULL)
    (asserts! (not (is-hunter-contracted tx-sender)) ERR-ALREADY-ON-CONTRACT)
    
    ;; Transfer contract bond from hunter
    (try! (stx-transfer? CONTRACT-BOND-FEE tx-sender (as-contract tx-sender)))
    
    ;; Add hunter to mission
    (try! (recruit-hunter tx-sender))
    (map-set hunter-contracts {mission: current-mission, mercenary: tx-sender} true)
    (var-set hunter-registry (+ current-hunters u1))
    (var-set bounty-vault (+ (var-get bounty-vault) CONTRACT-BOND-FEE))
    
    ;; Check if mission should complete
    (if (is-eq (+ current-hunters u1) MAX-HUNTERS)
      (begin
        (try! (award-elite-hunter))
        (ok true)
      )
      (ok true)
    )
  )
)

(define-public (award-elite-hunter)
  (let (
    (current-hunters (var-get hunter-registry))
    (total-bounty (var-get bounty-vault))
    (guild-commission (/ (* total-bounty GUILD-COMMISSION-RATE) u100))
    (hunter-payout (- total-bounty guild-commission))
    (successful-hunter (select-elite-hunter))
  )
    (asserts! (var-get contract-active) ERR-CONTRACT-INACTIVE)
    (asserts! (>= current-hunters MIN-HUNTERS) ERR-NOT-ENOUGH-HUNTERS)
    
    ;; Proclaim the elite hunter
    (var-set elite-hunter successful-hunter)
    
    ;; Transfer payout to elite hunter
    (try! (as-contract (stx-transfer? hunter-payout tx-sender successful-hunter)))
    
    ;; Transfer guild commission to guild master
    (try! (as-contract (stx-transfer? guild-commission tx-sender GUILD-MASTER)))
    
    ;; Record in mission archives
    (map-set mission-archives (var-get mission-sequence) {
      elite-hunter: successful-hunter,
      bounty-payout: hunter-payout,
      hunters-deployed: current-hunters,
      completion-time: (unwrap-panic (get-block-info? time block-height))
    })
    
    ;; Reset mission state
    (var-set contract-active false)
    (var-set bounty-vault u0)
    (var-set hunter-registry u0)
    
    (ok successful-hunter)
  )
)

(define-public (guildmaster-conclude-mission)
  (begin
    (asserts! (is-eq tx-sender GUILD-MASTER) ERR-NOT-GUILD-MASTER)
    (award-elite-hunter)
  )
)

;; Emergency functions
(define-public (abort-mission)
  (begin
    (asserts! (is-eq tx-sender GUILD-MASTER) ERR-NOT-GUILD-MASTER)
    (var-set contract-active false)
    (ok true)
  )
)

(define-public (emergency-vault-recovery)
  (let ((guild-treasury (stx-get-balance (as-contract tx-sender))))
    (asserts! (is-eq tx-sender GUILD-MASTER) ERR-NOT-GUILD-MASTER)
    (asserts! (not (var-get contract-active)) ERR-CONTRACT-INACTIVE)
    (try! (as-contract (stx-transfer? guild-treasury tx-sender GUILD-MASTER)))
    (ok guild-treasury)
  )
)

;; Initialize contract
(var-set contract-active false)