{-# LANGUAGE OverloadedStrings #-}
-- Listing, link-map, litpool-dump, and object-dump renderer tests.
module Tests.Listing (listingTests) where

import qualified Data.Map.Strict as M
import Data.Text (Text)
import qualified Data.Text as T
import Test.Tasty (TestTree)
import Test.Tasty.HUnit (Assertion, assertFailure, testCase, (@?=))

import Ulqasm.Assemble
  ( AsmResult (..)
  , assembleText
  , assembleTextToObject
  , formatAsmError
  )
import Ulqasm.Link
  ( LinkOptions (..)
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
import Ulqasm.Target (oisc32Target)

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
