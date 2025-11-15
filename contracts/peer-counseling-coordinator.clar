;; Peer Counseling Coordinator
;; Manages peer counselor training, certification, matching, and crisis intervention protocols

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-not-certified (err u105))
(define-constant err-not-available (err u106))
(define-constant err-session-active (err u107))

;; Certification levels
(define-constant cert-level-basic u1)
(define-constant cert-level-intermediate u2)
(define-constant cert-level-advanced u3)
(define-constant cert-level-crisis u4)

;; Session status
(define-constant status-pending u1)
(define-constant status-active u2)
(define-constant status-completed u3)
(define-constant status-cancelled u4)

;; Data Variables
(define-data-var counselor-count uint u0)
(define-data-var session-count uint u0)
(define-data-var training-program-count uint u0)
(define-data-var crisis-response-count uint u0)

;; Data Maps
(define-map counselors
  principal
  {
    certification-level: uint,
    certified-at: uint,
    training-hours: uint,
    total-sessions: uint,
    successful-sessions: uint,
    is-available: bool,
    specializations: (list 5 (string-ascii 30)),
    crisis-certified: bool
  }
)

(define-map training-programs
  uint
  {
    name: (string-ascii 50),
    description: (string-ascii 200),
    required-hours: uint,
    certification-level: uint,
    is-active: bool
  }
)

(define-map sessions
  uint
  {
    counselor: principal,
    seeker-hash: (buff 32),
    session-type: (string-ascii 30),
    status: uint,
    started-at: uint,
    completed-at: (optional uint),
    rating: (optional uint),
    is-crisis: bool
  }
)

(define-map session-feedback
  uint
  {
    feedback-hash: (buff 32),
    helpful: bool,
    follow-up-needed: bool
  }
)

(define-map crisis-interventions
  uint
  {
    session-id: uint,
    counselor: principal,
    escalation-level: uint,
    resolved: bool,
    resolution-time: (optional uint)
  }
)

(define-map counselor-availability principal bool)
(define-map training-completions { counselor: principal, program-id: uint } uint)
(define-map waiting-queue uint { seeker-hash: (buff 32), requested-at: uint, crisis: bool })
(define-data-var queue-length uint u0)

;; Private Functions
(define-private (is-counselor (user principal))
  (is-some (map-get? counselors user))
)

(define-private (is-certified (user principal) (level uint))
  (match (map-get? counselors user)
    counselor (>= (get certification-level counselor) level)
    false
  )
)

(define-private (is-crisis-certified (user principal))
  (match (map-get? counselors user)
    counselor (get crisis-certified counselor)
    false
  )
)

;; Public Functions - Training Programs
(define-public (create-training-program 
    (name (string-ascii 50))
    (description (string-ascii 200))
    (required-hours uint)
    (certification-level uint)
  )
  (let
    (
      (new-program-id (+ (var-get training-program-count) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (>= certification-level u1) (<= certification-level u4)) err-invalid-status)
    
    (map-set training-programs new-program-id {
      name: name,
      description: description,
      required-hours: required-hours,
      certification-level: certification-level,
      is-active: true
    })
    
    (var-set training-program-count new-program-id)
    (ok new-program-id)
  )
)

(define-public (complete-training (program-id uint) (hours uint))
  (let
    (
      (program (unwrap! (map-get? training-programs program-id) err-not-found))
    )
    (asserts! (get is-active program) err-invalid-status)
    (asserts! (>= hours (get required-hours program)) (err u108))
    
    (map-set training-completions 
      { counselor: tx-sender, program-id: program-id }
      stacks-block-height
    )
    
    (ok true)
  )
)

;; Public Functions - Counselor Management
(define-public (register-counselor 
    (certification-level uint)
    (training-hours uint)
    (specializations (list 5 (string-ascii 30)))
  )
  (begin
    (asserts! (not (is-counselor tx-sender)) err-already-exists)
    (asserts! (and (>= certification-level u1) (<= certification-level u4)) err-invalid-status)
    
    (map-set counselors tx-sender {
      certification-level: certification-level,
      certified-at: stacks-block-height,
      training-hours: training-hours,
      total-sessions: u0,
      successful-sessions: u0,
      is-available: true,
      specializations: specializations,
      crisis-certified: (is-eq certification-level cert-level-crisis)
    })
    
    (map-set counselor-availability tx-sender true)
    (var-set counselor-count (+ (var-get counselor-count) u1))
    (ok true)
  )
)

(define-public (update-availability (available bool))
  (begin
    (asserts! (is-counselor tx-sender) err-not-found)
    
    (match (map-get? counselors tx-sender)
      counselor
      (begin
        (map-set counselors tx-sender (merge counselor { is-available: available }))
        (map-set counselor-availability tx-sender available)
        (ok true)
      )
      err-not-found
    )
  )
)

(define-public (upgrade-certification (new-level uint))
  (let
    (
      (counselor-data (unwrap! (map-get? counselors tx-sender) err-not-found))
    )
    (asserts! (> new-level (get certification-level counselor-data)) (err u109))
    (asserts! (<= new-level u4) err-invalid-status)
    
    (map-set counselors tx-sender (merge counselor-data {
      certification-level: new-level,
      crisis-certified: (is-eq new-level cert-level-crisis)
    }))
    
    (ok true)
  )
)

;; Public Functions - Session Management
(define-public (request-support (seeker-hash (buff 32)) (session-type (string-ascii 30)) (is-crisis bool))
  (let
    (
      (new-queue-pos (+ (var-get queue-length) u1))
    )
    (map-set waiting-queue new-queue-pos {
      seeker-hash: seeker-hash,
      requested-at: stacks-block-height,
      crisis: is-crisis
    })
    
    (var-set queue-length new-queue-pos)
    (ok new-queue-pos)
  )
)

(define-public (accept-session (queue-position uint))
  (let
    (
      (request (unwrap! (map-get? waiting-queue queue-position) err-not-found))
      (counselor-data (unwrap! (map-get? counselors tx-sender) err-not-certified))
      (new-session-id (+ (var-get session-count) u1))
    )
    (asserts! (get is-available counselor-data) err-not-available)
    (asserts! (or (not (get crisis request)) (is-crisis-certified tx-sender)) err-unauthorized)
    
    ;; Create session
    (map-set sessions new-session-id {
      counselor: tx-sender,
      seeker-hash: (get seeker-hash request),
      session-type: "peer-support",
      status: status-active,
      started-at: stacks-block-height,
      completed-at: none,
      rating: none,
      is-crisis: (get crisis request)
    })
    
    ;; Update counselor availability
    (map-set counselors tx-sender (merge counselor-data { is-available: false }))
    
    ;; Remove from queue
    (map-delete waiting-queue queue-position)
    
    (var-set session-count new-session-id)
    (ok new-session-id)
  )
)

(define-public (complete-session (session-id uint) (successful bool))
  (let
    (
      (session-data (unwrap! (map-get? sessions session-id) err-not-found))
      (counselor-data (unwrap! (map-get? counselors tx-sender) err-not-found))
    )
    (asserts! (is-eq (get counselor session-data) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status session-data) status-active) err-invalid-status)
    
    ;; Update session
    (map-set sessions session-id (merge session-data {
      status: status-completed,
      completed-at: (some stacks-block-height)
    }))
    
    ;; Update counselor stats
    (map-set counselors tx-sender (merge counselor-data {
      total-sessions: (+ (get total-sessions counselor-data) u1),
      successful-sessions: (if successful 
        (+ (get successful-sessions counselor-data) u1)
        (get successful-sessions counselor-data)
      ),
      is-available: true
    }))
    
    (ok true)
  )
)

