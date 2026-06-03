-- Tests for demos/13_protolisp.s: the self-contained, GC-free Lisp demo,
-- and the symbolic decimal-arithmetic library that runs on top of it.
module Tests.Protolisp
  ( protolispTests
  , lispDecimalTests
  ) where

import Test.Tasty (TestTree)
import Test.Tasty.HUnit (testCase)

import Tests.Helpers

protolispTests :: [TestTree]
protolispTests =
  [ testCase "quote returns its argument unevaluated" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(quote (a b c))\n" "(a b c)\n"
  , testCase "quote shorthand" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "'(a b c)\n" "(a b c)\n"
  , testCase "car" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(car '(a b c))\n" "a\n"
  , testCase "cdr" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(cdr '(a b c))\n" "(b c)\n"
  , testCase "cons builds a list" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(cons 'x '(y z))\n" "(x y z)\n"
  , testCase "cons builds a dotted pair" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(cons 'a 'b)\n" "(a . b)\n"
  , testCase "eq is identity on interned symbols" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(eq 'a 'a)\n(eq 'a 'b)\n" "t\nnil\n"
  , testCase "eq distinguishes distinct cons cells" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(eq '(a) '(a))\n" "nil\n"
  , testCase "atom" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(atom 'a)\n(atom '(a))\n" "t\nnil\n"
  , testCase "empty list reads and prints as nil" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "()\n" "nil\n"
  , testCase "cond picks the first true clause" $
      assertDemoIO "demos/13_protolisp.s" 5000000
        "(cond ((atom '(x)) 'no) (t 'yes))\n" "yes\n"
  , testCase "define and apply a lambda" $
      assertDemoIO "demos/13_protolisp.s" 5000000
        "(define id (lambda (x) x))\n(id 'hello)\n" "id\nhello\n"
  , testCase "multi-argument lambda" $
      assertDemoIO "demos/13_protolisp.s" 5000000
        "(define mk (lambda (a b) (cons a b)))\n(mk 'x 'y)\n" "mk\n(x . y)\n"
  , testCase "recursive member" $
      assertDemoIO "demos/13_protolisp.s" 20000000
        ("(define member (lambda (x l) (cond ((atom l) nil)"
          ++ " ((eq x (car l)) t) (t (member x (cdr l))))))\n"
          ++ "(member 'c '(a b c d))\n(member 'z '(a b c d))\n")
        "member\nt\nnil\n"
  , testCase "recursive append" $
      assertDemoIO "demos/13_protolisp.s" 20000000
        ("(define append (lambda (a b) (cond ((atom a) b)"
          ++ " (t (cons (car a) (append (cdr a) b))))))\n"
          ++ "(append '(a b) '(c d))\n")
        "append\n(a b c d)\n"
  , testCase "tail-recursive reverse" $
      assertDemoIO "demos/13_protolisp.s" 20000000
        ("(define rev (lambda (l acc) (cond ((atom l) acc)"
          ++ " (t (rev (cdr l) (cons (car l) acc))))))\n"
          ++ "(rev '(a b c) ())\n")
        "rev\n(c b a)\n"
  , testCase "blank line reprompts silently, EOF halts" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "'a\n\n'b\n" "a\nb\n"
  , testCase "line comments are ignored" $
      assertDemoIO "demos/13_protolisp.s" 5000000
        "; a comment\n(car '(a b)) ; trailing comment\n" "a\n"
  , testCase "an expression may span multiple input lines" $
      assertDemoIO "demos/13_protolisp.s" 5000000
        "(cons\n  'a\n  '(b c))\n" "(a b c)\n"
  ]

-- Symbolic decimal-arithmetic library (demos/decimal.lisp on 13_protolisp.s).
-- A digit is a tally list of `i`s; a number is a list of digits, MSB first.
lispDecimalTests :: [TestTree]
lispDecimalTests =
  [ testCase "plus/minus/times on symbolic digit-lists" $
      assertLispDecimal
        (unlines
          [ "(plus '((i i i i i i i)) '((i i i i i i i i)))"          -- 7 + 8
          , "(times '((i) (i i)) '((i) (i i)))"                      -- 12 * 12
          , "(eqn (plus '((i i i i i i i)) '((i i i i i i i i)))"
              ++ " '((i) (i i i i i)))"                              -- 7+8 = 15
          , "(eqn (plus '((i i) (i i i i i)) '((i i i i) (i i)))"
              ++ " '((i i i i i i) (i i i i i i i)))"                -- 25+42 = 67
          , "(eqn (plus '((i i i i i i i i i) (i i i i i i i i i))"
              ++ " '((i))) '((i) () ()))"                            -- 99+1 = 100
          , "(eqn (minus '((i i i i) (i i)) '((i i) (i i i i i)))"
              ++ " '((i) (i i i i i i i)))"                          -- 42-25 = 17
          , "(eqn (minus '((i) () ()) '((i)))"
              ++ " '((i i i i i i i i i) (i i i i i i i i i)))"       -- 100-1 = 99
          , "(eqn (minus '((i i i i i) ()) '((i i i i i) ())) ())"   -- 50-50 = 0
          , "(eqn (times '((i i i i i i i)) '((i i i i i i i i)))"
              ++ " '((i i i i i) (i i i i i i)))"                    -- 7*8 = 56
          , "(eqn (times '((i) (i i)) '((i) (i i)))"
              ++ " '((i) (i i i i) (i i i i)))"                      -- 12*12 = 144
          , "(eqn (times '((i i) (i i i i i)) '((i i i i)))"
              ++ " '((i) () ()))"                                    -- 25*4 = 100
          ])
        (unlines
          [ "((i) (i i i i i))"             -- 7+8 prints as 15
          , "((i) (i i i i) (i i i i))"     -- 12*12 prints as 144
          , "t", "t", "t", "t", "t", "t", "t", "t", "t"
          ])
  ]
