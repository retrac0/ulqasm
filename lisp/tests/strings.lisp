; tests/strings.lisp -- reader sugar for character and string literals.
; Characters are fixnums (MacLisp overloading); strings are quoted lists of
; fixnum-chars, so they self-evaluate in operand position.

(test-begin 'strings)

; --- character literals: #\X is the fixnum char code -----------------------
(assert 'char-A         #\A 65)
(assert 'char-digit     #\0 48)
(assert 'char-lparen    #\( 40)
(assert 'char-bslash    #\\ 92)
(assert 'char-space     #\space 32)
(assert 'char-newline   #\newline 10)
(assert 'char-tab       #\tab 9)
(assert 'char-return    #\return 13)
(assert 'char-delete    #\delete 127)

; --- string literals: "..." is a (quote (c ...)) list of fixnums -----------
(assert 'str-hi         "hi" (list 104 105))
(assert 'str-empty      "" nil)
(assert 'str-len        (length "abc") 3)
(assert 'str-car        (car "AB") 65)
(assert 'str-esc-nl     "a\nb" (list 97 10 98))
(assert 'str-esc-tab    "a\tb" (list 97 9 98))
(assert 'str-esc-quote  "x\"y" (list 120 34 121))
(assert 'str-esc-bslash "a\\b" (list 97 92 98))

; --- write-string: emit a fixnum-char list (returns nil, no output here) ----
(assert 'ws-nil         (write-string "") nil)

(test-end 'strings)
