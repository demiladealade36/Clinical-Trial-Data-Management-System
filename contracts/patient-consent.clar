;; Patient Consent Management Contract
;; Handles patient consent for clinical trial participation

;; Constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-CONSENT-NOT-FOUND (err u201))
(define-constant ERR-INVALID-CONSENT-TYPE (err u202))
(define-constant ERR-CONSENT-ALREADY-EXISTS (err u203))
(define-constant ERR-TRIAL-NOT-FOUND (err u204))

;; Data Maps
(define-map patient-consents
  { trial-id: uint, patient-hash: (string-ascii 64) }
  {
    consent-type: (string-ascii 20),
    permissions: (list 10 (string-ascii 50)),
    consented-by: principal,
    consent-date: uint,
    expiry-date: uint,
    is-active: bool
  }
)

(define-map consent-history
  { trial-id: uint, patient-hash: (string-ascii 64), version: uint }
  {
    consent-type: (string-ascii 20),
    permissions: (list 10 (string-ascii 50)),
    action: (string-ascii 20),
    timestamp: uint,
    updated-by: principal
  }
)

(define-map patient-consent-versions
  { trial-id: uint, patient-hash: (string-ascii 64) }
  { current-version: uint }
)

;; Public Functions

;; Record initial patient consent
(define-public (record-consent (trial-id uint)
                              (patient-hash (string-ascii 64))
                              (consent-type (string-ascii 20))
                              (permissions (list 10 (string-ascii 50))))
  (let ((consent-key { trial-id: trial-id, patient-hash: patient-hash }))
    ;; Check if trial exists by calling trial registry
    (asserts! (is-trial-authorized trial-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? patient-consents consent-key)) ERR-CONSENT-ALREADY-EXISTS)
    (asserts! (is-valid-consent-type consent-type) ERR-INVALID-CONSENT-TYPE)

    ;; Record consent
    (map-set patient-consents
      consent-key
      {
        consent-type: consent-type,
        permissions: permissions,
        consented-by: tx-sender,
        consent-date: block-height,
        expiry-date: (+ block-height u52560), ;; ~1 year in blocks
        is-active: true
      }
    )

    ;; Initialize version tracking
    (map-set patient-consent-versions
      consent-key
      { current-version: u1 }
    )

    ;; Record in history
    (map-set consent-history
      { trial-id: trial-id, patient-hash: patient-hash, version: u1 }
      {
        consent-type: consent-type,
        permissions: permissions,
        action: "initial-consent",
        timestamp: block-height,
        updated-by: tx-sender
      }
    )

    (ok true)
  )
)

;; Update patient consent
(define-public (update-consent (trial-id uint)
                              (patient-hash (string-ascii 64))
                              (new-consent-type (string-ascii 20))
                              (new-permissions (list 10 (string-ascii 50))))
  (let ((consent-key { trial-id: trial-id, patient-hash: patient-hash })
        (existing-consent (unwrap! (map-get? patient-consents consent-key) ERR-CONSENT-NOT-FOUND))
        (version-info (unwrap! (map-get? patient-consent-versions consent-key) ERR-CONSENT-NOT-FOUND))
        (new-version (+ (get current-version version-info) u1)))

    (asserts! (is-trial-authorized trial-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (get is-active existing-consent) ERR-CONSENT-NOT-FOUND)
    (asserts! (is-valid-consent-type new-consent-type) ERR-INVALID-CONSENT-TYPE)

    ;; Update consent
    (map-set patient-consents
      consent-key
      (merge existing-consent {
        consent-type: new-consent-type,
        permissions: new-permissions
      })
    )

    ;; Update version
    (map-set patient-consent-versions
      consent-key
      { current-version: new-version }
    )

    ;; Record in history
    (map-set consent-history
      { trial-id: trial-id, patient-hash: patient-hash, version: new-version }
      {
        consent-type: new-consent-type,
        permissions: new-permissions,
        action: "consent-updated",
        timestamp: block-height,
        updated-by: tx-sender
      }
    )

    (ok true)
  )
)

;; Withdraw patient consent
(define-public (withdraw-consent (trial-id uint) (patient-hash (string-ascii 64)))
  (let ((consent-key { trial-id: trial-id, patient-hash: patient-hash })
        (existing-consent (unwrap! (map-get? patient-consents consent-key) ERR-CONSENT-NOT-FOUND))
        (version-info (unwrap! (map-get? patient-consent-versions consent-key) ERR-CONSENT-NOT-FOUND))
        (new-version (+ (get current-version version-info) u1)))

    (asserts! (is-trial-authorized trial-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (get is-active existing-consent) ERR-CONSENT-NOT-FOUND)

    ;; Deactivate consent
    (map-set patient-consents
      consent-key
      (merge existing-consent {
        consent-type: "withdrawn",
        is-active: false
      })
    )

    ;; Update version
    (map-set patient-consent-versions
      consent-key
      { current-version: new-version }
    )

    ;; Record in history
    (map-set consent-history
      { trial-id: trial-id, patient-hash: patient-hash, version: new-version }
      {
        consent-type: "withdrawn",
        permissions: (list),
        action: "consent-withdrawn",
        timestamp: block-height,
        updated-by: tx-sender
      }
    )

    (ok true)
  )
)

;; Read-only Functions

;; Get patient consent information
(define-read-only (get-patient-consent (trial-id uint) (patient-hash (string-ascii 64)))
  (map-get? patient-consents { trial-id: trial-id, patient-hash: patient-hash })
)

;; Get consent history for a patient
(define-read-only (get-consent-history (trial-id uint) (patient-hash (string-ascii 64)) (version uint))
  (map-get? consent-history { trial-id: trial-id, patient-hash: patient-hash, version: version })
)

;; Get current consent version
(define-read-only (get-consent-version (trial-id uint) (patient-hash (string-ascii 64)))
  (map-get? patient-consent-versions { trial-id: trial-id, patient-hash: patient-hash })
)

;; Check if patient has specific permission
(define-read-only (has-permission (trial-id uint)
                                 (patient-hash (string-ascii 64))
                                 (permission (string-ascii 50)))
  (match (map-get? patient-consents { trial-id: trial-id, patient-hash: patient-hash })
    consent (and (get is-active consent)
                 (is-some (index-of (get permissions consent) permission)))
    false
  )
)

;; Check if consent is active and not expired
(define-read-only (is-consent-valid (trial-id uint) (patient-hash (string-ascii 64)))
  (match (map-get? patient-consents { trial-id: trial-id, patient-hash: patient-hash })
    consent (and (get is-active consent)
                 (< block-height (get expiry-date consent)))
    false
  )
)

;; Private Functions

;; Validate consent type
(define-private (is-valid-consent-type (consent-type (string-ascii 20)))
  (or (is-eq consent-type "full-consent")
      (is-eq consent-type "limited-consent")
      (is-eq consent-type "withdrawn")
      (is-eq consent-type "expired"))
)

;; Check trial authorization (simplified - in real implementation would call trial-registry)
(define-private (is-trial-authorized (trial-id uint) (user principal))
  ;; Simplified authorization check
  ;; In real implementation, this would call the trial-registry contract
  true
)
