{-# LANGUAGE OverloadedStrings #-}
-- | Typed classification of a tokenized 'Stmt'.
--
--   The tokenizer turns a source line into a 'Stmt' whose mnemonic and
--   operands are raw 'Text'. 'classify' parses that once into a typed 'Body'
--   so the layout, flat-encode, object-encode, and litpool passes can all
--   dispatch on constructors instead of re-matching mnemonic strings.
--
--   Operand expressions are kept as 'Text' here; they are only evaluated
--   later (during layout/lowering) when the symbol table is available.
module Ulqasm.Assemble.Ast (
  DirKind (..),
  dirKind,
  isInstrMnem,
  isDataDir,
  linkageDirectiveSyms,
  Directive (..),
  Insn (..),
  Body (..),
  Parsed (..),
  classify,
) where

import Data.Maybe (isNothing)
import Data.Text (Text)
import qualified Data.Text as T

import Ulqasm.Assemble.Tokenize (splitTopComma)
import Ulqasm.Assemble.Types (AsmError (..), Stmt (..))
import Ulqasm.Object (Linkage (..))

-- | Which directive a mnemonic names, if any. @Nothing@ means the mnemonic is
--   treated as an instruction (this includes unknown @.foo@ spellings, exactly
--   as the encoders' default case did).
--
--   Case handling mirrors the historical layout pass: section/org/align and the
--   data directives match case-sensitively, the linkage directives match
--   case-insensitively (so @.GLOBAL@ keeps working as it did before).
data DirKind
  = DkSection | DkOrg | DkAlign
  | DkWord | DkStr | DkStrz | DkFill
  | DkGlobal | DkLocal | DkWeak
  deriving (Eq, Show)

dirKind :: Text -> Maybe DirKind
dirKind m
  | m == ".section" = Just DkSection
  | m == ".org"     = Just DkOrg
  | m == ".align"   = Just DkAlign
  | m == ".word"    = Just DkWord
  | m == ".str"     = Just DkStr
  | m == ".strz"    = Just DkStrz
  | m == ".fill"    = Just DkFill
  | lm == ".global" = Just DkGlobal
  | lm == ".globl"  = Just DkGlobal  -- alias for .global
  | lm == ".local"  = Just DkLocal
  | lm == ".weak"   = Just DkWeak
  | otherwise       = Nothing
  where
    lm = T.toLower (T.strip m)

-- | A non-empty mnemonic that is not a directive (i.e. an instruction).
isInstrMnem :: Text -> Bool
isInstrMnem m = not (T.null m) && isNothing (dirKind m)

-- | A data-emitting directive (@.word@/@.str@/@.strz@/@.fill@/@.align@) in
--   whose operands a @[...]@ literal is not allowed.
isDataDir :: Text -> Bool
isDataDir m = case dirKind m of
  Just DkWord  -> True
  Just DkStr   -> True
  Just DkStrz  -> True
  Just DkFill  -> True
  Just DkAlign -> True
  _            -> False

-- | Comma-separated symbol names from a @.global@/@.local@/@.weak@ operand.
linkageDirectiveSyms :: Text -> [Text]
linkageDirectiveSyms = filter (not . T.null) . map T.strip . T.splitOn ","

data Directive
  = DSection !Text         -- ^ raw section-name operand
  | DOrg !Text             -- ^ address expression
  | DAlign !Text           -- ^ alignment expression
  | DWord ![Text]          -- ^ one or more value expressions
  | DStr !Text             -- ^ raw quoted-string operand
  | DStrz !Text            -- ^ raw quoted-string operand
  | DFill ![Text]          -- ^ count [, value]
  | DLinkage !Linkage ![Text]  -- ^ linkage + symbol names
  deriving (Eq, Show)

-- | The OISC-32 subtract-and-branch instruction in its three syntactic forms.
data Insn
  = InsnRaw !Text                 -- ^ single-word form: emit eval(expr)
  | Insn3 !Text !Text !Text       -- ^ d, a, b  (implicit n = pc+4)
  | Insn4 !Text !Text !Text !Text -- ^ d, a, b, n
  deriving (Eq, Show)

data Body
  = BEmpty             -- ^ label-only or blank line
  | BDir !Directive
  | BInsn !Insn
  deriving (Eq, Show)

data Parsed = Parsed
  { pStmt :: !Stmt
  , pBody :: !Body
  } deriving (Show)

classify :: Stmt -> Either AsmError Parsed
classify st
  | T.null mnem = Right (Parsed st BEmpty)
  | otherwise =
      case dirKind mnem of
        Just dk -> Right (Parsed st (BDir (mkDir dk)))
        Nothing -> Parsed st . BInsn <$> classifyInsn
  where
    mnem = stMnem st
    ops  = stOps st
    fp   = stPath st
    ln   = stLine st

    mkDir dk = case dk of
      DkSection -> DSection ops
      DkOrg     -> DOrg ops
      DkAlign   -> DAlign ops
      DkWord    -> DWord (splitTopComma ops)
      DkStr     -> DStr ops
      DkStrz    -> DStrz ops
      DkFill    -> DFill (splitTopComma ops)
      DkGlobal  -> DLinkage LkGlobal (linkageDirectiveSyms ops)
      DkLocal   -> DLinkage LkLocal  (linkageDirectiveSyms ops)
      DkWeak    -> DLinkage LkWeak   (linkageDirectiveSyms ops)

    classifyInsn =
      let dStr = T.dropWhileEnd (== ',') mnem
       in case splitTopComma ops of
            []        -> Right (InsnRaw dStr)
            [_]       -> Left (AsmError fp ln "instructions take 1, 3, or 4 fields (d [, a, b [, n]])")
            [a, b]    -> Right (Insn3 dStr a b)
            [a, b, n] -> Right (Insn4 dStr a b n)
            _         -> Left (AsmError fp ln "too many operands")
