;; BookDAO - Blockchain Library DAO
;; A decentralized autonomous organization for community-driven book sharing

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ALREADY-EXISTS (err u101))
(define-constant ERR-NOT-FOUND (err u102))
(define-constant ERR-INVALID-PARAMS (err u103))
(define-constant ERR-INSUFFICIENT-FUNDS (err u104))
(define-constant ERR-BOOK-NOT-AVAILABLE (err u105))
(define-constant ERR-BOOK-ALREADY-RETURNED (err u106))
(define-constant ERR-NOT-MEMBER (err u107))
(define-constant ERR-PROPOSAL-EXPIRED (err u108))
(define-constant ERR-ALREADY-VOTED (err u109))
(define-constant ERR-INVALID-VOTE (err u110))

(define-constant MEMBERSHIP-FEE u1000000) ;; 1 STX
(define-constant LATE-FEE-PER-DAY u100000) ;; 0.1 STX per day
(define-constant BORROWING-PERIOD u2016) ;; ~2 weeks in blocks
(define-constant VOTING-PERIOD u4032) ;; ~4 weeks in blocks
(define-constant MIN-REPUTATION u10)

;; Data Variables
(define-data-var next-book-id uint u1)
(define-data-var next-proposal-id uint u1)
(define-data-var total-members uint u0)
(define-data-var treasury-balance uint u0)

;; Data Maps

;; Member data structure
(define-map members principal {
    joined-at: uint,
    reputation: uint,
    books-borrowed: uint,
    books-added: uint,
    active-loans: uint,
    total-fees-paid: uint
})

;; Book data structure
(define-map books uint {
    title: (string-ascii 100),
    author: (string-ascii 100),
    isbn: (string-ascii 20),
    genre: (string-ascii 50),
    added-by: principal,
    added-at: uint,
    available: bool,
    total-borrows: uint,
    current-borrower: (optional principal)
})

;; Active loans tracking
(define-map loans {book-id: uint, borrower: principal} {
    borrowed-at: uint,
    due-date: uint,
    returned: bool,
    late-fees: uint
})

;; Proposal system for DAO governance
(define-map proposals uint {
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposer: principal,
    created-at: uint,
    voting-ends: uint,
    yes-votes: uint,
    no-votes: uint,
    executed: bool,
    proposal-type: (string-ascii 20) ;; "book-purchase", "rule-change", "treasury"
})

;; Vote tracking
(define-map votes {proposal-id: uint, voter: principal} {
    vote: bool, ;; true for yes, false for no
    voted-at: uint
})

;; Member activity tracking for reputation
(define-map member-activity principal {
    last-activity: uint,
    books-returned-on-time: uint,
    books-returned-late: uint,
    proposals-created: uint,
    votes-cast: uint
})

;; Book search index by title
(define-map book-by-title (string-ascii 100) uint)

;; Public Functions

;; Register as a DAO member
(define-public (register-member)
    (let (
        (caller tx-sender)
        (current-block burn-block-height)
    )
        (asserts! (is-none (map-get? members caller)) ERR-ALREADY-EXISTS)
        (try! (stx-transfer? MEMBERSHIP-FEE caller CONTRACT-OWNER))
        
        (map-set members caller {
            joined-at: current-block,
            reputation: u50, ;; Starting reputation
            books-borrowed: u0,
            books-added: u0,
            active-loans: u0,
            total-fees-paid: MEMBERSHIP-FEE
        })
        
        (map-set member-activity caller {
            last-activity: current-block,
            books-returned-on-time: u0,
            books-returned-late: u0,
            proposals-created: u0,
            votes-cast: u0
        })
        
        (var-set total-members (+ (var-get total-members) u1))
        (var-set treasury-balance (+ (var-get treasury-balance) MEMBERSHIP-FEE))
        
        (ok true)
    )
)

;; Add a new book to the library
(define-public (add-book (title (string-ascii 100)) (author (string-ascii 100)) 
                        (isbn (string-ascii 20)) (genre (string-ascii 50)))
    (let (
        (caller tx-sender)
        (book-id (var-get next-book-id))
        (current-block burn-block-height)
        (member-data (unwrap! (map-get? members caller) ERR-NOT-MEMBER))
    )
        ;; Validate input
        (asserts! (> (len title) u0) ERR-INVALID-PARAMS)
        (asserts! (> (len author) u0) ERR-INVALID-PARAMS)
        (asserts! (is-none (map-get? book-by-title title)) ERR-ALREADY-EXISTS)
        
        ;; Add book
        (map-set books book-id {
            title: title,
            author: author,
            isbn: isbn,
            genre: genre,
            added-by: caller,
            added-at: current-block,
            available: true,
            total-borrows: u0,
            current-borrower: none
        })
        
        ;; Update book search index
        (map-set book-by-title title book-id)
        
        ;; Update member stats and reputation
        (map-set members caller (merge member-data {
            books-added: (+ (get books-added member-data) u1),
            reputation: (+ (get reputation member-data) u10)
        }))
        
        ;; Update activity
        (update-member-activity caller)
        
        (var-set next-book-id (+ book-id u1))
        
        (ok book-id)
    )
)

