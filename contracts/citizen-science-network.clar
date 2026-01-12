;; Tokenized Citizen Science Network
;; A platform for volunteers to collect environmental and weather data for token rewards

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-registered (err u101))
(define-constant err-already-registered (err u102))
(define-constant err-invalid-data (err u103))
(define-constant err-submission-not-found (err u104))
(define-constant err-already-validated (err u105))
(define-constant err-insufficient-balance (err u106))
(define-constant err-rate-limit (err u107))
(define-constant err-invalid-location (err u108))
(define-constant err-reputation-too-low (err u109))
(define-constant err-daily-limit-reached (err u110))

;; Token configuration
(define-fungible-token science-token)
(define-constant token-name "Citizen Science Token")
(define-constant token-symbol "CST")
(define-constant token-decimals u6)

;; System parameters
(define-data-var base-reward uint u1000000) ;; 1 token (with 6 decimals)
(define-data-var min-submission-interval uint u3600) ;; 1 hour in seconds
(define-data-var max-daily-submissions uint u10)
(define-data-var reputation-multiplier uint u100) ;; 1% bonus per reputation point
(define-data-var total-submissions uint u0)
(define-data-var total-contributors uint u0)

;; Data structures
(define-map contributors
  principal
  {
    registered-at: uint,
    total-submissions: uint,
    validated-submissions: uint,
    reputation-score: uint,
    total-earned: uint,
    last-submission-time: uint,
    daily-submission-count: uint,
    last-daily-reset: uint,
    consecutive-days: uint,
    is-active: bool
  }
)

(define-map data-submissions
  uint
  {
    contributor: principal,
    submission-type: (string-ascii 50),
    data-value: int,
    latitude: int,
    longitude: int,
    timestamp: uint,
    is-validated: bool,
    validator: (optional principal),
    reward-amount: uint,
    metadata: (string-utf8 256)
  }
)

(define-map submission-flags
  uint
  {
    flagged-by: principal,
    reason: (string-utf8 256),
    flagged-at: uint,
    resolved: bool
  }
)

(define-map contributor-badges
  { contributor: principal, badge-id: uint }
  {
    earned-at: uint,
    badge-name: (string-ascii 50)
  }
)

;; Badge definitions
(define-map badge-definitions
  uint
  {
    name: (string-ascii 50),
    description: (string-utf8 256),
    requirement: uint
  }
)

;; Read-only functions
(define-read-only (get-contributor-info (contributor principal))
  (map-get? contributors contributor)
)

(define-read-only (get-submission (submission-id uint))
  (map-get? data-submissions submission-id)
)

(define-read-only (get-submission-flag (submission-id uint))
  (map-get? submission-flags submission-id)
)

(define-read-only (get-token-balance (account principal))
  (ok (ft-get-balance science-token account))
)

(define-read-only (get-total-submissions)
  (ok (var-get total-submissions))
)

(define-read-only (get-total-contributors)
  (ok (var-get total-contributors))
)

(define-read-only (get-base-reward)
  (ok (var-get base-reward))
)

(define-read-only (get-badge (contributor principal) (badge-id uint))
  (map-get? contributor-badges { contributor: contributor, badge-id: badge-id })
)

(define-read-only (get-badge-definition (badge-id uint))
  (map-get? badge-definitions badge-id)
)

(define-read-only (calculate-reward (contributor principal))
  (let
    (
      (contributor-data (unwrap! (map-get? contributors contributor) (err err-not-registered)))
      (reputation (get reputation-score contributor-data))
      (base (var-get base-reward))
      (multiplier (var-get reputation-multiplier))
      (streak-bonus (get consecutive-days contributor-data))
    )
    (ok (+ base 
           (* base (/ (* reputation multiplier) u10000))
           (* base (/ streak-bonus u100))))
  )
)

