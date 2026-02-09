;; title: NewsAI Authentication Contract
;; version: 1.0.0
;; summary: AI + Blockchain Journalism Authentication System
;; description: Smart contract for authenticating AI-generated news reports and managing journalist credentials

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-score (err u104))
(define-constant err-insufficient-reputation (err u105))
(define-constant err-invalid-status (err u106))

;; Data Variables
(define-data-var report-counter uint u0)
(define-data-var journalist-counter uint u0)
(define-data-var validator-counter uint u0)
(define-data-var minimum-validator-reputation uint u100)

;; Data Maps
;; Report structure with comprehensive metadata
(define-map reports uint {
  title: (string-utf8 256),
  content-hash: (buff 32),
  journalist-id: uint,
  ai-model: (string-utf8 64),
  generation-params: (string-utf8 512),
  category: (string-utf8 64),
  timestamp: uint,
  block-height: uint,
  status: (string-ascii 32),
  total-score: uint,
  score-count: uint,
  average-score: uint,
  verified: bool
})

;; Journalist profiles with reputation tracking
(define-map journalists uint {
  name: (string-utf8 128),
  role: (string-utf8 64),
  email: (string-utf8 128),
  reputation-score: uint,
  reports-published: uint,
  total-score-received: uint,
  verified: bool,
  registration-block: uint
})

;; Principal to journalist ID mapping
(define-map journalist-principals principal uint)

;; Validators who can score reports
(define-map validators uint {
  principal: principal,
  reputation: uint,
  reports-scored: uint,
  registration-block: uint,
  active: bool
})

;; Principal to validator ID mapping
(define-map validator-principals principal uint)

;; Track individual scores given by validators
(define-map report-scores { report-id: uint, validator-id: uint } {
  score: uint,
  feedback: (string-utf8 256),
  timestamp: uint
})

;; AI Model registry for approved models
(define-map ai-models (string-utf8 64) {
  approved: bool,
  description: (string-utf8 256),
  version: (string-utf8 32),
  approval-block: uint
})

;; Report authentications log
(define-map authentications { report-id: uint, verifier: principal } {
  verified: bool,
  timestamp: uint,
  block-height: uint
})

;; Public Functions

;; Register a new journalist
(define-public (register-journalist (name (string-utf8 128)) (role (string-utf8 64)) (email (string-utf8 128)))
  (let ((journalist-id (+ (var-get journalist-counter) u1)))
    (asserts! (is-none (map-get? journalist-principals tx-sender)) err-already-exists)
    (map-set journalists journalist-id {
      name: name,
      role: role,
      email: email,
      reputation-score: u50,
      reports-published: u0,
      total-score-received: u0,
      verified: false,
      registration-block: stacks-block-height
    })
    (map-set journalist-principals tx-sender journalist-id)
    (var-set journalist-counter journalist-id)
    (ok journalist-id)
  )
)

;; Register a new validator
(define-public (register-validator)
  (let ((validator-id (+ (var-get validator-counter) u1)))
    (asserts! (is-none (map-get? validator-principals tx-sender)) err-already-exists)
    (map-set validators validator-id {
      principal: tx-sender,
      reputation: u100,
      reports-scored: u0,
      registration-block: stacks-block-height,
      active: true
    })
    (map-set validator-principals tx-sender validator-id)
    (var-set validator-counter validator-id)
    (ok validator-id)
  )
)

;; Register a new AI-generated report
(define-public (register-report 
    (title (string-utf8 256)) 
    (content-hash (buff 32)) 
    (ai-model (string-utf8 64)) 
    (generation-params (string-utf8 512)) 
    (category (string-utf8 64)))
  (let (
    (report-id (+ (var-get report-counter) u1))
    (journalist-id-opt (map-get? journalist-principals tx-sender))
  )
    (asserts! (is-some journalist-id-opt) err-unauthorized)
    (let ((journalist-id (unwrap! journalist-id-opt err-unauthorized)))
      (map-set reports report-id {
        title: title,
        content-hash: content-hash,
        journalist-id: journalist-id,
        ai-model: ai-model,
        generation-params: generation-params,
        category: category,
        timestamp: (unwrap-panic (get-stacks-block-info? time stacks-block-height)),
        block-height: stacks-block-height,
        status: "draft",
        total-score: u0,
        score-count: u0,
        average-score: u0,
        verified: false
      })
      (var-set report-counter report-id)
      ;; Update journalist stats
      (update-journalist-stats journalist-id)
      (ok report-id)
    )
  )
)

