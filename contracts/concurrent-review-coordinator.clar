;; Hospital Concurrent Utilization Review Coordinator
;; Manages admission reviews, continued stay authorization, and discharge planning

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-invalid-role (err u105))
(define-constant err-expired-auth (err u106))

;; Data Variables
(define-data-var review-counter uint u0)
(define-data-var authorization-counter uint u0)
(define-data-var discharge-plan-counter uint u0)

;; Review Status Types
(define-constant status-pending u1)
(define-constant status-approved u2)
(define-constant status-denied u3)
(define-constant status-expired u4)
(define-constant status-appealed u5)
(define-constant status-discharged u6)

;; Role Types
(define-constant role-case-manager u1)
(define-constant role-physician u2)
(define-constant role-insurance-coordinator u3)
(define-constant role-utilization-nurse u4)

;; Data Maps

;; Patient Review Records
(define-map patient-reviews
  { review-id: uint }
  {
    patient-id: (string-ascii 50),
    admission-date: uint,
    diagnosis: (string-ascii 200),
    drg-code: (string-ascii 10),
    expected-los: uint,
    current-los: uint,
    case-manager: principal,
    attending-physician: principal,
    insurance-payer: (string-ascii 100),
    review-status: uint,
    authorization-expiry: uint,
    created-at: uint,
    updated-at: uint
  }
)

;; Authorization Requests
(define-map authorization-requests
  { auth-id: uint }
  {
    review-id: uint,
    requested-days: uint,
    clinical-justification: (string-ascii 500),
    requested-by: principal,
    request-date: uint,
    approval-status: uint,
    reviewed-by: (optional principal),
    review-date: (optional uint),
    approved-days: (optional uint),
    denial-reason: (optional (string-ascii 300))
  }
)

;; Discharge Plans
(define-map discharge-plans
  { plan-id: uint }
  {
    review-id: uint,
    planned-discharge-date: uint,
    discharge-disposition: (string-ascii 100),
    post-acute-provider: (optional (string-ascii 150)),
    equipment-needed: (string-ascii 300),
    care-coordinator: principal,
    plan-status: uint,
    created-at: uint
  }
)

;; Staff Roles
(define-map staff-roles
  { staff-member: principal }
  { role: uint, active: bool }
)

;; Review History
(define-map review-history
  { review-id: uint, sequence: uint }
  {
    action: (string-ascii 100),
    performed-by: principal,
    timestamp: uint,
    notes: (string-ascii 300)
  }
)

;; Review to Auth Mapping
(define-map review-auth-list
  { review-id: uint }
  { auth-ids: (list 50 uint) }
)

;; Review History Counter
(define-map review-history-counter
  { review-id: uint }
  { count: uint }
)

;; Read-only functions

(define-read-only (get-patient-review (review-id uint))
  (map-get? patient-reviews { review-id: review-id })
)

(define-read-only (get-authorization-request (auth-id uint))
  (map-get? authorization-requests { auth-id: auth-id })
)

(define-read-only (get-discharge-plan (plan-id uint))
  (map-get? discharge-plans { plan-id: plan-id })
)

(define-read-only (get-staff-role (staff-member principal))
  (map-get? staff-roles { staff-member: staff-member })
)

(define-read-only (get-review-history-entry (review-id uint) (sequence uint))
  (map-get? review-history { review-id: review-id, sequence: sequence })
)

(define-read-only (get-review-counter)
  (var-get review-counter)
)

(define-read-only (get-authorization-counter)
  (var-get authorization-counter)
)

(define-read-only (is-authorized-staff (staff-member principal) (required-role uint))
  (match (map-get? staff-roles { staff-member: staff-member })
    staff-info (and (get active staff-info) (is-eq (get role staff-info) required-role))
    false
  )
)

;; Private functions

(define-private (add-history-entry (review-id uint) (action (string-ascii 100)) (notes (string-ascii 300)))
  (let
    (
      (current-count (default-to u0 (get count (map-get? review-history-counter { review-id: review-id }))))
      (new-count (+ current-count u1))
    )
    (begin
      (map-set review-history-counter { review-id: review-id } { count: new-count })
      (map-set review-history
        { review-id: review-id, sequence: new-count }
        {
          action: action,
          performed-by: tx-sender,
          timestamp: block-height,
          notes: notes
        }
      )
      true
    )
  )
)

;; Public functions

;; Admin Functions

(define-public (assign-staff-role (staff-member principal) (role uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (or (is-eq role role-case-manager)
                  (is-eq role role-physician)
                  (is-eq role role-insurance-coordinator)
                  (is-eq role role-utilization-nurse)) err-invalid-role)
    (ok (map-set staff-roles
      { staff-member: staff-member }
      { role: role, active: true }
    ))
  )
)

(define-public (deactivate-staff (staff-member principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? staff-roles { staff-member: staff-member })
      staff-info (ok (map-set staff-roles
        { staff-member: staff-member }
        { role: (get role staff-info), active: false }
      ))
      err-not-found
    )
  )
)

;; Review Management Functions

(define-public (create-patient-review
  (patient-id (string-ascii 50))
  (admission-date uint)
  (diagnosis (string-ascii 200))
  (drg-code (string-ascii 10))
  (expected-los uint)
  (attending-physician principal)
  (insurance-payer (string-ascii 100))
)
  (let
    (
      (new-review-id (+ (var-get review-counter) u1))
    )
    (asserts! (is-authorized-staff tx-sender role-case-manager) err-unauthorized)
    (var-set review-counter new-review-id)
    (map-set patient-reviews
      { review-id: new-review-id }
      {
        patient-id: patient-id,
        admission-date: admission-date,
        diagnosis: diagnosis,
        drg-code: drg-code,
        expected-los: expected-los,
        current-los: u0,
        case-manager: tx-sender,
        attending-physician: attending-physician,
        insurance-payer: insurance-payer,
        review-status: status-pending,
        authorization-expiry: u0,
        created-at: block-height,
        updated-at: block-height
      }
    )
    (map-set review-auth-list { review-id: new-review-id } { auth-ids: (list ) })
    (add-history-entry new-review-id "Review Created" "Initial admission review")
    (ok new-review-id)
  )
)

