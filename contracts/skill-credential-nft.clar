;; Skill Verification NFT Contract
;; A decentralized system for issuing and verifying professional credentials as NFTs

;; Define NFT token
(define-non-fungible-token skill-certificate uint)

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-not-token-owner (err u102))
(define-constant err-token-not-found (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-invalid-parameter (err u105))
(define-constant err-certificate-revoked (err u106))
(define-constant err-certificate-expired (err u107))
(define-constant err-transfer-not-allowed (err u108))
(define-constant err-authority-not-found (err u109))
(define-constant err-invalid-skill-level (err u110))

;; Skill proficiency levels
(define-constant skill-level-beginner u1)
(define-constant skill-level-intermediate u2)
(define-constant skill-level-advanced u3)
(define-constant skill-level-expert u4)
(define-constant skill-level-master u5)

;; Data Variables
(define-data-var token-id-counter uint u0)
(define-data-var total-certificates-issued uint u0)
(define-data-var total-certificates-revoked uint u0)
(define-data-var allow-transfers bool true)
(define-data-var min-validity-period uint u2592000) ;; ~30 days in blocks

;; Data Maps

;; Store verification authority information
(define-map verification-authorities 
  principal 
  {
    active: bool,
    organization-name: (string-ascii 100),
    total-issued: uint,
    added-at: uint
  }
)

;; Store certificate metadata
(define-map certificate-data
  uint
  {
    skill-name: (string-ascii 100),
    skill-category: (string-ascii 50),
    proficiency-level: uint,
    issued-by: principal,
    issued-at: uint,
    expires-at: uint,
    verification-date: uint,
    description: (string-ascii 256),
    revoked: bool,
    revoked-at: (optional uint),
    revoked-reason: (optional (string-ascii 200))
  }
)

;; Track certificates by holder
(define-map holder-certificate-count
  principal
  uint
)

;; Track certificates by skill category
(define-map category-certificate-count
  (string-ascii 50)
  uint
)

;; Track renewal history
(define-map renewal-history
  uint
  {
    renewal-count: uint,
    last-renewed-at: uint,
    last-renewed-by: principal
  }
)

;; Map certificate endorsements
(define-map certificate-endorsements
  uint
  {
    endorsement-count: uint,
    last-endorsed-at: uint
  }
)

;; Track endorsers for each certificate
(define-map certificate-endorser
  {token-id: uint, endorser: principal}
  bool
)

;; Administrative Functions

;; Add a new verification authority
(define-public (add-verification-authority (authority principal) (org-name (string-ascii 100)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? verification-authorities authority)) err-already-exists)
    (ok (map-set verification-authorities authority {
      active: true,
      organization-name: org-name,
      total-issued: u0,
      added-at: stacks-block-height
    }))
  )
)

;; Remove a verification authority
(define-public (remove-verification-authority (authority principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (let ((authority-info (unwrap! (map-get? verification-authorities authority) err-authority-not-found)))
      (ok (map-set verification-authorities authority 
        (merge authority-info {active: false})
      ))
    )
  )
)

;; Update authority status
(define-public (update-authority-status (authority principal) (active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (let ((authority-info (unwrap! (map-get? verification-authorities authority) err-authority-not-found)))
      (ok (map-set verification-authorities authority 
        (merge authority-info {active: active})
      ))
    )
  )
)

;; Toggle transfer permissions
(define-public (set-transfer-permission (allowed bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set allow-transfers allowed))
  )
)

;; Update minimum validity period
(define-public (set-min-validity-period (blocks uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> blocks u0) err-invalid-parameter)
    (ok (var-set min-validity-period blocks))
  )
)

;; Core Certificate Functions

