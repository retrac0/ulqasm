{-# LANGUAGE OverloadedStrings #-}
module Main (main) where

import Control.Monad (forM_)
import qualified Data.ByteString as BS
import qualified Data.IntMap.Strict as IM
import qualified Data.Map.Strict as M
import Data.Text (Text)
import qualified Data.Text as T
import Data.Word (Word8)
import System.Environment (lookupEnv)
import System.IO (hClose)
import System.IO.Temp (withSystemTempFile)
import System.Process (readProcessWithExitCode)
import System.Exit (ExitCode (..))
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
  , RelocKind (..)
  , SecRecord (..)
  , Section (..)
  , objVersion
  )
import Ulqasm.Sim (SimResult (..), simulate)
import Ulqasm.Target (oisc32Target)

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

assertErr :: Text -> Text -> Assertion
assertErr src expectedMsg = do
  r <- assembleText oisc32Target src [] M.empty
  case r of
    Right _ -> assertFailure "expected assembly error, got success"
    Left (AsmError _ _ msg) -> msg @?= expectedMsg

assertWords :: Text -> [Int] -> Assertion
assertWords src expected = do
  r <- assembleText oisc32Target src [] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> arWords ar @?= expected

assertBinary :: Text -> [Word8] -> Assertion
assertBinary src expected = do
  r <- assembleText oisc32Target src [] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> binaryBytes oisc32Target (arWords ar) @?= expected

assertObject :: Text -> ObjectFile -> Assertion
assertObject src expected = do
  r <- assembleTextToObject oisc32Target src [] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right obj -> obj @?= expected

-- | Assemble src, simulate with the Haskell sim, check (addr, val) pairs.
assertSimMem :: Text -> Int -> [(Int, Int)] -> Assertion
assertSimMem src maxCycles checks = do
  r <- assembleText oisc32Target src [] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar ->
      case simulate maxCycles (arWords ar) of
        SimError msg -> assertFailure ("simulator error: " ++ msg)
        SimMaxCycles _ -> assertFailure "simulator exceeded max cycles without halting"
        SimOK mem _ ->
          forM_ checks $ \(addr, expected) ->
            IM.findWithDefault 0 addr mem @?= expected

-- | Like assertSimMem but calls the external binary in ULQSIM env var.
--   Skips silently if ULQSIM is not set.
assertSimMemExt :: Text -> Int -> [(Int, Int)] -> Assertion
assertSimMemExt src maxCycles checks = do
  mbin <- lookupEnv "ULQSIM"
  case mbin of
    Nothing -> return ()
    Just bin -> do
      r <- assembleText oisc32Target src [] M.empty
      case r of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right ar -> withSystemTempFile "ulqasm.bin" $ \fp h -> do
          BS.hPut h (BS.pack (binaryBytes oisc32Target (arWords ar)))
          hClose h
          (ec, out, err) <- readProcessWithExitCode bin
            [fp, "--maxcycles", show maxCycles, "--dump"] ""
          case ec of
            ExitFailure _ -> assertFailure ("external sim failed: " ++ err)
            ExitSuccess -> do
              let pairs = parseSimDump out
              forM_ checks $ \(addr, expected) ->
                case lookup addr pairs of
                  Just v  -> v @?= expected
                  Nothing -> 0 @?= expected

parseSimDump :: String -> [(Int, Int)]
parseSimDump s =
  [ (read a, read b)
  | line <- lines s
  , (a:b:_) <- [words line]
  ]

-- ---------------------------------------------------------------------------
-- Main
-- ---------------------------------------------------------------------------

