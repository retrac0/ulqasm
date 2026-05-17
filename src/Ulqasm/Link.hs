{-# LANGUAGE OverloadedStrings #-}
-- | Relocatable-object linker for OISC-32.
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

import Control.Monad (foldM)
import Data.Bits ((.&.))
import Data.List (foldl', nub, sortBy)
import Data.Ord (comparing)
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Map.Strict as M
import qualified Data.Set as S

import Ulqasm.Object
import Ulqasm.Target (Target (..))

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
  , lrTotalWords :: !Int
    -- ^ Total image size in words (length of lrWords).
  , lrLitpool :: ![(Text, Int, Int)]
    -- ^ Post-dedup litpool entries: (symbol name, final address, word value).
  } deriving (Show)

data LinkError
  = LinkParseError ObjParseError
  | LinkUnsupported FilePath !Text
  | LinkAddressOutOfRange FilePath !Text !Int
  | LinkUndefinedSymbol !Text
  | LinkDuplicateSymbol !Text !Int !Int
  deriving (Show)

formatLinkError :: LinkError -> Text
formatLinkError (LinkParseError e) = formatObjParseError e
formatLinkError (LinkUnsupported fp msg) =
  T.pack fp <> ": " <> msg
formatLinkError (LinkAddressOutOfRange fp sec addr) =
  T.pack fp <> ": section '" <> sec
    <> "' word at address " <> tshow addr <> " exceeds address space"
formatLinkError (LinkUndefinedSymbol sym) =
  "undefined reference to '" <> sym <> "'"
formatLinkError (LinkDuplicateSymbol sym a b) =
  "duplicate definition of '" <> sym <> "' at " <> tshow a <> " and " <> tshow b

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
  | ItemReloc !FilePath !RelocKind !Int !Text !Int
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
      RecWord w       -> go (ItemWord w : acc) rs
      RecZero n       -> go (replicate (max 0 n) (ItemWord 0) ++ acc) rs
      RecSym n lk mo  -> go (ItemSym src n lk mo : acc) rs
      RecLoc fp ln    -> go (ItemLoc fp ln : acc) rs
      RecReloc kind sym addend ->
        case acc of
          (ItemWord w : rest) ->
            go (ItemReloc src kind w sym addend : rest) rs
          _ ->
            Left (LinkUnsupported src "'reloc' record must follow a word record")

------------------------------------------------------------
-- Literal pool dedup (in the @litpool@ section)
------------------------------------------------------------

-- | Name of the section the assembler emits literal-pool entries into.
litpoolSectionName :: Text
litpoolSectionName = "litpool"

-- | Reserved prefix for pool-slot symbols. Pool entries are recognized as
--   the run @ItemSym _ name LkWeak Nothing@ where @name@ starts with this
--   prefix, followed by exactly one @ItemWord@, optionally followed by one
--   @ItemReloc@.
litpoolPrefix :: Text
litpoolPrefix = "__lit_"

-- | Drop duplicate pool entries by name. Walks items in object-traversal
--   order; for each pool group (sym + word + optional reloc), keeps the
--   first occurrence and drops any later group with the same symbol name.
--   This matches the "first weak wins" rule used in 'buildSymbolEnv', so
--   the surviving group's address is exactly the one in 'seGlobal'.
gcLitpool :: [Item] -> [Item]
gcLitpool = go S.empty
  where
    go _ [] = []
    go seen (it : rest) = case poolGroup (it : rest) of
      Just (name, group, after)
        | S.member name seen -> go seen after
        | otherwise          -> group ++ go (S.insert name seen) after
      Nothing -> it : go seen rest

    -- Try to peel off a pool entry starting at the head of the list.
    poolGroup :: [Item] -> Maybe (Text, [Item], [Item])
    poolGroup (s@(ItemSym _ name LkWeak Nothing) : w@(ItemWord _) : reloc@ItemReloc{} : xs)
      | litpoolPrefix `T.isPrefixOf` name = Just (name, [s, w, reloc], xs)
    poolGroup (s@(ItemSym _ name LkWeak Nothing) : w@(ItemWord _) : xs)
      | litpoolPrefix `T.isPrefixOf` name = Just (name, [s, w], xs)
    poolGroup _ = Nothing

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
      mergedGc =
        [ (nm, if nm == litpoolSectionName then gcLitpool items else items)
        | (nm, items) <- merged
        ]

  let finalLayouts =
        [ (nm, layoutSection items, items)
        | (nm, items) <- mergedGc
        ]
      symbols = collectPlacedSymbols bases finalLayouts

  symEnv <- buildSymbolEnv bases finalLayouts

  emitted <- mapM (emitSection tgt bases symEnv) finalLayouts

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

  let totalWords = length img
      litpool = extractLitpool (tWordMask tgt) finalLayouts symEnv placedSections
  Right $ LinkResult
    { lrWords = img
    , lrSymbols = symbols
    , lrSections = placedSections
    , lrInputs = map fst inputs
    , lrTotalWords = totalWords
    , lrLitpool = litpool
    }

-- | Walk the litpool section in the linked layout and return
--   (name, final-address, word-value) triples for the surviving entries.
extractLitpool
  :: Int
  -> [(Text, Layout, [Item])]
  -> SymbolEnv
  -> [PlacedSection]
  -> [(Text, Int, Int)]
extractLitpool wm finalLayouts symEnv placedSections =
  case lookup litpoolSectionName [(plSecName p, plSecBase p) | p <- placedSections] of
    Nothing -> []
    Just base -> case lookup litpoolSectionName
                       [(nm, (layout, items)) | (nm, layout, items) <- finalLayouts] of
      Nothing -> []
      Just (layout, items) -> go items (lyOffsets layout)
      where
        go (ItemSym _ name LkWeak Nothing : ItemWord _placeholder : ItemReloc _ RkWord _ symName addend : rest) (_ : oWord : _ : os)
          | litpoolPrefix `T.isPrefixOf` name =
              let resolved = case M.lookup symName (seGlobal symEnv) of
                               Just a -> (a + addend) .&. wm
                               Nothing -> 0
                  addr = base + oWord
              in (name, addr, resolved) : go rest os
        go (ItemSym _ name LkWeak Nothing : ItemWord placeholder : ItemReloc _ RkWordSelf _ _ addend : rest) (_ : oWord : _ : os)
          | litpoolPrefix `T.isPrefixOf` name =
              let addr = base + oWord
                  resolved = (placeholder + base + addend) .&. wm
              in (name, addr, resolved) : go rest os
        go (ItemSym _ name LkWeak Nothing : ItemWord w : rest) (_ : oWord : os)
          | litpoolPrefix `T.isPrefixOf` name =
              let addr = base + oWord
              in (name, addr, w .&. wm) : go rest os
        go (_ : rest) (_ : os) = go rest os
        go _ _ = []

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

itemSize :: Item -> Int
itemSize (ItemWord _)        = 1
itemSize (ItemReloc _ _ _ _ _) = 1
itemSize (ItemSym{})         = 0
itemSize (ItemLoc{})         = 0

layoutSection :: [Item] -> Layout
layoutSection items =
  let sizes = map itemSize items
      offs = scanl (+) 0 sizes
   in Layout
        { lyOffsets = init offs
        , lyTotal = last offs
        }

------------------------------------------------------------
-- Symbol resolution
------------------------------------------------------------

data SymbolEnv = SymbolEnv
  { seGlobal          :: !(M.Map Text Int)
  , seLocal           :: !(M.Map (FilePath, Text) Int)
  , seUniqueLocalName :: !(M.Map Text Int)
  , seWeakNames       :: !(S.Set Text)  -- seGlobal entries that came from LkWeak definitions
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
  env <- foldM mergeSection (SymbolEnv M.empty M.empty M.empty S.empty) sections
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
                  LkGlobal -> insertG name LkGlobal addr env
                  LkWeak   -> insertG name LkWeak   addr env
                  LkExtern -> Right env
      _ -> Right env

    insertG name lk addr env =
      case M.lookup name (seGlobal env) of
        Nothing ->
          Right $ env { seGlobal    = M.insert name addr (seGlobal env)
                      , seWeakNames = if lk == LkWeak
                                        then S.insert name (seWeakNames env)
                                        else seWeakNames env }
        Just _
          | lk == LkWeak ->
              Right env  -- weak never overrides an existing entry
          | S.member name (seWeakNames env) ->
              -- strong global overrides a previously-weak entry
              Right $ env { seGlobal    = M.insert name addr (seGlobal env)
                          , seWeakNames = S.delete name (seWeakNames env) }
          | otherwise ->
              Left (LinkDuplicateSymbol name (seGlobal env M.! name) addr)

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
-- Word emission per section
------------------------------------------------------------

emitSection
  :: Target
  -> [(Text, Int)]
  -> SymbolEnv
  -> (Text, Layout, [Item])
  -> Either LinkError [(Int, Int)]
emitSection tgt bases symEnv (nm, layout, items) = do
  let base = sectionBase bases nm
      pairs = zip3 [0 ..] items (lyOffsets layout)
  concat <$> mapM (emitItem tgt base nm symEnv) pairs

emitItem
  :: Target
  -> Int
  -> Text
  -> SymbolEnv
  -> (Int, Item, Int)
  -> Either LinkError [(Int, Int)]
emitItem tgt base _ _ (_, ItemWord w, off) =
  Right [(base + off, w .&. tWordMask tgt)]
emitItem _ _ _ _ (_, ItemSym{}, _) = Right []
emitItem _ _ _ _ (_, ItemLoc{}, _) = Right []
emitItem tgt base secNm symEnv (_, ItemReloc fp kind placeholder sym addend, off) =
  case kind of
    RkWord -> do
      target <- resolveSym fp sym symEnv
      Right [(base + off, (target + addend) .&. tWordMask tgt)]
    RkWordSelf ->
      -- stored placeholder is a section-local offset; add section base
      Right [(base + off, (placeholder + base + addend) .&. tWordMask tgt)]
  where _ = secNm  -- suppress unused warning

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
  ["OISC-32 link map", ""]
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
        <> "  base=" <> tshow base
        <> "  size=" <> tshow sz
    renderSym (PlacedSymbol name obj sec lk addr) =
      "  " <> padR 20 name
        <> "  " <> padR 28 (T.pack obj)
        <> "  " <> tshow addr
        <> "  " <> padR 8 sec
        <> "  " <> renderLk lk
    renderLk LkLocal = "local"
    renderLk LkGlobal = "global"
    renderLk LkExtern = "extern"
    renderLk LkWeak = "weak"

padR :: Int -> Text -> Text
padR n t = t <> T.replicate (max 0 (n - T.length t)) " "

tshow :: Show a => a -> Text
tshow = T.pack . show
