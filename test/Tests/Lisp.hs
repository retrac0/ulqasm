{-# LANGUAGE OverloadedStrings #-}
-- Tests for lisp/lisp.s: the full typed Lisp interpreter with a
-- copying garbage collector, prelude, and modular test suites.
module Tests.Lisp (lispTypedTests) where

import qualified Data.Map.Strict as M
import qualified Data.Text as T
import Test.Tasty (TestTree)
import Test.Tasty.HUnit (assertFailure, testCase)

import Ulqasm.Assemble (AsmResult (..), assembleFile, formatAsmError)
import Ulqasm.Target (oisc32Target)
import Tests.Helpers

lispTypedTests :: [TestTree]
lispTypedTests =
  [ testCase "fixnums read and print" $
      assertDemoIO "lisp/lisp.s" 5000000 "42\n0\n7\n" "42\n0\n7\n"
  , testCase "addition and subtraction" $
      assertDemoIO "lisp/lisp.s" 5000000 "(fx+ 2 3)\n(fx- 10 4)\n" "5\n6\n"
  , testCase "multiplication, division, modulo" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(fx* 6 7)\n(fx/ 20 3)\n(fxmod 20 3)\n" "42\n6\n2\n"
  , testCase "negative literals read and print" $
      assertDemoIO "lisp/lisp.s" 5000000
        "-5\n(fx- 0 1)\n(fx- 3 8)\n" "-5\n-1\n-5\n"
  , testCase "arithmetic on negative operands" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(fx+ -3 10)\n(fx+ -3 -4)\n(fx* -6 7)\n(fx* -6 -7)\n(fx* 7 -1)\n"
        "7\n-7\n-42\n42\n-7\n"
  , testCase "signed division truncates toward zero" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(fx/ -20 3)\n(fx/ 20 -3)\n(fxmod -20 3)\n(fxmod 20 -3)\n"
        "-6\n-6\n-2\n2\n"
  , testCase "a lone - is still subtraction, not a number" $
      assertDemoIO "lisp/lisp.s" 5000000 "(fx- 9 2)\n" "7\n"
  , testCase "comparisons return true / nil (signed)" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(fx= 5 5)\n(fx= 5 6)\n(fx< 2 5)\n(fx< 5 2)\n(fx< -3 2)\n(fx< 2 -3)\n(fx< -5 -2)\n"
        "true\nnil\ntrue\nnil\ntrue\nnil\ntrue\n"
  , testCase "eq? and pair? work on fixnums" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(eq? 3 3)\n(eq? 3 4)\n(pair? 5)\n(pair? '(a))\n" "true\nnil\nnil\ntrue\n"
  , testCase "numbers mix with symbolic lists" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(cons 1 (cons 'a nil))\n(car '(7 8 9))\n(cdr '(7 8 9))\n"
        "(1 a)\n7\n(8 9)\n"
  , testCase "recursive factorial returns a number" $
      assertDemoIO "lisp/lisp.s" 20000000
        ("(define fact (lambda (n) (cond ((fx= n 0) 1)"
          ++ " (t (fx* n (fact (fx- n 1)))))))\n(fact 5)\n(fact 6)\n")
        "fact\n120\n720\n"
  , testCase "a type error aborts the form and the REPL continues" $
      assertDemoIODefs "lisp/lisp.s" [("LISP_SAFE", "1")] 5000000
        "(fx+ 1 (quote a))\n(fx+ 2 3)\n"
        "ERR: not a number\n  at: (fx+ 1 (quote a))\n5\n"
  , testCase "applying a non-function raises and recovers" $
      assertDemoIODefs "lisp/lisp.s" [("LISP_SAFE", "1")] 5000000
        "(define x 5)\n(x 1)\n(fx+ 2 3)\n"
        "x\nERR: not a function\n  at: (x 1)\n5\n"
  , testCase "session is healthy after an error unwind" $
      assertDemoIODefs "lisp/lisp.s" [("LISP_SAFE", "1")] 20000000
        ("(fx* 2 (quote oops))\n"
          ++ "(define fact (lambda (n) (cond ((fx= n 0) 1)"
          ++ " (t (fx* n (fact (fx- n 1)))))))\n(fact 5)\n")
        "ERR: not a number\n  at: (fx* 2 (quote oops))\nfact\n120\n"
  , testCase "reader reports unclosed lists" $
      assertDemoIO "lisp/lisp.s" 5000000 "(a b\n" "ERR: unclosed list\n"
  , testCase "reader reports unexpected close paren" $
      assertDemoIO "lisp/lisp.s" 5000000 ")\n" "ERR: unexpected ')'\n"
  , testCase "reader reports overlong tokens" $
      assertDemoIO "lisp/lisp.s" 20000000
        (replicate 129 'x' ++ "\n")
        "ERR: token too long\n"
  , testCase "image fits below SYMLIST (layout guard)" $ do
      r <- assembleFile oisc32Target "lisp/lisp.s" ["demos"] M.empty
      case r of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right ar ->
          let n = length (arWords ar)
          in if n < 0x8000
               then return ()
               else assertFailure $
                 "lisp image is " ++ show n ++ " words; it must stay below "
                 ++ "SYMLIST (0x8000) or it collides with the runtime symbol "
                 ++ "table. Raise SYMLIST/SYMARENA and the semispaces, or shrink "
                 ++ "the code."
  , testCase "getc reads stdin byte as fixnum" $
      assertDemoIO "lisp/lisp.s" 5000000 "(getc)\nA\n" "65\n"
  , testCase "getc returns 0 on EOF" $
      assertDemoIO "lisp/lisp.s" 5000000 "(getc)\n" "0\n"
  , testCase "putc emits raw characters" $
      assertDemoIO "lisp/lisp.s" 5000000 "(putc 65)(putc 66)(putc 10)\n"
        "Anil\nBnil\n\nnil\n"
  , testCase "putc + begin sequence side effects" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(begin (putc 88) (begin (putc 89) (putc 90)))\n"
        "XYZnil\n"
  , testCase "fast multiply yields correct large products" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(fx* 12345 6789)\n(fx* 20000 20000)\n(fx/ (fx* 1000 1000) 7)\n"
        "83810205\n400000000\n142857\n"
  , testCase "copying GC reclaims across many allocations" $
      assertDemoIODefs "lisp/lisp.s" [("SEMISIZE", "0x800")] 400000000
        ("(define len (lambda (l) (cond ((null? l) 0)"
          ++ " (else (fx+ 1 (len (cdr l)))))))\n"
          ++ "(define build (lambda (n) (cond ((fx= n 0) nil)"
          ++ " (else (cons n (build (fx- n 1)))))))\n"
          ++ "(len (build 100))\n(len (build 100))\n(len (build 100))\n(build 5)\n")
        "len\nbuild\n100\n100\n100\n(5 4 3 2 1)\n"
  , testCase "modular tests/*.lisp self-checking suites pass" $
      assertLispTestSuite "lisp/tests" 100000000
  , testCase "1,000,000-iteration tail loop runs in bounded stack" $
      assertDemoIO "lisp/lisp.s" 600000000
        "(define (count n) (if (fx= n 0) 'done (count (fx- n 1))))\n(count 1000000)\n"
        "count\ndone\n"
  , testCase "meta_eval.lisp metacircular demo" $
      assertDemoLispFile 100000000 "lisp/meta_eval.lisp"
        ( unlines
            [ "assoc"
            , "meval"
            , "(a b c)"
            , "(lambda (x) x)"
            , "99"
            ]
        )
  ]
