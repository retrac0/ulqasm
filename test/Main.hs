{-# LANGUAGE OverloadedStrings #-}
module Main (main) where

import qualified Data.Map.Strict as M
import Data.Text (Text)
import qualified Data.Text as T
import Data.Word (Word8)
import Test.Tasty (TestTree, defaultMain, testGroup)
import Test.Tasty.HUnit (Assertion, assertFailure, testCase, (@?=))
import Ulqasm.Assemble
  ( AsmError (..)
  , AsmResult (..)
  , assembleText
  , assembleTextToObject
  , binaryBytes
  , formatAsmError
  )
import Ulqasm.Object
  ( Linkage (..)
  , ObjectFile (..)
  , SecRecord (..)
  , Section (..)
  , objVersion
  )
import Ulqasm.Target (rrisc12Target)

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

assertErr :: Text -> Text -> Assertion
assertErr src expectedMsg = do
  r <- assembleText rrisc12Target src [] M.empty
  case r of
    Right _ -> assertFailure "expected assembly error, got success"
    Left (AsmError _ _ msg) -> msg @?= expectedMsg

assertWords :: Text -> [Int] -> Assertion
assertWords src expected = do
  r <- assembleText rrisc12Target src [] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> arWords ar @?= expected

assertBinary :: Text -> [Word8] -> Assertion
assertBinary src expected = do
  r <- assembleText rrisc12Target src [] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> binaryBytes rrisc12Target (arWords ar) @?= expected

assertObject :: Text -> ObjectFile -> Assertion
assertObject src expected = do
  r <- assembleTextToObject rrisc12Target src [] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right obj -> obj @?= expected

-- ---------------------------------------------------------------------------
-- Main
-- ---------------------------------------------------------------------------

main :: IO ()
main =
  defaultMain $
    testGroup
      "ulqasm"
      [ testGroup "errors" errorTests
      , testGroup "words" wordTests
      , testGroup "binary" binaryTests
      , testGroup "objects" objectTests
      ]

-- ---------------------------------------------------------------------------
-- Error tests
-- ---------------------------------------------------------------------------

errorTests :: [TestTree]
errorTests =
  [ testCase "addi r0" $
      assertErr "addi r0, 1" "addi cannot target r0 (use bt for branches)"
  , testCase "addi r7" $
      assertErr "addi r7, 1" "addi cannot target r7 (use bt for branches)"
  , testCase "align no arg" $
      assertErr ".align" ".align requires an argument"
  , testCase "align zero" $
      assertErr ".align 0" ".align argument 0 must be >= 1"
  , testCase "bad register" $
      assertErr "add r8, r0, r0" "invalid register 'r8'"
  , testCase "branch range pos" $
      assertErr ".org 0o1000\nbf +65" "branch offset +65 out of range (-64..63)"
  , testCase "branch range neg" $
      assertErr ".org 0o1000\nbf -65" "branch offset -65 out of range (-64..63)"
  , testCase "div zero" $
      assertErr ".word 1/0" "in '1/0': division by zero"
  , testCase "duplicate label" $
      assertErr "start: nop\nstart: nop" "duplicate label 'start'"
  , testCase "endif orphan" $
      assertErr "li r1, 1\n%endif" "%endif without matching %ifdef/%ifeq/%ifneq"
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
  , testCase "float invalid" $
      assertErr ".float abc" "invalid float literal 'abc'"
  , testCase "float no arg" $
      assertErr ".float" ".float requires a value"
  , testCase "halt operands" $
      assertErr "halt r0" "'halt' expects 0 operand(s), got 1"
  , testCase "ifdef malformed" $
      assertErr "%ifdef" "malformed %ifdef directive"
  , testCase "ifdef unterminated" $
      assertErr "%define X 1\n%ifdef X\nli r1, 1" "unterminated %ifdef/%ifeq/%ifneq: missing %endif"
  , testCase "ifeq bad operands" $
      assertErr "%ifeq 1 2 3" "%ifeq requires exactly 2 operands, got 3"
  , testCase "ifeq unterminated" $
      assertErr "%ifeq 1 1\nli r1, 1" "unterminated %ifdef/%ifeq/%ifneq: missing %endif"
  , testCase "imm6 range" $
      assertErr "addi r1, 100" "immediate 100 out of 6-bit unsigned range (0..63)"
  , testCase "li r0" $
      assertErr "li r0, 5" "li cannot target r0"
  , testCase "li range" $
      assertErr "li r1, -2049" "li value -2049 out of 12-bit range"
  , testCase "lui r0" $
      assertErr "lui r0, 1" "lui cannot target r0 (use bf for branches)"
  , testCase "lui r7" $
      assertErr "lui r7, 1" "lui cannot target r7 (use bf for branches)"
  , testCase "macro arg count" $
      assertErr
        "%macro DOUBLE x\n  add x, x, r0\n%endm\nDOUBLE r1, r2"
        "macro 'DOUBLE' expects 1 argument(s), got 2"
  , testCase "macro bad param" $
      assertErr
        "%macro FOO 1bad\n  nop\n%endm"
        "invalid parameter name '1bad' in %macro FOO"
  , testCase "endm orphan" $
      assertErr "%endm" "unexpected %endm without matching %macro"
  , testCase "macro recursive" $
      assertErr
        "%macro RECURSE x\n  RECURSE x\n%endm\nRECURSE r1"
        "recursive macro expansion of 'RECURSE'"
  , testCase "macro redef" $
      assertErr
        "%macro FOO\n  nop\n%endm\n%macro FOO\n  halt\n%endm"
        "redefinition of macro 'FOO'"
  , testCase "macro unterminated" $
      assertErr "%macro FOO\n  nop" "unterminated %macro 'FOO': missing %endm"
  , testCase "nop operands" $
      assertErr "nop r0" "'nop' expects 0 operand(s), got 1"
  , testCase "octal bad digit" $
      assertErr ".word 089" "in '089': invalid number '089'"
  , testCase "org no arg" $
      assertErr ".org" ".org requires an address"
  , testCase "org range" $
      assertErr ".org 0o10000" ".org address 4096 out of range (0..4095)"
  , testCase "sixbit bad char" $
      assertErr ".sixbit \"~\"" "character '~' has no SIXBIT representation"
  , testCase "string bad escape" $
      assertErr ".sixbit \"\\q\"" "unknown escape '\\q'"
  , testCase "string unquoted" $
      assertErr ".sixbit HELLO" "expected a quoted string literal"
  , testCase "undef label" $
      assertErr "bt foo" "undefined label 'foo'"
  , testCase "unknown mnemonic" $
      assertErr "xyz" "unknown mnemonic 'xyz'"
  , testCase "word no arg" $
      assertErr ".word" ".word requires a value"
  , testCase "wrong operand count" $
      assertErr "add r1, r2" "'add' expects 3 operand(s), got 2"
  ]

-- ---------------------------------------------------------------------------
-- Word tests  ([Int] — 12-bit assembled words)
-- ---------------------------------------------------------------------------

wordTests :: [TestTree]
wordTests =
  [ testCase "nop" $
      assertWords "nop" [0o0000]
  , testCase "halt" $
      assertWords "halt" [0o7777]
  , testCase "clrt" $
      assertWords "clrt" [0o3000]
  , testCase ".word literal" $
      assertWords ".word 42" [42]
  , testCase ".word octal" $
      assertWords ".word 0o1234" [0o1234]
  , testCase ".word multiple" $
      assertWords ".word 1, 2, 3" [1, 2, 3]
  , testCase "addi r1, 5" $
      assertWords "addi r1, 5" [0o5105]
  , testCase "lui r1, 1" $
      assertWords "lui r1, 1" [0o4101]
  , testCase "and r3, r1, r2" $
      assertWords "and r3, r1, r2" [0o0312]
  , testCase "%define substitution" $
      assertWords "%define N 5\naddi r1, N" [0o5105]
  , testCase ".org pads with zeros" $
      assertWords ".org 2\nnop" [0, 0, 0o0000]
  ]

-- ---------------------------------------------------------------------------
-- Binary tests  ([Word8] — 12-bit words packed as little-endian byte pairs)
-- ---------------------------------------------------------------------------

binaryTests :: [TestTree]
binaryTests =
  [ testCase "nop bytes" $
      assertBinary "nop" [0x00, 0x00]
  , testCase "halt bytes" $
      assertBinary "halt" [0xFF, 0x0F]
  , testCase ".word 0o1234 bytes" $
      assertBinary ".word 0o1234" [0x9C, 0x02]
  , testCase "addi r1, 5 bytes" $
      assertBinary "addi r1, 5" [0x45, 0x0A]
  ]

-- ---------------------------------------------------------------------------
-- Object tests  (ObjectFile — strongly typed relocatable object)
-- ---------------------------------------------------------------------------

objectTests :: [TestTree]
objectTests =
  [ testCase "single word" $
      assertObject ".word 5" $
        ObjectFile
          { ofVersion = objVersion
          , ofSources = [""]
          , ofSections = [Section "text" [RecLoc "" 1, RecWord 5]]
          }
  , testCase "nop object" $
      assertObject "nop" $
        ObjectFile
          { ofVersion = objVersion
          , ofSources = [""]
          , ofSections = [Section "text" [RecLoc "" 1, RecWord 0o0000]]
          }
  , testCase "labelled word" $
      assertObject "answer: .word 42" $
        ObjectFile
          { ofVersion = objVersion
          , ofSources = [""]
          , ofSections =
              [ Section
                  "text"
                  [RecSym "answer" LkLocal Nothing, RecLoc "" 1, RecWord 42]
              ]
          }
  ]