;; Borrow a book
(define-public (borrow-book (book-id uint))
    (let (
        (caller tx-sender)
        (current-block burn-block-height)
        (book-data (unwrap! (map-get? books book-id) ERR-NOT-FOUND))
        (member-data (unwrap! (map-get? members caller) ERR-NOT-MEMBER))
        (due-date (+ current-block BORROWING-PERIOD))
    )
        ;; Check if book is available
        (asserts! (get available book-data) ERR-BOOK-NOT-AVAILABLE)
        
        ;; Check member reputation
        (asserts! (>= (get reputation member-data) MIN-REPUTATION) ERR-NOT-AUTHORIZED)
        
        ;; Update book status
        (map-set books book-id (merge book-data {
            available: false,
            current-borrower: (some caller),
            total-borrows: (+ (get total-borrows book-data) u1)
        }))
        
        ;; Create loan record
        (map-set loans {book-id: book-id, borrower: caller} {
            borrowed-at: current-block,
            due-date: due-date,
            returned: false,
            late-fees: u0
        })
        
        ;; Update member stats
        (map-set members caller (merge member-data {
            books-borrowed: (+ (get books-borrowed member-data) u1),
            active-loans: (+ (get active-loans member-data) u1)
        }))
        
        ;; Update activity
        (update-member-activity caller)
        
        (ok due-date)
    )
)

;; Return a book
(define-public (return-book (book-id uint))
    (let (
        (caller tx-sender)
        (current-block burn-block-height)
        (book-data (unwrap! (map-get? books book-id) ERR-NOT-FOUND))
        (loan-key {book-id: book-id, borrower: caller})
        (loan-data (unwrap! (map-get? loans loan-key) ERR-NOT-FOUND))
        (member-data (unwrap! (map-get? members caller) ERR-NOT-MEMBER))
        (activity-data (unwrap! (map-get? member-activity caller) ERR-NOT-FOUND))
    )
        ;; Check if already returned
        (asserts! (not (get returned loan-data)) ERR-BOOK-ALREADY-RETURNED)
        
        ;; Calculate late fees if overdue
        (let (
            (is-late (> current-block (get due-date loan-data)))
            (days-late (if is-late 
                         (/ (- current-block (get due-date loan-data)) u144) ;; ~144 blocks per day
                         u0))
            (late-fee (* days-late LATE-FEE-PER-DAY))
        )
            ;; Charge late fee if applicable
            (if (> late-fee u0)
                (begin
                    (try! (stx-transfer? late-fee caller CONTRACT-OWNER))
                    (var-set treasury-balance (+ (var-get treasury-balance) late-fee))
                )
                true
            )
            
            ;; Update loan record
            (map-set loans loan-key (merge loan-data {
                returned: true,
                late-fees: late-fee
            }))
            
            ;; Update book availability
            (map-set books book-id (merge book-data {
                available: true,
                current-borrower: none
            }))
            
            ;; Update member stats
            (map-set members caller (merge member-data {
                active-loans: (- (get active-loans member-data) u1),
                total-fees-paid: (+ (get total-fees-paid member-data) late-fee),
                reputation: (if is-late 
                           (if (>= (get reputation member-data) u5) (- (get reputation member-data) u5) u0)
                           (+ (get reputation member-data) u5))
            }))
            
            ;; Update activity tracking
            (map-set member-activity caller (merge activity-data {
                last-activity: current-block,
                books-returned-on-time: (if is-late (get books-returned-on-time activity-data) (+ (get books-returned-on-time activity-data) u1)),
                books-returned-late: (if is-late (+ (get books-returned-late activity-data) u1) (get books-returned-late activity-data))
            }))
            
            (ok late-fee)
        )
    )
)

