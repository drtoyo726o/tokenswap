;; Token Swap - Decentralized Automated Market Maker (AMM)
;; Liquidity pools, token swaps, LP rewards with dynamic pricing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-insufficient-liquidity (err u104))
(define-constant err-slippage-too-high (err u105))
(define-constant err-insufficient-balance (err u106))
(define-constant err-contract-paused (err u107))
(define-constant err-pool-exists (err u108))

;; Data Variables
(define-data-var next-pool-id uint u1)
(define-data-var platform-fee uint u30) ;; 0.3% in basis points
(define-data-var contract-paused bool false)
(define-data-var min-liquidity uint u1000)

;; Data Maps
(define-map liquidity-pools
    { pool-id: uint }
    {
        token-a-reserve: uint,
        token-b-reserve: uint,
        total-lp-tokens: uint,
        pool-name: (string-ascii 32),
        fee-rate: uint,
        is-active: bool,
        total-volume: uint,
        swap-count: uint,
        created-at: uint
    }
)

(define-map lp-positions
    { pool-id: uint, provider: principal }
    {
        lp-tokens: uint,
        initial-token-a: uint,
        initial-token-b: uint,
        rewards-earned: uint,
        last-deposit: uint
    }
)

(define-map user-balances
    { user: principal, pool-id: uint, token-type: (string-ascii 1) }
    {
        balance: uint
    }
)

(define-map swap-history
    { swap-id: uint }
    {
        pool-id: uint,
        trader: principal,
        token-in: (string-ascii 1),
        amount-in: uint,
        amount-out: uint,
        fee-paid: uint,
        price-impact: uint,
        timestamp: uint
    }
)

(define-map pool-analytics
    { pool-id: uint }
    {
        total-fees-collected: uint,
        unique-lps: uint,
        unique-traders: uint,
        all-time-high-tvl: uint,
        avg-swap-size: uint
    }
)

(define-map user-stats
    { user: principal }
    {
        total-swaps: uint,
        total-volume: uint,
        pools-providing: uint,
        total-fees-paid: uint,
        total-rewards: uint
    }
)

;; Next swap ID for tracking
(define-data-var next-swap-id uint u1)

;; Authorization Functions
(define-private (is-owner)
    (is-eq tx-sender contract-owner)
)

;; Admin Functions
(define-public (set-platform-fee (new-fee uint))
    (begin
        (asserts! (is-owner) err-owner-only)
        (asserts! (<= new-fee u1000) err-invalid-input)
        (var-set platform-fee new-fee)
        (ok true)
    )
)

(define-public (pause-contract)
    (begin
        (asserts! (is-owner) err-owner-only)
        (var-set contract-paused true)
        (ok true)
    )
)

(define-public (unpause-contract)
    (begin
        (asserts! (is-owner) err-owner-only)
        (var-set contract-paused false)
        (ok true)
    )
)

;; (define-private (calculate-sqrt (n uint))
;;     (ok 
;;         (if (<= n u1)
;;             n
;;             (/ (+ (/ n u2) u2) u2)
;;         )
;;     )
;; )

;; In the create-pool function, remove the try! since calculate-sqrt already returns (ok uint)
(define-public (create-pool
    (pool-name (string-ascii 32))
    (initial-token-a uint)
    (initial-token-b uint)
    (fee-rate uint))
    (let
        (
            (pool-id (var-get next-pool-id))
            (initial-lp (unwrap! (calculate-sqrt (* initial-token-a initial-token-b)) err-invalid-input)) ;; Unwrap the response
        )
        (begin
            (asserts! (not (var-get contract-paused)) err-contract-paused)
            (asserts! (> (len pool-name) u0) err-invalid-input)
            (asserts! (> initial-token-a u0) err-invalid-input)
            (asserts! (> initial-token-b u0) err-invalid-input)
            (asserts! (and (>= fee-rate u10) (<= fee-rate u100)) err-invalid-input)
            
            ;; Ensure initial-lp is valid
            (asserts! (>= initial-lp (var-get min-liquidity)) err-insufficient-liquidity)
            
            ;; Create pool
            (map-set liquidity-pools
                { pool-id: pool-id }
                {
                    token-a-reserve: initial-token-a,
                    token-b-reserve: initial-token-b,
                    total-lp-tokens: initial-lp,
                    pool-name: pool-name,
                    fee-rate: fee-rate,
                    is-active: true,
                    total-volume: u0,
                    swap-count: u0,
                    created-at: u0
                }
            )
            
            ;; Create initial LP position
            (map-set lp-positions
                { pool-id: pool-id, provider: tx-sender }
                {
                    lp-tokens: initial-lp,
                    initial-token-a: initial-token-a,
                    initial-token-b: initial-token-b,
                    rewards-earned: u0,
                    last-deposit: u0
                }
            )
            
            ;; Initialize analytics
            (map-set pool-analytics
                { pool-id: pool-id }
                {
                    total-fees-collected: u0,
                    unique-lps: u1,
                    unique-traders: u0,
                    all-time-high-tvl: (+ initial-token-a initial-token-b),
                    avg-swap-size: u0
                }
            )
            
            ;; Store tokens in user balance (simulated for this example)
            (map-set user-balances
                { user: tx-sender, pool-id: pool-id, token-type: "a" }
                { balance: initial-token-a }
            )
            
            (map-set user-balances
                { user: tx-sender, pool-id: pool-id, token-type: "b" }
                { balance: initial-token-b }
            )
            
            ;; Increment pool ID
            (var-set next-pool-id (+ pool-id u1))
            
            (ok pool-id)
        )
    )
)