;; Private functions
(define-private (is-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (reset-daily-count-if-needed (contributor principal) (current-time uint))
  (let
    (
      (contributor-data (unwrap! (map-get? contributors contributor) false))
      (last-reset (get last-daily-reset contributor-data))
    )
    (if (>= (- current-time last-reset) u86400) ;; 24 hours
      (begin
        (map-set contributors contributor
          (merge contributor-data {
            daily-submission-count: u0,
            last-daily-reset: current-time
          })
        )
        true
      )
      true
    )
  )
)

(define-private (check-and-update-streak (contributor principal) (current-time uint))
  (let
    (
      (contributor-data (unwrap! (map-get? contributors contributor) false))
      (last-submission (get last-submission-time contributor-data))
      (time-diff (- current-time last-submission))
      (current-streak (get consecutive-days contributor-data))
    )
    (if (and (> time-diff u0) (<= time-diff u172800)) ;; Within 48 hours
      (map-set contributors contributor
        (merge contributor-data { consecutive-days: (+ current-streak u1) })
      )
      (if (> time-diff u172800) ;; More than 48 hours, reset streak
        (map-set contributors contributor
          (merge contributor-data { consecutive-days: u1 })
        )
        true
      )
    )
  )
)

(define-private (check-and-award-badges (contributor principal) (current-block uint))
  (let
    (
      (contributor-data (unwrap! (map-get? contributors contributor) false))
      (total-subs (get total-submissions contributor-data))
    )
    (begin
      ;; Badge 1: First submission
      (if (is-eq total-subs u1)
        (map-set contributor-badges
          { contributor: contributor, badge-id: u1 }
          { earned-at: current-block, badge-name: "First Steps" }
        )
        true
      )
      ;; Badge 2: 10 submissions
      (if (is-eq total-subs u10)
        (map-set contributor-badges
          { contributor: contributor, badge-id: u2 }
          { earned-at: current-block, badge-name: "Data Collector" }
        )
        true
      )
      ;; Badge 3: 50 submissions
      (if (is-eq total-subs u50)
        (map-set contributor-badges
          { contributor: contributor, badge-id: u3 }
          { earned-at: current-block, badge-name: "Science Enthusiast" }
        )
        true
      )
      ;; Badge 4: 100 submissions
      (if (is-eq total-subs u100)
        (map-set contributor-badges
          { contributor: contributor, badge-id: u4 }
          { earned-at: current-block, badge-name: "Research Pioneer" }
        )
        true
      )
      true
    )
  )
)

;; Public functions
(define-public (register-contributor)
  (let
    (
      (existing (map-get? contributors tx-sender))
      (current-block stacks-block-height)
    )
    (if (is-some existing)
      err-already-registered
      (begin
        (map-set contributors tx-sender {
          registered-at: current-block,
          total-submissions: u0,
          validated-submissions: u0,
          reputation-score: u0,
          total-earned: u0,
          last-submission-time: u0,
          daily-submission-count: u0,
          last-daily-reset: current-block,
          consecutive-days: u0,
          is-active: true
        })
        (var-set total-contributors (+ (var-get total-contributors) u1))
        (ok true)
      )
    )
  )
)

(define-public (submit-data 
  (submission-type (string-ascii 50))
  (data-value int)
  (latitude int)
  (longitude int)
  (metadata (string-utf8 256))
)
  (let
    (
      (contributor-data (unwrap! (map-get? contributors tx-sender) err-not-registered))
      (current-time stacks-block-height)
      (last-submission (get last-submission-time contributor-data))
      (time-since-last (- current-time last-submission))
      (daily-count (get daily-submission-count contributor-data))
      (submission-id (+ (var-get total-submissions) u1))
    )
    ;; Validation checks
    (asserts! (get is-active contributor-data) err-not-registered)
    (asserts! (or (is-eq last-submission u0) 
                  (>= time-since-last (var-get min-submission-interval))) 
              err-rate-limit)
    (asserts! (< daily-count (var-get max-daily-submissions)) err-daily-limit-reached)
    (asserts! (and (>= latitude (- 90000000)) (<= latitude 90000000)) err-invalid-location)
    (asserts! (and (>= longitude (- 180000000)) (<= longitude 180000000)) err-invalid-location)
    
    ;; Reset daily count if needed
    (unwrap! (ok (reset-daily-count-if-needed tx-sender current-time)) err-invalid-data)
    
    ;; Update streak
    (unwrap! (ok (check-and-update-streak tx-sender current-time)) err-invalid-data)
    
    ;; Calculate reward
    (let
      (
        (reward (unwrap! (calculate-reward tx-sender) err-invalid-data))
      )
      ;; Store submission
      (map-set data-submissions submission-id {
        contributor: tx-sender,
        submission-type: submission-type,
        data-value: data-value,
        latitude: latitude,
        longitude: longitude,
        timestamp: current-time,
        is-validated: false,
        validator: none,
        reward-amount: reward,
        metadata: metadata
      })
      
      ;; Update contributor data
      (map-set contributors tx-sender
        (merge contributor-data {
          total-submissions: (+ (get total-submissions contributor-data) u1),
          last-submission-time: current-time,
          daily-submission-count: (+ (get daily-submission-count contributor-data) u1)
        })
      )
      
      ;; Update global counter
      (var-set total-submissions submission-id)
      
      ;; Check and award badges
      (unwrap! (ok (check-and-award-badges tx-sender current-time)) err-invalid-data)
      
      (ok submission-id)
    )
  )
)

(define-public (validate-submission (submission-id uint))
  (let
    (
      (submission (unwrap! (map-get? data-submissions submission-id) err-submission-not-found))
      (contributor (get contributor submission))
      (contributor-data (unwrap! (map-get? contributors contributor) err-not-registered))
      (reward (get reward-amount submission))
    )
    (asserts! (is-owner) err-owner-only)
    (asserts! (not (get is-validated submission)) err-already-validated)
    
    ;; Mint tokens to contributor
    (try! (ft-mint? science-token reward contributor))
    
    ;; Update submission
    (map-set data-submissions submission-id
      (merge submission {
        is-validated: true,
        validator: (some tx-sender)
      })
    )
    
    ;; Update contributor stats
    (map-set contributors contributor
      (merge contributor-data {
        validated-submissions: (+ (get validated-submissions contributor-data) u1),
        total-earned: (+ (get total-earned contributor-data) reward),
        reputation-score: (+ (get reputation-score contributor-data) u1)
      })
    )
    
    (ok true)
  )
)

(define-public (flag-submission (submission-id uint) (reason (string-utf8 256)))
  (let
    (
      (submission (unwrap! (map-get? data-submissions submission-id) err-submission-not-found))
      (contributor-data (unwrap! (map-get? contributors tx-sender) err-not-registered))
      (current-block stacks-block-height)
    )
    (asserts! (>= (get reputation-score contributor-data) u10) err-reputation-too-low)
    
    (map-set submission-flags submission-id {
      flagged-by: tx-sender,
      reason: reason,
      flagged-at: current-block,
      resolved: false
    })
    
    (ok true)
  )
)

(define-public (resolve-flag (submission-id uint) (is-valid bool))
  (let
    (
      (flag (unwrap! (map-get? submission-flags submission-id) err-submission-not-found))
      (submission (unwrap! (map-get? data-submissions submission-id) err-submission-not-found))
      (contributor (get contributor submission))
      (contributor-data (unwrap! (map-get? contributors contributor) err-not-registered))
    )
    (asserts! (is-owner) err-owner-only)
    (asserts! (not (get resolved flag)) err-already-validated)
    
    ;; Mark flag as resolved
    (map-set submission-flags submission-id
      (merge flag { resolved: true })
    )
    
    ;; If submission is invalid, reduce reputation
    (if (not is-valid)
      (map-set contributors contributor
        (merge contributor-data {
          reputation-score: (if (> (get reputation-score contributor-data) u5)
                              (- (get reputation-score contributor-data) u5)
                              u0)
        })
      )
      true
    )
    
    (ok true)
  )
)

(define-public (transfer-tokens (amount uint) (recipient principal))
  (let
    (
      (sender-balance (ft-get-balance science-token tx-sender))
    )
    (asserts! (>= sender-balance amount) err-insufficient-balance)
    (try! (ft-transfer? science-token amount tx-sender recipient))
    (ok true)
  )
)

(define-public (deactivate-contributor (contributor principal))
  (let
    (
      (contributor-data (unwrap! (map-get? contributors contributor) err-not-registered))
    )
    (asserts! (is-owner) err-owner-only)
    
    (map-set contributors contributor
      (merge contributor-data { is-active: false })
    )
    
    (ok true)
  )
)

(define-public (reactivate-contributor (contributor principal))
  (let
    (
      (contributor-data (unwrap! (map-get? contributors contributor) err-not-registered))
    )
    (asserts! (is-owner) err-owner-only)
    
    (map-set contributors contributor
      (merge contributor-data { is-active: true })
    )
    
    (ok true)
  )
)

;; Admin functions
(define-public (set-base-reward (new-reward uint))
  (begin
    (asserts! (is-owner) err-owner-only)
    (var-set base-reward new-reward)
    (ok true)
  )
)

(define-public (set-min-submission-interval (new-interval uint))
  (begin
    (asserts! (is-owner) err-owner-only)
    (var-set min-submission-interval new-interval)
    (ok true)
  )
)

(define-public (set-max-daily-submissions (new-max uint))
  (begin
    (asserts! (is-owner) err-owner-only)
    (var-set max-daily-submissions new-max)
    (ok true)
  )
)

(define-public (set-reputation-multiplier (new-multiplier uint))
  (begin
    (asserts! (is-owner) err-owner-only)
    (var-set reputation-multiplier new-multiplier)
    (ok true)
  )
)

(define-public (initialize-badges)
  (begin
    (asserts! (is-owner) err-owner-only)
    
    (map-set badge-definitions u1 {
      name: "First Steps",
      description: u"Made your first data submission",
      requirement: u1
    })
    
    (map-set badge-definitions u2 {
      name: "Data Collector",
      description: u"Submitted 10 environmental observations",
      requirement: u10
    })
    
    (map-set badge-definitions u3 {
      name: "Science Enthusiast",
      description: u"Reached 50 validated submissions",
      requirement: u50
    })
    
    (map-set badge-definitions u4 {
      name: "Research Pioneer",
      description: u"Contributed 100 data points to science",
      requirement: u100
    })
    
    (ok true)
  )
)

;; Initialize the contract
(begin
  (try! (initialize-badges))
)

;; title: citizen-science-network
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