;; Score a report (validators only)
(define-public (score-report (report-id uint) (score uint) (feedback (string-utf8 256)))
  (let (
    (validator-id-opt (map-get? validator-principals tx-sender))
    (report-opt (map-get? reports report-id))
  )
    (asserts! (is-some validator-id-opt) err-unauthorized)
    (asserts! (is-some report-opt) err-not-found)
    (asserts! (and (>= score u1) (<= score u100)) err-invalid-score)
    
    (let (
      (validator-id (unwrap! validator-id-opt err-unauthorized))
      (validator (unwrap! (map-get? validators validator-id) err-not-found))
      (report (unwrap! report-opt err-not-found))
    )
      (asserts! (>= (get reputation validator) (var-get minimum-validator-reputation)) err-insufficient-reputation)
      (asserts! (get active validator) err-unauthorized)
      
      ;; Check if validator already scored this report
      (asserts! (is-none (map-get? report-scores { report-id: report-id, validator-id: validator-id })) err-already-exists)
      
      ;; Record the score
      (map-set report-scores { report-id: report-id, validator-id: validator-id } {
        score: score,
        feedback: feedback,
        timestamp: (unwrap-panic (get-stacks-block-info? time stacks-block-height))
      })
      
      ;; Update report scoring statistics
      (update-report-scores report-id score)
      
      ;; Update validator stats
      (update-validator-stats validator-id)
      
      (ok true)
    )
  )
)

;; Authenticate a report
(define-public (authenticate-report (report-id uint))
  (let ((report-opt (map-get? reports report-id)))
    (asserts! (is-some report-opt) err-not-found)
    (map-set authentications { report-id: report-id, verifier: tx-sender } {
      verified: true,
      timestamp: (unwrap-panic (get-stacks-block-info? time stacks-block-height)),
      block-height: stacks-block-height
    })
    (ok true)
  )
)

;; Update report status
(define-public (update-report-status (report-id uint) (new-status (string-ascii 32)))
  (let (
    (report-opt (map-get? reports report-id))
    (journalist-id-opt (map-get? journalist-principals tx-sender))
  )
    (asserts! (is-some report-opt) err-not-found)
    (asserts! (is-some journalist-id-opt) err-unauthorized)
    
    (let (
      (report (unwrap! report-opt err-not-found))
      (journalist-id (unwrap! journalist-id-opt err-unauthorized))
    )
      (asserts! (is-eq (get journalist-id report) journalist-id) err-unauthorized)
      (asserts! (or (is-eq new-status "draft") 
                   (is-eq new-status "published") 
                   (is-eq new-status "retracted")) err-invalid-status)
      
      (map-set reports report-id (merge report { status: new-status }))
      (ok true)
    )
  )
)

;; Verify journalist (admin only)
(define-public (verify-journalist (journalist-id uint))
  (let ((journalist-opt (map-get? journalists journalist-id)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some journalist-opt) err-not-found)
    
    (let ((journalist (unwrap! journalist-opt err-not-found)))
      (map-set journalists journalist-id (merge journalist { verified: true }))
      (ok true)
    )
  )
)

;; Approve AI model (admin only)
(define-public (approve-ai-model (model-name (string-utf8 64)) (description (string-utf8 256)) (version (string-utf8 32)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set ai-models model-name {
      approved: true,
      description: description,
      version: version,
      approval-block: stacks-block-height
    })
    (ok true)
  )
)

;; Read-only Functions

;; Get report details
(define-read-only (get-report (report-id uint))
  (map-get? reports report-id)
)

;; Get journalist details
(define-read-only (get-journalist (journalist-id uint))
  (map-get? journalists journalist-id)
)

;; Get journalist by principal
(define-read-only (get-journalist-by-principal (principal-addr principal))
  (match (map-get? journalist-principals principal-addr)
    journalist-id (map-get? journalists journalist-id)
    none
  )
)

;; Get validator details
(define-read-only (get-validator (validator-id uint))
  (map-get? validators validator-id)
)

;; Get report score by validator
(define-read-only (get-report-score (report-id uint) (validator-id uint))
  (map-get? report-scores { report-id: report-id, validator-id: validator-id })
)

;; Get AI model info
(define-read-only (get-ai-model (model-name (string-utf8 64)))
  (map-get? ai-models model-name)
)

;; Get authentication record
(define-read-only (get-authentication (report-id uint) (verifier principal))
  (map-get? authentications { report-id: report-id, verifier: verifier })
)

;; Get current counters
(define-read-only (get-stats)
  {
    total-reports: (var-get report-counter),
    total-journalists: (var-get journalist-counter),
    total-validators: (var-get validator-counter),
    min-validator-reputation: (var-get minimum-validator-reputation)
  }
)

;; Private Functions

;; Update journalist statistics after report registration
(define-private (update-journalist-stats (journalist-id uint))
  (match (map-get? journalists journalist-id)
    journalist (map-set journalists journalist-id 
      (merge journalist { reports-published: (+ (get reports-published journalist) u1) }))
    false
  )
)

;; Update report scores after new scoring
(define-private (update-report-scores (report-id uint) (new-score uint))
  (match (map-get? reports report-id)
    report (let (
      (new-total (+ (get total-score report) new-score))
      (new-count (+ (get score-count report) u1))
      (new-average (/ new-total new-count))
    )
      (map-set reports report-id (merge report {
        total-score: new-total,
        score-count: new-count,
        average-score: new-average
      }))
    )
    false
  )
)

;; Update validator statistics after scoring
(define-private (update-validator-stats (validator-id uint))
  (match (map-get? validators validator-id)
    validator (map-set validators validator-id 
      (merge validator { reports-scored: (+ (get reports-scored validator) u1) }))
    false
  )
)
