;; Fair Trade Certification Platform Smart Contract
;; A decentralized system for managing fair trade product certifications with full transparency
;; Handles product registration, certification lifecycle, compliance auditing, and renewal processes
;; with immutable blockchain-based verification and traceability

;; Error constants for access control and validation
(define-constant ERR-UNAUTHORIZED-ACCESS (err u401))
(define-constant ERR-CERTIFIER-NOT-AUTHORIZED (err u403))
(define-constant ERR-PRODUCT-NOT-FOUND (err u404))
(define-constant ERR-PRODUCT-ALREADY-EXISTS (err u409))
(define-constant ERR-CERTIFICATION-EXPIRED (err u410))
(define-constant ERR-INVALID-PARAMETERS (err u400))
(define-constant ERR-INSUFFICIENT-DOCUMENTATION (err u422))
(define-constant ERR-VERIFICATION-FAILED (err u423))
(define-constant ERR-PRODUCT-NOT-CERTIFIED (err u424))
(define-constant ERR-RENEWAL-TOO-EARLY (err u425))
(define-constant ERR-INVALID-CERTIFICATION-LEVEL (err u426))
(define-constant ERR-INVALID-INPUT-LENGTH (err u427))
(define-constant ERR-INVALID-PRINCIPAL (err u428))

;; Platform administrator with full system control
(define-constant platform-owner tx-sender)

;; Certification status values throughout the lifecycle
(define-constant status-pending u0)
(define-constant status-approved u1)
(define-constant status-rejected u2)
(define-constant status-expired u3)
(define-constant status-suspended u4)

;; Available certification tier levels
(define-constant tier-basic u1)
(define-constant tier-premium u2)
(define-constant tier-gold u3)

;; Time periods in blocks (approximately 10 minutes per block)
(define-constant validity-duration-in-blocks u52560)
(define-constant renewal-window-in-blocks u5256)

;; String length validation boundaries
(define-constant min-string-length u1)
(define-constant max-product-identifier-length u64)
(define-constant max-name-length u128)
(define-constant max-category-length u64)
(define-constant max-country-length u32)
(define-constant max-organization-length u128)
(define-constant max-accreditation-length u64)
(define-constant max-hash-length u128)
(define-constant max-notes-length u256)
(define-constant max-findings-length u512)
(define-constant max-recommendations-length u512)

;; Storage for registered products awaiting or holding certifications
(define-map products
  { product-identifier: (string-ascii 64) }
  {
    producer-wallet: principal,
    name: (string-ascii 128),
    category: (string-ascii 64),
    country-of-origin: (string-ascii 32),
    registered-at-block: uint,
    updated-at-block: uint
  }
)

;; Storage for certification records linked to products
(define-map certifications
  { product-identifier: (string-ascii 64) }
  {
    tier-level: uint,
    current-status: uint,
    certifying-authority: principal,
    issued-at-block: uint,
    valid-until-block: uint,
    score: uint,
    document-hash: (string-ascii 128),
    authority-notes: (string-ascii 256)
  }
)

;; Storage for authorized certification organizations
(define-map certification-authorities
  { authority-wallet: principal }
  {
    organization-title: (string-ascii 128),
    accreditation-code: (string-ascii 64),
    authorized-at-block: uint,
    currently-active: bool
  }
)

;; Storage for compliance audit records
(define-map audit-records
  { audit-identifier: uint }
  {
    product-identifier: (string-ascii 64),
    auditor-wallet: principal,
    conducted-at-block: uint,
    score: uint,
    audit-findings: (string-ascii 512),
    audit-recommendations: (string-ascii 512)
  }
)

;; Storage for certification renewal applications
(define-map renewal-requests
  { product-identifier: (string-ascii 64) }
  {
    submitted-at-block: uint,
    updated-document-hash: (string-ascii 128),
    request-status: uint,
    reviewing-authority: (optional principal),
    reviewed-at-block: (optional uint)
  }
)

;; Counter for generating unique audit identifiers
(define-data-var audit-counter uint u0)

;; Counter for tracking system-wide events
(define-data-var event-counter uint u0)

