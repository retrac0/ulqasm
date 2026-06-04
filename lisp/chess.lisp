; chess.lisp -- a small minimax chess engine for the typed Lisp interpreter.
;
; This file is a LIBRARY: loading it defines the engine but runs nothing. Load
; it and then call an entry point at the REPL.  Two ways in:
;
;     make -C lisp chess        ; load the engine, then read moves from the REPL
;     make -C lisp chess-demo   ; non-interactive: tactics puzzles + a self-play
;
; Interactive session (moves use the engine's own coordinate notation, e2e4):
;
;     (new-game)                ; reset to the start position, White to move
;     (move "e2e4")             ; play a move for the side to move (errors if illegal)
;     (engine-move 3)           ; let the engine answer (search depth 3)
;     (move "g8f6") ...         ; and so on, alternating as you like
;
; The interpreter has only 30-bit fixnums and four data types (nil, symbol,
; fixnum, cons) -- no vectors, no strings, no floats.  So the board is a sparse
; ASSOCIATION LIST of (square . piece): at most ~32 entries, which is cheaper to
; scan than 64 squares and trivial to copy functionally for make-move.
;
;   piece encoding   white > 0, black < 0, empty = 0
;                    |piece| : 1=pawn 2=knight 3=bishop 4=rook 5=queen 6=king
;   square encoding  sq = rank*8 + file,  rank 0 = White's first rank (a1 = 0)
;   side             +1 = White to move, -1 = Black to move (a sign multiplier)
;
; Search is negamax with alpha-beta pruning.  There is no separate "is the king
; in check / is this move legal" test: moves are PSEUDO-LEGAL, and capturing the
; opposing king scores +MATE.  A move that leaves your own king en prise is
; therefore answered by the opponent capturing it, so any search of depth >= 2
; avoids it -- this is the classic tiny-engine way to get checkmate for free.
;
; Omitted (kept "simple"): castling, en passant, under-promotion (pawns auto-
; promote to a queen), the fifty-move and repetition draw rules.
;
; The bare REPL does not load prelude.lisp, so this file is self-contained.

; ---------------------------------------------------------------------------
; tiny library (we avoid the prelude so the demo runs standalone)
; ---------------------------------------------------------------------------

(define write-string (lambda (s)
  (cond ((null? s) nil)
        (else (begin (putc (car s)) (write-string (cdr s)))))))

; ---------------------------------------------------------------------------
; squares
; ---------------------------------------------------------------------------

(define sqr  (lambda (r f) (+ (* r 8) f)))   ; rank,file -> square
(define sq-r (lambda (sq) (quotient sq 8)))  ; square -> rank
(define sq-f (lambda (sq) (mod sq 8)))       ; square -> file
(define onboard? (lambda (r f)
  (and (>= r 0) (< r 8) (>= f 0) (< f 8))))

; ---------------------------------------------------------------------------
; board access (board = list of (square . piece))
; ---------------------------------------------------------------------------

(define piece-at (lambda (bd sq)             ; piece on sq, or 0 if empty
  (cond ((null? bd) 0)
        ((= (car (car bd)) sq) (cdr (car bd)))
        (else (piece-at (cdr bd) sq)))))

(define remove-sq (lambda (bd sq)            ; board with sq vacated
  (cond ((null? bd) nil)
        ((= (car (car bd)) sq) (cdr bd))
        (else (cons (car bd) (remove-sq (cdr bd) sq))))))

(define promote (lambda (p to)               ; pawn reaching the far rank -> queen
  (cond ((and (= p  1) (= (sq-r to) 7))  5)
        ((and (= p -1) (= (sq-r to) 0)) -5)
        (else p))))

(define make-move (lambda (bd from to)       ; apply a (from . to) move, functionally
  (let ((p (piece-at bd from)))
    (cons (cons to (promote p to))
          (remove-sq (remove-sq bd from) to)))))

(define has-king? (lambda (bd k)             ; is king piece k still on the board?
  (cond ((null? bd) nil)
        ((= (cdr (car bd)) k) true)
        (else (has-king? (cdr bd) k)))))

; ---------------------------------------------------------------------------
; evaluation -- material balance, White-positive, then made relative to side
; ---------------------------------------------------------------------------

(define pval (lambda (ty)                     ; centipawn value of |piece|
  (cond ((= ty 1) 100) ((= ty 2) 320) ((= ty 3) 330)
        ((= ty 4) 500) ((= ty 5) 900) ((= ty 6) 20000) (else 0))))

; A small positional term so play is recognisable instead of random among equal-
; material moves: reward central control and developed/advanced pieces.  Computed
; arithmetically (no piece-square tables, which would need O(n) list lookups).
; Weights are tiny next to pval, so material always dominates a real tactic.
(define cdist (lambda (x) (if (< x (- 7 x)) x (- 7 x))))   ; 0 at an edge .. 3 at center

(define pos-bonus (lambda (p r f)             ; White-positive positional nudge
  (let ((ty (if (> p 0) p (- 0 p)))
        (c  (+ (cdist r) (cdist f))))         ; centrality 0..6
    (let ((b (cond ((= ty 1) (+ c (* 2 (if (> p 0) r (- 7 r)))))  ; pawn: center + advance
                   ((= ty 2) (* c 4))                            ; knight: loves the center
                   ((= ty 3) (* c 3))                            ; bishop
                   ((= ty 4) c)                                  ; rook
                   ((= ty 5) c)                                  ; queen
                   ((= ty 6) (* c -2))                           ; king: keep to the edge
                   (else 0))))
      (if (> p 0) b (- 0 b))))))

(define eval-board (lambda (bd)               ; material + positional, White minus Black
  (cond ((null? bd) 0)
        (else (let ((sq (car (car bd))) (p (cdr (car bd))))
                (+ (if (> p 0) (pval p) (- 0 (pval (- 0 p))))
                   (pos-bonus p (sq-r sq) (sq-f sq))
                   (eval-board (cdr bd))))))))

; ---------------------------------------------------------------------------
; move generation (pseudo-legal); moves accumulate as (from . to) onto acc
; ---------------------------------------------------------------------------

(define knight-dirs '((2 . 1) (2 . -1) (-2 . 1) (-2 . -1)
                      (1 . 2) (1 . -2) (-1 . 2) (-1 . -2)))
