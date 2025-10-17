;; Inflation-Protected Bond System
;; Implements CPI-indexed bonds with inflation-adjusted principal and periodic coupon payments
;; Similar to Treasury Inflation-Protected Securities (TIPS) with transferable ownership

;; Error constants (ALL-UPPERCASE with hyphens)
(define-constant ERR-UNAUTHORIZED-OWNER-ACTION (err u100))
(define-constant ERR-UNAUTHORIZED-ACCESS (err u101))
(define-constant ERR-BOND-DOES-NOT-EXIST (err u102))
(define-constant ERR-BOND-ALREADY-MATURED (err u103))
(define-constant ERR-BOND-MATURITY-NOT-REACHED (err u104))
(define-constant ERR-INSUFFICIENT-BALANCE (err u105))
(define-constant ERR-INVALID-AMOUNT-SPECIFIED (err u106))
(define-constant ERR-INVALID-PARAMETER-VALUES (err u107))
(define-constant ERR-BOND-PREVIOUSLY-REDEEMED (err u108))
(define-constant ERR-CPI-DATA-UNAVAILABLE (err u109))
(define-constant ERR-OUTDATED-DATA (err u110))
(define-constant ERR-INVALID-CPI-VALUE (err u111))
(define-constant ERR-INVALID-PRINCIPAL-ADDRESS (err u112))
(define-constant ERR-INVALID-BOND-IDENTIFIER (err u113))