;; Create a governance proposal
(define-public (create-proposal (title (string-ascii 100)) (description (string-ascii 500)) 
                               (proposal-type (string-ascii 20)))
    (let (
        (caller tx-sender)
        (current-block burn-block-height)
        (proposal-id (var-get next-proposal-id))
        (member-data (unwrap! (map-get? members caller) ERR-NOT-MEMBER))
        (activity-data (unwrap! (map-get? member-activity caller) ERR-NOT-FOUND))
        (voting-ends (+ current-block VOTING-PERIOD))
    )
        ;; Check member reputation for proposal creation
        (asserts! (>= (get reputation member-data) u100) ERR-NOT-AUTHORIZED)
        (asserts! (> (len title) u0) ERR-INVALID-PARAMS)
        
        ;; Create proposal
        (map-set proposals proposal-id {
            title: title,
            description: description,
            proposer: caller,
            created-at: current-block,
            voting-ends: voting-ends,
            yes-votes: u0,
            no-votes: u0,
            executed: false,
            proposal-type: proposal-type
        })
        
        ;; Update member activity
        (map-set member-activity caller (merge activity-data {
            last-activity: current-block,
            proposals-created: (+ (get proposals-created activity-data) u1)
        }))
        
        (var-set next-proposal-id (+ proposal-id u1))
        
        (ok proposal-id)
    )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
    (let (
        (caller tx-sender)
        (current-block burn-block-height)
        (proposal-data (unwrap! (map-get? proposals proposal-id) ERR-NOT-FOUND))
        (member-data (unwrap! (map-get? members caller) ERR-NOT-MEMBER))
        (activity-data (unwrap! (map-get? member-activity caller) ERR-NOT-FOUND))
        (vote-key {proposal-id: proposal-id, voter: caller})
    )
        ;; Check if proposal is still active
        (asserts! (<= current-block (get voting-ends proposal-data)) ERR-PROPOSAL-EXPIRED)
        
        ;; Check if already voted
        (asserts! (is-none (map-get? votes vote-key)) ERR-ALREADY-VOTED)
        
        ;; Check member reputation for voting
        (asserts! (>= (get reputation member-data) MIN-REPUTATION) ERR-NOT-AUTHORIZED)
        
        ;; Record vote
        (map-set votes vote-key {
            vote: vote,
            voted-at: current-block
        })
        
        ;; Update proposal vote counts
        (map-set proposals proposal-id (merge proposal-data {
            yes-votes: (if vote (+ (get yes-votes proposal-data) u1) (get yes-votes proposal-data)),
            no-votes: (if vote (get no-votes proposal-data) (+ (get no-votes proposal-data) u1))
        }))
        
        ;; Update member activity and reputation
        (map-set member-activity caller (merge activity-data {
            last-activity: current-block,
            votes-cast: (+ (get votes-cast activity-data) u1)
        }))
        
        (map-set members caller (merge member-data {
            reputation: (+ (get reputation member-data) u2) ;; Small reputation boost for voting
        }))
        
        (ok true)
    )
)

;; Read-Only Functions

;; Get book details
(define-read-only (get-book (book-id uint))
    (map-get? books book-id)
)

;; Get member details
(define-read-only (get-member (member principal))
    (map-get? members member)
)

;; Get member activity
(define-read-only (get-member-activity (member principal))
    (map-get? member-activity member)
)

;; Get loan details
(define-read-only (get-loan (book-id uint) (borrower principal))
    (map-get? loans {book-id: book-id, borrower: borrower})
)

;; Get proposal details
(define-read-only (get-proposal (proposal-id uint))
    (map-get? proposals proposal-id)
)

;; Check if user has voted on proposal
(define-read-only (has-voted (proposal-id uint) (voter principal))
    (is-some (map-get? votes {proposal-id: proposal-id, voter: voter}))
)

;; Get vote details
(define-read-only (get-vote (proposal-id uint) (voter principal))
    (map-get? votes {proposal-id: proposal-id, voter: voter})
)

;; Search book by title
(define-read-only (find-book-by-title (title (string-ascii 100)))
    (match (map-get? book-by-title title)
        book-id (map-get? books book-id)
        none
    )
)

;; Get DAO statistics
(define-read-only (get-dao-stats)
    {
        total-members: (var-get total-members),
        total-books: (- (var-get next-book-id) u1),
        total-proposals: (- (var-get next-proposal-id) u1),
        treasury-balance: (var-get treasury-balance)
    }
)

;; Check if address is a member
(define-read-only (is-member (address principal))
    (is-some (map-get? members address))
)

;; Get available books count
(define-read-only (get-available-books-count)
    ;; This would require iteration in a real implementation
    ;; For now, return a placeholder
    u0
)

;; Private Functions

;; Update member activity timestamp
(define-private (update-member-activity (member principal))
    (match (map-get? member-activity member)
        activity-data 
            (map-set member-activity member (merge activity-data {
                last-activity: burn-block-height
            }))
        ;; Create new activity record if doesn't exist
        (map-set member-activity member {
            last-activity: burn-block-height,
            books-returned-on-time: u0,
            books-returned-late: u0,
            proposals-created: u0,
            votes-cast: u0
        })
    )
)

;; Calculate reputation score based on activity
(define-private (calculate-reputation (member principal))
    (match (map-get? member-activity member)
        activity-data
            (let (
                (on-time-bonus (* (get books-returned-on-time activity-data) u5))
                (late-penalty (* (get books-returned-late activity-data) u3))
                (proposal-bonus (* (get proposals-created activity-data) u15))
                (vote-bonus (* (get votes-cast activity-data) u2))
            )
                (+ on-time-bonus proposal-bonus vote-bonus)
            )
        u0
    )
)
