; tests/readlib.lisp -- the Lisp reader (reader.lisp) and printer (printer.lisp).
;
; Parity is checked hermetically with read-from-string: the input text is read by
; the ASSEMBLY reader (when this file loads) into a char list, then re-read by the
; LISP reader; the expected value on the right is likewise produced by the asm
; reader -- so each assertion is "asm-read source == lisp-read source".  Printer
; checks compare write-to-string output (a char list) against the expected text
; (itself a char list, i.e. a "string" literal).
;
; Reader errors (unclosed list, stray ')', bad #) correctly RAISE -- verified by
; hand; they are not asserted here because this interpreter's guard is a resumable
; handler that only behaves as an unwinding catch when raise sits in tail position
; relative to the guard body, which a recursive-descent reader cannot guarantee.

(test-begin 'lisp-reader)

; --- atoms ---
(assert 'r-int     (read-from-string "42") 42)
(assert 'r-negint  (read-from-string "-5") -5)
(assert 'r-zero    (read-from-string "0") 0)
(assert 'r-sym     (read-from-string "foo") (quote foo))
(assert 'r-minus   (read-from-string "-") (quote -))
(assert 'r-plus    (read-from-string "+") (quote +))
(assert 'r-nil     (read-from-string "nil") nil)
(assert 'r-true    (read-from-string "true") true)

; --- lists ---
(assert 'r-empty   (read-from-string "()") nil)
(assert 'r-list    (read-from-string "(a b c)") (quote (a b c)))
(assert 'r-nested  (read-from-string "(a (b c) d)") (quote (a (b c) d)))
(assert 'r-nums    (read-from-string "(1 2 3)") (quote (1 2 3)))
(assert 'r-mixed   (read-from-string "(foo 1 (bar 2))") (quote (foo 1 (bar 2))))

; --- quote ---
(assert 'r-quote   (read-from-string "'a") (quote (quote a)))
(assert 'r-quotel  (read-from-string "'(a b)") (quote (quote (a b))))

; --- dotted pairs ---
(assert 'r-dot     (read-from-string "(a . b)") (quote (a . b)))
(assert 'r-dot2    (read-from-string "(a b . c)") (quote (a b . c)))

; --- "..." strings read as the self-evaluating FORM (quote (code ...)), exactly
;     as re_string builds it; the expected is that form as data (an extra quote).
;     Inputs are code lists to avoid nested string escaping: 34=" 92=\ 97=a 98=b
;     110=n ---
(assert 'r-str     (read-from-string (list 34 97 98 34)) (quote (quote (97 98))))
(assert 'r-stresc  (read-from-string (list 34 97 92 110 98 34)) (quote (quote (97 10 98))))
(assert 'r-stremp  (read-from-string (list 34 34)) (quote (quote nil)))

; --- #\ char literals (single and named) ---
(assert 'r-char    (read-from-string "#\\A") 65)
(assert 'r-charlp  (read-from-string "#\\(") 40)
(assert 'r-charsp  (read-from-string "#\\space") 32)
(assert 'r-charnl  (read-from-string "#\\newline") 10)
(assert 'r-chartab (read-from-string "#\\tab") 9)

; --- #x / #X hex ---
(assert 'r-hex     (read-from-string "#x1f") 31)
(assert 'r-hexup   (read-from-string "#XFF") 255)
(assert 'r-hexneg  (read-from-string "#x-10") -16)

; --- #; datum comment ---
(assert 'r-dcom    (read-from-string "#;ignored kept") (quote kept))

; --- comments, whitespace, multi-line spanning ---
(assert 'r-comment (read-from-string "  foo ; trailing") (quote foo))
(assert 'r-span    (read-from-string "(a\n b\n c)") (quote (a b c)))

; --- end of input ---
(assert 'r-eof     (eof-object? (read-from-string "")) true)

(test-end 'lisp-reader)

(test-begin 'lisp-printer)

(assert 'w-int    (write-to-string 42) "42")
(assert 'w-neg    (write-to-string -5) "-5")
(assert 'w-zero   (write-to-string 0) "0")
(assert 'w-sym    (write-to-string (quote foo)) "foo")
(assert 'w-nil    (write-to-string nil) "nil")
(assert 'w-list   (write-to-string (quote (a b c))) "(a b c)")
(assert 'w-nested (write-to-string (quote (a (b c) d))) "(a (b c) d)")
(assert 'w-dot    (write-to-string (quote (a . b))) "(a . b)")
(assert 'w-nums   (write-to-string (quote (1 2 3))) "(1 2 3)")
(assert 'w-mixed  (write-to-string (quote (foo 1 (bar 2)))) "(foo 1 (bar 2))")

; --- read then write yields the canonical text ---
(assert 'rt-1 (write-to-string (read-from-string "(a b c)")) "(a b c)")
(assert 'rt-2 (write-to-string (read-from-string "(1 (2 3) 4)")) "(1 (2 3) 4)")
(assert 'rt-3 (read-from-string "(1 (2 3) 4)") (quote (1 (2 3) 4)))

(test-end 'lisp-printer)

nil