(define king-dirs   '((1 . 0) (-1 . 0) (0 . 1) (0 . -1)
                      (1 . 1) (1 . -1) (-1 . 1) (-1 . -1)))
(define bishop-dirs '((1 . 1) (1 . -1) (-1 . 1) (-1 . -1)))
(define rook-dirs   '((1 . 0) (-1 . 0) (0 . 1) (0 . -1)))

; one-step movers (knight, king): target must be empty or an enemy
(define gen-jumps (lambda (bd from r f dirs side acc)
  (cond ((null? dirs) acc)
        (else
          (let ((nr (+ r (car (car dirs)))) (nf (+ f (cdr (car dirs)))))
            (gen-jumps bd from r f (cdr dirs) side
              (if (and (onboard? nr nf)
                       (<= (* (piece-at bd (sqr nr nf)) side) 0))
                  (cons (cons from (sqr nr nf)) acc)
                  acc)))))))

; ray in one direction: glide over empties, take the first enemy, then stop
(define gen-ray (lambda (bd from r f dr df side acc)
  (let ((nr (+ r dr)) (nf (+ f df)))
    (cond ((not (onboard? nr nf)) acc)
          (else
            (let ((tp (piece-at bd (sqr nr nf))))
              (cond ((= tp 0)
                     (gen-ray bd from nr nf dr df side
                       (cons (cons from (sqr nr nf)) acc)))
                    ((< (* tp side) 0)
                     (cons (cons from (sqr nr nf)) acc))
                    (else acc))))))))

(define gen-slides (lambda (bd from r f dirs side acc)
  (cond ((null? dirs) acc)
        (else (gen-slides bd from r f (cdr dirs) side
                (gen-ray bd from r f (car (car dirs)) (cdr (car dirs)) side acc))))))

; pawn: one/two forward to empty squares; diagonal only onto enemies
(define pawn-cap (lambda (bd from r1 cf side acc)
  (if (and (onboard? r1 cf) (< (* (piece-at bd (sqr r1 cf)) side) 0))
      (cons (cons from (sqr r1 cf)) acc)
      acc)))

(define gen-pawn (lambda (bd from r f side acc)
  (let ((r1 (+ r side)))
    (let ((acc1 (if (and (onboard? r1 f) (= (piece-at bd (sqr r1 f)) 0))
                    (cons (cons from (sqr r1 f)) acc) acc)))
      (let ((acc2 (if (and (= (piece-at bd (sqr r1 f)) 0)
                           (or (and (= side  1) (= r 1))
                               (and (= side -1) (= r 6)))
                           (= (piece-at bd (sqr (+ r (* 2 side)) f)) 0))
                      (cons (cons from (sqr (+ r (* 2 side)) f)) acc1) acc1)))
        (pawn-cap bd from r1 (+ f 1) side
          (pawn-cap bd from r1 (- f 1) side acc2)))))))

(define gen-piece (lambda (bd sq p side acc)
  (let ((r (sq-r sq)) (f (sq-f sq)) (ty (if (> p 0) p (- 0 p))))
    (cond ((= ty 1) (gen-pawn   bd sq r f side acc))
          ((= ty 2) (gen-jumps  bd sq r f knight-dirs side acc))
          ((= ty 6) (gen-jumps  bd sq r f king-dirs   side acc))
          ((= ty 3) (gen-slides bd sq r f bishop-dirs side acc))
          ((= ty 4) (gen-slides bd sq r f rook-dirs   side acc))
          ((= ty 5) (gen-slides bd sq r f king-dirs   side acc))
          (else acc)))))

; walk the board; emit every pseudo-legal move for `side`
(define gen-all (lambda (entries bd side acc)
  (cond ((null? entries) acc)
        (else
          (let ((sq (car (car entries))) (p (cdr (car entries))))
            (gen-all (cdr entries) bd side
              (if (> (* p side) 0) (gen-piece bd sq p side acc) acc)))))))

(define moves-for (lambda (bd side) (gen-all bd bd side nil)))

; ---------------------------------------------------------------------------
; negamax + alpha-beta
; ---------------------------------------------------------------------------

(define MATE 1000000)

(define negamax (lambda (bd side depth alpha beta)
  (cond
    ((not (has-king? bd (* -6 side))) MATE)        ; opponent king captured: win
    ((not (has-king? bd (*  6 side))) (- 0 MATE))  ; own king captured: loss
    ((= depth 0) (* (eval-board bd) side))           ; leaf: relative material
    (else
      (let ((moves (moves-for bd side)))
        (if (null? moves)
            (* (eval-board bd) side)
            (nm-loop bd moves side depth alpha beta (- 0 MATE))))))))

(define nm-loop (lambda (bd moves side depth alpha beta best)
  (if (null? moves)
      best
      (let* ((m (car moves))
             (score (- 0 (negamax (make-move bd (car m) (cdr m))
                                  (- 0 side) (- depth 1) (- 0 beta) (- 0 alpha))))
             (nbest (if (> score best) score best))
             (nalpha (if (> nbest alpha) nbest alpha)))
        (if (>= nalpha beta)
            nbest
            (nm-loop bd (cdr moves) side depth nalpha beta nbest))))))

; Choose the highest-scoring root move (nil if none).  Among moves that tie on
; the searched score -- common with a thin eval, e.g. most opening moves -- break
; the tie by the static eval of the resulting position, so the engine prefers
; the more active placement (e2e4 over h2h4) instead of whatever was generated
; first.  `bests` carries that tie-break key for the current best move.
(define best-move (lambda (bd side depth)
  (bm-loop bd (moves-for bd side) side depth (- 0 MATE) (- 0 MATE) nil)))

(define bm-loop (lambda (bd moves side depth alpha bests bestm)
  (if (null? moves)
      bestm
      (let* ((m (car moves))
             (nb (make-move bd (car m) (cdr m)))
             (score (- 0 (negamax nb (- 0 side) (- depth 1) (- 0 MATE) (- 0 alpha))))
             (stat (* (eval-board nb) side)))
        (cond ((> score alpha) (bm-loop bd (cdr moves) side depth score stat m))
              ((and (= score alpha) (> stat bests))
               (bm-loop bd (cdr moves) side depth alpha stat m))
              (else (bm-loop bd (cdr moves) side depth alpha bests bestm)))))))

; ---------------------------------------------------------------------------
; display
; ---------------------------------------------------------------------------

(define piece-char (lambda (p)
  (cond ((= p  0) #\.)
        ((= p  1) #\P) ((= p  2) #\N) ((= p  3) #\B)
        ((= p  4) #\R) ((= p  5) #\Q) ((= p  6) #\K)
        ((= p -1) #\p) ((= p -2) #\n) ((= p -3) #\b)
        ((= p -4) #\r) ((= p -5) #\q) ((= p -6) #\k)
        (else #\?))))

(define pb-col (lambda (bd r f)
  (if (> f 7) nil
      (begin (putc (piece-char (piece-at bd (sqr r f)))) (putc #\space)
             (pb-col bd r (+ f 1))))))

(define pb-row (lambda (bd r)
  (if (< r 0) nil
      (begin (putc (+ #\1 r)) (putc #\space)        ; rank label
             (pb-col bd r 0) (putc #\newline)
             (pb-row bd (- r 1))))))

(define print-board (lambda (bd)
  (begin (pb-row bd 7) (write-string "  a b c d e f g h") (putc #\newline))))

(define print-sq (lambda (sq)
  (begin (putc (+ #\a (sq-f sq))) (putc (+ #\1 (sq-r sq))))))

(define print-move (lambda (m)
  (begin (print-sq (car m)) (print-sq (cdr m)))))

; ---------------------------------------------------------------------------
; initial position
; ---------------------------------------------------------------------------

(define start-board '(
  (0 . 4) (1 . 2) (2 . 3) (3 . 5) (4 . 6) (5 . 3) (6 . 2) (7 . 4)
  (8 . 1) (9 . 1) (10 . 1) (11 . 1) (12 . 1) (13 . 1) (14 . 1) (15 . 1)
  (48 . -1) (49 . -1) (50 . -1) (51 . -1) (52 . -1) (53 . -1) (54 . -1) (55 . -1)
  (56 . -4) (57 . -2) (58 . -3) (59 . -5) (60 . -6) (61 . -3) (62 . -2) (63 . -4)))

; ---------------------------------------------------------------------------
; self-play driver -- play `n` half-moves at search `depth`, printing each
; ---------------------------------------------------------------------------

(define play (lambda (bd side n depth)
  (if (= n 0)
      (begin (write-string "-- move limit reached --") (putc #\newline) nil)
      (let ((m (best-move bd side depth)))
        (if (null? m)
            (begin (write-string "-- no legal moves --") (putc #\newline) nil)
            (begin
              (write-string (if (= side 1) "White " "Black "))
              (print-move m) (putc #\newline)
              (let ((nb (make-move bd (car m) (cdr m))))
                (print-board nb) (putc #\newline)
                (if (and (has-king? nb 6) (has-king? nb -6))
                    (play nb (- 0 side) (- n 1) depth)
                    (begin (write-string "-- king captured: game over --")
                           (putc #\newline) nil)))))))))

; ---------------------------------------------------------------------------
; demo -- two tactics puzzles, then a short self-play opening
; ---------------------------------------------------------------------------

; White: Ra1, Kc1; Black: Kg8 boxed in by its own f7/g7/h7 pawns.  Ra1-a8 is
; mate (every Black reply leaves the king capturable), which the king-capture
; search sees at depth 3.
(define mate-board '((0 . 4) (10 . 6) (62 . -6) (53 . -1) (54 . -1) (55 . -1)))

; White Nb5 and Kg1; Black Ke8, Ra8, e7/f7 pawns.  Nb5-c7 forks the king and the
; a8-rook: Black must save the king, so White wins the rook next move.
(define fork-board '((6 . 6) (33 . 2) (60 . -6) (56 . -4) (52 . -1) (53 . -1)))

(define show-tactic (lambda (title bd depth)
  (begin (write-string title) (putc #\newline)
         (print-board bd)
         (write-string "  white to move, depth ") (display depth)
         (write-string " -> ")
         (print-move (best-move bd 1 depth)) (putc #\newline) (putc #\newline))))

(define demo (lambda ()
  (begin
    (show-tactic "[1] back-rank mate -- expect a8" mate-board 3)
    (show-tactic "[2] knight fork wins the rook -- expect c7" fork-board 3)
    (write-string "[3] self-play opening, depth 2:") (putc #\newline) (putc #\newline)
    (play start-board 1 8 2))))

; ---------------------------------------------------------------------------
; interactive play -- a mutable game you drive one move at a time
; ---------------------------------------------------------------------------
;
; The position and side to move live in two globals, so a move is a single
; building block (no REPL loop required -- alternate (move ...) / (engine-move
; ...) however you like, or wrap them in a loop later):
;
;     (new-game)            reset to the start position, White to move
;     (move "e2e4")         play a move for the side to move; errors (and leaves
;                           the game untouched) if it is illegal or malformed
;     (engine-move 3)       let the engine answer for the side to move

(define the-board start-board)   ; current position
(define the-side 1)              ; side to move: 1 = White, -1 = Black

(define file-char? (lambda (c) (and (>= c #\a) (<= c #\h))))
(define rank-char? (lambda (c) (and (>= c #\1) (<= c #\8))))
(define str-len (lambda (s) (cond ((null? s) 0) (else (+ 1 (str-len (cdr s)))))))
(define nth (lambda (s n) (cond ((= n 0) (car s)) (else (nth (cdr s) (- n 1))))))

; Parse a coordinate string ("e2e4" -- which reads as the 4-char list
; (101 50 101 52)) into a (from . to) move, or nil if it is not four
; file/rank characters.
(define parse-move (lambda (s)
  (if (not (= (str-len s) 4))
      nil
      (let ((c1 (nth s 0)) (c2 (nth s 1)) (c3 (nth s 2)) (c4 (nth s 3)))
        (if (and (file-char? c1) (rank-char? c2) (file-char? c3) (rank-char? c4))
            (cons (sqr (- c2 #\1) (- c1 #\a)) (sqr (- c4 #\1) (- c3 #\a)))
            nil)))))

(define move-member? (lambda (m moves)
  (cond ((null? moves) nil)
        ((and (= (car m) (car (car moves))) (= (cdr m) (cdr (car moves)))) true)
        (else (move-member? m (cdr moves))))))

(define legal-move? (lambda (m bd side) (move-member? m (moves-for bd side))))

(define announce (lambda ()           ; show the board and whose turn it is
  (begin (print-board the-board)
         (write-string (if (= the-side 1) "White to move." "Black to move."))
         (putc #\newline) nil)))

; (move "e2e4") -- validate against the current board and side to move, then
; commit it (updating the globals) and show the new position.  Illegal or
; malformed input raises an error and leaves the game untouched.
(define move (lambda (s)
  (let ((m (parse-move s)))
    (cond ((null? m)
           (begin (write-string "bad move: expected coordinates like e2e4")
                  (putc #\newline) (raise 'bad-move)))
          ((not (legal-move? m the-board the-side))
           (begin (write-string "illegal move for the side to move")
                  (putc #\newline) (raise 'illegal-move)))
          (else
           (begin (set! the-board (make-move the-board (car m) (cdr m)))
                  (set! the-side (- 0 the-side))
                  (announce)))))))

; (engine-move depth) -- let the engine pick and play for the side to move.
(define engine-move (lambda (depth)
  (let ((m (best-move the-board the-side depth)))
    (if (null? m)
        (begin (write-string "no legal moves for the side to move")
               (putc #\newline) nil)
        (begin (write-string "engine plays ") (print-move m) (putc #\newline)
               (set! the-board (make-move the-board (car m) (cdr m)))
               (set! the-side (- 0 the-side))
               (announce))))))

(define new-game (lambda ()           ; reset the game to the initial position
  (begin (set! the-board start-board) (set! the-side 1) (announce))))

