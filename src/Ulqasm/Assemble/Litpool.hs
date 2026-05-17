{-# LANGUAGE OverloadedStrings #-}
-- | Literal-pool pass: rewrites @[expr]@ operands to references into a
--   shared @litpool@ section. Identical literals within a translation unit
--   share one slot; identical literals across object files share one slot
--   after linking (via weak-symbol merging plus the linker GC pass).
module Ulqasm.Assemble.Litpool (
  runLitpool,
  litpoolSectionName,
  litpoolPrefix,
  isLitpoolName,
  LitKey (..),
  litName,
) where

import Control.Monad (foldM, when)
import Data.Bits ((.&.))
import Data.Char (isAlphaNum)
import qualified Data.Map.Strict as M
import Data.Text (Text)
import qualified Data.Text as T

import Ulqasm.Assemble.Expr (evalExpr)
import Ulqasm.Assemble.Preprocess (tokenizeLine)
import Ulqasm.Assemble.Tokenize (splitTopComma)
import Ulqasm.Assemble.Types
import Ulqasm.Target (Target (..))

litpoolSectionName :: Text
litpoolSectionName = "litpool"

litpoolPrefix :: Text
litpoolPrefix = "__lit_"

isLitpoolName :: Text -> Bool
isLitpoolName = (litpoolPrefix `T.isPrefixOf`)

-- | Canonical key for a bracket literal. Same key => same pool slot.
data LitKey
  = ConstLit !Int           -- masked constant value
  | SymLit !Text !Int       -- symbol name + signed integer addend
  deriving (Eq, Ord, Show)

data LitState = LitState
  { lsSeen  :: !(M.Map LitKey Text)
  , lsOrder :: ![(LitKey, Text)]   -- reversed insertion order
  }

initialState :: LitState
initialState = LitState M.empty []

intern :: LitKey -> LitState -> (Text, LitState)
intern key st =
  case M.lookup key (lsSeen st) of
    Just n -> (n, st)
    Nothing ->
      let n = litName key
          st' = st
            { lsSeen  = M.insert key n (lsSeen st)
            , lsOrder = (key, n) : lsOrder st
            }
      in (n, st')

-- | Deterministic, content-derived label name. Same content -> same name in
--   every object that references it; the linker's existing weak-symbol
--   "first wins" rule then merges them.
litName :: LitKey -> Text
litName (ConstLit n) = litpoolPrefix <> "c_" <> hex8 (n .&. 0xFFFFFFFF)
litName (SymLit sym addend) =
  litpoolPrefix <> "s_" <> sym <> "_"
    <> (if addend >= 0 then "p" else "n")
    <> T.pack (showHex (absInt addend))

absInt :: Int -> Int
absInt n = if n < 0 then negate n else n

hex8 :: Int -> Text
hex8 n =
  let s = showHex n
      pad = max 0 (8 - length s)
  in T.pack (replicate pad '0' ++ s)

showHex :: Int -> String
showHex 0 = "0"
showHex n0 = go [] (absInt n0)
  where
    digits = "0123456789abcdef"
    go acc 0 = acc
    go acc k =
      let (q, r) = k `divMod` 16
      in go (digits !! r : acc) q

-- ---------------------------------------------------------------------------
-- Entry point
-- ---------------------------------------------------------------------------

-- | Substitute every @[expr]@ operand in @slines@ with a reference to its
--   pool slot, and append synthetic source lines that define the pool.
--   Rejects user labels that begin with the reserved @__lit_@ prefix.
--   Returns the rewritten source lines and the ordered pool entries (by
--   first-reference order), so callers (e.g. the @--dump-litpool@ flag) can
--   recover the human-readable key for each @__lit_*@ symbol.
runLitpool :: Target -> [SourceLine] -> Either AsmError ([SourceLine], [(Text, LitKey)])
runLitpool tgt slines = do
  rejectReservedLabels slines
  (rev, st) <- foldM (processLine tgt) ([], initialState) slines
  let subbed = reverse rev
      pool = reverse (lsOrder st)
      synth = buildSynthLines pool
      poolNames = [(name, key) | (key, name) <- pool]
  Right (subbed ++ synth, poolNames)

rejectReservedLabels :: [SourceLine] -> Either AsmError ()
rejectReservedLabels = go
  where
    go [] = Right ()
    go (sl : rest) = case tokenizeLine (slPath sl) (slLineNo sl) (slText sl) (slSourceIx sl) of
      Nothing -> go rest
      Just stmt ->
        case filter isLitpoolName (stLabels stmt) of
          (bad : _) ->
            Left $ AsmError (slPath sl) (slLineNo sl) $
              "label '" <> bad <> "' uses reserved '" <> litpoolPrefix <> "' prefix"
          [] -> go rest

processLine
  :: Target
  -> ([SourceLine], LitState)
  -> SourceLine
  -> Either AsmError ([SourceLine], LitState)
processLine tgt (acc, st) sl =
  case tokenizeLine (slPath sl) (slLineNo sl) (slText sl) (slSourceIx sl) of
    Nothing -> Right (sl : acc, st)
    Just stmt -> do
      rejectBracketsInData stmt
      if isSubstitutable stmt
        then do
          (newText, st') <- substLineText tgt sl stmt st
          Right (sl {slText = newText} : acc, st')
        else Right (sl : acc, st)

isSubstitutable :: Stmt -> Bool
isSubstitutable stmt =
  let m = T.toLower (stMnem stmt)
  in not (T.null m) && m `notElem` nonInstrMnemonics

nonInstrMnemonics :: [Text]
nonInstrMnemonics =
  [ ".section", ".org", ".global", ".globl", ".local", ".weak"
  , ".word", ".fill", ".align", ".str", ".strz"
  ]

dataDirectiveMnemonics :: [Text]
dataDirectiveMnemonics = [".word", ".fill", ".align", ".str", ".strz"]

rejectBracketsInData :: Stmt -> Either AsmError ()
rejectBracketsInData stmt
  | T.toLower (stMnem stmt) `notElem` dataDirectiveMnemonics = Right ()
  | otherwise =
      let parts = splitTopComma (stOps stmt)
          startsBracket op = case T.uncons (T.strip op) of
            Just ('[', _) -> True
            _ -> False
      in case filter startsBracket parts of
           [] -> Right ()
           (bad : _) ->
             Left $ AsmError (stPath stmt) (stLine stmt) $
               "'[...]' literal not allowed in '" <> stMnem stmt
                 <> "' operand: " <> bad

substLineText
  :: Target -> SourceLine -> Stmt -> LitState
  -> Either AsmError (Text, LitState)
substLineText tgt sl stmt st0 = do
  let mnem0 = stMnem stmt
      mnemBody = T.dropWhileEnd (== ',') mnem0
      mnemTail = T.takeWhileEnd (== ',') mnem0
  (mnemBody', st1) <- substOneOp tgt sl mnemBody st0
  let mnem' = mnemBody' <> mnemTail
      opParts = splitTopComma (stOps stmt)
  (opPartsRev, st2) <-
    foldM
      (\(rev, s) op -> do
         (op', s') <- substOneOp tgt sl op s
         Right (op' : rev, s'))
      ([], st1)
      opParts
  let ops' = T.intercalate ", " (reverse opPartsRev)
      labelPart = T.concat [l <> ": " | l <- stLabels stmt]
      bodyPart = if T.null ops' then mnem' else mnem' <> " " <> ops'
      text = labelPart <> bodyPart
  Right (text, st2)

substOneOp
  :: Target -> SourceLine -> Text -> LitState
  -> Either AsmError (Text, LitState)
substOneOp tgt sl op s0 = do
  let stripped = T.strip op
  case T.uncons stripped of
    Just ('[', _) -> do
      when (T.null stripped || T.last stripped /= ']') $
        Left $ AsmError (slPath sl) (slLineNo sl) $
          "unterminated '[...]' literal in operand: " <> op
      let inner = T.drop 1 (T.dropEnd 1 stripped)
      key <- parseBracketLit tgt inner (slPath sl) (slLineNo sl)
      let (name, s1) = intern key s0
      Right (name, s1)
    _ -> Right (op, s0)

-- ---------------------------------------------------------------------------
-- Bracket-expression sub-parser
-- ---------------------------------------------------------------------------

parseBracketLit
  :: Target -> Text -> FilePath -> Int -> Either AsmError LitKey
parseBracketLit tgt raw fp ln = do
  let s = T.strip raw
      wm = tWordMask tgt
  when (T.null s) $
    Left $ AsmError fp ln "empty literal expression in '[...]'"
  when (T.any (== '$') s) $
    Left $ AsmError fp ln "'$' is not allowed inside '[...]'"
  case T.uncons s of
    Nothing -> Left $ AsmError fp ln "empty literal expression in '[...]'"
    Just (c, _)
      | isLabelStart c -> parseSymForm wm s
      | otherwise -> do
          v <- evalExpr wm s M.empty fp ln
          Right (ConstLit (v .&. wm))
  where
    parseSymForm wm s = do
      let (sym, rest0) = T.span isLabelCont s
          rest = T.strip rest0
      if T.null rest
        then Right (SymLit sym 0)
        else case T.uncons rest of
          Just (op, after)
            | op == '+' || op == '-' -> do
                let addText = T.strip after
                when (T.null addText) $
                  Left $ AsmError fp ln $
                    "missing addend after '" <> T.singleton op
                      <> "' in '[" <> s <> "]'"
                addend <- evalExpr wm addText M.empty fp ln
                let signed = if op == '+' then addend else negate addend
                Right (SymLit sym signed)
          _ ->
            Left $ AsmError fp ln $
              "literal '[" <> s <> "]' must be a constant expression or"
                <> " a symbol with optional integer offset ('sym', 'sym + N',"
                <> " or 'sym - N')"

isLabelStart :: Char -> Bool
isLabelStart c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'

isLabelCont :: Char -> Bool
isLabelCont c = isAlphaNum c || c == '_'

-- ---------------------------------------------------------------------------
-- Synthetic source lines for pool entries
-- ---------------------------------------------------------------------------

buildSynthLines :: [(LitKey, Text)] -> [SourceLine]
buildSynthLines [] = []
buildSynthLines pool =
  let section = synthLine (".section " <> litpoolSectionName)
      weaks   = [ synthLine (".weak " <> name) | (_, name) <- pool ]
      words_  = [ synthLine (name <> ": .word " <> renderKey key)
                | (key, name) <- pool ]
  in section : weaks ++ words_

synthLine :: Text -> SourceLine
synthLine t = SourceLine "<litpool>" 0 t (-1)

renderKey :: LitKey -> Text
renderKey (ConstLit n) = T.pack (show n)
renderKey (SymLit sym addend)
  | addend == 0 = sym
  | addend > 0  = sym <> " + " <> T.pack (show addend)
  | otherwise   = sym <> " - " <> T.pack (show (negate addend))