;; Add Liquidity
(define-public (add-liquidity
    (pool-id uint)
    (token-a-amount uint)
    (token-b-amount uint)
    (min-lp-tokens uint))
    (let
        (
            (pool-data (unwrap! (map-get? liquidity-pools { pool-id: pool-id }) err-not-found))
            (lp-position (default-to
                { lp-tokens: u0, initial-token-a: u0, initial-token-b: u0, rewards-earned: u0, last-deposit: u0 }
                (map-get? lp-positions { pool-id: pool-id, provider: tx-sender })
            ))
        )
        (begin
            (asserts! (not (var-get contract-paused)) err-contract-paused)
            (asserts! (get is-active pool-data) err-not-found)
            (asserts! (> token-a-amount u0) err-invalid-input)
            (asserts! (> token-b-amount u0) err-invalid-input)
            
            ;; Calculate LP tokens to mint
            (let
                (
                    (total-lp (get total-lp-tokens pool-data))
                    (reserve-a (get token-a-reserve pool-data))
                    (reserve-b (get token-b-reserve pool-data))
                    (lp-from-a (/ (* token-a-amount total-lp) reserve-a))
                    (lp-from-b (/ (* token-b-amount total-lp) reserve-b))
                    (lp-to-mint (if (< lp-from-a lp-from-b) lp-from-a lp-from-b))
                )
                (begin
                    (asserts! (>= lp-to-mint min-lp-tokens) err-slippage-too-high)
                    
                    ;; Update pool reserves
                    (map-set liquidity-pools
                        { pool-id: pool-id }
                        (merge pool-data {
                            token-a-reserve: (+ reserve-a token-a-amount),
                            token-b-reserve: (+ reserve-b token-b-amount),
                            total-lp-tokens: (+ total-lp lp-to-mint)
                        })
                    )
                    
                    ;; Update LP position
                    (map-set lp-positions
                        { pool-id: pool-id, provider: tx-sender }
                        {
                            lp-tokens: (+ (get lp-tokens lp-position) lp-to-mint),
                            initial-token-a: (+ (get initial-token-a lp-position) token-a-amount),
                            initial-token-b: (+ (get initial-token-b lp-position) token-b-amount),
                            rewards-earned: (get rewards-earned lp-position),
                            last-deposit: u0
                        }
                    )
                    
                    ;; Update user stats
                    (update-user-lp-stats tx-sender pool-id)
                    
                    (ok lp-to-mint)
                )
            )
        )
    )
)

