;; Automated Payroll System Smart Contract
;; Handles salary payments, tax calculations, and compliance reporting

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-insufficient-balance (err u104))
(define-constant err-employee-exists (err u105))
(define-constant err-invalid-tax-rate (err u106))
(define-constant err-contract-paused (err u107))
(define-constant err-payment-failed (err u108))
(define-constant err-invalid-period (err u109))

;; Maximum values for validation
(define-constant max-salary u10000000000) ;; 100,000 STX in micro-STX
(define-constant max-tax-rate u50) ;; 50% maximum tax rate
(define-constant min-salary u100000) ;; 0.1 STX minimum salary

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var total-employees uint u0)
(define-data-var total-payroll-processed uint u0)
(define-data-var total-taxes-collected uint u0)

;; Data Maps
(define-map employees
  { employee: principal }
  {
    salary: uint,
    tax-rate: uint,
    active: bool,
    last-payment: uint,
    total-paid: uint,
    total-taxes: uint,
    join-date: uint,
    department: (string-ascii 50)
  }
)

(define-map payroll-records
  { employee: principal, period: uint }
  {
    gross-pay: uint,
    tax-amount: uint,
    net-pay: uint,
    payment-date: uint,
    status: (string-ascii 20)
  }
)

(define-map authorized-admins
  { admin: principal }
  { authorized: bool }
)

(define-map tax-settings
  { year: uint }
  {
    federal-rate: uint,
    state-rate: uint,
    social-security-rate: uint,
    medicare-rate: uint
  }
)

(define-map compliance-reports
  { year: uint, quarter: uint }
  {
    total-wages: uint,
    total-taxes: uint,
    employee-count: uint,
    generated-at: uint,
    report-hash: (buff 32)
  }
)

;; Authorization Functions
(define-private (is-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-admin)
  (or (is-owner)
      (default-to false (get authorized (map-get? authorized-admins { admin: tx-sender })))
  )
)

(define-private (is-contract-active)
  (not (var-get contract-paused))
)

;; Administrative Functions
(define-public (add-admin (admin principal))
  (begin
    (asserts! (is-owner) err-owner-only)
    (map-set authorized-admins { admin: admin } { authorized: true })
    (ok true)
  )
)

(define-public (remove-admin (admin principal))
  (begin
    (asserts! (is-owner) err-owner-only)
    (map-delete authorized-admins { admin: admin })
    (ok true)
  )
)

(define-public (pause-contract)
  (begin
    (asserts! (is-admin) err-unauthorized)
    (var-set contract-paused true)
    (ok true)
  )
)

(define-public (unpause-contract)
  (begin
    (asserts! (is-admin) err-unauthorized)
    (var-set contract-paused false)
    (ok true)
  )
)

;; Employee Management Functions
(define-public (add-employee (employee principal) (salary uint) (tax-rate uint) (department (string-ascii 50)))
  (begin
    (asserts! (is-contract-active) err-contract-paused)
    (asserts! (is-admin) err-unauthorized)
    (asserts! (>= salary min-salary) err-invalid-amount)
    (asserts! (<= salary max-salary) err-invalid-amount)
    (asserts! (<= tax-rate max-tax-rate) err-invalid-tax-rate)
    (asserts! (is-none (map-get? employees { employee: employee })) err-employee-exists)
    
    (map-set employees
      { employee: employee }
      {
        salary: salary,
        tax-rate: tax-rate,
        active: true,
        last-payment: u0,
        total-paid: u0,
        total-taxes: u0,
        join-date: block-height,
        department: department
      }
    )
    (var-set total-employees (+ (var-get total-employees) u1))
    (ok true)
  )
)

(define-public (update-employee-salary (employee principal) (new-salary uint))
  (let
    (
      (employee-data (unwrap! (map-get? employees { employee: employee }) err-not-found))
    )
    (begin
      (asserts! (is-contract-active) err-contract-paused)
      (asserts! (is-admin) err-unauthorized)
      (asserts! (>= new-salary min-salary) err-invalid-amount)
      (asserts! (<= new-salary max-salary) err-invalid-amount)
      (asserts! (get active employee-data) err-not-found)
      
      (map-set employees
        { employee: employee }
        (merge employee-data { salary: new-salary })
      )
      (ok true)
    )
  )
)

(define-public (deactivate-employee (employee principal))
  (let
    (
      (employee-data (unwrap! (map-get? employees { employee: employee }) err-not-found))
    )
    (begin
      (asserts! (is-contract-active) err-contract-paused)
      (asserts! (is-admin) err-unauthorized)
      (asserts! (get active employee-data) err-not-found)
      
      (map-set employees
        { employee: employee }
        (merge employee-data { active: false })
      )
      (var-set total-employees (- (var-get total-employees) u1))
      (ok true)
    )
  )
)

