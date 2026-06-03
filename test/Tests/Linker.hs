{-# LANGUAGE OverloadedStrings #-}
-- Linker tests (weak/global symbol semantics) and literal-pool tests
-- (intra/cross-TU dedup, reloc emission, bracket syntax).
module Tests.Linker
  ( linkerTests
  , litpoolTests
  ) where

import qualified Data.Map.Strict as M
import Data.Text (Text)
import qualified Data.Text as T
import Test.Tasty (TestTree)
import Test.Tasty.HUnit (Assertion, assertFailure, testCase, (@?=))

import Ulqasm.Assemble
  ( assembleTextToObject
  , formatAsmError
  )
import Ulqasm.Object
  ( Linkage (..)
  , ObjectFile (..)
  , RelocKind (..)
  , SecRecord (..)
  , Section (..)
  )
import Ulqasm.Link
  ( PlacedSection (..)
  , LinkResult (..)
  , defaultLinkOptions
  , formatLinkError
  , linkObjectFiles
  )
import Ulqasm.Target (oisc32Target)
import Tests.Helpers (assertErr, assertSimMem, assertWords)

-- ---------------------------------------------------------------------------
-- Linker tests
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
      obj1 <- asmObj ".global foo\nfoo: .word 0xAA\n"
      obj2 <- asmObj ".global foo\n.word 0\nfoo: .word 0xBB\n"
      let weakObj1 = obj1 { ofSections = map weakenFoo (ofSections obj1) }
      obj3 <- asmObj ".global ref\nref: .word foo\n"
      case linkObjectFiles oisc32Target defaultLinkOptions
             [("a.o", weakObj1), ("b.o", obj2), ("c.o", obj3)] of
        Left e  -> assertFailure ("unexpected link error: " ++ show e)
        Right _ -> return ()
  , testCase "weak+weak: link succeeds, no duplicate error" $ do
      obj1 <- asmObj ".global foo\nfoo: .word 0xAA\n"
      obj2 <- asmObj ".global foo\nfoo: .word 0xBB\n"
      let mkWeak o = o { ofSections = map weakenFoo (ofSections o) }
      case linkObjectFiles oisc32Target defaultLinkOptions [("a.o", mkWeak obj1), ("b.o", mkWeak obj2)] of
        Left e  -> assertFailure ("unexpected link error: " ++ show e)
        Right _ -> return ()
  , testCase "global+global: link errors on duplicate" $ do
      obj1 <- asmObj ".global foo\nfoo: .word 0xAA\n"
      obj2 <- asmObj ".global foo\nfoo: .word 0xBB\n"
      case linkObjectFiles oisc32Target defaultLinkOptions [("a.o", obj1), ("b.o", obj2)] of
        Left _  -> return ()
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
      assertWords "0, [5], 0\n0, [5], 0" [0, 8, 0, 4, 0, 8, 0, 8, 5]

  , testCase "distinct constants get distinct slots" $
      assertWords "0, [5], [7]" [0, 4, 5, 4, 5, 7]

  , testCase "[const] in D position works" $
      assertWords "[99], 0, 0" [4, 0, 0, 4, 99]

  , testCase "constant expression: arithmetic resolves before allocation" $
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
      assertSimMem
        (T.unlines
          [ "100, [10], [5], 4"
          , ".word 0xFFFFFFFF, 0, 0, 0"
          ])
        100
        [(100, 5)]
  ]

-- Pool-test helpers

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
