;; Agricultural Weather Oracle Smart Contract
;; Decentralized weather data provider for agricultural applications

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-unauthorized (err u101))
(define-constant err-provider-not-found (err u102))
(define-constant err-provider-exists (err u103))
(define-constant err-invalid-data (err u104))
(define-constant err-insufficient-payment (err u105))
(define-constant err-paused (err u106))
(define-constant err-location-not-found (err u107))
(define-constant err-invalid-coordinates (err u108))
(define-constant err-stale-data (err u109))
(define-constant err-provider-inactive (err u110))
(define-constant err-rating-limit (err u111))
(define-constant err-data-not-found (err u112))

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var data-submission-fee uint u1000000)
(define-data-var data-query-fee uint u100000)
(define-data-var min-provider-stake uint u10000000)
(define-data-var total-providers uint u0)
(define-data-var total-submissions uint u0)
(define-data-var data-freshness-threshold uint u144)

;; Data Maps
(define-map weather-providers
  principal
  {
    active: bool,
    reputation-score: uint,
    total-submissions: uint,
    stake-amount: uint,
    registration-height: uint,
    endpoint-url: (string-ascii 256),
    last-submission-height: uint
  }
)

(define-map weather-data
  { location-id: (string-ascii 64), block-height: uint }
  {
    provider: principal,
    latitude: int,
    longitude: int,
    temperature: int,
    humidity: uint,
    precipitation: uint,
    wind-speed: uint,
    pressure: uint,
    submitted-at: uint,
    verified: bool,
    dispute-count: uint
  }
)

(define-map location-latest-data
  (string-ascii 64)
  {
    latest-height: uint,
    data-count: uint
  }
)

(define-map provider-locations
  { provider: principal, location-id: (string-ascii 64) }
  { submission-count: uint }
)

(define-map authorized-admins
  principal
  bool
)

(define-map data-subscriptions
  { subscriber: principal, location-id: (string-ascii 64) }
  {
    active: bool,
    payment-amount: uint,
    expiry-height: uint
  }
)

(define-map provider-disputes
  { provider: principal, dispute-id: uint }
  {
    reporter: principal,
    reason: (string-ascii 256),
    resolved: bool,
    resolution-height: uint
  }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-authorized-admin)
  (or (is-contract-owner)
      (default-to false (map-get? authorized-admins tx-sender)))
)

(define-private (validate-coordinates (lat int) (lon int))
  (and
    (and (>= lat -9000) (<= lat 9000))
    (and (>= lon -18000) (<= lon 18000))
  )
)

(define-private (validate-weather-data (temp int) (humidity uint) (precip uint) (wind uint) (press uint))
  (and
    (and (>= temp -10000) (<= temp 10000))
    (and (>= humidity u0) (<= humidity u100))
    (<= precip u10000)
    (<= wind u5000)
    (and (>= press u80000) (<= press u110000))
  )
)

(define-private (calculate-reputation-bonus (submission-count uint))
  (if (> submission-count u1000)
    u50
    (if (> submission-count u500)
      u30
      (if (> submission-count u100)
        u10
        u0
      )
    )
  )
)

(define-private (is-data-fresh (data-block-height uint))
  (let
    (
      (current-height data-block-height)
      (threshold (var-get data-freshness-threshold))
    )
    (<= (- data-block-height current-height) threshold)
  )
)

;; Public Functions - Provider Management
(define-public (register-provider (endpoint (string-ascii 256)))
  (let
    (
      (provider tx-sender)
      (min-stake (var-get min-provider-stake))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (is-none (map-get? weather-providers provider)) err-provider-exists)
    (try! (stx-transfer? min-stake provider (as-contract tx-sender)))
    (map-set weather-providers provider
      {
        active: true,
        reputation-score: u100,
        total-submissions: u0,
        stake-amount: min-stake,
        registration-height: stacks-block-height,
        endpoint-url: endpoint,
        last-submission-height: u0
      }
    )
    (var-set total-providers (+ (var-get total-providers) u1))
    (ok true)
  )
)

(define-public (submit-weather-data
  (location-id (string-ascii 64))
  (lat int)
  (lon int)
  (temp int)
  (humidity uint)
  (precip uint)
  (wind uint)
  (press uint)
)
  (let
    (
      (provider tx-sender)
      (provider-data (unwrap! (map-get? weather-providers provider) err-provider-not-found))
      (current-location-data (map-get? location-latest-data location-id))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (get active provider-data) err-provider-inactive)
    (asserts! (validate-coordinates lat lon) err-invalid-coordinates)
    (asserts! (validate-weather-data temp humidity precip wind press) err-invalid-data)
    
    (map-set weather-data
      { location-id: location-id, block-height: stacks-block-height }
      {
        provider: provider,
        latitude: lat,
        longitude: lon,
        temperature: temp,
        humidity: humidity,
        precipitation: precip,
        wind-speed: wind,
        pressure: press,
        submitted-at: stacks-block-height,
        verified: true,
        dispute-count: u0
      }
    )
    
    (map-set location-latest-data location-id
      {
        latest-height: stacks-block-height,
        data-count: (+ (default-to u0 (get data-count current-location-data)) u1)
      }
    )
    
    (map-set provider-locations
      { provider: provider, location-id: location-id }
      { submission-count: (+ (default-to u0
        (get submission-count (map-get? provider-locations { provider: provider, location-id: location-id }))) u1) }
    )
    
    (map-set weather-providers provider
      (merge provider-data
        {
          total-submissions: (+ (get total-submissions provider-data) u1),
          last-submission-height: stacks-block-height,
          reputation-score: (+ (get reputation-score provider-data)
                              (calculate-reputation-bonus (get total-submissions provider-data)))
        }
      )
    )
    
    (var-set total-submissions (+ (var-get total-submissions) u1))
    (ok stacks-block-height)
  )
)