;; Tax Calculation Functions
(define-private (calculate-taxes (gross-pay uint) (tax-rate uint))
  (/ (* gross-pay tax-rate) u100)
)

(define-private (calculate-net-pay (gross-pay uint) (tax-amount uint))
  (- gross-pay tax-amount)
)

;; Payroll Processing Functions
(define-public (process-payroll (employee principal))
  (let
    (
      (employee-data (unwrap! (map-get? employees { employee: employee }) err-not-found))
      (gross-pay (get salary employee-data))
      (tax-amount (calculate-taxes gross-pay (get tax-rate employee-data)))
      (net-pay (calculate-net-pay gross-pay tax-amount))
      (current-period block-height)
    )
    (begin
      (asserts! (is-contract-active) err-contract-paused)
      (asserts! (is-admin) err-unauthorized)
      (asserts! (get active employee-data) err-not-found)
      (asserts! (> net-pay u0) err-invalid-amount)
      
      ;; Transfer payment to employee
      (try! (stx-transfer? net-pay tx-sender employee))
      
      ;; Update employee record
      (map-set employees
        { employee: employee }
        (merge employee-data {
          last-payment: current-period,
          total-paid: (+ (get total-paid employee-data) net-pay),
          total-taxes: (+ (get total-taxes employee-data) tax-amount)
        })
      )
      
      ;; Record payroll transaction
      (map-set payroll-records
        { employee: employee, period: current-period }
        {
          gross-pay: gross-pay,
          tax-amount: tax-amount,
          net-pay: net-pay,
          payment-date: block-height,
          status: "completed"
        }
      )
      
      ;; Update contract statistics
      (var-set total-payroll-processed (+ (var-get total-payroll-processed) net-pay))
      (var-set total-taxes-collected (+ (var-get total-taxes-collected) tax-amount))
      
      (ok {
        employee: employee,
        gross-pay: gross-pay,
        tax-amount: tax-amount,
        net-pay: net-pay
      })
    )
  )
)

(define-public (batch-process-payroll (employees-list (list 50 principal)))
  (begin
    (asserts! (is-contract-active) err-contract-paused)
    (asserts! (is-admin) err-unauthorized)
    (ok (map process-single-payroll employees-list))
  )
)

(define-private (process-single-payroll (employee principal))
  (process-payroll employee)
)

;; Compliance and Reporting Functions
(define-public (generate-compliance-report (year uint) (quarter uint))
  (let
    (
      (total-wages (var-get total-payroll-processed))
      (total-taxes (var-get total-taxes-collected))
      (employee-count (var-get total-employees))
      (report-hash (keccak256 (concat (concat (concat (unwrap-panic (to-consensus-buff? year)) (unwrap-panic (to-consensus-buff? quarter))) (unwrap-panic (to-consensus-buff? total-wages))) (unwrap-panic (to-consensus-buff? total-taxes)))))
    )
    (begin
      (asserts! (is-contract-active) err-contract-paused)
      (asserts! (is-admin) err-unauthorized)
      (asserts! (and (>= quarter u1) (<= quarter u4)) err-invalid-period)
      
      (map-set compliance-reports
        { year: year, quarter: quarter }
        {
          total-wages: total-wages,
          total-taxes: total-taxes,
          employee-count: employee-count,
          generated-at: block-height,
          report-hash: report-hash
        }
      )
      
      (ok {
        year: year,
        quarter: quarter,
        total-wages: total-wages,
        total-taxes: total-taxes,
        employee-count: employee-count,
        report-hash: report-hash
      })
    )
  )
)

;; Read-Only Functions
(define-read-only (get-employee-info (employee principal))
  (map-get? employees { employee: employee })
)

(define-read-only (get-payroll-record (employee principal) (period uint))
  (map-get? payroll-records { employee: employee, period: period })
)

(define-read-only (get-compliance-report (year uint) (quarter uint))
  (map-get? compliance-reports { year: year, quarter: quarter })
)

(define-read-only (get-contract-stats)
  {
    total-employees: (var-get total-employees),
    total-payroll-processed: (var-get total-payroll-processed),
    total-taxes-collected: (var-get total-taxes-collected),
    contract-paused: (var-get contract-paused)
  }
)

(define-read-only (is-employee-active (employee principal))
  (match (map-get? employees { employee: employee })
    employee-data (get active employee-data)
    false
  )
)

(define-read-only (get-employee-payment-history (employee principal))
  (match (map-get? employees { employee: employee })
    employee-data (some {
      total-paid: (get total-paid employee-data),
      total-taxes: (get total-taxes employee-data),
      last-payment: (get last-payment employee-data)
    })
    none
  )
)


;; title: payroll-automation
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