;; Contract constants (kebab-case)
(define-constant contract-deployer tx-sender)
(define-constant cpi-scaling-factor u1000000)
(define-constant blocks-per-year u52560)
(define-constant coupon-rate-denominator u10000)
(define-constant max-coupon-rate u2000)
(define-constant cpi-lookback-iterations (list u1 u2 u3 u4 u5 u6 u7 u8 u9 u10))
(define-constant blocks-per-lookback u100)
(define-constant burn-address 'SP000000000000000000002Q6VF78)

;; State variables (kebab-case)
(define-data-var is-contract-paused bool false)
(define-data-var total-bonds-issued uint u0)
(define-data-var contract-treasury-balance uint u0)
(define-data-var initial-cpi-baseline uint u1000000)
(define-data-var authorized-oracle-address (optional principal) none)
(define-data-var minimum-bond-principal uint u1000000)
(define-data-var maximum-maturity-duration uint u52560000)

;; Data structures
(define-map inflation-protected-bonds 
  { bond-identifier: uint }
  {
    original-issuer: principal,
    current-holder: principal,
    initial-principal: uint,
    annual-coupon-rate: uint,
    issuance-block-height: uint,
    maturity-block-height: uint,
    issuance-cpi-value: uint,
    has-been-redeemed: bool,
    last-coupon-claim-block: uint,
    total-interest-paid: uint
  }
)

(define-map consumer-price-index-records
  { recorded-block-height: uint }
  {
    cpi-index-value: uint,
    recording-timestamp: uint,
    oracle-reporter: principal
  }
)

(define-map oracle-authorization-registry principal bool)

(define-map bond-ownership-ledger 
  { bond-owner: principal, bond-identifier: uint }
  { ownership-amount: uint }
)

(define-map bond-transfer-history 
  { bond-identifier: uint, transfer-block: uint }
  { sender-address: principal, recipient-address: principal, transferred-amount: uint }
)

;; Validation helper functions
(define-private (validate-principal-address (address-to-check principal))
  (and 
    (not (is-eq address-to-check burn-address))
    (not (is-eq address-to-check (as-contract tx-sender)))
  )
)

(define-private (validate-bond-identifier (bond-id uint))
  (and 
    (> bond-id u0)
    (<= bond-id (var-get total-bonds-issued))
  )
)

(define-private (verify-contract-owner)
  (is-eq tx-sender contract-deployer)
)

(define-private (verify-oracle-authorization (oracle-principal principal))
  (default-to false (map-get? oracle-authorization-registry oracle-principal))
)

;; CPI data retrieval and management
(define-private (retrieve-most-recent-cpi)
  (let (
    (current-block-height stacks-block-height)
    (current-block-cpi (map-get? consumer-price-index-records { recorded-block-height: current-block-height }))
  )
    (match current-block-cpi
      cpi-record (some (get cpi-index-value cpi-record))
      (fold search-historical-cpi-data cpi-lookback-iterations none)
    )
  )
)

(define-private (search-historical-cpi-data (iteration-offset uint) (accumulated-result (optional uint)))
  (match accumulated-result
    discovered-cpi (some discovered-cpi)
    (let (
      (historical-block (- stacks-block-height (* iteration-offset blocks-per-lookback)))
      (historical-cpi-record (map-get? consumer-price-index-records { recorded-block-height: historical-block }))
    )
      (match historical-cpi-record
        cpi-record (some (get cpi-index-value cpi-record))
        none
      )
    )
  )
)

;; Inflation adjustment calculations
(define-private (compute-inflation-adjusted-value (base-amount uint) (base-cpi uint) (current-cpi uint))
  (if (is-eq base-cpi u0)
    base-amount
    (/ (* base-amount current-cpi) base-cpi)
  )
)

(define-private (compute-periodic-coupon-payment 
  (bond-details (tuple (original-issuer principal) (current-holder principal) (initial-principal uint) 
                        (annual-coupon-rate uint) (issuance-block-height uint) (maturity-block-height uint) 
                        (issuance-cpi-value uint) (has-been-redeemed bool) (last-coupon-claim-block uint) 
                        (total-interest-paid uint))) 
  (current-cpi-value uint))
  (let (
    (inflation-adjusted-principal (compute-inflation-adjusted-value 
      (get initial-principal bond-details)
      (get issuance-cpi-value bond-details)
      current-cpi-value
    ))
    (blocks-elapsed-since-last-claim (- stacks-block-height (get last-coupon-claim-block bond-details)))
    (calculated-coupon (/ (* (* inflation-adjusted-principal (get annual-coupon-rate bond-details)) blocks-elapsed-since-last-claim) 
                          (* coupon-rate-denominator blocks-per-year)))
  )
    calculated-coupon
  )
)

;; Oracle management functions
(define-public (register-authorized-oracle (oracle-to-add principal))
  (begin
    (asserts! (verify-contract-owner) ERR-UNAUTHORIZED-OWNER-ACTION)
    (asserts! (validate-principal-address oracle-to-add) ERR-INVALID-PRINCIPAL-ADDRESS)
    (ok (map-set oracle-authorization-registry oracle-to-add true))
  )
)

(define-public (revoke-oracle-authorization (oracle-to-remove principal))
  (begin
    (asserts! (verify-contract-owner) ERR-UNAUTHORIZED-OWNER-ACTION)
    (asserts! (validate-principal-address oracle-to-remove) ERR-INVALID-PRINCIPAL-ADDRESS)
    (ok (map-delete oracle-authorization-registry oracle-to-remove))
  )
)

(define-public (submit-cpi-data (new-cpi-value uint))
  (let (
    (submission-block-height stacks-block-height)
  )
    (asserts! (verify-oracle-authorization tx-sender) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (> new-cpi-value u0) ERR-INVALID-CPI-VALUE)
    (asserts! (not (var-get is-contract-paused)) ERR-UNAUTHORIZED-ACCESS)
    (ok (map-set consumer-price-index-records 
      { recorded-block-height: submission-block-height }
      {
        cpi-index-value: new-cpi-value,
        recording-timestamp: u0,
        oracle-reporter: tx-sender
      }
    ))
  )
)

;; Bond issuance and lifecycle management
(define-public (create-inflation-protected-bond (principal-investment uint) (annual-coupon-rate uint) (blocks-until-maturity uint))
  (let (
    (new-bond-identifier (+ (var-get total-bonds-issued) u1))
    (issuance-block stacks-block-height)
    (issuance-cpi (unwrap! (retrieve-most-recent-cpi) ERR-CPI-DATA-UNAVAILABLE))
  )
    (asserts! (not (var-get is-contract-paused)) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (>= principal-investment (var-get minimum-bond-principal)) ERR-INVALID-AMOUNT-SPECIFIED)
    (asserts! (<= blocks-until-maturity (var-get maximum-maturity-duration)) ERR-INVALID-PARAMETER-VALUES)
    (asserts! (> annual-coupon-rate u0) ERR-INVALID-PARAMETER-VALUES)
    (asserts! (<= annual-coupon-rate max-coupon-rate) ERR-INVALID-PARAMETER-VALUES)
    (try! (stx-transfer? principal-investment tx-sender (as-contract tx-sender)))
    (map-set inflation-protected-bonds
      { bond-identifier: new-bond-identifier }
      {
        original-issuer: tx-sender,
        current-holder: tx-sender,
        initial-principal: principal-investment,
        annual-coupon-rate: annual-coupon-rate,
        issuance-block-height: issuance-block,
        maturity-block-height: (+ issuance-block blocks-until-maturity),
        issuance-cpi-value: issuance-cpi,
        has-been-redeemed: false,
        last-coupon-claim-block: issuance-block,
        total-interest-paid: u0
      }
    )
    (map-set bond-ownership-ledger
      { bond-owner: tx-sender, bond-identifier: new-bond-identifier }
      { ownership-amount: principal-investment }
    )
    (var-set contract-treasury-balance (+ (var-get contract-treasury-balance) principal-investment))
    (var-set total-bonds-issued new-bond-identifier)
    (ok new-bond-identifier)
  )
)

(define-public (execute-bond-transfer (bond-identifier uint) (transfer-recipient principal) (transfer-amount uint))
  (let (
    (bond-record (unwrap! (map-get? inflation-protected-bonds { bond-identifier: bond-identifier }) ERR-BOND-DOES-NOT-EXIST))
    (sender-ownership (default-to u0 (get ownership-amount (map-get? bond-ownership-ledger { bond-owner: tx-sender, bond-identifier: bond-identifier }))))
  )
    (asserts! (not (var-get is-contract-paused)) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (validate-bond-identifier bond-identifier) ERR-INVALID-BOND-IDENTIFIER)
    (asserts! (validate-principal-address transfer-recipient) ERR-INVALID-PRINCIPAL-ADDRESS)
    (asserts! (not (get has-been-redeemed bond-record)) ERR-BOND-PREVIOUSLY-REDEEMED)
    (asserts! (>= sender-ownership transfer-amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (> transfer-amount u0) ERR-INVALID-AMOUNT-SPECIFIED)
    (map-set bond-ownership-ledger
      { bond-owner: tx-sender, bond-identifier: bond-identifier }
      { ownership-amount: (- sender-ownership transfer-amount) }
    )
    (let (
      (recipient-ownership (default-to u0 (get ownership-amount (map-get? bond-ownership-ledger { bond-owner: transfer-recipient, bond-identifier: bond-identifier }))))
    )
      (map-set bond-ownership-ledger
        { bond-owner: transfer-recipient, bond-identifier: bond-identifier }
        { ownership-amount: (+ recipient-ownership transfer-amount) }
      )
    )
    (if (is-eq sender-ownership transfer-amount)
      (map-set inflation-protected-bonds
        { bond-identifier: bond-identifier }
        (merge bond-record { current-holder: transfer-recipient })
      )
      true
    )
    (map-set bond-transfer-history
      { bond-identifier: bond-identifier, transfer-block: stacks-block-height }
      { sender-address: tx-sender, recipient-address: transfer-recipient, transferred-amount: transfer-amount }
    )
    (ok true)
  )
)

(define-public (withdraw-coupon-payment (bond-identifier uint))
  (let (
    (bond-record (unwrap! (map-get? inflation-protected-bonds { bond-identifier: bond-identifier }) ERR-BOND-DOES-NOT-EXIST))
    (current-cpi-value (unwrap! (retrieve-most-recent-cpi) ERR-CPI-DATA-UNAVAILABLE))
    (holder-ownership (default-to u0 (get ownership-amount (map-get? bond-ownership-ledger { bond-owner: tx-sender, bond-identifier: bond-identifier }))))
  )
    (asserts! (not (var-get is-contract-paused)) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (validate-bond-identifier bond-identifier) ERR-INVALID-BOND-IDENTIFIER)
    (asserts! (> holder-ownership u0) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (not (get has-been-redeemed bond-record)) ERR-BOND-PREVIOUSLY-REDEEMED)
    (asserts! (< stacks-block-height (get maturity-block-height bond-record)) ERR-BOND-ALREADY-MATURED)
    (let (
      (total-coupon-payment (compute-periodic-coupon-payment bond-record current-cpi-value))
      (proportional-coupon-payment (/ (* total-coupon-payment holder-ownership) (get initial-principal bond-record)))
    )
      (asserts! (> proportional-coupon-payment u0) ERR-INVALID-AMOUNT-SPECIFIED)
      (asserts! (<= proportional-coupon-payment (var-get contract-treasury-balance)) ERR-INSUFFICIENT-BALANCE)
      (try! (as-contract (stx-transfer? proportional-coupon-payment tx-sender tx-sender)))
      (map-set inflation-protected-bonds
        { bond-identifier: bond-identifier }
        (merge bond-record { 
          last-coupon-claim-block: stacks-block-height,
          total-interest-paid: (+ (get total-interest-paid bond-record) proportional-coupon-payment)
        })
      )
      (var-set contract-treasury-balance (- (var-get contract-treasury-balance) proportional-coupon-payment))
      (ok proportional-coupon-payment)
    )
  )
)

(define-public (redeem-matured-bond (bond-identifier uint))
  (let (
    (bond-record (unwrap! (map-get? inflation-protected-bonds { bond-identifier: bond-identifier }) ERR-BOND-DOES-NOT-EXIST))
    (redemption-cpi (unwrap! (retrieve-most-recent-cpi) ERR-CPI-DATA-UNAVAILABLE))
    (holder-ownership (default-to u0 (get ownership-amount (map-get? bond-ownership-ledger { bond-owner: tx-sender, bond-identifier: bond-identifier }))))
  )
    (asserts! (not (var-get is-contract-paused)) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (validate-bond-identifier bond-identifier) ERR-INVALID-BOND-IDENTIFIER)
    (asserts! (> holder-ownership u0) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (not (get has-been-redeemed bond-record)) ERR-BOND-PREVIOUSLY-REDEEMED)
    (asserts! (>= stacks-block-height (get maturity-block-height bond-record)) ERR-BOND-MATURITY-NOT-REACHED)
    (let (
      (inflation-adjusted-principal (compute-inflation-adjusted-value 
        (get initial-principal bond-record)
        (get issuance-cpi-value bond-record)
        redemption-cpi
      ))
      (proportional-principal-redemption (/ (* inflation-adjusted-principal holder-ownership) (get initial-principal bond-record)))
      (final-coupon-payment (compute-periodic-coupon-payment bond-record redemption-cpi))
      (proportional-final-coupon (/ (* final-coupon-payment holder-ownership) (get initial-principal bond-record)))
      (total-redemption-amount (+ proportional-principal-redemption proportional-final-coupon))
    )
      (asserts! (<= total-redemption-amount (var-get contract-treasury-balance)) ERR-INSUFFICIENT-BALANCE)
      (try! (as-contract (stx-transfer? total-redemption-amount tx-sender tx-sender)))
      (if (is-eq holder-ownership (get initial-principal bond-record))
        (map-set inflation-protected-bonds
          { bond-identifier: bond-identifier }
          (merge bond-record { has-been-redeemed: true })
        )
        true
      )
      (map-delete bond-ownership-ledger { bond-owner: tx-sender, bond-identifier: bond-identifier })
      (var-set contract-treasury-balance (- (var-get contract-treasury-balance) total-redemption-amount))
      (ok total-redemption-amount)
    )
  )
)

;; Administrative controls
(define-public (activate-emergency-pause)
  (begin
    (asserts! (verify-contract-owner) ERR-UNAUTHORIZED-OWNER-ACTION)
    (ok (var-set is-contract-paused true))
  )
)

(define-public (deactivate-emergency-pause)
  (begin
    (asserts! (verify-contract-owner) ERR-UNAUTHORIZED-OWNER-ACTION)
    (ok (var-set is-contract-paused false))
  )
)

(define-public (modify-minimum-bond-amount (updated-minimum uint))
  (begin
    (asserts! (verify-contract-owner) ERR-UNAUTHORIZED-OWNER-ACTION)
    (asserts! (> updated-minimum u0) ERR-INVALID-AMOUNT-SPECIFIED)
    (ok (var-set minimum-bond-principal updated-minimum))
  )
)

(define-public (execute-emergency-withdrawal (withdrawal-amount uint))
  (begin
    (asserts! (verify-contract-owner) ERR-UNAUTHORIZED-OWNER-ACTION)
    (asserts! (<= withdrawal-amount (var-get contract-treasury-balance)) ERR-INSUFFICIENT-BALANCE)
    (try! (as-contract (stx-transfer? withdrawal-amount tx-sender contract-deployer)))
    (var-set contract-treasury-balance (- (var-get contract-treasury-balance) withdrawal-amount))
    (ok withdrawal-amount)
  )
)

;; Query functions
(define-read-only (retrieve-bond-details (bond-identifier uint))
  (map-get? inflation-protected-bonds { bond-identifier: bond-identifier })
)

(define-read-only (retrieve-bond-ownership (owner-address principal) (bond-identifier uint))
  (default-to u0 (get ownership-amount (map-get? bond-ownership-ledger { bond-owner: owner-address, bond-identifier: bond-identifier })))
)

(define-read-only (retrieve-latest-cpi-value)
  (retrieve-most-recent-cpi)
)

(define-read-only (retrieve-treasury-balance)
  (var-get contract-treasury-balance)
)

(define-read-only (calculate-current-bond-value (bond-identifier uint))
  (match (map-get? inflation-protected-bonds { bond-identifier: bond-identifier })
    bond-record 
      (match (retrieve-most-recent-cpi)
        current-cpi-value
          (some (compute-inflation-adjusted-value 
            (get initial-principal bond-record)
            (get issuance-cpi-value bond-record)
            current-cpi-value
          ))
        none
      )
    none
  )
)

(define-read-only (calculate-outstanding-interest (bond-identifier uint))
  (match (map-get? inflation-protected-bonds { bond-identifier: bond-identifier })
    bond-record
      (match (retrieve-most-recent-cpi)
        current-cpi-value
          (some (compute-periodic-coupon-payment bond-record current-cpi-value))
        none
      )
    none
  )
)

(define-read-only (check-bond-maturity-status (bond-identifier uint))
  (match (map-get? inflation-protected-bonds { bond-identifier: bond-identifier })
    bond-record (some (>= stacks-block-height (get maturity-block-height bond-record)))
    none
  )
)

(define-read-only (retrieve-contract-metadata)
  {
    owner: contract-deployer,
    paused: (var-get is-contract-paused),
    total-bonds: (var-get total-bonds-issued),
    treasury-balance: (var-get contract-treasury-balance),
    base-cpi: (var-get initial-cpi-baseline),
    min-bond-amount: (var-get minimum-bond-principal)
  }
)