(define-public (update-provider-endpoint (new-endpoint (string-ascii 256)))
  (let
    (
      (provider tx-sender)
      (provider-data (unwrap! (map-get? weather-providers provider) err-provider-not-found))
    )
    (asserts! (get active provider-data) err-provider-inactive)
    (map-set weather-providers provider
      (merge provider-data { endpoint-url: new-endpoint })
    )
    (ok true)
  )
)

;; Public Functions - Data Access
(define-read-only (get-weather-data (location-id (string-ascii 64)) (data-block-height uint))
  (ok (map-get? weather-data { location-id: location-id, block-height: data-block-height }))
)

(define-read-only (get-latest-weather (location-id (string-ascii 64)))
  (let
    (
      (location-info (unwrap! (map-get? location-latest-data location-id) err-location-not-found))
      (latest-height (get latest-height location-info))
    )
    (ok (map-get? weather-data { location-id: location-id, block-height: latest-height }))
  )
)

(define-read-only (get-provider-info (provider principal))
  (ok (map-get? weather-providers provider))
)

(define-read-only (get-location-stats (location-id (string-ascii 64)))
  (ok (map-get? location-latest-data location-id))
)

(define-read-only (get-provider-location-stats (provider principal) (location-id (string-ascii 64)))
  (ok (map-get? provider-locations { provider: provider, location-id: location-id }))
)

;; Public Functions - Subscriptions
(define-public (subscribe-location (location-id (string-ascii 64)) (duration-blocks uint))
  (let
    (
      (subscriber tx-sender)
      (payment-amount (* (var-get data-query-fee) duration-blocks))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (try! (stx-transfer? payment-amount subscriber (as-contract tx-sender)))
    (map-set data-subscriptions
      { subscriber: subscriber, location-id: location-id }
      {
        active: true,
        payment-amount: payment-amount,
        expiry-height: (+ stacks-block-height duration-blocks)
      }
    )
    (ok true)
  )
)

(define-read-only (check-subscription (subscriber principal) (location-id (string-ascii 64)))
  (let
    (
      (sub-data (map-get? data-subscriptions { subscriber: subscriber, location-id: location-id }))
    )
    (match sub-data
      subscription
        (ok (and
          (get active subscription)
          (> (get expiry-height subscription) stacks-block-height)
        ))
      (ok false)
    )
  )
)

;; Admin Functions
(define-public (authorize-provider (provider principal))
  (begin
    (asserts! (is-authorized-admin) err-owner-only)
    (let
      (
        (provider-data (unwrap! (map-get? weather-providers provider) err-provider-not-found))
      )
      (map-set weather-providers provider
        (merge provider-data { active: true })
      )
      (ok true)
    )
  )
)

(define-public (deactivate-provider (provider principal))
  (begin
    (asserts! (is-authorized-admin) err-owner-only)
    (let
      (
        (provider-data (unwrap! (map-get? weather-providers provider) err-provider-not-found))
      )
      (map-set weather-providers provider
        (merge provider-data { active: false })
      )
      (ok true)
    )
  )
)

(define-public (add-admin (admin principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (map-set authorized-admins admin true)
    (ok true)
  )
)

(define-public (remove-admin (admin principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (map-delete authorized-admins admin)
    (ok true)
  )
)

(define-public (set-contract-paused (paused bool))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set contract-paused paused)
    (ok true)
  )
)

(define-public (update-submission-fee (new-fee uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set data-submission-fee new-fee)
    (ok true)
  )
)

(define-public (update-query-fee (new-fee uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set data-query-fee new-fee)
    (ok true)
  )
)

(define-public (update-min-stake (new-stake uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set min-provider-stake new-stake)
    (ok true)
  )
)

(define-public (update-freshness-threshold (new-threshold uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set data-freshness-threshold new-threshold)
    (ok true)
  )
)

;; Read-only Functions - System Stats
(define-read-only (get-contract-stats)
  (ok {
    total-providers: (var-get total-providers),
    total-submissions: (var-get total-submissions),
    paused: (var-get contract-paused),
    submission-fee: (var-get data-submission-fee),
    query-fee: (var-get data-query-fee),
    min-stake: (var-get min-provider-stake)
  })
)

(define-read-only (is-provider-active (provider principal))
  (match (map-get? weather-providers provider)
    provider-data (ok (get active provider-data))
    (ok false)
  )
)

(define-read-only (get-provider-reputation (provider principal))
  (match (map-get? weather-providers provider)
    provider-data (ok (get reputation-score provider-data))
    err-provider-not-found
  )
)

;; title: weather-oracle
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

