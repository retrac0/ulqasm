; tests/library.lisp -- Tier 1 prelude additions, cxr primitives, number<->string,
; and #x hex literals. (Higher-order args are always lambdas/prelude predicates:
; primitives like + are operator-position only and raise if used as values.)
(test-begin "library")

; --- cxr primitives (assembly: primops.s) ---
(assert "cadr"   (cadr   (list 1 2 3))     2)
(assert "caddr"  (caddr  (list 1 2 3))     3)
(assert "cadddr" (cadddr (list 1 2 3 4))   4)
(assert "cddr"   (cddr   (list 1 2 3 4))   (list 3 4))
(assert "caar"   (caar   (list (list 1 2) 3))   1)
(assert "cdar"   (cdar   (list (list 1 2) 3))   (list 2))
(assert "cdddr"  (cdddr  (list 1 2 3 4 5))      (list 4 5))

; --- equal? ---
(assert "equal-list" (equal? (list 1 2 3) (list 1 2 3)) true)
(assert "equal-nest" (equal? (list 1 (list 2 3)) (list 1 (list 2 3))) true)
(assert "equal-diff" (equal? (list 1 2) (list 1 3)) nil)

; --- memv / assv ---
(assert "memv"  (memv 2 (list 1 2 3)) (list 2 3))
(assert "assv"  (assv 2 (list (cons 1 10) (cons 2 20))) (cons 2 20))

; --- take / drop / last / last-pair ---
(assert "take"      (take (list 1 2 3 4 5) 2) (list 1 2))
(assert "drop"      (drop (list 1 2 3 4 5) 2) (list 3 4 5))
(assert "last"      (last (list 1 2 3)) 3)
(assert "last-pair" (last-pair (list 1 2 3)) (list 3))

; --- filter / remove / find / count ---
(assert "filter"    (filter even? (list 1 2 3 4 5 6)) (list 2 4 6))
(assert "remove"    (remove even? (list 1 2 3 4 5 6)) (list 1 3 5))
(assert "find"      (find even? (list 1 3 4 5)) 4)
(assert "find-none" (find even? (list 1 3 5)) nil)
(assert "count"     (count even? (list 1 2 3 4)) 2)

; --- any / every ---
(assert "any-yes"   (any even? (list 1 3 4)) true)
(assert "any-no"    (any even? (list 1 3 5)) nil)
(assert "every-yes" (every even? (list 2 4 6)) true)
(assert "every-no"  (every even? (list 2 4 5)) nil)

; --- reduce / append-map / flatten ---
(assert "reduce"     (reduce (lambda (a b) (+ a b)) 0 (list 1 2 3 4)) 10)
(assert "append-map" (append-map (lambda (x) (list x x)) (list 1 2)) (list 1 1 2 2))
(assert "flatten"    (flatten (list 1 (list 2 (list 3 4)) 5)) (list 1 2 3 4 5))

; --- range / iota ---
(assert "iota"  (iota 4) (list 0 1 2 3))
(assert "range" (range 2 5) (list 2 3 4))

; --- n-ary append / max / min, improved reverse ---
(assert "append3"  (append (list 1) (list 2) (list 3 4)) (list 1 2 3 4))
(assert "append0"  (append) nil)
(assert "append1"  (append (list 1 2)) (list 1 2))
(assert "max3"     (max 3 7 2) 7)
(assert "min3"     (min 3 7 2) 2)
(assert "max1"     (max 5) 5)
(assert "reverse"  (reverse (list 1 2 3)) (list 3 2 1))

; --- number->string ---
(assert "n->s-pos"  (number->string 123) "123")
(assert "n->s-zero" (number->string 0) "0")
(assert "n->s-neg"  (number->string -45) "-45")
; radix argument (digits >9 are lowercase)
(assert "n->s-hex"         (number->string 255 16) "ff")
(assert "n->s-hex-big"     (number->string 4096 16) "1000")
(assert "n->s-bin"         (number->string 5 2) "101")
(assert "n->s-oct"         (number->string 15 8) "17")
(assert "n->s-hex-neg"     (number->string -16 16) "-10")
(assert "n->s-roundtrip16" (string->number (number->string 6699 16) 16) 6699)

; --- string->number ---
(assert "s->n-pos"       (string->number "123") 123)
(assert "s->n-neg"       (string->number "-45") -45)
(assert "s->n-bad"       (string->number "1a") nil)
(assert "s->n-empty"     (string->number "") nil)
(assert "s->n-roundtrip" (string->number (number->string 6789)) 6789)
; radix argument + #x/#b/#o/#d prefix (prefix overrides the radix arg)
(assert "s->n-radix16"     (string->number "ff" 16) 255)
(assert "s->n-radix2"      (string->number "101" 2) 5)
(assert "s->n-radix8"      (string->number "17" 8) 15)
(assert "s->n-prefix-x"    (string->number "#xff") 255)
(assert "s->n-prefix-b"    (string->number "#b101") 5)
(assert "s->n-prefix-o"    (string->number "#o17") 15)
(assert "s->n-prefix-neg"  (string->number "#x-10") -16)
(assert "s->n-prefix-wins" (string->number "#xff" 10) 255)
(assert "s->n-radix-bad"   (string->number "ff" 10) nil)

; --- #x hex literals (reader.s) ---
(assert "hex-lower"   #xff 255)
(assert "hex-upper"   #xFF 255)
(assert "hex-mixed"   #x1A2b 6699)
(assert "hex-big"     #x1000 4096)
(assert "hex-neg"     #x-10 -16)
(assert "hex-in-expr" (+ #x10 1) 17)

(test-end "library")