;; Issue a new skill certificate
(define-public (mint-certificate 
  (recipient principal)
  (skill-name (string-ascii 100))
  (skill-category (string-ascii 50))
  (proficiency-level uint)
  (validity-blocks uint)
  (description (string-ascii 256))
  )
  (let
    (
      (token-id (+ (var-get token-id-counter) u1))
      (authority-info (unwrap! (map-get? verification-authorities tx-sender) err-not-authorized))
      (expires-at (+ stacks-block-height validity-blocks))
    )
    (asserts! (get active authority-info) err-not-authorized)
    (asserts! (and (>= proficiency-level skill-level-beginner) (<= proficiency-level skill-level-master)) err-invalid-skill-level)
    (asserts! (>= validity-blocks (var-get min-validity-period)) err-invalid-parameter)
    (asserts! (> (len skill-name) u0) err-invalid-parameter)
    (asserts! (> (len skill-category) u0) err-invalid-parameter)
    
    (try! (nft-mint? skill-certificate token-id recipient))
    
    (map-set certificate-data token-id {
      skill-name: skill-name,
      skill-category: skill-category,
      proficiency-level: proficiency-level,
      issued-by: tx-sender,
      issued-at: stacks-block-height,
      expires-at: expires-at,
      verification-date: stacks-block-height,
      description: description,
      revoked: false,
      revoked-at: none,
      revoked-reason: none
    })
    
    (map-set renewal-history token-id {
      renewal-count: u0,
      last-renewed-at: stacks-block-height,
      last-renewed-by: tx-sender
    })
    
    (map-set certificate-endorsements token-id {
      endorsement-count: u0,
      last-endorsed-at: u0
    })
    
    ;; Update counters
    (var-set token-id-counter token-id)
    (var-set total-certificates-issued (+ (var-get total-certificates-issued) u1))
    
    ;; Update authority stats
    (map-set verification-authorities tx-sender 
      (merge authority-info {total-issued: (+ (get total-issued authority-info) u1)})
    )
    
    ;; Update holder count
    (map-set holder-certificate-count recipient 
      (+ (default-to u0 (map-get? holder-certificate-count recipient)) u1)
    )
    
    ;; Update category count
    (map-set category-certificate-count skill-category
      (+ (default-to u0 (map-get? category-certificate-count skill-category)) u1)
    )
    
    (ok token-id)
  )
)

;; Transfer certificate
(define-public (transfer-certificate (token-id uint) (sender principal) (recipient principal))
  (begin
    (asserts! (var-get allow-transfers) err-transfer-not-allowed)
    (asserts! (is-eq tx-sender sender) err-not-token-owner)
    (let
      (
        (cert-data (unwrap! (map-get? certificate-data token-id) err-token-not-found))
      )
      (asserts! (not (get revoked cert-data)) err-certificate-revoked)
      (asserts! (>= (get expires-at cert-data) stacks-block-height) err-certificate-expired)
      
      (try! (nft-transfer? skill-certificate token-id sender recipient))
      
      ;; Update holder counts
      (map-set holder-certificate-count sender 
        (- (default-to u0 (map-get? holder-certificate-count sender)) u1)
      )
      (map-set holder-certificate-count recipient 
        (+ (default-to u0 (map-get? holder-certificate-count recipient)) u1)
      )
      
      (ok true)
    )
  )
)

;; Revoke a certificate
(define-public (revoke-certificate (token-id uint) (reason (string-ascii 200)))
  (let
    (
      (cert-data (unwrap! (map-get? certificate-data token-id) err-token-not-found))
      (authority-info (unwrap! (map-get? verification-authorities tx-sender) err-not-authorized))
    )
    (asserts! (or (is-eq tx-sender contract-owner) 
                  (and (get active authority-info) (is-eq tx-sender (get issued-by cert-data)))) 
              err-not-authorized)
    (asserts! (not (get revoked cert-data)) err-certificate-revoked)
    
    (map-set certificate-data token-id
      (merge cert-data {
        revoked: true,
        revoked-at: (some stacks-block-height),
        revoked-reason: (some reason)
      })
    )
    
    (var-set total-certificates-revoked (+ (var-get total-certificates-revoked) u1))
    
    (ok true)
  )
)

;; Renew a certificate
(define-public (renew-certificate (token-id uint) (additional-validity uint))
  (let
    (
      (cert-data (unwrap! (map-get? certificate-data token-id) err-token-not-found))
      (authority-info (unwrap! (map-get? verification-authorities tx-sender) err-not-authorized))
      (renewal-data (unwrap! (map-get? renewal-history token-id) err-token-not-found))
    )
    (asserts! (get active authority-info) err-not-authorized)
    (asserts! (is-eq tx-sender (get issued-by cert-data)) err-not-authorized)
    (asserts! (not (get revoked cert-data)) err-certificate-revoked)
    (asserts! (>= additional-validity (var-get min-validity-period)) err-invalid-parameter)
    
    (map-set certificate-data token-id
      (merge cert-data {
        expires-at: (+ (get expires-at cert-data) additional-validity),
        verification-date: stacks-block-height
      })
    )
    
    (map-set renewal-history token-id {
      renewal-count: (+ (get renewal-count renewal-data) u1),
      last-renewed-at: stacks-block-height,
      last-renewed-by: tx-sender
    })
    
    (ok true)
  )
)