;; Remove Liquidity
(define-public (remove-liquidity
    (pool-id uint)
    (lp-tokens-to-burn uint)
    (min-token-a uint)
    (min-token-b uint))
    (let
        (
            (pool-data (unwrap! (map-get? liquidity-pools { pool-id: pool-id }) err-not-found))
            (lp-position (unwrap! (map-get? lp-positions { pool-id: pool-id, provider: tx-sender }) err-not-found))
        )
        (begin
            (asserts! (not (var-get contract-paused)) err-contract-paused)
            (asserts! (>= (get lp-tokens lp-position) lp-tokens-to-burn) err-insufficient-balance)
            
            ;; Calculate tokens to return
            (let
                (
                    (total-lp (get total-lp-tokens pool-data))
                    (reserve-a (get token-a-reserve pool-data))
                    (reserve-b (get token-b-reserve pool-data))
                    (token-a-out (/ (* lp-tokens-to-burn reserve-a) total-lp))
                    (token-b-out (/ (* lp-tokens-to-burn reserve-b) total-lp))
                )
                (begin
                    (asserts! (>= token-a-out min-token-a) err-slippage-too-high)
                    (asserts! (>= token-b-out min-token-b) err-slippage-too-high)
                    
                    ;; Update pool reserves
                    (map-set liquidity-pools
                        { pool-id: pool-id }
                        (merge pool-data {
                            token-a-reserve: (- reserve-a token-a-out),
                            token-b-reserve: (- reserve-b token-b-out),
                            total-lp-tokens: (- total-lp lp-tokens-to-burn)
                        })
                    )
                    
                    ;; Update LP position
                    (map-set lp-positions
                        { pool-id: pool-id, provider: tx-sender }
                        (merge lp-position {
                            lp-tokens: (- (get lp-tokens lp-position) lp-tokens-to-burn)
                        })
                    )
                    
                    (ok { token-a: token-a-out, token-b: token-b-out })
                )
            )
        )
    )
)

;; Swap Tokens
(define-public (swap-tokens
    (pool-id uint)
    (token-in (string-ascii 1))
    (amount-in uint)
    (min-amount-out uint))
    (let
        (
            (pool-data (unwrap! (map-get? liquidity-pools { pool-id: pool-id }) err-not-found))
            (swap-id (var-get next-swap-id))
        )
        (begin
            (asserts! (not (var-get contract-paused)) err-contract-paused)
            (asserts! (get is-active pool-data) err-not-found)
            (asserts! (> amount-in u0) err-invalid-input)
            (asserts! (or (is-eq token-in "a") (is-eq token-in "b")) err-invalid-input)
            
            ;; Calculate output amount with fees
            (let
                (
                    (is-a-to-b (is-eq token-in "a"))
                    (reserve-in (if is-a-to-b (get token-a-reserve pool-data) (get token-b-reserve pool-data)))
                    (reserve-out (if is-a-to-b (get token-b-reserve pool-data) (get token-a-reserve pool-data)))
                    (fee-rate (get fee-rate pool-data))
                    (amount-in-with-fee (- amount-in (/ (* amount-in fee-rate) u10000)))
                    (amount-out (/ (* amount-in-with-fee reserve-out) (+ reserve-in amount-in-with-fee)))
                    (fee-amount (- amount-in amount-in-with-fee))
                )
                (begin
                    (asserts! (>= amount-out min-amount-out) err-slippage-too-high)
                    (asserts! (> reserve-out amount-out) err-insufficient-liquidity)
                    
                    ;; Update pool reserves
                    (if is-a-to-b
                        (map-set liquidity-pools
                            { pool-id: pool-id }
                            (merge pool-data {
                                token-a-reserve: (+ (get token-a-reserve pool-data) amount-in),
                                token-b-reserve: (- (get token-b-reserve pool-data) amount-out),
                                total-volume: (+ (get total-volume pool-data) amount-in),
                                swap-count: (+ (get swap-count pool-data) u1)
                            })
                        )
                        (map-set liquidity-pools
                            { pool-id: pool-id }
                            (merge pool-data {
                                token-a-reserve: (- (get token-a-reserve pool-data) amount-out),
                                token-b-reserve: (+ (get token-b-reserve pool-data) amount-in),
                                total-volume: (+ (get total-volume pool-data) amount-in),
                                swap-count: (+ (get swap-count pool-data) u1)
                            })
                        )
                    )
                    
                    ;; Record swap history
                    (map-set swap-history
                        { swap-id: swap-id }
                        {
                            pool-id: pool-id,
                            trader: tx-sender,
                            token-in: token-in,
                            amount-in: amount-in,
                            amount-out: amount-out,
                            fee-paid: fee-amount,
                            price-impact: (/ (* amount-out u10000) reserve-out),
                            timestamp: u0
                        }
                    )
                    
                    ;; Update analytics
                    (update-pool-analytics pool-id fee-amount)
                    
                    ;; Update user stats
                    (update-user-swap-stats tx-sender amount-in fee-amount)
                    
                    ;; Increment swap ID
                    (var-set next-swap-id (+ swap-id u1))
                    
                    (ok amount-out)
                )
            )
        )
    )
)

