{-# LANGUAGE OverloadedStrings #-}
-- | Relocatable-object linker (parameterized by 'Target').
module Ulqasm.Link (
  LinkOptions (..),
  defaultLinkOptions,
  LinkResult (..),
  PlacedSymbol (..),
  PlacedSection (..),
  LinkError (..),
  formatLinkError,
  linkObjectFiles,
  linkFiles,
  renderMap,
) where

import Control.Monad (foldM, when)
import Data.Bits (shiftL, shiftR, xor, (.&.), (.|.))
import Data.Char (intToDigit)
import Data.List (foldl', nub, sortBy)
import Data.Ord (comparing)
import qualified Data.IntSet as IS
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Map.Strict as M
import Numeric (showIntAtBase)

import Ulqasm.Object
import Ulqasm.Target (Target (..))

-- | For each section name, indices of ItemBrel that were grown to the 4-word
-- trampoline. Indices are section-local (per merged item list).
type RelaxedBrels = M.Map Text IS.IntSet

------------------------------------------------------------
-- Options / results / errors
------------------------------------------------------------

data LinkOptions = LinkOptions
  { loSectionBases :: ![(Text, Int)]
  } deriving (Show)

defaultLinkOptions :: LinkOptions
defaultLinkOptions = LinkOptions {loSectionBases = [("text", 0)]}

data PlacedSymbol = PlacedSymbol
  { psName :: !Text
  , psObject :: !FilePath
  , psSection :: !Text
  , psLinkage :: !Linkage
  , psAddr :: !Int
  } deriving (Show)

data PlacedSection = PlacedSection
  { plSecName :: !Text
  , plSecBase :: !Int
  , plSecSize :: !Int
  } deriving (Show)

data LinkResult = LinkResult
  { lrWords :: ![Int]
  , lrSymbols :: ![PlacedSymbol]
  , lrSections :: ![PlacedSection]
  , lrInputs :: ![FilePath]
  } deriving (Show)

data LinkError
  = LinkParseError ObjParseError
  | LinkUnsupported FilePath !Text
  | LinkAddressOutOfRange FilePath !Text !Int
  | LinkUndefinedSymbol !Text
  | LinkDuplicateSymbol !Text !Int !Int
  | LinkBranchOutOfRange !Text !Int
  | LinkRelaxConvergence !Text
  deriving (Show)

formatLinkError :: LinkError -> Text
formatLinkError (LinkParseError e) = formatObjParseError e
formatLinkError (LinkUnsupported fp msg) =
  T.pack fp <> ": " <> msg
formatLinkError (LinkAddressOutOfRange fp sec addr) =
  T.pack fp <> ": section '" <> sec
    <> "' word at " <> showOct addr <> " exceeds 12-bit address space"
formatLinkError (LinkUndefinedSymbol sym) =
  "undefined reference to '" <> sym <> "'"
formatLinkError (LinkDuplicateSymbol sym a b) =
  "duplicate definition of '" <> sym <> "' at 0o" <> showOct a <> " and 0o" <> showOct b
formatLinkError (LinkBranchOutOfRange sym off) =
  "branch to '" <> sym <> "' offset " <> tshow off
    <> " out of range after relaxation (internal error)"
formatLinkError (LinkRelaxConvergence sym) =
  "branch relaxation failed to converge near symbol '" <> sym <> "'"

linkFiles :: Target -> LinkOptions -> [FilePath] -> IO (Either LinkError LinkResult)
linkFiles tgt opts paths = do
  loaded <- mapM readObjectFile paths
  case sequence loaded of
    Left e -> return (Left (LinkParseError e))
    Right objs -> return (linkObjectFiles tgt opts (zip paths objs))

------------------------------------------------------------
-- Internal item stream
------------------------------------------------------------

data Item
  = ItemWord !Int
  | ItemBrel !FilePath !BranchKind !Text !Int
  | ItemReloc !FilePath !RelocKind ![Int] !Text !Int
  | ItemSym !FilePath !Text !Linkage !(Maybe Int)
  | ItemLoc !FilePath !Int
  deriving Show

data SectionPiece = SectionPiece
  { spSource :: !FilePath
  , spName :: !Text
  , spItems :: ![Item]
  } deriving Show

recordsToItems :: FilePath -> [SecRecord] -> Either LinkError [Item]
recordsToItems src = go []
  where
    go acc [] = Right (reverse acc)
    go acc (r : rs) = case r of
      RecWord w -> go (ItemWord w : acc) rs
      RecZero n -> go (replicate (max 0 n) (ItemWord 0) ++ acc) rs
      RecSym n lk mo -> go (ItemSym src n lk mo : acc) rs
      RecLoc fp ln -> go (ItemLoc fp ln : acc) rs
      RecBrel bk sym addend -> go (ItemBrel src bk sym addend : acc) rs
      RecReloc kind sym addend -> do
        let n = relocSpan kind
        case popPlaceholders n acc [] of
          Left e -> Left e
          Right (ws, rest) ->
            go (ItemReloc src kind ws sym addend : rest) rs

    popPlaceholders 0 rest collected = Right (reverse collected, rest)
    popPlaceholders k (ItemWord w : rest) collected =
      popPlaceholders (k - 1) rest (w : collected)
    popPlaceholders _ _ _ =
      Left (LinkUnsupported src "'reloc' record must follow N word records (no sym/loc/brel between them)")

------------------------------------------------------------
-- Top-level linking
------------------------------------------------------------

linkObjectFiles
  :: Target
  -> LinkOptions
  -> [(FilePath, ObjectFile)]
  -> Either LinkError LinkResult
linkObjectFiles tgt opts inputs = do
  pieces <- sequence
    [ do its <- recordsToItems fp (secRecords sec)
         Right (SectionPiece fp (secName sec) its)
    | (fp, obj) <- inputs
    , sec <- ofSections obj
    ]

  let addPiece acc p =
        let key = spName p
            cur = M.findWithDefault [] key acc
         in M.insert key (cur ++ [p]) acc
      bySection = foldl' addPiece M.empty pieces
      secOrder = collectSectionOrder pieces
      bases = assignBases opts secOrder

  let merged =
        [ (nm, concatMap spItems (M.findWithDefault [] nm bySection))
        | nm <- secOrder
        ]

  let initRelaxed = M.empty

  finalRelaxed <- relaxLoop tgt merged bases initRelaxed (length pieces * 4 + 16)

  let finalLayouts =
        [ (nm, layoutSection (M.findWithDefault IS.empty nm finalRelaxed) items, items)
        | (nm, items) <- merged
        ]
      symbols = collectPlacedSymbols bases finalLayouts
  symEnv <- buildSymbolEnv bases finalLayouts

  emitted <- mapM (emitSection tgt bases finalRelaxed symEnv) finalLayouts

  let wm = tWordMask tgt
      placedSections =
        [ PlacedSection nm (sectionBase bases nm) sz
        | (nm, layout, _) <- finalLayouts
        , let sz = lyTotal layout
        ]
      flatPairs = concat emitted
      maxAddr = if null flatPairs then -1 else maximum (map fst flatPairs)
      img =
        if maxAddr < 0
          then []
          else
            let zeros = replicate (maxAddr + 1) 0
             in foldl (\xs (a, w) -> setAt xs a (w .&. wm)) zeros flatPairs

  case [(secNameOf nm, a) | (a, _) <- flatPairs, a > wm, let nm = ()]
       ++ [(nm, plSecBase s + plSecSize s - 1)
          | s <- placedSections
          , let nm = plSecName s
          , plSecSize s > 0
          , plSecBase s + plSecSize s - 1 > wm
          ] of
    [] -> Right ()
    ((nm, addr) : _) ->
      Left (LinkAddressOutOfRange (firstInputFor inputs) nm addr)

  Right $ LinkResult
    { lrWords = img
    , lrSymbols = symbols
    , lrSections = placedSections
    , lrInputs = map fst inputs
    }
  where
    secNameOf = const "(unknown)" :: () -> Text
    firstInputFor [] = "<no inputs>"
    firstInputFor ((fp, _) : _) = fp

------------------------------------------------------------
-- Section placement
------------------------------------------------------------

collectSectionOrder :: [SectionPiece] -> [Text]
collectSectionOrder = go []
  where
    go acc [] = reverse acc
    go acc (p : ps)
      | spName p `elem` acc = go acc ps
      | otherwise = go (spName p : acc) ps

assignBases :: LinkOptions -> [Text] -> [(Text, Int)]
assignBases opts secOrder =
  let pinned = loSectionBases opts
      unpinned = filter (\n -> n `notElem` map fst pinned) secOrder
   in pinned ++ map (\n -> (n, 0)) unpinned

sectionBase :: [(Text, Int)] -> Text -> Int
sectionBase bases nm = M.findWithDefault 0 nm (M.fromList bases)

------------------------------------------------------------
-- Per-section layout
------------------------------------------------------------

data Layout = Layout
  { lyOffsets :: ![Int]
  , lyTotal :: !Int
  } deriving Show

itemSize :: IS.IntSet -> Int -> Item -> Int
itemSize relaxed idx it = case it of
  ItemWord _ -> 1
  ItemBrel{} -> if IS.member idx relaxed then 4 else 1
  ItemReloc _ kind _ _ _ -> relocSpan kind
  ItemSym{} -> 0
  ItemLoc{} -> 0

layoutSection :: IS.IntSet -> [Item] -> Layout
layoutSection relaxed items =
  let sizes = zipWith (\i it -> itemSize relaxed i it) [0 ..] items
      offs = scanl (+) 0 sizes
   in Layout
        { lyOffsets = init offs
        , lyTotal = last offs
        }

------------------------------------------------------------
-- Symbol resolution
------------------------------------------------------------

data SymbolEnv = SymbolEnv
  { seGlobal :: !(M.Map Text Int)
  , seLocal :: !(M.Map (FilePath, Text) Int)
  , seUniqueLocalName :: !(M.Map Text Int)
  }
  deriving (Show)

collectPlacedSymbols
  :: [(Text, Int)]
  -> [(Text, Layout, [Item])]
  -> [PlacedSymbol]
collectPlacedSymbols bases sections =
  [ PlacedSymbol name objFp secnm lk addr
  | (secnm, layout, items) <- sections
  , (idx, ItemSym objFp name lk mo) <- zip [0 ..] items
  , lk /= LkExtern
  , let base = sectionBase bases secnm
        addr = case mo of
          Just o -> base + o
          Nothing -> base + (lyOffsets layout !! idx)
  ]

uniqueLocalNamesFromSections
  :: [(Text, Int)]
  -> [(Text, Layout, [Item])]
  -> Either LinkError (M.Map Text Int)
uniqueLocalNamesFromSections bases sections =
  M.traverseWithKey unify grouped
  where
    pairs :: [(Text, Int)]
    pairs =
      concat
        [ [ (name, addr)
          | (idx, ItemSym _objFp name lk mo) <- zip [0 :: Int ..] items
          , lk == LkLocal
          , let base = sectionBase bases secnm
                addr =
                  case mo of
                    Just o -> base + o
                    Nothing -> base + (lyOffsets layout !! idx)
          ]
        | (secnm, layout, items) <- sections
        ]
    grouped :: M.Map Text [Int]
    grouped = foldl' (\m (n, a) -> M.insertWith (++) n [a] m) M.empty pairs
    unify :: Text -> [Int] -> Either LinkError Int
    unify name addrs =
      case nub addrs of
        [a] -> Right a
        (a : b : _) -> Left (LinkDuplicateSymbol name a b)
        [] -> Left (LinkUnsupported "" ("internal: empty local sym list for " <> name))

buildSymbolEnv
  :: [(Text, Int)]
  -> [(Text, Layout, [Item])]
  -> Either LinkError SymbolEnv
buildSymbolEnv bases sections = do
  env <- foldM mergeSection (SymbolEnv M.empty M.empty M.empty) sections
  ulns <- uniqueLocalNamesFromSections bases sections
  pure (env {seUniqueLocalName = ulns})
  where
    mergeSection env (secnm, layout, items) =
      foldM (mergeItem secnm layout) env (zip [0 :: Int ..] items)

    mergeItem secnm layout env (idx, it) = case it of
      ItemSym objFp name lk mo
        | lk == LkExtern -> Right env
        | otherwise ->
            let base = sectionBase bases secnm
                addr = case mo of
                  Just o -> base + o
                  Nothing -> base + (lyOffsets layout !! idx)
             in case lk of
                  LkLocal ->
                    Right env {seLocal = M.insert (objFp, name) addr (seLocal env)}
                  LkGlobal -> insertG name addr env
                  LkWeak -> insertG name addr env
                  LkExtern -> Right env
      _ -> Right env

    insertG name addr env = case M.lookup name (seGlobal env) of
      Just prev
        | prev /= addr -> Left (LinkDuplicateSymbol name prev addr)
      _ -> Right $ env {seGlobal = M.insert name addr (seGlobal env)}

resolveSym :: FilePath -> Text -> SymbolEnv -> Either LinkError Int
resolveSym objFp name env =
  case M.lookup (objFp, name) (seLocal env) of
    Just a -> Right a
    Nothing -> case M.lookup name (seGlobal env) of
      Just a -> Right a
      Nothing -> case M.lookup name (seUniqueLocalName env) of
        Just a -> Right a
        Nothing -> Left (LinkUndefinedSymbol name)

------------------------------------------------------------
-- Fixed-point relaxation
------------------------------------------------------------

relaxLoop
  :: Target
  -> [(Text, [Item])]
  -> [(Text, Int)]
  -> RelaxedBrels
  -> Int
  -> Either LinkError RelaxedBrels
relaxLoop tgt merged bases relaxed budget
  | budget <= 0 =
      Left (LinkRelaxConvergence "(budget exhausted)")
  | otherwise = do
      let layouts =
            [ (nm, layoutSection (M.findWithDefault IS.empty nm relaxed) its, its)
            | (nm, its) <- merged
            ]
      symEnv <- buildSymbolEnv bases layouts
      (relaxed', changed) <- foldM (relaxOne tgt bases symEnv) (relaxed, False) layouts
      if changed
        then relaxLoop tgt merged bases relaxed' (budget - 1)
        else Right relaxed

relaxOne
  :: Target
  -> [(Text, Int)]
  -> SymbolEnv
  -> (RelaxedBrels, Bool)
  -> (Text, Layout, [Item])
  -> Either LinkError (RelaxedBrels, Bool)
relaxOne tgt bases symEnv (relaxed, changed) (nm, layout, items) = do
  let base = sectionBase bases nm
      secRel0 = M.findWithDefault IS.empty nm relaxed
      pairs = zip3 [0 ..] items (lyOffsets layout)
      blo = tBranchLo tgt
      bhi = tBranchHi tgt
  (secRel1, ch1) <- foldM (step base blo bhi) (secRel0, False) pairs
  let relaxed' = M.insert nm secRel1 relaxed
  return (relaxed', changed || ch1)
  where
    step base blo bhi (rs, ch) (idx, ItemBrel fp _bk sym addend, off)
      | IS.member idx rs = Right (rs, ch)
      | otherwise = do
          target <- resolveSym fp sym symEnv
          let branchAddr = base + off
              offset = (target + addend) - branchAddr
          if offset < blo || offset > bhi
            then Right (IS.insert idx rs, True)
            else Right (rs, ch)
    step _ _ _ acc _ = Right acc

------------------------------------------------------------
-- Word emission per section
------------------------------------------------------------

emitSection
  :: Target
  -> [(Text, Int)]
  -> RelaxedBrels
  -> SymbolEnv
  -> (Text, Layout, [Item])
  -> Either LinkError [(Int, Int)]
emitSection tgt bases relaxed symEnv (nm, layout, items) = do
  let base = sectionBase bases nm
      secRel = M.findWithDefault IS.empty nm relaxed
      pairs = zip3 [0 ..] items (lyOffsets layout)
  concat <$> mapM (emitItem tgt base secRel symEnv) pairs

emitItem
  :: Target
  -> Int
  -> IS.IntSet
  -> SymbolEnv
  -> (Int, Item, Int)
  -> Either LinkError [(Int, Int)]
emitItem tgt base _ _ (_, ItemWord w, off) =
  let wm = tWordMask tgt
   in Right [(base + off, w .&. wm)]
emitItem _ _ _ _ (_, ItemSym{}, _) = Right []
emitItem _ _ _ _ (_, ItemLoc{}, _) = Right []
emitItem tgt base _relaxed symEnv (_idx, ItemReloc fp kind ws sym addend, off) = do
  target <- resolveSym fp sym symEnv
  let val = target + addend
      branchAddr = base + off
  patched <- patchPlaceholders tgt kind (reverse ws) val branchAddr
  let wm = tWordMask tgt
  Right $
    [ (base + off + i, w .&. wm)
    | (i, w) <- zip [0 :: Int ..] patched
    ]
emitItem tgt base secRel symEnv (idx, ItemBrel fp bk sym addend, off) = do
  let encR3 = tEncodeR3 tgt
      encRI = tEncodeRI tgt
      wm = tWordMask tgt
      im6 = tImm6Mask tgt
      lui = tLuiOp tgt
      addi = tAddiOp tgt
      spec = tSpecOp tgt
      jalr = tJalrRb tgt
      blo = tBranchLo tgt
      bhi = tBranchHi tgt
  target <- resolveSym fp sym symEnv
  let branchAddr = base + off
      offset = (target + addend) - branchAddr
      isRelaxed = IS.member idx secRel
  if not isRelaxed
    then do
      when (offset < blo || offset > bhi) $
        Left (LinkBranchOutOfRange sym offset)
      let rd = if offset < 0 then 7 else 0
          op = case bk of
            BkBt -> addi
            BkBf -> lui
      Right [(branchAddr, encRI op rd (offset .&. im6))]
    else do
      let invOp = case bk of
            BkBt -> tBrelInvBkBt tgt
            BkBf -> tBrelInvBkBf tgt
          tgtW = (target + addend) .&. wm
          hi6 = (tgtW `shiftR` 6) .&. im6
          lo6 = tgtW .&. im6
      Right
        [ (branchAddr, encRI invOp 0 4)
        , (branchAddr + 1, encRI lui 4 hi6)
        , (branchAddr + 2, encRI addi 4 lo6)
        , (branchAddr + 3, encR3 spec 0 4 jalr)
        ]

------------------------------------------------------------
-- Reloc patching
------------------------------------------------------------

patchPlaceholders :: Target -> RelocKind -> [Int] -> Int -> Int -> Either LinkError [Int]
patchPlaceholders tgt kind ws val branchAddr = case kind of
  RkImm12 -> Right [val .&. tWordMask tgt]
  RkLiImm12 -> case ws of
    [w0, w1] ->
      let wm = tWordMask tgt
          im6 = tImm6Mask tgt
          masked = val .&. wm
          hi6 = (masked `shiftR` 6) .&. im6
          lo6 = masked .&. im6
       in Right [setImm6 tgt w0 hi6, setImm6 tgt w1 lo6]
    _ -> Left (LinkUnsupported "" "li-imm12 reloc must cover exactly 2 words")
  RkJmpTarget12 -> case ws of
    [w0, w1, w2] ->
      let wm = tWordMask tgt
          im6 = tImm6Mask tgt
          masked = val .&. wm
          hi6 = (masked `shiftR` 6) .&. im6
          lo6 = masked .&. im6
       in Right [setImm6 tgt w0 hi6, setImm6 tgt w1 lo6, w2]
    _ -> Left (LinkUnsupported "" "jmp-target12 reloc must cover exactly 3 words")
  RkCallTarget12 -> case ws of
    [w0, w1, w2] ->
      let wm = tWordMask tgt
          im6 = tImm6Mask tgt
          masked = val .&. wm
          hi6 = (masked `shiftR` 6) .&. im6
          lo6 = masked .&. im6
       in Right [setImm6 tgt w0 hi6, setImm6 tgt w1 lo6, w2]
    _ -> Left (LinkUnsupported "" "call-target12 reloc must cover exactly 3 words")
  RkImm6Pc -> case ws of
    [w0] ->
      let off = val - branchAddr
          rd = if off < 0 then 7 else 0
          blo = tBranchLo tgt
          bhi = tBranchHi tgt
          im6 = tImm6Mask tgt
       in if off < blo || off > bhi
            then Left (LinkBranchOutOfRange "" off)
            else Right [setImm6 tgt (setRd tgt w0 rd) (off .&. im6)]
    _ -> Left (LinkUnsupported "" "imm6-pc reloc must cover exactly 1 word")

setImm6 :: Target -> Int -> Int -> Int
setImm6 tgt w v =
  let wm = tWordMask tgt
      im6 = tImm6Mask tgt
      complement6 = wm `xor` im6
   in (w .&. complement6) .|. (v .&. im6)

setRd :: Target -> Int -> Int -> Int
setRd tgt w rd =
  let wm = tWordMask tgt
      complementRd = wm `xor` (7 `shiftL` 6)
   in (w .&. complementRd) .|. ((rd .&. 7) `shiftL` 6)

------------------------------------------------------------

setAt :: [a] -> Int -> a -> [a]
setAt xs i v = front ++ v : drop 1 back
  where
    (front, back) = splitAt i xs

------------------------------------------------------------
-- Map file
------------------------------------------------------------

renderMap :: LinkResult -> Text
renderMap lr = T.unlines $
  ["RRISC link map", ""]
    ++ ["Inputs:"]
    ++ map (("  " <>) . T.pack) (lrInputs lr)
    ++ [""]
    ++ ["Sections:"]
    ++ map renderSection (lrSections lr)
    ++ [""]
    ++ ["Symbols (sorted by address):"]
    ++ map renderSym (sortBy (comparing psAddr) (lrSymbols lr))
  where
    renderSection (PlacedSection nm base sz) =
      "  " <> padR 8 nm
        <> "  base=" <> showOct base
        <> "  size=" <> showOct sz
    renderSym (PlacedSymbol name obj sec lk addr) =
      "  " <> padR 20 name
        <> "  " <> padR 28 (T.pack obj)
        <> "  " <> showOct addr
        <> "  " <> padR 8 sec
        <> "  " <> renderLk lk
    renderLk LkLocal = "local"
    renderLk LkGlobal = "global"
    renderLk LkExtern = "extern"
    renderLk LkWeak = "weak"

padR :: Int -> Text -> Text
padR n t = t <> T.replicate (max 0 (n - T.length t)) " "

showOct :: Int -> Text
showOct n =
  let x = n .&. 0xFFFFFF
      s = showIntAtBase 8 intToDigit x ""
      s' = if null s then "0" else s
      pad = max 0 (4 - length s')
   in T.pack ("0o" ++ replicate pad '0' ++ s')

tshow :: Show a => a -> Text
tshow = T.pack . show
