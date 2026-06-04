{-# LANGUAGE OverloadedStrings #-}
-- Assembler tests: errors, words, char literals, binary encoding,
-- object file structure, and preprocessor directives.
module Tests.Assembler
  ( errorTests
  , wordTests
  , charLitTests
  , binaryTests
  , objectTests
  , preprocessTests
  ) where

import qualified Data.Text as T
import Test.Tasty (TestTree)
import Test.Tasty.HUnit (testCase)

import Ulqasm.Object
  ( Linkage (..)
  , ObjectFile (..)
  , RelocKind (..)
  , SecRecord (..)
  , Section (..)
  , objVersion
  )
import Tests.Helpers

-- ---------------------------------------------------------------------------
-- Error tests
-- ---------------------------------------------------------------------------

errorTests :: [TestTree]
errorTests =
  [ testCase "align no arg" $
      assertErr ".align" ".align requires an argument"
  , testCase "align zero" $
      assertErr ".align 0" ".align argument 0 must be >= 1"
  , testCase "div zero" $
      assertErr ".word 1/0" "in '1/0': division by zero"
  , testCase "duplicate label" $
      assertErr "start: .word 1\nstart: .word 2" "duplicate label 'start'"
  , testCase "endif orphan" $
      assertErr ".word 1\n%endif" "%endif without matching %ifdef/%ifndef/%ifeq/%ifneq"
  , testCase "expr empty" $
      assertErr ".word ," "empty expression"
  , testCase "expr invalid number" $
      assertErr ".word 0o9" "in '0o9': invalid number '0o9'"
  , testCase "expr trailing" $
      assertErr ".word 5 garbage" "in '5 garbage': unexpected 'garbage'"
  , testCase "expr unclosed paren" $
      assertErr ".word (1+2" "in '(1+2': expected ')'"
  , testCase "expr undef in word" $
      assertErr ".word undefined_sym" "in 'undefined_sym': undefined label 'undefined_sym'"
  , testCase "fill extra" $
      assertErr ".fill 3, 0, 99" ".fill takes at most 2 operands, got 3"
  , testCase "fill negative" $
      assertErr ".fill -1" ".fill count -1 must be non-negative"
  , testCase "fill no arg" $
      assertErr ".fill" ".fill requires a count"
  , testCase "ifdef malformed" $
      assertErr "%ifdef" "malformed %ifdef directive"
  , testCase "ifdef unterminated" $
      assertErr "%define X 1\n%ifdef X\n.word 1" "unterminated %ifdef/%ifndef/%ifeq/%ifneq: missing %endif"
  , testCase "ifeq bad operands" $
      assertErr "%ifeq 1 2 3" "%ifeq requires exactly 2 operands, got 3"
  , testCase "ifeq unterminated" $
      assertErr "%ifeq 1 1\n.word 1" "unterminated %ifdef/%ifndef/%ifeq/%ifneq: missing %endif"
  , testCase "macro arg count" $
      assertErr
        "%macro DOUBLE x\n  .word x\n%endm\nDOUBLE 1, 2"
        "macro 'DOUBLE' expects 1 argument(s), got 2"
  , testCase "macro bad param" $
      assertErr
        "%macro FOO 1bad\n  .word 0\n%endm"
        "invalid parameter name '1bad' in %macro FOO"
  , testCase "endm orphan" $
      assertErr "%endm" "unexpected %endm without matching %macro"
  , testCase "macro recursive" $
      assertErr
        "%macro RECURSE x\n  RECURSE x\n%endm\nRECURSE 1"
        "recursive macro expansion of 'RECURSE'"
  , testCase "macro redef" $
      assertErr
        "%macro FOO\n  .word 0\n%endm\n%macro FOO\n  .word 1\n%endm"
        "redefinition of macro 'FOO'"
  , testCase "macro unterminated" $
      assertErr "%macro FOO\n  .word 0" "unterminated %macro 'FOO': missing %endm"
  , testCase "octal bad digit" $
      assertErr ".word 089" "in '089': invalid number '089'"
  , testCase "org no arg" $
      assertErr ".org" ".org requires an address"
  , testCase "string bad escape" $
      assertErr ".str \"\\q\"" "unknown escape '\\q'"
  , testCase "string unquoted" $
      assertErr ".str HELLO" "expected a quoted string literal"
  , testCase "two-operand form" $
      assertErr "1, 2" "instructions take 1, 3, or 4 fields (d [, a, b [, n]])"
  , testCase "too many operands" $
      assertErr "1, 2, 3, 4, 5" "too many operands"
  , testCase "undef label" $
      assertErr "foo, 0, 0, 0" "in 'foo': undefined label 'foo'"
  , testCase "word no arg" $
      assertErr ".word" ".word requires a value"
  ]

-- ---------------------------------------------------------------------------
-- Word tests
-- ---------------------------------------------------------------------------

wordTests :: [TestTree]
wordTests =
  [ testCase "single word" $
      assertWords "42" [42]
  , testCase "negative word masks to unsigned" $
      assertWords ".word -1" [0xFFFFFFFF]
  , testCase ".word literal" $
      assertWords ".word 42" [42]
  , testCase ".word multiple" $
      assertWords ".word 1, 2, 3" [1, 2, 3]
  , testCase ".word octal" $
      assertWords ".word 0o17" [15]
  , testCase ".word hex" $
      assertWords ".word 0xFF" [255]
  , testCase "two-op error" $
      assertErr "1, 2" "instructions take 1, 3, or 4 fields (d [, a, b [, n]])"
  , testCase "3-operand fills n=ip+4" $
      assertWords "0, 1, 2" [0, 1, 2, 4]
  , testCase "4-operand explicit n" $
      assertWords "0, 1, 2, 99" [0, 1, 2, 99]
  , testCase ".org shifts ip+4" $
      assertWordsOrigin ".org 4\n0, 1, 2" 4 [0, 1, 2, 8]
  , testCase ".org sets origin (no leading pad)" $
      assertWordsOrigin ".org 2\n.word 7" 2 [7]
  , testCase ".org internal gap zero-filled" $
      assertWords ".word 1\n.org 4\n.word 7" [1, 0, 0, 7]
  , testCase "%define substitution" $
      assertWords "%define N 42\n.word N" [42]
  , testCase ".fill default zero" $
      assertWords ".fill 3" [0, 0, 0]
  , testCase ".fill with value" $
      assertWords ".fill 2, 5" [5, 5]
  , testCase ".align pads" $
      assertWords ".word 1\n.align 4\n.word 2" [1, 0, 0, 0, 2]
  , testCase "$ in .word at .org 0" $
      assertWords ".word $, $+1, $+2" [0, 1, 2]
  , testCase "$ in .word at .org 8" $
      assertWordsOrigin ".org 8\n.word $, $+4" 8 [8, 12]
  , testCase "$ in instruction operand evaluates to instruction addr" $
      assertWords "0, 1, 2, $+8" [0, 1, 2, 8]
  ]

-- ---------------------------------------------------------------------------
-- Character literal tests
-- ---------------------------------------------------------------------------

charLitTests :: [TestTree]
charLitTests =
  [ testCase "printable ASCII char" $
      assertWords ".word 'A'" [65]
  , testCase "space char" $
      assertWords ".word ' '" [32]
  , testCase "digit char '0'" $
      assertWords ".word '0'" [48]
  , testCase "newline escape \\n" $
      assertWords ".word '\\n'" [10]
  , testCase "tab escape \\t" $
      assertWords ".word '\\t'" [9]
  , testCase "null escape \\0" $
      assertWords ".word '\\0'" [0]
  , testCase "backslash escape \\\\" $
      assertWords ".word '\\\\'" [92]
  , testCase "single-quote escape \\'" $
      assertWords ".word '\\''" [39]
  , testCase "char literal in arithmetic expression" $
      assertWords ".word 'a' + 1" [98]
  , testCase "char literal inside [...] bracket" $
      assertWords "0, ['+'], 0" [0, 4, 0, 4, 43]
  , testCase "semicolon char literal is not a comment" $
      assertWords ".word ';'" [59]
  , testCase "semicolon char literal keeps a trailing comment strippable" $
      assertWords ".word ';' ; the ; character" [59]
  , testCase "escaped-quote char literal with trailing comment" $
      assertWords ".word '\\'' ; quote char" [39]
  , testCase "double-quote char literal is not a string" $
      assertWords ".word '\"'" [34]
  , testCase "semicolon char literal inside [...] bracket" $
      assertWords "0, [';'], 0" [0, 4, 0, 4, 59]
  , testCase "error: bare opening quote" $
      assertErr ".word '" "in ''': unterminated character literal"
  , testCase "error: missing closing quote" $
      assertErr ".word 'a" "in ''a': expected closing ' in character literal"
  , testCase "error: unterminated escape sequence" $
      assertErr ".word '\\" "in ''\\': unterminated escape in character literal"
  , testCase "error: unknown escape code" $
      assertErr ".word '\\q'" "in ''\\q'': unknown escape '\\q' in character literal"
  , testCase "error: multi-char literal" $
      assertErr ".word 'ab'" "in ''ab'': expected closing ' in character literal"
  ]

-- ---------------------------------------------------------------------------
-- Binary tests
-- ---------------------------------------------------------------------------

binaryTests :: [TestTree]
binaryTests =
  [ testCase "single word LE" $
      assertBinary "5" [0x05, 0x00, 0x00, 0x00]
  , testCase "word 0x01020304" $
      assertBinary ".word 0x01020304" [0x04, 0x03, 0x02, 0x01]
  , testCase "two words" $
      assertBinary ".word 1, 2" [0x01,0x00,0x00,0x00, 0x02,0x00,0x00,0x00]
  ]

-- ---------------------------------------------------------------------------
-- Object tests
-- ---------------------------------------------------------------------------

objectTests :: [TestTree]
objectTests =
  [ testCase "single word" $
      assertObject ".word 5" $
        ObjectFile
          { ofVersion  = objVersion
          , ofSources  = [""]
          , ofSections = [Section "text" [RecLoc "" 1, RecWord 5]]
          }
  , testCase "labelled word" $
      assertObject "answer: .word 42" $
        ObjectFile
          { ofVersion  = objVersion
          , ofSources  = [""]
          , ofSections =
              [ Section "text"
                  [RecSym "answer" LkLocal Nothing, RecLoc "" 1, RecWord 42]
              ]
          }
  , testCase "instruction 3-op emits RkWordSelf for n" $
      assertObject "0, 0, 0" $
        ObjectFile
          { ofVersion  = objVersion
          , ofSources  = [""]
          , ofSections =
              [ Section "text"
                  [ RecLoc "" 1
                  , RecWord 0, RecWord 0, RecWord 0
                  , RecWord 4, RecReloc RkWordSelf "" 0
                  ]
              ]
          }
  ]

-- ---------------------------------------------------------------------------
-- Preprocessor tests
-- ---------------------------------------------------------------------------

preprocessTests :: [TestTree]
preprocessTests =
  [ testCase "%define bare name defaults to 1" $
      assertWords "%define F\n%ifdef F\n.word 1\n%endif" [1]
  , testCase "%define bare name substitutes as 1" $
      assertWords "%define V\n.word V" [1]
  , testCase "%ifndef skips block when defined" $
      assertWords "%define X 1\n%ifndef X\n.word 99\n%endif\n.word 1" [1]
  , testCase "%ifndef includes block when not defined" $
      assertWords "%ifndef UNDEF\n.word 42\n%endif" [42]
  , testCase "%ifndef nested with %ifdef" $
      assertWords "%define A 1\n%ifndef B\n%ifdef A\n.word 7\n%endif\n%endif" [7]
  , testCase "%ifndef unterminated error" $
      assertErr "%ifndef FOO\n.word 1" "unterminated %ifdef/%ifndef/%ifeq/%ifneq: missing %endif"
  , testCase "%set acts like %define" $
      assertWords "%set V 42\n.word V" [42]
  , testCase "%set overwrites prior value" $
      assertWords "%define V 1\n%set V 99\n.word V" [99]
  , testCase "%undef removes a define" $
      assertWords "%define V 5\n%undef V\n%ifndef V\n.word 7\n%endif" [7]
  , testCase "%ifndef-guarded default does not clobber an earlier define" $
      assertWords "%define X 5\n%ifndef X\n%define X 99\n%endif\n.word X" [5]
  , testCase "%ifndef-guarded default applies when not predefined" $
      assertWords "%ifndef X\n%define X 99\n%endif\n.word X" [99]
  , testCase "%define inside inactive branch has no effect" $
      assertWords "%define X 1\n%ifndef X\n%define Y 7\n%endif\n%ifdef Y\n.word 1\n%endif\n.word 2" [2]
  , testCase "%undef malformed" $
      assertErr "%undef" "malformed %undef directive"
  , testCase "%gensym produces unique labels per macro call" $
      assertWords
        ( T.unlines
            [ "%macro mklabel"
            , "  %gensym L"
            , "L: .word 1"
            , "%endm"
            , "mklabel"
            , "mklabel"
            ])
        [1, 1]
  , testCase "%gensym body references substitute correctly" $
      assertWords
        ( T.unlines
            [ "%macro twolabel"
            , "  %gensym A, B"
            , "A: .word B"
            , "B: .word A"
            , "%endm"
            , "twolabel"
            ])
        [1, 0]
  , testCase "%gensym empty error" $
      assertErr
        ( T.unlines
            [ "%macro bad"
            , "  %gensym"
            , "%endm"
            , "bad"
            ])
        "%gensym requires at least one name"
  ]
