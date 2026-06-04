{-# LANGUAGE OverloadedStrings #-}
-- | Shared rendering primitives for the assembler listing (@ulqas --list@),
--   linker map (@ulqld --list@), litpool dumps, and the @ulqdump@
--   introspection tool. Centralising these here keeps formatting consistent
--   across all three CLIs.
--
--   Everything in this module is pure text rendering: callers pass in the
--   already-assembled or already-linked data structures.
module Ulqasm.Listing (
  -- * Format helpers
  padR, padL, hex8, hex4, hexN, tshow,
  -- * Instruction rendering
  DecodedInstr (..), decodeInstr, renderInstr,
  -- * Symbol resolution
  SymbolIndex, symIndexFromMap, symIndexFromPlaced, symIndexFromObject,
  lookupSym,
  -- * Litpool key rendering
  renderLitKey,
  -- * Listing rendering (assembler, per-TU, section-relative)
  renderTUListing,
  -- * Litpool dump (shared)
  renderLitpoolFromAsm, renderLitpoolFromLink,
  -- * Linker map
  renderLinkMap,
  -- * Object-file introspection (used by ulqdump)
  renderObjHeader, renderObjSections, renderObjSymbols,
  renderObjContents, renderObjDisasm,
) where

import Data.Bits ((.&.))
import qualified Data.IntMap.Strict as IM
import Data.List (sortBy)
import qualified Data.Map.Strict as M
import Data.Ord (comparing)
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T
import Numeric (showHex)

import Ulqasm.Assemble (AsmResult (..), LitKey (..), ListingEntry (..), RawLine (..))
import Ulqasm.Link
  ( LinkResult (..)
  , PlacedSection (..)
  , PlacedSymbol (..)
  )
import Ulqasm.Object
  ( Linkage (..)
  , ObjectFile (..)
  , Section (..)
  , secRecords
  , sectionSymbols
  , sectionWords
  )

------------------------------------------------------------
-- Generic helpers
------------------------------------------------------------

padR :: Int -> Text -> Text
padR n t = t <> T.replicate (max 0 (n - T.length t)) " "

padL :: Int -> Text -> Text
padL n t = T.replicate (max 0 (n - T.length t)) " " <> t

tshow :: Show a => a -> Text
tshow = T.pack . show

hexN :: Int -> Int -> Text
hexN width n =
  let masked = n .&. 0xFFFFFFFF
      s = showHex masked ""
      pad = max 0 (width - length s)
  in "0x" <> T.pack (replicate pad '0' ++ s)

hex8 :: Int -> Text
hex8 = hexN 8

hex4 :: Int -> Text
hex4 = hexN 4

------------------------------------------------------------
-- Instruction decoding
------------------------------------------------------------

-- | One OISC-32 instruction decoded from four consecutive words.
data DecodedInstr = DecodedInstr
  { diD :: !Int
  , diA :: !Int
  , diB :: !Int
  , diN :: !Int
  } deriving (Show, Eq)

decodeInstr :: [Int] -> Maybe DecodedInstr
decodeInstr [d, a, b, n] = Just (DecodedInstr d a b n)
decodeInstr _ = Nothing

-- | Render one instruction with operands annotated by symbol name when
--   the operand's value matches a known symbol address. Output:
--   @D=0x00000008 A=0x00000000 B=0x00000018 N=0x00000084   ; ra, zero, ?, main@
renderInstr :: SymbolIndex -> DecodedInstr -> Text
renderInstr sx (DecodedInstr d a b n) =
  let opTxt label v = label <> "=" <> hex8 v
      annot v = case lookupSym sx v of
        Just nm -> nm
        Nothing -> "?"
      ops = T.intercalate " " [opTxt "D" d, opTxt "A" a, opTxt "B" b, opTxt "N" n]
      mnem = T.intercalate ", " (map annot [d, a, b, n])
  in ops <> "  ; " <> mnem

------------------------------------------------------------
-- Symbol resolution
------------------------------------------------------------

-- | Address -> symbol name map. Multiple symbols at the same address are
--   resolved by picking the first one inserted.
newtype SymbolIndex = SymbolIndex (IM.IntMap Text)

symIndexFromMap :: M.Map Text Int -> SymbolIndex
symIndexFromMap m =
  SymbolIndex $ IM.fromListWith (\_ existing -> existing)
    [(addr, name) | (name, addr) <- M.toList m]

symIndexFromPlaced :: [PlacedSymbol] -> SymbolIndex
symIndexFromPlaced ps =
  SymbolIndex $ IM.fromListWith (\_ existing -> existing)
    [(psAddr p, psName p) | p <- ps]

-- | Build a symbol index from an object file using section-relative offsets
--   (the object isn't placed yet, so addresses here are section-local).
symIndexFromObject :: ObjectFile -> SymbolIndex
symIndexFromObject obj =
  SymbolIndex $ IM.fromListWith (\_ existing -> existing)
    [ (off, name)
    | sec <- ofSections obj
    , (name, _, off) <- sectionSymbols sec
    ]

lookupSym :: SymbolIndex -> Int -> Maybe Text
lookupSym (SymbolIndex im) addr = IM.lookup addr im

------------------------------------------------------------
-- Litpool key rendering
------------------------------------------------------------

renderLitKey :: LitKey -> Text
renderLitKey (ConstLit n) = hex8 n <> "  (" <> tshow n <> ")"
renderLitKey (SymLit sym 0) = sym
renderLitKey (SymLit sym k)
  | k > 0 = sym <> " + " <> tshow k
  | otherwise = sym <> " - " <> tshow (negate k)

------------------------------------------------------------
-- Assembler listing (per-TU, section-relative)
------------------------------------------------------------

-- | Render a section-relative listing for one translation unit. For each
--   section, prints the source lines that contributed words to it, with
--   the section-relative offset and the emitted word.
renderTUListing :: AsmResult -> Text
renderTUListing ar = T.intercalate "\n" $
  ["; ulqas listing", ""] ++ concatMap (renderSection ar) (arSections ar)

renderSection :: AsmResult -> (Text, Int, Int) -> [Text]
renderSection ar (secName, base, sz) =
  let entries = filter ((== secName) . leSection) (arListing ar)
      header =
        [ "; ==== section " <> secName <> " ===="
        , ";      base=" <> hex8 base <> "  size=" <> tshow sz <> " words"
        , T.replicate 60 "-"
        , padR 6 "off" <> "  " <> padR 10 "addr" <> "  " <> padR 10 "word" <> "  source"
        ]
      byIx :: M.Map Int [(Int, Int)]
      byIx = foldr addEntry M.empty entries
      addEntry (ListingEntry lix addr w _) m =
        M.insertWith (++) lix [(addr, w)] m
      flatLines = arFlatLines ar
      -- For each flat-source line that has at least one entry in this
      -- section, print it; otherwise skip.
      rendered =
        [ renderOneSourceLine base ln rl ws
        | (i, rl) <- zip [0 ..] flatLines
        , Just ws <- [M.lookup i byIx]
        , let ln = rl
        ]
  in header ++ concat rendered ++ [""]

renderOneSourceLine :: Int -> RawLine -> RawLine -> [(Int, Int)] -> [Text]
renderOneSourceLine base _ rl ws =
  case ws of
    [] -> []
    ((a0, w0) : rest) ->
      let off0 = hex4 (a0 - base)
          srcLoc = " " <> T.pack (rlPath rl) <> ":" <> tshow (rlLineNo rl) <> "  " <> rlText rl
          firstLine = padR 6 off0 <> "  " <> hex8 a0 <> "  " <> hex8 w0 <> srcLoc
          contLines =
            [ padR 6 (hex4 (a - base)) <> "  " <> hex8 a <> "  " <> hex8 w
            | (a, w) <- rest
            ]
      in firstLine : contLines

------------------------------------------------------------
-- Litpool dump (per-TU, from AsmResult)
------------------------------------------------------------

renderLitpoolFromAsm :: AsmResult -> Text
renderLitpoolFromAsm ar = T.intercalate "\n" $
  ["; ulqas litpool dump", ""] ++
  case arLitpool ar of
    [] -> ["; (empty: no [literal] operands used)", ""]
    entries ->
      header : map (renderOne (arLabels ar) (arOrigin ar) (arWords ar)) entries ++ [""]
  where
    header = padR 32 "name" <> "  " <> padR 10 "addr" <> "  " <> padR 10 "word" <> "  key"
    renderOne labels origin wordsArr (name, key) =
      let addr = M.findWithDefault (-1) name labels
          ix = addr - origin
          wordVal = if ix >= 0 && ix < length wordsArr
                       then wordsArr !! ix
                       else 0
      in padR 32 name <> "  "
           <> padR 10 (if addr >= 0 then hex8 addr else "??")
           <> "  " <> padR 10 (hex8 wordVal)
           <> "  " <> renderLitKey key

renderLitpoolFromLink :: LinkResult -> Text
renderLitpoolFromLink lr = T.intercalate "\n" $
  ["; ulqld litpool dump (post-dedup)", ""] ++
  case lrLitpool lr of
    [] -> ["; (empty)", ""]
    entries ->
      header : map renderOne entries ++ [""]
  where
    header = padR 32 "name" <> "  " <> padR 10 "addr" <> "  word"
    renderOne (name, addr, w) =
      padR 32 name <> "  " <> padR 10 (hex8 addr) <> "  " <> hex8 w

------------------------------------------------------------
-- Linker map
------------------------------------------------------------

renderLinkMap :: LinkResult -> Text
renderLinkMap lr = T.intercalate "\n" $
  ["; ulqld link map", ""]
    ++ ["Inputs:"]
    ++ map (("  " <>) . T.pack) (lrInputs lr)
    ++ [""]
    ++ ["Sections:"]
    ++ [hdrSec]
    ++ map renderSec (lrSections lr)
    ++ [""]
    ++ ["Total image size: " <> tshow (lrTotalWords lr) <> " words "
          <> "(" <> tshow (lrTotalWords lr * 4) <> " bytes)"]
    ++ [""]
    ++ ["Symbols (sorted by address):"]
    ++ [hdrSym]
    ++ map renderSym (sortBy (comparing psAddr) (lrSymbols lr))
    ++ [""]
  where
    hdrSec =
      "  " <> padR 12 "name" <> "  " <> padR 10 "base" <> "  "
        <> padR 10 "size" <> "  end"
    renderSec (PlacedSection nm base sz) =
      "  " <> padR 12 nm
        <> "  " <> padR 10 (hex8 base)
        <> "  " <> padR 10 (tshow sz <> "w")
        <> "  " <> hex8 (base + sz)
    hdrSym =
      "  " <> padR 24 "name"
        <> "  " <> padR 10 "addr"
        <> "  " <> padR 10 "section"
        <> "  " <> padR 7 "linkage"
        <> "  object"
    renderSym (PlacedSymbol name obj sec lk addr) =
      "  " <> padR 24 name
        <> "  " <> padR 10 (hex8 addr)
        <> "  " <> padR 10 sec
        <> "  " <> padR 7 (renderLinkage lk)
        <> "  " <> T.pack obj

renderLinkage :: Linkage -> Text
renderLinkage LkLocal = "local"
renderLinkage LkGlobal = "global"
renderLinkage LkExtern = "extern"
renderLinkage LkWeak = "weak"

------------------------------------------------------------
-- Object-file introspection (used by ulqdump)
------------------------------------------------------------

renderObjHeader :: FilePath -> ObjectFile -> Text
renderObjHeader path obj = T.intercalate "\n"
  [ "; ulqdump  " <> T.pack path
  , ";   format version: " <> tshow (ofVersion obj)
  , ";   sources: " <> T.intercalate ", " (map T.pack (ofSources obj))
  , ""
  ]

renderObjSections :: ObjectFile -> Text
renderObjSections obj = T.intercalate "\n" $
  ["Sections:"]
    ++ [hdr]
    ++ map renderOne (ofSections obj)
    ++ [""]
  where
    hdr = "  " <> padR 12 "name" <> "  " <> padR 8 "words"
            <> "  " <> padR 8 "records"
    renderOne sec =
      "  " <> padR 12 (secName sec)
        <> "  " <> padR 8 (tshow (length (sectionWords sec)))
        <> "  " <> padR 8 (tshow (length (secRecords sec)))

renderObjSymbols :: ObjectFile -> Text
renderObjSymbols obj = T.intercalate "\n" $
  ["Symbols (section-relative):"]
    ++ [hdr]
    ++ concatMap (renderSec) (ofSections obj)
    ++ [""]
  where
    hdr = "  " <> padR 24 "name" <> "  " <> padR 10 "off"
            <> "  " <> padR 12 "section" <> "  linkage"
    renderSec sec =
      [ "  " <> padR 24 nm
          <> "  " <> padR 10 (hex8 off)
          <> "  " <> padR 12 (secName sec)
          <> "  " <> renderLinkage lk
      | (nm, lk, off) <- sectionSymbols sec
      ]

-- | Raw hex word dump for every section.
renderObjContents :: ObjectFile -> Text
renderObjContents obj = T.intercalate "\n" $
  ["Contents:"] ++ concatMap renderSec (ofSections obj) ++ [""]
  where
    renderSec sec =
      let ws = sectionWords sec
      in [ "  " <> secName sec <> ":" ]
           ++ chunked 4 [(off, w) | (off, w) <- zip [0 ..] ws]
           ++ [""]
    chunked _ [] = []
    chunked n xs =
      let (h, t) = splitAt n xs
          first = case h of
            ((off, _) : _) -> hex8 off
            _ -> ""
          values = T.intercalate " " [hex8 w | (_, w) <- h]
      in ("    " <> padR 10 first <> "  " <> values) : chunked n t

-- | Disassemble code sections as OISC-32 instructions (4-word groups). A
--   section is treated as code if its name is in @codeSections@. Other
--   sections are skipped (use 'renderObjContents' for raw dumps).
renderObjDisasm :: Set.Set Text -> ObjectFile -> Text
renderObjDisasm codeSections obj = T.intercalate "\n" $
  ["Disassembly:"] ++ concatMap renderSec (ofSections obj) ++ [""]
  where
    sx = symIndexFromObject obj
    renderSec sec
      | secName sec `Set.notMember` codeSections = []
      | otherwise =
          let ws = sectionWords sec
              instrs = groupsOf 4 ws
          in [ "  " <> secName sec <> ":" ]
               ++ concatMap (renderOne sec) (zip [0, 4 ..] instrs)
               ++ [""]
    renderOne sec (off, ws) =
      let labels = [ nm | (nm, _, o) <- sectionSymbols sec, o == off ]
          labelLines = [ "    " <> nm <> ":" | nm <- labels ]
          instrLine = case decodeInstr ws of
            Just di -> ["    " <> padR 8 (hex8 off) <> "  " <> renderInstr sx di]
            Nothing -> ["    " <> padR 8 (hex8 off) <> "  ; partial word group"]
      in labelLines ++ instrLine

groupsOf :: Int -> [a] -> [[a]]
groupsOf _ [] = []
groupsOf n xs =
  let (h, t) = splitAt n xs
  in if length h == n then h : groupsOf n t else []