;; Endorse a certificate
(define-public (endorse-certificate (token-id uint))
  (let
    (
      (cert-data (unwrap! (map-get? certificate-data token-id) err-token-not-found))
      (authority-info (unwrap! (map-get? verification-authorities tx-sender) err-not-authorized))
      (endorsement-data (unwrap! (map-get? certificate-endorsements token-id) err-token-not-found))
      (already-endorsed (default-to false (map-get? certificate-endorser {token-id: token-id, endorser: tx-sender})))
    )
    (asserts! (get active authority-info) err-not-authorized)
    (asserts! (not (get revoked cert-data)) err-certificate-revoked)
    (asserts! (>= (get expires-at cert-data) stacks-block-height) err-certificate-expired)
    (asserts! (not already-endorsed) err-already-exists)
    
    (map-set certificate-endorsements token-id {
      endorsement-count: (+ (get endorsement-count endorsement-data) u1),
      last-endorsed-at: stacks-block-height
    })
    
    (map-set certificate-endorser {token-id: token-id, endorser: tx-sender} true)
    
    (ok true)
  )
)

;; Read-only Functions

;; Get certificate owner
(define-read-only (get-certificate-owner (token-id uint))
  (ok (nft-get-owner? skill-certificate token-id))
)

;; Get certificate details
(define-read-only (get-certificate-data (token-id uint))
  (ok (map-get? certificate-data token-id))
)

;; Check if certificate is valid
(define-read-only (is-certificate-valid (token-id uint))
  (match (map-get? certificate-data token-id)
    cert-data
      (ok (and 
        (not (get revoked cert-data))
        (>= (get expires-at cert-data) stacks-block-height)
      ))
    (err err-token-not-found)
  )
)

;; Get authority information
(define-read-only (get-authority-info (authority principal))
  (ok (map-get? verification-authorities authority))
)

;; Check if principal is authorized verifier
(define-read-only (is-authorized-verifier (verifier principal))
  (match (map-get? verification-authorities verifier)
    authority-info (ok (get active authority-info))
    (ok false)
  )
)

;; Get holder certificate count
(define-read-only (get-holder-certificate-count (holder principal))
  (ok (default-to u0 (map-get? holder-certificate-count holder)))
)

;; Get category statistics
(define-read-only (get-category-count (category (string-ascii 50)))
  (ok (default-to u0 (map-get? category-certificate-count category)))
)

;; Get renewal history
(define-read-only (get-renewal-history (token-id uint))
  (ok (map-get? renewal-history token-id))
)

;; Get endorsement data
(define-read-only (get-endorsement-data (token-id uint))
  (ok (map-get? certificate-endorsements token-id))
)

;; Check if authority has endorsed certificate
(define-read-only (has-endorsed (token-id uint) (endorser principal))
  (ok (default-to false (map-get? certificate-endorser {token-id: token-id, endorser: endorser})))
)

;; Get total certificates issued
(define-read-only (get-total-issued)
  (ok (var-get total-certificates-issued))
)

;; Get total certificates revoked
(define-read-only (get-total-revoked)
  (ok (var-get total-certificates-revoked))
)

;; Get current token ID counter
(define-read-only (get-token-id-counter)
  (ok (var-get token-id-counter))
)

;; Get transfer permission status
(define-read-only (get-transfer-permission)
  (ok (var-get allow-transfers))
)

;; Get minimum validity period
(define-read-only (get-min-validity-period)
  (ok (var-get min-validity-period))
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; Check if certificate is expired
(define-read-only (is-certificate-expired (token-id uint))
  (match (map-get? certificate-data token-id)
    cert-data
      (ok (< (get expires-at cert-data) stacks-block-height))
    (err err-token-not-found)
  )
)

;; Get proficiency level name
(define-read-only (get-proficiency-level-name (level uint))
  (if (is-eq level skill-level-beginner)
    (ok "Beginner")
    (if (is-eq level skill-level-intermediate)
      (ok "Intermediate")
      (if (is-eq level skill-level-advanced)
        (ok "Advanced")
        (if (is-eq level skill-level-expert)
          (ok "Expert")
          (if (is-eq level skill-level-master)
            (ok "Master")
            (err err-invalid-skill-level)
          )
        )
      )
    )
  )
)

;; Get certificate URI (placeholder for future metadata integration)
(define-read-only (get-token-uri (token-id uint))
  (ok (some "https://skill-verification.example/metadata/"))
)

;; Get last token ID
(define-read-only (get-last-token-id)
  (ok (var-get token-id-counter))
)

;; title: skill-credential-nft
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