(define-public (update-length-of-stay (review-id uint) (current-los uint))
  (let
    (
      (review (unwrap! (map-get? patient-reviews { review-id: review-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender (get case-manager review))
                  (is-authorized-staff tx-sender role-utilization-nurse)) err-unauthorized)
    (map-set patient-reviews
      { review-id: review-id }
      (merge review { current-los: current-los, updated-at: block-height })
    )
    (add-history-entry review-id "LOS Updated" "Length of stay updated")
    (ok true)
  )
)

;; Authorization Functions

(define-public (submit-authorization-request
  (review-id uint)
  (requested-days uint)
  (clinical-justification (string-ascii 500))
)
  (let
    (
      (review (unwrap! (map-get? patient-reviews { review-id: review-id }) err-not-found))
      (new-auth-id (+ (var-get authorization-counter) u1))
    )
    (asserts! (or (is-eq tx-sender (get case-manager review))
                  (is-eq tx-sender (get attending-physician review))) err-unauthorized)
    (var-set authorization-counter new-auth-id)
    (map-set authorization-requests
      { auth-id: new-auth-id }
      {
        review-id: review-id,
        requested-days: requested-days,
        clinical-justification: clinical-justification,
        requested-by: tx-sender,
        request-date: block-height,
        approval-status: status-pending,
        reviewed-by: none,
        review-date: none,
        approved-days: none,
        denial-reason: none
      }
    )
    (add-history-entry review-id "Auth Requested" "Authorization request submitted")
    (ok new-auth-id)
  )
)

(define-public (approve-authorization
  (auth-id uint)
  (approved-days uint)
  (authorization-expiry uint)
)
  (let
    (
      (auth-request (unwrap! (map-get? authorization-requests { auth-id: auth-id }) err-not-found))
      (review (unwrap! (map-get? patient-reviews { review-id: (get review-id auth-request) }) err-not-found))
    )
    (asserts! (is-authorized-staff tx-sender role-insurance-coordinator) err-unauthorized)
    (map-set authorization-requests
      { auth-id: auth-id }
      (merge auth-request {
        approval-status: status-approved,
        reviewed-by: (some tx-sender),
        review-date: (some block-height),
        approved-days: (some approved-days)
      })
    )
    (map-set patient-reviews
      { review-id: (get review-id auth-request) }
      (merge review {
        review-status: status-approved,
        authorization-expiry: authorization-expiry,
        updated-at: block-height
      })
    )
    (add-history-entry (get review-id auth-request) "Auth Approved" "Authorization approved")
    (ok true)
  )
)

(define-public (deny-authorization
  (auth-id uint)
  (denial-reason (string-ascii 300))
)
  (let
    (
      (auth-request (unwrap! (map-get? authorization-requests { auth-id: auth-id }) err-not-found))
      (review (unwrap! (map-get? patient-reviews { review-id: (get review-id auth-request) }) err-not-found))
    )
    (asserts! (is-authorized-staff tx-sender role-insurance-coordinator) err-unauthorized)
    (map-set authorization-requests
      { auth-id: auth-id }
      (merge auth-request {
        approval-status: status-denied,
        reviewed-by: (some tx-sender),
        review-date: (some block-height),
        denial-reason: (some denial-reason)
      })
    )
    (map-set patient-reviews
      { review-id: (get review-id auth-request) }
      (merge review {
        review-status: status-denied,
        updated-at: block-height
      })
    )
    (add-history-entry (get review-id auth-request) "Auth Denied" denial-reason)
    (ok true)
  )
)

;; Discharge Planning Functions

(define-public (create-discharge-plan
  (review-id uint)
  (planned-discharge-date uint)
  (discharge-disposition (string-ascii 100))
  (post-acute-provider (optional (string-ascii 150)))
  (equipment-needed (string-ascii 300))
)
  (let
    (
      (review (unwrap! (map-get? patient-reviews { review-id: review-id }) err-not-found))
      (new-plan-id (+ (var-get discharge-plan-counter) u1))
    )
    (asserts! (or (is-eq tx-sender (get case-manager review))
                  (is-authorized-staff tx-sender role-utilization-nurse)) err-unauthorized)
    (var-set discharge-plan-counter new-plan-id)
    (map-set discharge-plans
      { plan-id: new-plan-id }
      {
        review-id: review-id,
        planned-discharge-date: planned-discharge-date,
        discharge-disposition: discharge-disposition,
        post-acute-provider: post-acute-provider,
        equipment-needed: equipment-needed,
        care-coordinator: tx-sender,
        plan-status: status-pending,
        created-at: block-height
      }
    )
    (add-history-entry review-id "Discharge Plan Created" "Discharge planning initiated")
    (ok new-plan-id)
  )
)

(define-public (complete-discharge (review-id uint))
  (let
    (
      (review (unwrap! (map-get? patient-reviews { review-id: review-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender (get case-manager review))
                  (is-eq tx-sender (get attending-physician review))) err-unauthorized)
    (map-set patient-reviews
      { review-id: review-id }
      (merge review {
        review-status: status-discharged,
        updated-at: block-height
      })
    )
    (add-history-entry review-id "Patient Discharged" "Patient successfully discharged")
    (ok true)
  )
)


;; title: concurrent-review-coordinator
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