;; Helper Functions (Optimized)
(define-private (calculate-sqrt (n uint))
    (if (<= n u1)
        (ok n)
        (ok (/ (+ (/ n u2) u2) u2))
    )
)

(define-private (update-pool-analytics (pool-id uint) (fee-amount uint))
    (match (map-get? pool-analytics { pool-id: pool-id })
        analytics (begin
            (map-set pool-analytics
                { pool-id: pool-id }
                (merge analytics {
                    total-fees-collected: (+ (get total-fees-collected analytics) fee-amount)
                })
            )
            true
        )
        true
    )
)

(define-private (update-user-swap-stats (user principal) (volume uint) (fee uint))
    (let
        (
            (stats (default-to
                { total-swaps: u0, total-volume: u0, pools-providing: u0, total-fees-paid: u0, total-rewards: u0 }
                (map-get? user-stats { user: user })
            ))
        )
        (map-set user-stats
            { user: user }
            {
                total-swaps: (+ (get total-swaps stats) u1),
                total-volume: (+ (get total-volume stats) volume),
                pools-providing: (get pools-providing stats),
                total-fees-paid: (+ (get total-fees-paid stats) fee),
                total-rewards: (get total-rewards stats)
            }
        )
        true
    )
)

(define-private (update-user-lp-stats (user principal) (pool-id uint))
    (let
        (
            (stats (default-to
                { total-swaps: u0, total-volume: u0, pools-providing: u0, total-fees-paid: u0, total-rewards: u0 }
                (map-get? user-stats { user: user })
            ))
        )
        (map-set user-stats
            { user: user }
            (merge stats {
                pools-providing: (+ (get pools-providing stats) u1)
            })
        )
        true
    )
)

;; Read-Only Functions
(define-read-only (get-pool (pool-id uint))
    (map-get? liquidity-pools { pool-id: pool-id })
)

(define-read-only (get-lp-position (pool-id uint) (provider principal))
    (map-get? lp-positions { pool-id: pool-id, provider: provider })
)

(define-read-only (get-user-balance (user principal) (pool-id uint) (token-type (string-ascii 1)))
    (map-get? user-balances { user: user, pool-id: pool-id, token-type: token-type })
)

(define-read-only (get-swap-history (swap-id uint))
    (map-get? swap-history { swap-id: swap-id })
)

(define-read-only (get-pool-analytics (pool-id uint))
    (map-get? pool-analytics { pool-id: pool-id })
)

(define-read-only (get-user-stats (user principal))
    (map-get? user-stats { user: user })
)

(define-read-only (get-contract-info)
    {
        next-pool-id: (var-get next-pool-id),
        next-swap-id: (var-get next-swap-id),
        platform-fee: (var-get platform-fee),
        min-liquidity: (var-get min-liquidity),
        is-paused: (var-get contract-paused)
    }
)

(define-read-only (calculate-swap-output
    (pool-id uint)
    (token-in (string-ascii 1))
    (amount-in uint))
    (match (map-get? liquidity-pools { pool-id: pool-id })
        pool (let
            (
                (is-a-to-b (is-eq token-in "a"))
                (reserve-in (if is-a-to-b (get token-a-reserve pool) (get token-b-reserve pool)))
                (reserve-out (if is-a-to-b (get token-b-reserve pool) (get token-a-reserve pool)))
                (fee-rate (get fee-rate pool))
                (amount-in-with-fee (- amount-in (/ (* amount-in fee-rate) u10000)))
                (amount-out (/ (* amount-in-with-fee reserve-out) (+ reserve-in amount-in-with-fee)))
            )
            (some amount-out)
        )
        none
    )
)

(define-read-only (get-pool-price (pool-id uint))
    (match (map-get? liquidity-pools { pool-id: pool-id })
        pool (some {
            price-a-to-b: (/ (* (get token-b-reserve pool) u1000000) (get token-a-reserve pool)),
            price-b-to-a: (/ (* (get token-a-reserve pool) u1000000) (get token-b-reserve pool)),
            reserve-a: (get token-a-reserve pool),
            reserve-b: (get token-b-reserve pool)
        })
        none
    )
)

;; Emergency Functions
(define-public (emergency-withdraw)
    (begin
        (asserts! (is-owner) err-owner-only)
        (asserts! (var-get contract-paused) err-unauthorized)
        (ok true)
    )
)