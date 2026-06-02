{-# LANGUAGE OverloadedStrings #-}
module Main (main) where

import Control.Monad (forM_)
import Data.List (isPrefixOf, isSuffixOf, sort)
import qualified Data.ByteString as BS
import qualified Data.IntMap.Strict as IM
import qualified Data.Map.Strict as M
import Data.Text (Text)
import qualified Data.Text as T
import Data.Word (Word8)
import System.Directory (listDirectory)
import System.Environment (lookupEnv)
import System.FilePath ((</>))
import System.IO (hClose)
import System.IO.Temp (withSystemTempFile)
import System.Process (readProcessWithExitCode)
import System.Exit (ExitCode (..))
import Test.Tasty (TestTree, defaultMain, testGroup)
import Test.Tasty.HUnit (Assertion, assertFailure, testCase, (@?=))

import Ulqasm.Assemble
  ( AsmError (..)
  , AsmResult (..)
  , assembleFile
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
import Ulqasm.Link
  ( PlacedSection (..)
  , LinkOptions (..)
  , LinkResult (..)
  , defaultLinkOptions
  , formatLinkError
  , linkObjectFiles
  )
import Ulqasm.Listing
  ( renderLinkMap
  , renderLitpoolFromAsm
  , renderLitpoolFromLink
  , renderObjSections
  , renderObjSymbols
  , renderTUListing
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
assertSimMem src maxCycles checks = assertSimIO src maxCycles "" checks ""

-- | Like assertSimMem but also feeds @input@ to the simulator and checks
--   @expectedOutput@ against the queued UART output.
assertSimIO :: Text -> Int -> String -> [(Int, Int)] -> String -> Assertion
assertSimIO src maxCycles input checks expectedOutput = do
  r <- assembleText oisc32Target src [] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> assertSimOnWords (arWords ar) maxCycles input checks expectedOutput

assertSimOnWords :: [Int] -> Int -> String -> [(Int, Int)] -> String -> Assertion
assertSimOnWords words maxCycles input checks expectedOutput =
  case simulate maxCycles words input of
    SimError msg -> assertFailure ("simulator error: " ++ msg)
    SimMaxCycles {} -> assertFailure "simulator exceeded max cycles without halting"
    SimOK { srMem = mem, srOutput = out } -> do
      forM_ checks $ \(addr, expected) ->
        IM.findWithDefault 0 addr mem @?= expected
      out @?= expectedOutput

-- | Assemble a demo .s file (with %include "lib/core.s") and check UART I/O.
assertDemoIO :: FilePath -> Int -> String -> String -> Assertion
assertDemoIO path maxCycles input expectedOutput = do
  r <- assembleFile oisc32Target path ["demos"] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> assertSimOnWords (arWords ar) maxCycles input [] expectedOutput

-- | Like assertDemoIO but passes extra %define overrides to the assembler
-- (e.g. to shrink a heap so a demo exercises a code path more cheaply).
assertDemoIODefs :: FilePath -> [(T.Text, T.Text)] -> Int -> String -> String -> Assertion
assertDemoIODefs path defs maxCycles input expectedOutput = do
  r <- assembleFile oisc32Target path ["demos"] (M.fromList defs)
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> assertSimOnWords (arWords ar) maxCycles input [] expectedOutput

-- | Pipe a Lisp script file into the typed interpreter and check UART output.
assertDemoLispFile :: Int -> FilePath -> String -> Assertion
assertDemoLispFile maxCycles script expectedOutput = do
  src <- readFile script
  assertDemoIO "lisp/lisp.s" maxCycles src expectedOutput

-- | Load the harness, the prelude, and every lisp/tests/*.lisp suite (in sorted
-- order, so zz_results.lisp runs last), then require the final line "0" (the
-- failure count) with no (fail ...) lines.
assertLispTestSuite :: FilePath -> Int -> Assertion
assertLispTestSuite dir maxCycles = do
  harness <- readFile "lisp/harness.lisp"
  prelude <- readFile "lisp/prelude.lisp"
  names   <- sort . filter (".lisp" `isSuffixOf`) <$> listDirectory dir
  suites  <- mapM (\n -> readFile (dir </> n)) names
  let src = concat (harness : prelude : suites)
  r <- assembleFile oisc32Target "lisp/lisp.s" ["demos"] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar ->
      case simulate maxCycles (arWords ar) src of
        SimError msg -> assertFailure ("simulator error: " ++ msg)
        SimMaxCycles {} ->
          assertFailure "simulator exceeded max cycles without halting"
        SimOK { srOutput = out } -> do
          let ls = lines out
          if null ls
            then assertFailure "test suites produced no output"
            else last ls @?= "0"
          let failLines = filter ("(fail " `isPrefixOf`) ls
          assertBool
            ("failures in test-suite output:\n" ++ out)
            (null failLines)
  where
    assertBool msg False = assertFailure msg
    assertBool _   True  = return ()

-- | Assemble a test fixture in test/fixtures/, simulate, and check UART output.
assertFixtureIO :: FilePath -> Int -> String -> Assertion
assertFixtureIO path maxCycles expectedOutput = do
  r <- assembleFile oisc32Target path ["test/fixtures"] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> assertSimOnWords (arWords ar) maxCycles "" [] expectedOutput

-- | Like assertFixtureIO but with piped UART input.
assertFixtureIOInput :: FilePath -> Int -> String -> String -> Assertion
assertFixtureIOInput path maxCycles input expectedOutput = do
  r <- assembleFile oisc32Target path ["test/fixtures"] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> assertSimOnWords (arWords ar) maxCycles input [] expectedOutput

-- | Like assertDemoIO but only checks that the output STARTS WITH the
-- expected prefix. Useful when the output trails off into values that
-- vary at runtime (e.g. a register dump containing runtime-mutable cells).
assertDemoIOPrefix :: FilePath -> Int -> String -> String -> Assertion
assertDemoIOPrefix path maxCycles input expectedPrefix = do
  r <- assembleFile oisc32Target path ["demos"] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> case simulate maxCycles (arWords ar) input of
      SimError msg -> assertFailure ("simulator error: " ++ msg)
      SimMaxCycles {} -> assertFailure "simulator exceeded max cycles without halting"
      SimOK { srOutput = out } ->
        if expectedPrefix `isPrefixOfStr` out
          then return ()
          else assertFailure $
            "expected prefix:\n" ++ show expectedPrefix ++
            "\nactual output:\n" ++ show out
  where
    isPrefixOfStr p s = take (length p) s == p

-- | Load demos/decimal.lisp into the Lisp interpreter (demos/13_protolisp.s), feed
--   additional expressions, and assert the UART output ends with the expected
--   text. Checking the suffix lets us ignore the many define-name echoes the
--   REPL prints while loading the library.
assertLispDecimal :: String -> String -> Assertion
assertLispDecimal queries expectedSuffix = do
  lib <- readFile "demos/decimal.lisp"
  r <- assembleFile oisc32Target "demos/13_protolisp.s" ["demos"] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> case simulate 600000000 (arWords ar) (lib ++ queries) of
      SimError msg -> assertFailure ("simulator error: " ++ msg)
      SimMaxCycles {} -> assertFailure "simulator exceeded max cycles without halting"
      SimOK { srOutput = out } ->
        if expectedSuffix `isSuffixOf` out
          then return ()
          else assertFailure $
            "expected output to end with:\n" ++ show expectedSuffix
              ++ "\nactual tail:\n" ++ show (reverse (take 240 (reverse out)))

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
      [ testGroup "errors"     errorTests
      , testGroup "words"      wordTests
      , testGroup "charlit"    charLitTests
      , testGroup "binary"     binaryTests
      , testGroup "objects"    objectTests
      , testGroup "preprocess" preprocessTests
      , testGroup "linker"     linkerTests
      , testGroup "litpool"    litpoolTests
      , testGroup "sim"        simTests
      , testGroup "lib"        libTests
      , testGroup "monitor"    monitorTests
      , testGroup "lisp"       lispTests
      , testGroup "lisp-decimal" lispDecimalTests
      , testGroup "lisp-typed" lispTypedTests
      , testGroup "sim-ext"    simExtTests
      , testGroup "listing"    listingTests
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
  , testCase "$ in .word at .org 0" $
      assertWords ".word $, $+1, $+2" [0, 1, 2]
  , testCase "$ in .word at .org 8" $
      assertWords ".org 8\n.word $, $+4" [0,0,0,0,0,0,0,0, 8, 12]
  , testCase "$ in instruction operand evaluates to instruction addr" $
      -- at addr 0, instruction is [0, 1, 2, $+8] = [0, 1, 2, 8]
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
-- Preprocessor tests (issues 3, 11)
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
      -- The guard is evaluated in source order, so the prior definition wins
      -- and the guarded default never takes effect (regression for the
      -- collect-all-defines-first preprocessor bug).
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
        [1, 0]  -- A holds addr of B (=1); B holds addr of A (=0)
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

-- ---------------------------------------------------------------------------
-- Linker tests (issue 4 — LkWeak semantics)
-- ---------------------------------------------------------------------------

-- Helper: assemble src to ObjectFile, die on error.
asmObj :: Text -> IO ObjectFile
asmObj src = do
  r <- assembleTextToObject oisc32Target src [] M.empty
  case r of
    Left e  -> assertFailure (T.unpack (formatAsmError e)) >> undefined
    Right o -> return o

linkerTests :: [TestTree]
linkerTests =
  [ testCase "weak+global: link succeeds, strong definition wins" $ do
      -- obj1: weak foo at word offset 0; obj2: strong foo at word offset 1 (after filler)
      obj1 <- asmObj ".global foo\nfoo: .word 0xAA\n"
      obj2 <- asmObj ".global foo\n.word 0\nfoo: .word 0xBB\n"
      let weakObj1 = obj1 { ofSections = map weakenFoo (ofSections obj1) }
      -- obj3: references foo via .word
      obj3 <- asmObj ".global ref\nref: .word foo\n"
      case linkObjectFiles oisc32Target defaultLinkOptions
             [("a.o", weakObj1), ("b.o", obj2), ("c.o", obj3)] of
        Left e  -> assertFailure ("unexpected link error: " ++ show e)
        Right _ -> return ()  -- success: no LinkDuplicateSymbol
  , testCase "weak+weak: link succeeds, no duplicate error" $ do
      obj1 <- asmObj ".global foo\nfoo: .word 0xAA\n"
      obj2 <- asmObj ".global foo\nfoo: .word 0xBB\n"
      let mkWeak o = o { ofSections = map weakenFoo (ofSections o) }
      case linkObjectFiles oisc32Target defaultLinkOptions [("a.o", mkWeak obj1), ("b.o", mkWeak obj2)] of
        Left e  -> assertFailure ("unexpected link error: " ++ show e)
        Right _ -> return ()  -- success: no LinkDuplicateSymbol
  , testCase "global+global: link errors on duplicate" $ do
      obj1 <- asmObj ".global foo\nfoo: .word 0xAA\n"
      obj2 <- asmObj ".global foo\nfoo: .word 0xBB\n"
      case linkObjectFiles oisc32Target defaultLinkOptions [("a.o", obj1), ("b.o", obj2)] of
        Left _  -> return ()  -- expected: LinkDuplicateSymbol
        Right _ -> assertFailure "expected duplicate-symbol error but linking succeeded"
  ]

weakenFoo :: Section -> Section
weakenFoo sec = sec { secRecords = map go (secRecords sec) }
  where
    go (RecSym "foo" LkGlobal mo) = RecSym "foo" LkWeak mo
    go r = r

-- ---------------------------------------------------------------------------
-- Literal-pool tests
-- ---------------------------------------------------------------------------

-- Layout primer for "0, [5], 0" (one instruction + one pool slot):
--   addr 0..3: [D=0, A=pool@4, B=0, N=$+4=4]
--   addr 4:    .word 5
litpoolTests :: [TestTree]
litpoolTests =
  [ testCase "[const] allocates one pool word and substitutes its address" $
      assertWords "0, [5], 0" [0, 4, 0, 4, 5]

  , testCase "intra-TU dedup: two [5] share one slot" $
      -- Instr1 at 0..3: [0, 8, 0, 4]; Instr2 at 4..7: [0, 8, 0, 8]; pool@8: 5
      assertWords "0, [5], 0\n0, [5], 0" [0, 8, 0, 4, 0, 8, 0, 8, 5]

  , testCase "distinct constants get distinct slots" $
      -- Instr at 0..3: [0, 4, 5, 4]; pool@4: 5; pool@5: 7
      assertWords "0, [5], [7]" [0, 4, 5, 4, 5, 7]

  , testCase "[const] in D position works" $
      -- D is the field embedded in 'mnem'. Substitution must also rewrite it.
      -- Instr at 0..3: [pool@4, 0, 0, 4]; pool@4: 99
      assertWords "[99], 0, 0" [4, 0, 0, 4, 99]

  , testCase "constant expression: arithmetic resolves before allocation" $
      -- [10 + 32] and [42] should dedup to the same slot (both = 42)
      assertWords "0, [10 + 32], 0\n0, [42], 0" [0, 8, 0, 4, 0, 8, 0, 8, 42]

  , testCase "negative constant masks to wordmask" $
      assertWords "0, [-1], 0" [0, 4, 0, 4, 0xFFFFFFFF]

  , testCase "symbol literal emits reloc against the symbol" $ do
      r <- assembleTextToObject oisc32Target
             ".global target\ntarget: .word 0\nstart: 0, [target + 8], 0\n"
             [] M.empty
      case r of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right obj -> do
          let names = map secName (ofSections obj)
          assertContains "litpool" names
          -- The litpool section should contain a weak sym + reloc'd word.
          case filter (\s -> secName s == "litpool") (ofSections obj) of
            [sec] -> assertHasReloc "target" 8 sec
            _ -> assertFailure "expected exactly one litpool section"

  , testCase "$ inside [...] is rejected" $
      assertErr "0, [$], 0" "'$' is not allowed inside '[...]'"

  , testCase "[...] inside .word is rejected" $
      assertErr ".word [5]" "'[...]' literal not allowed in '.word' operand: [5]"

  , testCase "[...] inside .fill is rejected" $
      assertErr ".fill [3]" "'[...]' literal not allowed in '.fill' operand: [3]"

  , testCase "reserved label prefix is rejected" $
      assertErr "__lit_foo: .word 1" "label '__lit_foo' uses reserved '__lit_' prefix"

  , testCase "empty bracket is rejected" $
      assertErr "0, [], 0" "empty literal expression in '[...]'"

  , testCase "unterminated bracket is rejected" $
      assertErr "0, [5, 0" "unterminated '[...]' literal in operand: [5, 0"

  , testCase "macro-passed literal substitutes correctly" $
      -- [42] is one macro arg (bracket-aware splitter keeps it intact).
      assertWords
        (T.unlines
          [ "%macro use 1"
          , "  0, %1, 0"
          , "%endm"
          , "use [42]"
          ])
        [0, 4, 0, 4, 42]

  , testCase "litpool section gets weak symbol and reloc-free word for const" $ do
      r <- assembleTextToObject oisc32Target "0, [7], 0" [] M.empty
      case r of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right obj -> case filter (\s -> secName s == "litpool") (ofSections obj) of
          [sec] -> do
            assertHasWeakSym "__lit_c_00000007" sec
            assertHasWord 7 sec
          _ -> assertFailure "expected exactly one litpool section"

  , testCase "cross-object dedup: two [5]s collapse to one image word" $ do
      obj1 <- asmObj "0, [5], 0"
      obj2 <- asmObj "0, [5], 0"
      case linkObjectFiles oisc32Target defaultLinkOptions
             [("a.o", obj1), ("b.o", obj2)] of
        Left e  -> assertFailure (T.unpack (formatLinkError e))
        Right lr -> case filter (\s -> plSecName s == "litpool") (lrSections lr) of
          [s] -> plSecSize s @?= 1
          xs  -> assertFailure $
                   "expected one litpool section, got " ++ show (length xs)

  , testCase "cross-object: distinct constants both survive" $ do
      obj1 <- asmObj "0, [5], 0"
      obj2 <- asmObj "0, [7], 0"
      case linkObjectFiles oisc32Target defaultLinkOptions
             [("a.o", obj1), ("b.o", obj2)] of
        Left e  -> assertFailure (T.unpack (formatLinkError e))
        Right lr -> case filter (\s -> plSecName s == "litpool") (lrSections lr) of
          [s] -> plSecSize s @?= 2
          xs  -> assertFailure $
                   "expected one litpool section, got " ++ show (length xs)

  , testCase "sim: mem[100] = mem[[10]] - mem[[5]] = 5" $
      -- Layout:
      --   addr 0..3: instr [100, pool_10, pool_5, 4]
      --     mem[100] = mem[pool_10] - mem[pool_5] = 10 - 5 = 5
      --     condition 10 <= 5 is false, so pc += 4 -> 4 (halt)
      --   addr 4..7: halt = [0xFFFFFFFF, 0, 0, 0]
      --   addr 8..9: pool words 10, 5
      assertSimMem
        (T.unlines
          [ "100, [10], [5], 4"
          , ".word 0xFFFFFFFF, 0, 0, 0"
          ])
        100
        [(100, 5)]
  ]

-- Pool-test helpers -------------------------------------------------------

assertContains :: (Eq a, Show a) => a -> [a] -> Assertion
assertContains x xs
  | x `elem` xs = return ()
  | otherwise = assertFailure $ "expected " ++ show x ++ " in " ++ show xs

assertHasReloc :: Text -> Int -> Section -> Assertion
assertHasReloc sym addend sec =
  case [() | RecReloc RkWord s a <- secRecords sec, s == sym, a == addend] of
    (_:_) -> return ()
    [] -> assertFailure $
      "expected RecReloc RkWord " ++ T.unpack sym ++ " " ++ show addend
        ++ " in section " ++ T.unpack (secName sec)
        ++ "; got: " ++ show (secRecords sec)

assertHasWord :: Int -> Section -> Assertion
assertHasWord v sec =
  case [() | RecWord w <- secRecords sec, w == v] of
    (_:_) -> return ()
    [] -> assertFailure $
      "expected RecWord " ++ show v ++ " in section " ++ T.unpack (secName sec)

assertHasWeakSym :: Text -> Section -> Assertion
assertHasWeakSym name sec =
  case [() | RecSym n LkWeak _ <- secRecords sec, n == name] of
    (_:_) -> return ()
    [] -> assertFailure $
      "expected weak symbol " ++ T.unpack name ++ " in section "
        ++ T.unpack (secName sec)
        ++ "; got: " ++ show (secRecords sec)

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

-- Read one byte from UART in (0xFFFFFFFC) into addr 10, then halt.
--   addr 0..3: [10, 0xFFFFFFFC, 11, 4]  ; mem[10] = uart_in - mem[11] = byte - 0
--   addr 4..7: halt
--   addr 10:   destination (initially 0)
--   addr 11:   zero (initially 0)
readByte :: Text
readByte = T.unlines
  [ ".word 10, 0xFFFFFFFC, 11, 4"
  , ".word 0xFFFFFFFF, 0, 0, 0"
  , ".org 10"
  , ".word 0"
  , ".word 0"
  ]

-- Echo: read a byte from UART in and write it to UART out, then halt.
--   addr 0..3: [0xFFFFFFFA, 0xFFFFFFFC, 11, 4]  ; uart_out = uart_in - 0
--   addr 4..7: halt
--   addr 11:   zero
echoOne :: Text
echoOne = T.unlines
  [ ".word 0xFFFFFFFA, 0xFFFFFFFC, 11, 4"
  , ".word 0xFFFFFFFF, 0, 0, 0"
  , ".org 11"
  , ".word 0"
  ]

simTests :: [TestTree]
simTests =
  [ testCase "store 42 via subtract" $
      assertSimMem storeVal42 100 [(100, 42)]
  , testCase "subtraction result" $
      assertSimMem sub42 100 [(10, 42)]
  , testCase "halt address 0xFFFFFFFF triggers halt" $
      assertSimMem ".word 0xFFFFFFFF, 0, 0, 0" 10 []
  , testCase "uart in: read one byte into mem" $
      assertSimIO readByte 10 "A" [(10, 65)] ""
  , testCase "uart in: empty input reads as 0" $
      assertSimIO readByte 10 "" [(10, 0)] ""
  , testCase "uart in/out: echo one byte" $
      assertSimIO echoOne 10 "Z" [] "Z"
  , testCase "demo 07_rpn: multiply and print" $
      assertDemoIO "demos/07_rpn.s" 500000 "2 3 * p\n" "6\n"
  , testCase "demo 07_rpn: add and print" $
      assertDemoIO "demos/07_rpn.s" 500000 "3 4 + p\n" "7\n"
  , testCase "demo 07_rpn: two-digit result prints MSB-first" $
      assertDemoIO "demos/07_rpn.s" 500000 "5 7 + p\n" "12\n"
  , testCase "demo 07_rpn: three-digit result" $
      assertDemoIO "demos/07_rpn.s" 1000000 "11 12 * p\n" "132\n"
  , testCase "demo 08_stc: subroutine-threaded add and print" $
      assertDemoIO "demos/08_stc.s" 100000 "" "12\n"
  , testCase "demo 09_rpn_stc: basic addition" $
      assertDemoIO "demos/09_rpn_stc.s" 5000000 "5 7 + p\n" "12\n"
  , testCase "demo 09_rpn_stc: compound expression" $
      assertDemoIO "demos/09_rpn_stc.s" 5000000 "3 4 + 2 * p\n" "14\n"
  , testCase "demo 10_fib: fib(10) = 55" $
      assertDemoIO "demos/10_fib.s" 10000000 "" "55\n"
  , testCase "demo 11_bubblesort: sorts [5,3,8,1,9] ascending" $
      assertDemoIO "demos/11_bubblesort.s" 5000000 "" "5\n3\n8\n1\n9\n1\n3\n5\n8\n9\n"
  ]

-- ---------------------------------------------------------------------------
-- Library op tests (bitwise, shifts, division, signed branches)
-- ---------------------------------------------------------------------------

libTests :: [TestTree]
libTests =
  [ testCase "and/or/xor/not/eq/neq" $
      assertFixtureIO "test/fixtures/t_bitwise.s" 500000
        "8\n12\n10\n4294967295\n1\n0\n1\n0\n"
  , testCase "shl/shr/sar" $
      assertFixtureIO "test/fixtures/t_shifts.s" 500000
        "8\n1\n2\n4294967294\n"
  , testCase "div/mod/idiv/imod" $
      assertFixtureIO "test/fixtures/t_divmod.s" 500000
        "3\n2\n4294967292\n4294967295\n"
  , testCase "signed branches and cmps" $
      assertFixtureIO "test/fixtures/t_signed.s" 500000
        "1\n0\n1\n4294967295\n"
  , testCase "demo 05_indirect: ld/st via pointer" $
      assertDemoIO "demos/05_indirect.s" 50000 "" ""
  , testCase "puts: emits a strz string" $
      assertFixtureIO "test/fixtures/t_puts.s" 50000
        "hello world\n"
  , testCase "hex: puthex32 and gethex_word round-trip" $
      assertFixtureIO "test/fixtures/t_hex.s" 500000
        "deadbeef\n00000000\nffffffff\n12345678\ndeadbeef\n"
  , testCase "line: readline echoes captured line" $
      assertFixtureIOInput "test/fixtures/t_line.s" 500000
        "hello world\n"
        "hello world\n"
  ]

-- ---------------------------------------------------------------------------
-- Interactive monitor tests (demos/12_monitor.s)
-- ---------------------------------------------------------------------------

monitorTests :: [TestTree]
monitorTests =
  [ testCase "monitor: quit immediately" $
      assertDemoIO "demos/12_monitor.s" 200000
        "q\n"
        "ULQ monitor. ? for help.\n> "
  , testCase "monitor: empty line reprompts" $
      assertDemoIO "demos/12_monitor.s" 200000
        "\nq\n"
        "ULQ monitor. ? for help.\n> > "
  , testCase "monitor: help" $
      assertDemoIO "demos/12_monitor.s" 200000
        "?\nq\n"
        (  "ULQ monitor. ? for help.\n> "
        ++ "commands (hex args; abbreviate to a unique prefix):\n"
        ++ "  memdump ADDR [LEN]   hex memory dump (m)\n"
        ++ "  print ADDR [LEN]     decimal memory dump\n"
        ++ "  disasm ADDR [LEN]    disassemble\n"
        ++ "  :ADDR W...           load words\n"
        ++ "  write ADDR VAL       write one word\n"
        ++ "  string ADDR text     store ASCII text\n"
        ++ "  fill ADDR LEN VAL    fill range with VAL\n"
        ++ "  copy SRC DST LEN     copy range\n"
        ++ "  test ADDR LEN [VAL]  write+verify range\n"
        ++ "  sum ADDR LEN         xor checksum\n"
        ++ "  go ADDR              call user code (retl/rets)\n"
        ++ "  regs                 dump runtime cells\n"
        ++ "  help / ?             this help\n"
        ++ "  quit                 halt\n"
        ++ "> ")
  , testCase "monitor: ambiguous prefix" $
      -- 's' prefixes both sum and string. ('d' is now unique to disasm.)
      assertDemoIO "demos/12_monitor.s" 200000
        "s\nq\n"
        "ULQ monitor. ? for help.\n> ? ambiguous\n> "
  , testCase "monitor: long name (disassemble) works" $
      assertDemoIO "demos/12_monitor.s" 2000000
        ":8000 ffffffff 0 0 0\ndisasm 8000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00008000:  ffffffff 00000000 00000000 00000000      (0xffffffff, zero, zero, zero)\n> "
  , testCase "monitor: print (decimal dump)" $
      assertDemoIO "demos/12_monitor.s" 2000000
        ":4000 1 2 3 4\nprint 4000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00004000: 1 2 3 4 \n> "
  , testCase "monitor: memdump abbreviates to m" $
      assertDemoIO "demos/12_monitor.s" 2000000
        ":4000 deadbeef cafebabe 12345678 00000000\nm 4000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00004000: deadbeef cafebabe 12345678 00000000  ..x.\n> "
  , testCase "monitor: string entry then dump" $
      -- 'H'=0x48, 'i'=0x69; the third cell is the 0 terminator.
      assertDemoIO "demos/12_monitor.s" 2000000
        "string 4000 Hi\nmemdump 4000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00004000: 00000048 00000069 00000000 00000000  Hi..\n> "
  , testCase "monitor: memory test ok" $
      assertDemoIO "demos/12_monitor.s" 2000000
        "test 4000 4\nq\n"
        "ULQ monitor. ? for help.\n> ok\n> "
  , testCase "monitor: continue from last dump" $
      -- Bare `m` resumes where the previous dump ended (cont_addr).
      assertDemoIO "demos/12_monitor.s" 2000000
        "f 4000 8 0\nm 4000 4\nm\nq\n"
        (  "ULQ monitor. ? for help.\n> > "
        ++ "00004000: 00000000 00000000 00000000 00000000  ....\n"
        ++ "> 00004004: 00000000 00000000 00000000 00000000  ....\n> ")
  , testCase "monitor: unknown command" $
      assertDemoIO "demos/12_monitor.s" 200000
        "z\nq\n"
        "ULQ monitor. ? for help.\n> ?\n> "
  , testCase "monitor: load and dump one row" $
      -- ASCII gutter shows the LOW byte of each word: 0xef '.' (>0x7e),
      -- 0xbe '.' (>0x7e), 0x78 'x' (printable), 0x00 '.' (<0x20).
      assertDemoIO "demos/12_monitor.s" 2000000
        ":4000 deadbeef cafebabe 12345678 00000000\nmemdump 4000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00004000: deadbeef cafebabe 12345678 00000000  ..x.\n> "
  , testCase "monitor: write single word" $
      -- 0xabcd1234 low byte = 0x34 '4'; the three pad cells are zero ('.').
      -- Layout: 8-hex + 1 space, repeated 4 times = 36 cols; pads are
      -- 9 blanks each, so 1 real + 3 pads gives 9 + 27 = 36 chars after
      -- the address. Then a gutter space + 4 ASCII bytes.
      assertDemoIO "demos/12_monitor.s" 2000000
        "w 2000 abcd1234\nmemdump 2000 1\nq\n"
        "ULQ monitor. ? for help.\n> > 00002000: abcd1234                             4...\n> "
  , testCase "monitor: fill" $
      assertDemoIO "demos/12_monitor.s" 2000000
        "f 3000 4 41\nmemdump 3000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00003000: 00000041 00000041 00000041 00000041  AAAA\n> "
  , testCase "monitor: copy" $
      assertDemoIO "demos/12_monitor.s" 2000000
        ":4000 11 22 33 44\nc 4000 5000 4\nmemdump 5000 4\nq\n"
        "ULQ monitor. ? for help.\n> > > 00005000: 00000011 00000022 00000033 00000044  .\"3D\n> "
  , testCase "monitor: xor sum" $
      -- 0xff ^ 0x0f ^ 0xf0 = 0.
      assertDemoIO "demos/12_monitor.s" 2000000
        ":6000 ff 0f f0\nsu 6000 3\nq\n"
        "ULQ monitor. ? for help.\n> > 00000000\n> "
  , testCase "monitor: regs (stable cells)" $
      -- Only check the constant cells. Later entries (ra, pchr, pptr, hxv,
      -- linelen, linepos) hold whatever the dispatcher last left there.
      assertDemoIOPrefix "demos/12_monitor.s" 3000000
        "r\nq\n"
        "ULQ monitor. ? for help.\n> zero=00000000\nneg1=ffffffff\none=00000001\n"
  , testCase "monitor: go calls and returns via retl" $
      -- Load a one-instruction routine at 0x7000 that simply does `retl`.
      -- retl expands to two words: [ret_jmp+3, ra, zero, ret_jmp] and
      -- [zero, zero, zero, 0]. Hand-assembled with ret_jmp at 0x7004:
      --   word 0: 0x7007  (= ret_jmp+3, patch the N field of next instr)
      --   word 1: 0x08    (= ra)
      --   word 2: 0x00    (= zero)
      --   word 3: 0x7004  (= ret_jmp; branch target after the patch)
      --   word 4: 0x00    (zero, zero, zero, 0 — N gets patched)
      --   word 5: 0x00
      --   word 6: 0x00
      --   word 7: 0x00
      assertDemoIO "demos/12_monitor.s" 3000000
        ":7000 7007 8 0 7004 0 0 0 0\ng 7000\nq\n"
        "ULQ monitor. ? for help.\n> > > "
  , testCase "monitor: disassemble a halt" $
      assertDemoIO "demos/12_monitor.s" 2000000
        ":8000 ffffffff 0 0 0\ndi 8000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00008000:  ffffffff 00000000 00000000 00000000      (0xffffffff, zero, zero, zero)\n> "
  , testCase "monitor: disassemble inc/dec/jmp" $
      -- tmp1 = 0x6, neg1 = 0x4, one = 0x5; * suffix on N when N == pc+4.
      assertDemoIO "demos/12_monitor.s" 2000000
        ":9000 6 6 4 9004\n:9004 6 6 5 9008\n:9008 0 0 0 8000\ndi 9000 c\nq\n"
        "ULQ monitor. ? for help.\n> > > > 00009000:  00000006 00000006 00000004 00009004*     (tmp1, tmp1, neg1, 0x00009004)\n00009004:  00000006 00000006 00000005 00009008*     (tmp1, tmp1, one, 0x00009008)\n00009008:  00000000 00000000 00000000 00008000      (zero, zero, zero, 0x00008000)\n> "
  ]

-- ---------------------------------------------------------------------------
-- Lisp interpreter tests (demos/13_protolisp.s)
-- ---------------------------------------------------------------------------

lispTests :: [TestTree]
lispTests =
  [ testCase "lisp: quote returns its argument unevaluated" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(quote (a b c))\n" "(a b c)\n"
  , testCase "lisp: quote shorthand" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "'(a b c)\n" "(a b c)\n"
  , testCase "lisp: car" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(car '(a b c))\n" "a\n"
  , testCase "lisp: cdr" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(cdr '(a b c))\n" "(b c)\n"
  , testCase "lisp: cons builds a list" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(cons 'x '(y z))\n" "(x y z)\n"
  , testCase "lisp: cons builds a dotted pair" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(cons 'a 'b)\n" "(a . b)\n"
  , testCase "lisp: eq is identity on interned symbols" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(eq 'a 'a)\n(eq 'a 'b)\n" "t\nnil\n"
  , testCase "lisp: eq distinguishes distinct cons cells" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(eq '(a) '(a))\n" "nil\n"
  , testCase "lisp: atom" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "(atom 'a)\n(atom '(a))\n" "t\nnil\n"
  , testCase "lisp: empty list reads and prints as nil" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "()\n" "nil\n"
  , testCase "lisp: cond picks the first true clause" $
      assertDemoIO "demos/13_protolisp.s" 5000000
        "(cond ((atom '(x)) 'no) (t 'yes))\n" "yes\n"
  , testCase "lisp: define and apply a lambda" $
      assertDemoIO "demos/13_protolisp.s" 5000000
        "(define id (lambda (x) x))\n(id 'hello)\n" "id\nhello\n"
  , testCase "lisp: multi-argument lambda" $
      assertDemoIO "demos/13_protolisp.s" 5000000
        "(define mk (lambda (a b) (cons a b)))\n(mk 'x 'y)\n" "mk\n(x . y)\n"
  , testCase "lisp: recursive member" $
      assertDemoIO "demos/13_protolisp.s" 20000000
        ("(define member (lambda (x l) (cond ((atom l) nil)"
          ++ " ((eq x (car l)) t) (t (member x (cdr l))))))\n"
          ++ "(member 'c '(a b c d))\n(member 'z '(a b c d))\n")
        "member\nt\nnil\n"
  , testCase "lisp: recursive append" $
      assertDemoIO "demos/13_protolisp.s" 20000000
        ("(define append (lambda (a b) (cond ((atom a) b)"
          ++ " (t (cons (car a) (append (cdr a) b))))))\n"
          ++ "(append '(a b) '(c d))\n")
        "append\n(a b c d)\n"
  , testCase "lisp: tail-recursive reverse" $
      assertDemoIO "demos/13_protolisp.s" 20000000
        ("(define rev (lambda (l acc) (cond ((atom l) acc)"
          ++ " (t (rev (cdr l) (cons (car l) acc))))))\n"
          ++ "(rev '(a b c) ())\n")
        "rev\n(c b a)\n"
  , testCase "lisp: blank line reprompts silently, EOF halts" $
      assertDemoIO "demos/13_protolisp.s" 5000000 "'a\n\n'b\n" "a\nb\n"
  , testCase "lisp: line comments are ignored" $
      assertDemoIO "demos/13_protolisp.s" 5000000
        "; a comment\n(car '(a b)) ; trailing comment\n" "a\n"
  , testCase "lisp: an expression may span multiple input lines" $
      assertDemoIO "demos/13_protolisp.s" 5000000
        "(cons\n  'a\n  '(b c))\n" "(a b c)\n"
  ]

-- ---------------------------------------------------------------------------
-- Symbolic decimal-arithmetic library (demos/decimal.lisp on 13_protolisp.s)
-- ---------------------------------------------------------------------------

lispDecimalTests :: [TestTree]
lispDecimalTests =
  [ testCase "decimal: plus/minus/times on symbolic digit-lists" $
      assertLispDecimal
        (unlines
          -- A digit is a tally list of `i`s (its length is its value); a number
          -- is a list of digits, most-significant first. 7=((i*7)), 15=((i)(i*5)).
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

-- ---------------------------------------------------------------------------
-- Typed Lisp with a copying collector (lisp/lisp.s)
-- ---------------------------------------------------------------------------

lispTypedTests :: [TestTree]
lispTypedTests =
  [ testCase "typed: fixnums read and print" $
      assertDemoIO "lisp/lisp.s" 5000000 "42\n0\n7\n" "42\n0\n7\n"
  , testCase "typed: addition and subtraction" $
      assertDemoIO "lisp/lisp.s" 5000000 "(+ 2 3)\n(- 10 4)\n" "5\n6\n"
  , testCase "typed: multiplication, division, modulo" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(* 6 7)\n(/ 20 3)\n(mod 20 3)\n" "42\n6\n2\n"
  , testCase "typed: negative literals read and print" $
      assertDemoIO "lisp/lisp.s" 5000000
        "-5\n(- 0 1)\n(- 3 8)\n" "-5\n-1\n-5\n"
  , testCase "typed: arithmetic on negative operands" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(+ -3 10)\n(+ -3 -4)\n(* -6 7)\n(* -6 -7)\n(* 7 -1)\n"
        "7\n-7\n-42\n42\n-7\n"
  , testCase "typed: signed division truncates toward zero" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(/ -20 3)\n(/ 20 -3)\n(mod -20 3)\n(mod 20 -3)\n"
        "-6\n-6\n-2\n2\n"
  , testCase "typed: a lone - is still subtraction, not a number" $
      assertDemoIO "lisp/lisp.s" 5000000 "(- 9 2)\n" "7\n"
  , testCase "typed: comparisons return t / nil (signed)" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(= 5 5)\n(= 5 6)\n(< 2 5)\n(< 5 2)\n(< -3 2)\n(< 2 -3)\n(< -5 -2)\n"
        "#t\nnil\n#t\nnil\n#t\nnil\n#t\n"
  , testCase "typed: eq? and pair? work on fixnums" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(eq? 3 3)\n(eq? 3 4)\n(pair? 5)\n(pair? '(a))\n" "#t\nnil\nnil\n#t\n"
  , testCase "typed: numbers mix with symbolic lists" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(cons 1 (cons 'a nil))\n(car '(7 8 9))\n(cdr '(7 8 9))\n"
        "(1 a)\n7\n(8 9)\n"
  , testCase "typed: recursive factorial returns a number" $
      assertDemoIO "lisp/lisp.s" 20000000
        ("(define fact (lambda (n) (cond ((= n 0) 1)"
          ++ " (t (* n (fact (- n 1)))))))\n(fact 5)\n(fact 6)\n")
        "fact\n120\n720\n"
  , testCase "typed: a type error aborts the form and the REPL continues" $
      -- (+ 1 'a) is not a number; raise prints the message and unwinds to the
      -- REPL top WITHOUT printing a result, then the next form evaluates fine.
      -- Expression context (  at: ... ) requires LISP_SAFE=1.
      assertDemoIODefs "lisp/lisp.s" [("LISP_SAFE", "1")] 5000000
        "(+ 1 (quote a))\n(+ 2 3)\n"
        "ERR: not a number\n  at: (+ 1 (quote a))\n5\n"
  , testCase "typed: applying a non-function raises and recovers" $
      assertDemoIODefs "lisp/lisp.s" [("LISP_SAFE", "1")] 5000000
        "(define x 5)\n(x 1)\n(+ 2 3)\n"
        "x\nERR: not a function\n  at: (x 1)\n5\n"
  , testCase "typed: session is healthy after an error unwind" $
      -- After an error mid-evaluation the stacks are reset, so a subsequent
      -- deeply recursive computation still works (no stranded stack state).
      assertDemoIODefs "lisp/lisp.s" [("LISP_SAFE", "1")] 20000000
        ("(* 2 (quote oops))\n"
          ++ "(define fact (lambda (n) (cond ((= n 0) 1)"
          ++ " (t (* n (fact (- n 1)))))))\n(fact 5)\n")
        "ERR: not a number\n  at: (* 2 (quote oops))\nfact\n120\n"
  , testCase "typed: reader reports unclosed lists" $
      assertDemoIO "lisp/lisp.s" 5000000 "(a b\n" "ERR: unclosed list\n"
  , testCase "typed: reader reports unexpected close paren" $
      assertDemoIO "lisp/lisp.s" 5000000 ")\n" "ERR: unexpected ')'\n"
  , testCase "typed: reader reports overlong tokens" $
      assertDemoIO "lisp/lisp.s" 20000000
        (replicate 129 'x' ++ "\n")
        "ERR: token too long\n"
  , testCase "typed: image fits below SYMLIST (layout guard)" $ do
      -- The interpreter + library is emitted upward from 0x200 and must stay
      -- below SYMLIST (0x3000), or it overwrites the runtime symbol table. The
      -- assembler has no %assert, so this is the build-time guard for it.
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
  , testCase "typed: getc reads stdin byte as fixnum" $
      -- After readline consumes the form line, getc blocks on the next UART byte.
      assertDemoIO "lisp/lisp.s" 5000000 "(getc)\nA\n" "65\n"
  , testCase "typed: getc returns 0 on EOF" $
      assertDemoIO "lisp/lisp.s" 5000000 "(getc)\n" "0\n"
  , testCase "typed: putc emits raw characters" $
      -- Each top-level putc emits its byte, then the REPL prints its nil result.
      assertDemoIO "lisp/lisp.s" 5000000 "(putc 65)(putc 66)(putc 10)\n"
        "Anil\nBnil\n\nnil\n"
  , testCase "typed: putc + begin sequence side effects" $
      -- begin evaluates forms left-to-right and returns the last value; nested
      -- begins drive a sequence of putc side effects -- the mechanism the
      -- Mandelbrot renderer uses to draw a row character by character.
      assertDemoIO "lisp/lisp.s" 5000000
        "(begin (putc 88) (begin (putc 89) (putc 90)))\n"
        "XYZnil\n"
  , testCase "typed: fast multiply yields correct large products" $
      assertDemoIO "lisp/lisp.s" 5000000
        "(* 12345 6789)\n(* 20000 20000)\n(/ (* 1000 1000) 7)\n"
        "83810205\n400000000\n142857\n"
  , testCase "typed: copying GC reclaims across many allocations" $
      -- Tiny 1024-cell semispaces make the collector fire repeatedly while we
      -- build and measure lists; correct results prove that live conses are
      -- relocated and every reachable pointer is fixed up. The final (build 5)
      -- prints a list that itself survived several collections.
      assertDemoIODefs "lisp/lisp.s" [("SEMISIZE", "0x800")] 400000000
        ("(define len (lambda (l) (cond ((null? l) 0)"
          ++ " (else (+ 1 (len (cdr l)))))))\n"
          ++ "(define build (lambda (n) (cond ((= n 0) nil)"
          ++ " (else (cons n (build (- n 1)))))))\n"
          ++ "(len (build 100))\n(len (build 100))\n(len (build 100))\n(build 5)\n")
        "len\nbuild\n100\n100\n100\n(5 4 3 2 1)\n"
  , testCase "typed: modular tests/*.lisp self-checking suites pass" $
      assertLispTestSuite "lisp/tests" 100000000
  , testCase "typed: 1,000,000-iteration tail loop runs in bounded stack" $
      -- Proper tail calls: this would exhaust the control stack under the old
      -- recursive evaluator; it now completes because tail positions reuse the
      -- current eval frame.
      assertDemoIO "lisp/lisp.s" 600000000
        "(define (count n) (if (= n 0) 'done (count (- n 1))))\n(count 1000000)\n"
        "count\ndone\n"
  , testCase "typed: meta_eval.lisp metacircular demo" $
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

-- ---------------------------------------------------------------------------
-- Listing / map / litpool-dump / ulqdump renderers
-- ---------------------------------------------------------------------------

listingTests :: [TestTree]
listingTests =
  [ testCase "asm listing: section header appears for text section" $ do
      r <- assembleText oisc32Target ".word 0xDEAD\nmain: .word 0x42\n" [] M.empty
      case r of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right ar -> do
          let out = renderTUListing ar
          assertTextContains "section text" out
          assertTextContains "base=" out
          assertTextContains "size=" out

  , testCase "asm listing: per-section base computed from listing entries" $ do
      r <- assembleText oisc32Target
            ".org 0x40\n.word 0xDEAD\nmain: .word 0x42\n" [] M.empty
      case r of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right ar -> do
          let secs = arSections ar
              textSec = lookup3 "text" secs
          textSec @?= Just (0x40, 2)

  , testCase "asm litpool dump: orderly entries for two distinct constants" $ do
      r <- assembleText oisc32Target
            "zero: .word 0\nmain: zero, [42], [43], 0\n" [] M.empty
      case r of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right ar -> do
          let out = renderLitpoolFromAsm ar
              names = map fst (arLitpool ar)
          length names @?= 2
          assertTextContains "__lit_c_0000002a" out
          assertTextContains "__lit_c_0000002b" out

  , testCase "asm litpool dedup: two [5] in one TU collapse to one entry" $ do
      r <- assembleText oisc32Target
            "zero: .word 0\nmain: zero, [5], [5], 0\n" [] M.empty
      case r of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right ar -> length (arLitpool ar) @?= 1

  , testCase "asm result: arWords matches arListing entries" $ do
      r <- assembleText oisc32Target ".word 0xDEAD\nmain: .word 0x42\n" [] M.empty
      case r of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right ar ->
          length (arListing ar) @?= length (arWords ar)

  , testCase "link map: contains Inputs, Sections, Total, Symbols headings" $ do
      objR <- assembleTextToObject oisc32Target
              ".word 0xDEAD\nmain: .word 0x42\n" [] M.empty
      case objR of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right obj -> do
          case linkObjectFiles oisc32Target defaultLinkOptions [("foo.o", obj)] of
            Left le -> assertFailure (T.unpack (formatLinkError le))
            Right lr -> do
              let m = renderLinkMap lr
              assertTextContains "Inputs:"           m
              assertTextContains "Sections:"         m
              assertTextContains "Total image size:" m
              assertTextContains "Symbols (sorted"   m
              assertTextContains "foo.o"             m

  , testCase "link result: lrTotalWords equals length lrWords" $ do
      objR <- assembleTextToObject oisc32Target
              ".word 0xDEAD\nmain: .word 0x42\n" [] M.empty
      case objR of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right obj ->
          case linkObjectFiles oisc32Target defaultLinkOptions [("a.o", obj)] of
            Left le -> assertFailure (T.unpack (formatLinkError le))
            Right lr -> lrTotalWords lr @?= length (lrWords lr)

  , testCase "link litpool dump: shared litpool from two objects dedups" $ do
      objR1 <- assembleTextToObject oisc32Target
                ".global zero\nzero: .word 0\nmain: zero, [99], zero, 0\n" [] M.empty
      objR2 <- assembleTextToObject oisc32Target
                ".global other\nother: zero, [99], zero, 0\n" [] M.empty
      case (objR1, objR2) of
        (Right o1, Right o2) ->
          case linkObjectFiles oisc32Target
                 (defaultLinkOptions { loSectionBases =
                    [("text", 0), ("litpool", 0x1000)] })
                 [("a.o", o1), ("b.o", o2)] of
            Left le -> assertFailure (T.unpack (formatLinkError le))
            Right lr -> do
              let lp = lrLitpool lr
                  dump = renderLitpoolFromLink lr
              length lp @?= 1
              assertTextContains "__lit_c_00000063" dump
        _ -> assertFailure "expected both assemblies to succeed"

  , testCase "obj sections: rendered for an assembled object" $ do
      objR <- assembleTextToObject oisc32Target
              ".word 0xDEAD\nmain: .word 0x42\n" [] M.empty
      case objR of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right obj -> do
          let out = renderObjSections obj
          assertTextContains "Sections:" out
          assertTextContains "text"      out

  , testCase "obj symbols: rendered with section-relative offsets" $ do
      objR <- assembleTextToObject oisc32Target
              ".global main\n.word 0xDEAD\nmain: .word 0x42\n" [] M.empty
      case objR of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right obj -> do
          let out = renderObjSymbols obj
          assertTextContains "main" out
  ]
  where
    lookup3 :: Text -> [(Text, Int, Int)] -> Maybe (Int, Int)
    lookup3 k xs = case [(b, s) | (n, b, s) <- xs, n == k] of
      (x : _) -> Just x
      []      -> Nothing

assertTextContains :: Text -> Text -> Assertion
assertTextContains needle haystack
  | needle `T.isInfixOf` haystack = return ()
  | otherwise = assertFailure $
      "expected output to contain " ++ show needle ++ ", got:\n" ++ T.unpack haystack