(define-public (rate-session (session-id uint) (rating uint))
  (let
    (
      (session-data (unwrap! (map-get? sessions session-id) err-not-found))
    )
    (asserts! (is-eq (get status session-data) status-completed) err-invalid-status)
    (asserts! (and (>= rating u1) (<= rating u5)) (err u110))
    
    (map-set sessions session-id (merge session-data {
      rating: (some rating)
    }))
    
    (ok true)
  )
)

(define-public (submit-feedback (session-id uint) (feedback-hash (buff 32)) (helpful bool) (follow-up bool))
  (let
    (
      (session-data (unwrap! (map-get? sessions session-id) err-not-found))
    )
    (asserts! (is-eq (get status session-data) status-completed) err-invalid-status)
    
    (map-set session-feedback session-id {
      feedback-hash: feedback-hash,
      helpful: helpful,
      follow-up-needed: follow-up
    })
    
    (ok true)
  )
)

;; Public Functions - Crisis Intervention
(define-public (initiate-crisis-intervention (session-id uint) (escalation-level uint))
  (let
    (
      (session-data (unwrap! (map-get? sessions session-id) err-not-found))
      (new-crisis-id (+ (var-get crisis-response-count) u1))
    )
    (asserts! (is-eq (get counselor session-data) tx-sender) err-unauthorized)
    (asserts! (is-crisis-certified tx-sender) err-unauthorized)
    (asserts! (get is-crisis session-data) err-invalid-status)
    (asserts! (and (>= escalation-level u1) (<= escalation-level u3)) err-invalid-status)
    
    (map-set crisis-interventions new-crisis-id {
      session-id: session-id,
      counselor: tx-sender,
      escalation-level: escalation-level,
      resolved: false,
      resolution-time: none
    })
    
    (var-set crisis-response-count new-crisis-id)
    (ok new-crisis-id)
  )
)

(define-public (resolve-crisis (crisis-id uint))
  (let
    (
      (crisis-data (unwrap! (map-get? crisis-interventions crisis-id) err-not-found))
    )
    (asserts! (is-eq (get counselor crisis-data) tx-sender) err-unauthorized)
    (asserts! (not (get resolved crisis-data)) err-invalid-status)
    
    (map-set crisis-interventions crisis-id (merge crisis-data {
      resolved: true,
      resolution-time: (some stacks-block-height)
    }))
    
    (ok true)
  )
)

;; Read-Only Functions
(define-read-only (get-counselor (counselor principal))
  (map-get? counselors counselor)
)

(define-read-only (get-session (session-id uint))
  (map-get? sessions session-id)
)

(define-read-only (get-training-program (program-id uint))
  (map-get? training-programs program-id)
)

(define-read-only (get-crisis-intervention (crisis-id uint))
  (map-get? crisis-interventions crisis-id)
)

(define-read-only (get-session-feedback (session-id uint))
  (map-get? session-feedback session-id)
)

(define-read-only (is-counselor-available (counselor principal))
  (default-to false (map-get? counselor-availability counselor))
)

(define-read-only (get-training-completion (counselor principal) (program-id uint))
  (map-get? training-completions { counselor: counselor, program-id: program-id })
)

(define-read-only (get-queue-request (position uint))
  (map-get? waiting-queue position)
)

(define-read-only (get-total-counselors)
  (var-get counselor-count)
)

(define-read-only (get-total-sessions)
  (var-get session-count)
)

(define-read-only (get-queue-length)
  (var-get queue-length)
)

(define-read-only (get-contract-owner)
  contract-owner
)

;; title: peer-counseling-coordinator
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