;; Validates string length is within acceptable range
(define-private (validate-string-length (text (string-ascii 512)) (minimum uint) (maximum uint))
  (let ((text-length (len text)))
    (and (>= text-length minimum) (<= text-length maximum))))

;; Validates product identifier format
(define-private (valid-product-id (product-identifier (string-ascii 64)))
  (validate-string-length product-identifier min-string-length max-product-identifier-length))

;; Validates product name format
(define-private (valid-product-name (name (string-ascii 128)))
  (validate-string-length name min-string-length max-name-length))

;; Validates category format
(define-private (valid-category (category (string-ascii 64)))
  (validate-string-length category min-string-length max-category-length))

;; Validates country name format
(define-private (valid-country (country-of-origin (string-ascii 32)))
  (validate-string-length country-of-origin min-string-length max-country-length))

;; Validates organization name format
(define-private (valid-organization-name (organization-title (string-ascii 128)))
  (validate-string-length organization-title min-string-length max-organization-length))

;; Validates accreditation code format
(define-private (valid-accreditation (accreditation-code (string-ascii 64)))
  (validate-string-length accreditation-code min-string-length max-accreditation-length))

;; Validates document hash format
(define-private (valid-document-hash (document-hash (string-ascii 128)))
  (validate-string-length document-hash min-string-length max-hash-length))

;; Validates authority notes format
(define-private (valid-notes (authority-notes (string-ascii 256)))
  (<= (len authority-notes) max-notes-length))

;; Validates audit findings format
(define-private (valid-findings (audit-findings (string-ascii 512)))
  (<= (len audit-findings) max-findings-length))

;; Validates recommendations format
(define-private (valid-recommendations (audit-recommendations (string-ascii 512)))
  (<= (len audit-recommendations) max-recommendations-length))