main :: IO ()
main =
  defaultMain $
    testGroup
      "ulqasm"
      [ testGroup "errors"  errorTests
      , testGroup "words"   wordTests
      , testGroup "binary"  binaryTests
      , testGroup "objects" objectTests
      , testGroup "sim"     simTests
      , testGroup "sim-ext" simExtTests
      ]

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
      assertErr ".word 1\n%endif" "%endif without matching %ifdef/%ifeq/%ifneq"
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
      assertErr "%define X 1\n%ifdef X\n.word 1" "unterminated %ifdef/%ifeq/%ifneq: missing %endif"
  , testCase "ifeq bad operands" $
      assertErr "%ifeq 1 2 3" "%ifeq requires exactly 2 operands, got 3"
  , testCase "ifeq unterminated" $
      assertErr "%ifeq 1 1\n.word 1" "unterminated %ifdef/%ifeq/%ifneq: missing %endif"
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
      assertErr "1, 2" "2-operand form is invalid"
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
      assertErr "1, 2" "2-operand form is invalid"
  , testCase "3-operand fills n=ip+4" $
      assertWords "0, 1, 2" [0, 1, 2, 4]
  , testCase "4-operand explicit n" $
      assertWords "0, 1, 2, 99" [0, 1, 2, 99]
  , testCase ".org shifts ip+4" $
      assertWords ".org 4\n0, 1, 2" [0, 0, 0, 0, 0, 1, 2, 8]
  , testCase ".org pads with zeros" $
      assertWords ".org 2\n.word 7" [0, 0, 7]
  , testCase "%define substitution" $
      assertWords "%define N 42\n.word N" [42]
  , testCase ".fill default zero" $
      assertWords ".fill 3" [0, 0, 0]
  , testCase ".fill with value" $
      assertWords ".fill 2, 5" [5, 5]
  , testCase ".align pads" $
      assertWords ".word 1\n.align 4\n.word 2" [1, 0, 0, 0, 2]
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
-- Simulation tests
-- ---------------------------------------------------------------------------

-- Halt convention: an instruction whose d field = 0xFFFFFFFF halts the machine.
-- A minimal halt instruction: .word 0xFFFFFFFF, 0, 0, 0
-- Programs branch to the halt instruction after completing their work.

-- Store 42 at address 100, then halt.
-- Layout:
--   addr 0..3: instr [100, 10, 11, 4]  ; mem[100] = mem[10] - mem[11]; if 42>0 → pc=4
--   addr 4..7: halt  [0xFFFFFFFF, 0, 0, 0]
--   addr 10:   42
--   addr 11:   0
storeVal42 :: Text
storeVal42 = T.unlines
  [ ".word 100, 10, 11, 4"
  , ".word 0xFFFFFFFF, 0, 0, 0"
  , ".org 10"
  , ".word 42"
  , ".word 0"
  ]

-- Subtract 58 from 100 and store result (42) at address 10, then halt.
-- Layout:
--   addr 0..3: instr [10, 11, 12, 4]   ; mem[10] = mem[11] - mem[12]; if 100>58 → pc=4
--   addr 4..7: halt  [0xFFFFFFFF, 0, 0, 0]
--   addr 10:   0 (will be overwritten)
--   addr 11:   100
--   addr 12:   58
sub42 :: Text
sub42 = T.unlines
  [ ".word 10, 11, 12, 4"
  , ".word 0xFFFFFFFF, 0, 0, 0"
  , ".org 10"
  , ".word 0"
  , ".word 100"
  , ".word 58"
  ]

simTests :: [TestTree]
simTests =
  [ testCase "store 42 via subtract" $
      assertSimMem storeVal42 100 [(100, 42)]
  , testCase "subtraction result" $
      assertSimMem sub42 100 [(10, 42)]
  , testCase "halt address 0xFFFFFFFF triggers halt" $
      assertSimMem ".word 0xFFFFFFFF, 0, 0, 0" 10 []
  ]

-- ---------------------------------------------------------------------------
-- External simulator tests (skipped if ULQSIM not set)
-- ---------------------------------------------------------------------------

simExtTests :: [TestTree]
simExtTests =
  [ testCase "ext: store 42" $
      assertSimMemExt storeVal42 100 [(100, 42)]
  , testCase "ext: subtraction" $
      assertSimMemExt sub42 100 [(10, 42)]
  ]