;; Validates principal is not the burn address
(define-private (valid-principal (wallet principal))
  (not (is-eq wallet 'SP000000000000000000002Q6VF78)))

;; Validates certification tier level is recognized
(define-private (valid-tier-level (tier-level uint))
  (or (is-eq tier-level tier-basic)
      (or (is-eq tier-level tier-premium)
          (is-eq tier-level tier-gold))))

;; Checks if certification has passed expiration block
(define-private (has-expired (valid-until-block uint))
  (> block-height valid-until-block))

;; Verifies authority is currently authorized to certify
(define-private (is-active-authority (authority-wallet principal))
  (match (map-get? certification-authorities { authority-wallet: authority-wallet })
    authority-info (get currently-active authority-info)
    false))

;; Generates next sequential audit identifier
(define-private (increment-audit-counter)
  (let ((current-count (var-get audit-counter)))
    (var-set audit-counter (+ current-count u1))
    current-count))

;; Authorizes a new certification body (platform owner only)
(define-public (authorize-certifier
  (authority-wallet principal)
  (organization-title (string-ascii 128))
  (accreditation-code (string-ascii 64)))
  (begin
    (asserts! (is-eq tx-sender platform-owner) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (valid-principal authority-wallet) ERR-INVALID-PRINCIPAL)
    (asserts! (valid-organization-name organization-title) ERR-INVALID-INPUT-LENGTH)
    (asserts! (valid-accreditation accreditation-code) ERR-INVALID-INPUT-LENGTH)
    (ok (map-set certification-authorities
      { authority-wallet: authority-wallet }
      {
        organization-title: organization-title,
        accreditation-code: accreditation-code,
        authorized-at-block: block-height,
        currently-active: true
      }))))

;; Revokes authorization from a certification body (platform owner only)
(define-public (revoke-certifier (authority-wallet principal))
  (begin
    (asserts! (is-eq tx-sender platform-owner) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (valid-principal authority-wallet) ERR-INVALID-PRINCIPAL)
    (match (map-get? certification-authorities { authority-wallet: authority-wallet })
      authority-info (ok (map-set certification-authorities
        { authority-wallet: authority-wallet }
        (merge authority-info { currently-active: false })))
      ERR-CERTIFIER-NOT-AUTHORIZED)))

;; Registers a new product in the certification system
(define-public (register-product
  (product-identifier (string-ascii 64))
  (name (string-ascii 128))
  (category (string-ascii 64))
  (country-of-origin (string-ascii 32)))
  (begin
    (asserts! (valid-product-id product-identifier) ERR-INVALID-INPUT-LENGTH)
    (asserts! (valid-product-name name) ERR-INVALID-INPUT-LENGTH)
    (asserts! (valid-category category) ERR-INVALID-INPUT-LENGTH)
    (asserts! (valid-country country-of-origin) ERR-INVALID-INPUT-LENGTH)
    (asserts! (is-none (map-get? products { product-identifier: product-identifier })) ERR-PRODUCT-ALREADY-EXISTS)
    (ok (map-set products
      { product-identifier: product-identifier }
      {
        producer-wallet: tx-sender,
        name: name,
        category: category,
        country-of-origin: country-of-origin,
        registered-at-block: block-height,
        updated-at-block: block-height
      }))))

;; Submits a certification application for a registered product
(define-public (submit-certification-application
  (product-identifier (string-ascii 64))
  (tier-level uint)
  (document-hash (string-ascii 128)))
  (let ((product-info (unwrap! (map-get? products { product-identifier: product-identifier }) ERR-PRODUCT-NOT-FOUND)))
    (asserts! (valid-product-id product-identifier) ERR-INVALID-INPUT-LENGTH)
    (asserts! (is-eq (get producer-wallet product-info) tx-sender) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (valid-tier-level tier-level) ERR-INVALID-CERTIFICATION-LEVEL)
    (asserts! (valid-document-hash document-hash) ERR-INVALID-INPUT-LENGTH)
    (ok (map-set certifications
      { product-identifier: product-identifier }
      {
        tier-level: tier-level,
        current-status: status-pending,
        certifying-authority: platform-owner,
        issued-at-block: block-height,
        valid-until-block: u0,
        score: u0,
        document-hash: document-hash,
        authority-notes: ""
      }))))

;; Reviews and decides on a pending certification application
(define-public (review-application
  (product-identifier (string-ascii 64))
  (approve-application bool)
  (compliance-score uint)
  (authority-notes (string-ascii 256)))
  (let ((certification-info (unwrap! (map-get? certifications { product-identifier: product-identifier }) ERR-PRODUCT-NOT-FOUND)))
    (asserts! (valid-product-id product-identifier) ERR-INVALID-INPUT-LENGTH)
    (asserts! (valid-notes authority-notes) ERR-INVALID-INPUT-LENGTH)
    (asserts! (is-active-authority tx-sender) ERR-CERTIFIER-NOT-AUTHORIZED)
    (asserts! (is-eq (get current-status certification-info) status-pending) ERR-VERIFICATION-FAILED)
    (asserts! (<= compliance-score u100) ERR-INVALID-PARAMETERS)
    (let ((updated-status (if approve-application status-approved status-rejected))
          (expiration-block (if approve-application (+ block-height validity-duration-in-blocks) u0)))
      (ok (map-set certifications
        { product-identifier: product-identifier }
        (merge certification-info {
          current-status: updated-status,
          certifying-authority: tx-sender,
          issued-at-block: block-height,
          valid-until-block: expiration-block,
          score: compliance-score,
          authority-notes: authority-notes
        }))))))

;; Conducts and records a compliance audit for a certified product
(define-public (conduct-audit
  (product-identifier (string-ascii 64))
  (compliance-score uint)
  (audit-findings (string-ascii 512))
  (audit-recommendations (string-ascii 512)))
  (let ((product-info (unwrap! (map-get? products { product-identifier: product-identifier }) ERR-PRODUCT-NOT-FOUND))
        (audit-id (increment-audit-counter)))
    (asserts! (valid-product-id product-identifier) ERR-INVALID-INPUT-LENGTH)
    (asserts! (valid-findings audit-findings) ERR-INVALID-INPUT-LENGTH)
    (asserts! (valid-recommendations audit-recommendations) ERR-INVALID-INPUT-LENGTH)
    (asserts! (is-active-authority tx-sender) ERR-CERTIFIER-NOT-AUTHORIZED)
    (asserts! (<= compliance-score u100) ERR-INVALID-PARAMETERS)
    (begin
      (map-set audit-records
        { audit-identifier: audit-id }
        {
          product-identifier: product-identifier,
          auditor-wallet: tx-sender,
          conducted-at-block: block-height,
          score: compliance-score,
          audit-findings: audit-findings,
          audit-recommendations: audit-recommendations
        })
      (match (map-get? certifications { product-identifier: product-identifier })
        certification-info (map-set certifications
          { product-identifier: product-identifier }
          (merge certification-info { score: compliance-score }))
        true)
      (ok audit-id))))

;; Submits a renewal request for an expiring certification
(define-public (submit-renewal-request
  (product-identifier (string-ascii 64))
  (updated-document-hash (string-ascii 128)))
  (let ((product-info (unwrap! (map-get? products { product-identifier: product-identifier }) ERR-PRODUCT-NOT-FOUND))
        (certification-info (unwrap! (map-get? certifications { product-identifier: product-identifier }) ERR-PRODUCT-NOT-CERTIFIED)))
    (asserts! (valid-product-id product-identifier) ERR-INVALID-INPUT-LENGTH)
    (asserts! (valid-document-hash updated-document-hash) ERR-INVALID-INPUT-LENGTH)
    (asserts! (is-eq (get producer-wallet product-info) tx-sender) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (is-eq (get current-status certification-info) status-approved) ERR-PRODUCT-NOT-CERTIFIED)
    (asserts! (<= (- (get valid-until-block certification-info) block-height) renewal-window-in-blocks) ERR-RENEWAL-TOO-EARLY)
    (ok (map-set renewal-requests
      { product-identifier: product-identifier }
      {
        submitted-at-block: block-height,
        updated-document-hash: updated-document-hash,
        request-status: status-pending,
        reviewing-authority: none,
        reviewed-at-block: none
      }))))

;; Processes a pending renewal request with approval or rejection
(define-public (process-renewal
  (product-identifier (string-ascii 64))
  (approve-renewal bool)
  (updated-compliance-score uint))
  (let ((renewal-info (unwrap! (map-get? renewal-requests { product-identifier: product-identifier }) ERR-PRODUCT-NOT-FOUND))
        (certification-info (unwrap! (map-get? certifications { product-identifier: product-identifier }) ERR-PRODUCT-NOT-CERTIFIED)))
    (asserts! (valid-product-id product-identifier) ERR-INVALID-INPUT-LENGTH)
    (asserts! (is-active-authority tx-sender) ERR-CERTIFIER-NOT-AUTHORIZED)
    (asserts! (is-eq (get request-status renewal-info) status-pending) ERR-VERIFICATION-FAILED)
    (asserts! (<= updated-compliance-score u100) ERR-INVALID-PARAMETERS)
    (begin
      (map-set renewal-requests
        { product-identifier: product-identifier }
        (merge renewal-info {
          request-status: (if approve-renewal status-approved status-rejected),
          reviewing-authority: (some tx-sender),
          reviewed-at-block: (some block-height)
        }))
      (if approve-renewal
        (map-set certifications
          { product-identifier: product-identifier }
          (merge certification-info {
            issued-at-block: block-height,
            valid-until-block: (+ block-height validity-duration-in-blocks),
            score: updated-compliance-score,
            document-hash: (get updated-document-hash renewal-info)
          }))
        true)
      (ok approve-renewal))))

;; Suspends an active certification due to violations
(define-public (suspend-certification (product-identifier (string-ascii 64)))
  (let ((certification-info (unwrap! (map-get? certifications { product-identifier: product-identifier }) ERR-PRODUCT-NOT-CERTIFIED)))
    (asserts! (valid-product-id product-identifier) ERR-INVALID-INPUT-LENGTH)
    (asserts! (is-active-authority tx-sender) ERR-CERTIFIER-NOT-AUTHORIZED)
    (asserts! (is-eq (get current-status certification-info) status-approved) ERR-PRODUCT-NOT-CERTIFIED)
    (ok (map-set certifications
      { product-identifier: product-identifier }
      (merge certification-info { current-status: status-suspended })))))

;; Reinstates a suspended certification after compliance restoration
(define-public (reinstate-certification (product-identifier (string-ascii 64)))
  (let ((certification-info (unwrap! (map-get? certifications { product-identifier: product-identifier }) ERR-PRODUCT-NOT-CERTIFIED)))
    (asserts! (valid-product-id product-identifier) ERR-INVALID-INPUT-LENGTH)
    (asserts! (is-active-authority tx-sender) ERR-CERTIFIER-NOT-AUTHORIZED)
    (asserts! (is-eq (get current-status certification-info) status-suspended) ERR-VERIFICATION-FAILED)
    (asserts! (not (has-expired (get valid-until-block certification-info))) ERR-CERTIFICATION-EXPIRED)
    (ok (map-set certifications
      { product-identifier: product-identifier }
      (merge certification-info { current-status: status-approved })))))

;; Retrieves complete product registration details
(define-read-only (fetch-product-info (product-identifier (string-ascii 64)))
  (if (valid-product-id product-identifier)
    (map-get? products { product-identifier: product-identifier })
    none))

;; Retrieves certification details for a product
(define-read-only (fetch-certification-info (product-identifier (string-ascii 64)))
  (if (valid-product-id product-identifier)
    (map-get? certifications { product-identifier: product-identifier })
    none))

;; Verifies if a product has a valid active certification
(define-read-only (verify-active-certification (product-identifier (string-ascii 64)))
  (if (valid-product-id product-identifier)
    (match (map-get? certifications { product-identifier: product-identifier })
      certification-info (and 
        (is-eq (get current-status certification-info) status-approved)
        (not (has-expired (get valid-until-block certification-info))))
      false)
    false))

;; Retrieves certification authority information
(define-read-only (fetch-authority-info (authority-wallet principal))
  (if (valid-principal authority-wallet)
    (map-get? certification-authorities { authority-wallet: authority-wallet })
    none))

;; Retrieves audit record by identifier
(define-read-only (fetch-audit-info (audit-identifier uint))
  (map-get? audit-records { audit-identifier: audit-identifier }))

;; Retrieves renewal request details
(define-read-only (fetch-renewal-info (product-identifier (string-ascii 64)))
  (if (valid-product-id product-identifier)
    (map-get? renewal-requests { product-identifier: product-identifier })
    none))

;; Verifies certification document authenticity
(define-read-only (verify-document-authenticity
  (product-identifier (string-ascii 64))
  (provided-hash (string-ascii 128)))
  (if (and (valid-product-id product-identifier) (valid-document-hash provided-hash))
    (match (map-get? certifications { product-identifier: product-identifier })
      certification-info (and
        (is-eq (get current-status certification-info) status-approved)
        (not (has-expired (get valid-until-block certification-info)))
        (is-eq (get document-hash certification-info) provided-hash))
      false)
    false))

;; Calculates certification expiration status and timing
(define-read-only (calculate-expiration-info (product-identifier (string-ascii 64)))
  (if (valid-product-id product-identifier)
    (match (map-get? certifications { product-identifier: product-identifier })
      certification-info (let ((expiration-block (get valid-until-block certification-info))
                       (remaining-blocks (if (> expiration-block block-height) 
                                             (- expiration-block block-height) 
                                             u0)))
        (some {
          valid-until-block: expiration-block,
          remaining-blocks: remaining-blocks,
          has-expired: (has-expired expiration-block),
          eligible-for-renewal: (<= remaining-blocks renewal-window-in-blocks)
        }))
      none)
    none))

;; Provides platform-wide statistics and configuration
(define-read-only (fetch-platform-stats)
  {
    current-block: block-height,
    total-audits-conducted: (var-get audit-counter),
    certification-validity-blocks: validity-duration-in-blocks,
    renewal-window-blocks: renewal-window-in-blocks
  })