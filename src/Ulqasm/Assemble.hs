{-# LANGUAGE OverloadedStrings #-}
-- | Assembler: preprocess, layout, encode, flat output, and relocatable objects.
module Ulqasm.Assemble (
  assembleFile,
  assembleFileToObject,
  assembleText,
  assembleTextToObject,
  AsmResult (..),
  formatListing,
  binaryBytes,
  writeBinary,
  ListingEntry (..),
  LitKey (..),
  module Ulqasm.Assemble.Types,
) where

import Control.Monad (foldM, when)
import Data.Bits (shiftR, (.&.))
import Data.Char (intToDigit, isAlphaNum)
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.IO as TIO
import qualified Data.Text.Encoding as TE
import qualified Data.Map.Strict as M
import qualified Data.ByteString as BS
import qualified Data.IntMap.Strict as IM
import Data.List (nub)
import Data.Word (Word8)
import Numeric (showIntAtBase)
import System.Directory (getCurrentDirectory)
import System.FilePath (makeRelative)
import Text.Printf (printf)

import Ulqasm.Assemble.Expr (evalExpr)
import Ulqasm.Assemble.Preprocess (
  collectDefines,
  collectMacroDefs,
  expandIncludes,
  expandMacros,
  filterConditionals,
  parseStringLiteral,
  resolvePath,
  stripLines,
  substitute,
  tokenizeLine,
 )
import Ulqasm.Assemble.Litpool (LitKey (..), runLitpool)
import Ulqasm.Assemble.Tokenize (splitTopComma)
import Ulqasm.Assemble.Types
import Ulqasm.Object
import Ulqasm.Target (Target (..))

-- ---------------------------------------------------------------------------
-- Layout
-- ---------------------------------------------------------------------------

stringToUtf8' :: String -> [Word8]
stringToUtf8' = BS.unpack . TE.encodeUtf8 . T.pack

assignAddresses :: Target -> [SourceLine] -> Either AsmError ([Stmt], M.Map Text Int)
assignAddresses tgt sls = go 0 "text" [] M.empty sls
  where
    wm = tWordMask tgt
    go !_addr !_curSec stmts labels [] = Right (stmts, labels)
    go !addr !curSec stmts labels (sl : rest) =
      case tokenizeLine (slPath sl) (slLineNo sl) (slText sl) (slSourceIx sl) of
        Nothing -> go addr curSec stmts labels rest
        Just stmt0 ->
          let mnem = stMnem stmt0
           in if mnem == ".section"
                then do
                  let name = T.strip (stOps stmt0)
                  if T.null name
                    then Left $ AsmError (slPath sl) (slLineNo sl) ".section requires a section name"
                    else do
                      let stmt = stmt0 {stAddr = addr, stSection = name}
                      go addr name (stmts ++ [stmt]) labels rest
                else do
                  let stmt = stmt0 {stAddr = addr, stSection = curSec}
                  labels' <- foldM (addLabel (slPath sl) (slLineNo sl) addr) labels (stLabels stmt)
                  if T.null mnem
                    then go addr curSec (stmts ++ [stmt]) labels' rest
                    else
                      if mnem == ".org"
                        then do
                          when (T.null (T.strip (stOps stmt))) $
                            Left $
                              AsmError (slPath sl) (slLineNo sl) ".org requires an address"
                          newAddr <-
                            evalExpr wm (stOps stmt) labels' (slPath sl) (slLineNo sl)
                          if newAddr < 0 || newAddr > wm
                            then
                              Left $
                                AsmError (slPath sl) (slLineNo sl) $
                                  ".org address " <> T.pack (show newAddr) <> " out of range (0.." <> T.pack (show wm) <> ")"
                            else go newAddr curSec stmts labels' rest
                        else
                          if mnem == ".align"
                            then do
                              if T.null (T.strip (stOps stmt))
                                then Left $ AsmError (slPath sl) (slLineNo sl) ".align requires an argument"
                                else do
                                  a <- evalExpr wm (T.strip (stOps stmt)) labels' (slPath sl) (slLineNo sl)
                                  if a < 1
                                    then
                                      Left $
                                        AsmError (slPath sl) (slLineNo sl) $
                                          ".align argument " <> T.pack (show a) <> " must be >= 1"
                                    else
                                      let newAddr = (addr + a - 1) `div` a * a
                                       in go newAddr curSec (stmts ++ [stmt]) labels' rest
                            else
                              if isLinkageDirective mnem
                                then go addr curSec (stmts ++ [stmt]) labels' rest
                                else do
                                  d <- delta tgt mnem (stOps stmt) labels' (slPath sl) (slLineNo sl)
                                  go (addr + d) curSec (stmts ++ [stmt]) labels' rest

    addLabel fp ln addr m l =
      if M.member l m
        then Left $ AsmError fp ln $ "duplicate label '" <> l <> "'"
        else Right (M.insert l addr m)

delta :: Target -> Text -> Text -> M.Map Text Int -> FilePath -> Int -> Either AsmError Int
delta tgt mnem ops labels fp ln =
  let wm = tWordMask tgt
   in case T.unpack mnem of
        ".word" -> Right $ max 1 (length (splitComma ops))
        ".str" -> do
          s <- parseStringLiteral ops fp ln
          Right $ length (stringToUtf8' s)
        ".strz" -> do
          s <- parseStringLiteral ops fp ln
          Right $ 1 + length (stringToUtf8' s)
        ".fill" ->
          let countStr = T.strip $ fst $ T.break (== ',') ops
           in if T.null countStr
                then Left $ AsmError fp ln ".fill requires a count"
                else do
                  c <- evalExpr wm countStr labels fp ln
                  if c < 0
                    then Left $ AsmError fp ln $ ".fill count " <> T.pack (show c) <> " must be non-negative"
                    else Right c
        _ ->
          case length (splitComma ops) of
            0 -> Right 1
            1 -> Left $ AsmError fp ln "instructions take 1, 3, or 4 fields (d [, a, b [, n]])"
            2 -> Right (tInstrWords tgt)
            3 -> Right (tInstrWords tgt)
            _ -> Left $ AsmError fp ln "too many operands"

splitComma :: Text -> [Text]
splitComma = splitTopComma

labelsFromStmts :: [Stmt] -> M.Map Text Int
labelsFromStmts = foldl addLabels M.empty
  where
    addLabels m s = foldl (\m' l -> M.insert l (stAddr s) m') m (stLabels s)

isSimpleLabel :: Text -> Bool
isSimpleLabel t
  | T.null t = False
  | otherwise =
      let c0 = T.index t 0
       in (isAlpha c0 || c0 == '_') && T.all isLabelChar t
  where
    isAlpha c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
    isLabelChar c = isAlphaNum c || c == '_'

linkageDirectiveSyms :: Text -> [Text]
linkageDirectiveSyms =
  filter (not . T.null) . map T.strip . T.splitOn ","

linkageMapFromStmts :: [Stmt] -> M.Map Text Linkage
linkageMapFromStmts = foldl apply M.empty
  where
    apply m st =
      let names = linkageDirectiveSyms (stOps st)
       in case T.toLower (T.strip (stMnem st)) of
            ".global" -> foldl (\m' n -> M.insert n LkGlobal m') m names
            ".globl"  -> foldl (\m' n -> M.insert n LkGlobal m') m names -- alias for .global
            ".local"  -> foldl (\m' n -> M.insert n LkLocal m') m names
            ".weak"   -> foldl (\m' n -> M.insert n LkWeak m') m names
            _ -> m

isLinkageDirective :: Text -> Bool
isLinkageDirective m =
  case T.toLower (T.strip m) of
    ".global" -> True
    ".globl"  -> True -- alias for .global
    ".local"  -> True
    ".weak"   -> True
    _ -> False

-- ---------------------------------------------------------------------------
-- Encode (flat binary)
-- ---------------------------------------------------------------------------

data ListingEntry = ListingEntry
  { leSourceIx :: !Int
  , leAddr :: !Int
  , leWord :: !Int
  , leSection :: !Text
  }

encodeProgram :: Target -> [Stmt] -> M.Map Text Int -> Either AsmError ([Int], [ListingEntry])
encodeProgram tgt stmts labels = go IM.empty [] stmts
  where
    wm = tWordMask tgt
    go !im !es [] =
      let maxAddr = if IM.null im then -1 else fst (IM.findMax im)
          arr
            | maxAddr < 0 = []
            | otherwise = [IM.findWithDefault 0 a im | a <- [0 .. maxAddr]]
       in Right (arr, es)
    go im es (stmt : rest) = do
      ws <- encodeStmt tgt stmt labels
      let addr = stAddr stmt
          sec = stSection stmt
          wsM = zip [0 ..] ws
          im' = foldl (\m (i, w) -> IM.insert (addr + i) (w .&. wm) m) im wsM
          es' = es ++ [ListingEntry (stSourceIx stmt) (addr + i) (w .&. wm) sec | (i, w) <- wsM]
      go im' es' rest

encodeStmt :: Target -> Stmt -> M.Map Text Int -> Either AsmError [Int]
encodeStmt tgt stmt labels =
  let mnem = stMnem stmt
      opsStr = stOps stmt
      ops = splitOps opsStr
      fp = stPath stmt
      ln = stLine stmt
      addr = stAddr stmt
   in if T.null mnem
        then Right []
        else encMnem tgt mnem ops opsStr fp ln addr labels

encMnem :: Target -> Text -> [Text] -> Text -> FilePath -> Int -> Int -> M.Map Text Int -> Either AsmError [Int]
encMnem tgt mnem _ops opsStr fp ln addr labels =
  let wm = tWordMask tgt
      labels' = M.insert "$" addr labels
      ev t = evalExpr wm (T.strip t) labels' fp ln
      dStr = T.dropWhileEnd (== ',') mnem
      nImplicit = addr + tInstrWords tgt
   in case T.toLower mnem of
        ".word"    -> encWord tgt fp ln (splitOps opsStr) labels'
        ".str"     -> encStr fp ln opsStr
        ".strz"    -> encStrz fp ln opsStr
        ".fill"    -> encFill tgt fp ln (splitOps opsStr) labels'
        ".align"   -> encAlign tgt addr fp ln (splitOps opsStr) labels'
        ".global"  -> Right []
        ".globl"   -> Right []
        ".local"   -> Right []
        ".weak"    -> Right []
        ".section" -> Right []
        _ ->
          case splitComma opsStr of
            []        -> (:[]) <$> ev dStr
            [_]       -> Left $ AsmError fp ln "instructions take 1, 3, or 4 fields (d [, a, b [, n]])"
            [a, b]    -> do
              d  <- ev dStr
              av <- ev a
              bv <- ev b
              Right [d, av, bv, nImplicit]
            [a, b, n] -> do
              d  <- ev dStr
              av <- ev a
              bv <- ev b
              nv <- ev n
              Right [d, av, bv, nv]
            _         -> Left $ AsmError fp ln "too many operands"

splitOps :: Text -> [Text]
splitOps = splitTopComma

encWord :: Target -> FilePath -> Int -> [Text] -> M.Map Text Int -> Either AsmError [Int]
encWord tgt fp ln ops labels = do
  let wm = tWordMask tgt
  when (null ops) $ Left $ AsmError fp ln ".word requires a value"
  traverse (\v -> (.&. wm) <$> evalExpr wm v labels fp ln) ops

encStr :: FilePath -> Int -> Text -> Either AsmError [Int]
encStr fp ln opsStr = do
  s <- parseStringLiteral (T.strip opsStr) fp ln
  let bs = BS.unpack (TE.encodeUtf8 (T.pack s))
  Right (map fromIntegral bs)

encStrz :: FilePath -> Int -> Text -> Either AsmError [Int]
encStrz fp ln opsStr = (++ [0]) <$> encStr fp ln opsStr

encFill :: Target -> FilePath -> Int -> [Text] -> M.Map Text Int -> Either AsmError [Int]
encFill tgt fp ln ops labels = do
  let wm = tWordMask tgt
  when (null ops) $ Left $ AsmError fp ln ".fill requires a count"
  when (length ops > 2) $ Left $ AsmError fp ln $ ".fill takes at most 2 operands, got " <> T.pack (show (length ops))
  count <- evalExpr wm (ops !! 0) labels fp ln
  when (count < 0) $ Left $ AsmError fp ln $ ".fill count " <> T.pack (show count) <> " must be non-negative"
  val <-
    if length ops > 1
      then (.&. wm) <$> evalExpr wm (ops !! 1) labels fp ln
      else Right 0
  Right (replicate count val)

encAlign :: Target -> Int -> FilePath -> Int -> [Text] -> M.Map Text Int -> Either AsmError [Int]
encAlign tgt addr fp ln ops labels = do
  let wm = tWordMask tgt
  when (null ops) $ Left $ AsmError fp ln ".align requires an argument"
  let opsStr = T.strip (head ops)
  when (T.null opsStr) $ Left $ AsmError fp ln ".align requires an argument"
  a <- evalExpr wm opsStr labels fp ln
  when (a < 1) $ Left $ AsmError fp ln $ ".align argument " <> T.pack (show a) <> " must be >= 1"
  let n = (- addr) `mod` a
  Right (replicate n 0)

-- ---------------------------------------------------------------------------
-- Object emission
-- ---------------------------------------------------------------------------

encodeToObject
  :: Target
  -> [Stmt]
  -> [RawLine]
  -> Either AsmError ObjectFile
encodeToObject tgt stmts raws = do
  let linkage = linkageMapFromStmts stmts
      bySec =
        foldl
          (\m st -> M.insertWith (flip (++)) (stSection st) [st] m)
          M.empty
          stmts
      secNames = nub (map stSection stmts)
  sectionList <-
    mapM
      ( \nm -> do
          let raw = M.findWithDefault [] nm bySec
              norm = normalizeSection raw
              labs = labelsFromStmts norm
          rs <- buildRecords tgt norm labs linkage
          return (Section nm rs)
      )
      secNames
  Right $
    ObjectFile
      { ofVersion = objVersion
      , ofSources = nub (map rlPath raws)
      , ofSections = sectionList
      }

normalizeSection :: [Stmt] -> [Stmt]
normalizeSection [] = []
normalizeSection ss =
  let b = minimum (map stAddr ss)
   in map (\s -> s {stAddr = stAddr s - b}) ss

buildRecords :: Target -> [Stmt] -> M.Map Text Int -> M.Map Text Linkage -> Either AsmError [SecRecord]
buildRecords tgt stmts labels linkage = go 0 Nothing [] stmts
  where
    go _ _ acc [] = Right (reverse acc)
    go !cursor curLoc acc (st : rest) = do
      let target = stAddr st
          gap = target - cursor
          gapRecs = [RecZero gap | gap > 0]
          symRecs =
            [ RecSym l (M.findWithDefault LkLocal l linkage) Nothing
            | l <- stLabels st
            ]
          loc = (stPath st, stLine st)
          (locRecs, curLoc') =
            if T.null (stMnem st) || curLoc == Just loc
              then ([], curLoc)
              else ([RecLoc (fst loc) (snd loc)], Just loc)
      (instrRecs, advance) <- emitStmt tgt st labels linkage
      let acc' = reverse instrRecs
                  ++ reverse locRecs
                  ++ reverse symRecs
                  ++ reverse gapRecs
                  ++ acc
      go (target + advance) curLoc' acc' rest

emitStmt :: Target -> Stmt -> M.Map Text Int -> M.Map Text Linkage -> Either AsmError ([SecRecord], Int)
emitStmt tgt st labels _ =
  let mn = T.toLower (stMnem st)
      fp = stPath st
      ln = stLine st
      addr = stAddr st
      wm = tWordMask tgt
      labels' = M.insert "$" addr labels
      ev t = evalExpr wm (T.strip t) labels' fp ln
      mkWord t =
        let s = T.strip t
        in if isSimpleLabel s
             then Right [RecWord 0, RecReloc RkWord s 0]
             else if T.any (== '$') s
                    then do
                      w <- ev s
                      Right [RecWord (w .&. wm), RecReloc RkWordSelf "" 0]
                    else (:[]) . RecWord <$> ev s
   in case mn of
        ""         -> Right ([], 0)
        ".global"  -> Right ([], 0)
        ".globl"   -> Right ([], 0)
        ".local"   -> Right ([], 0)
        ".weak"    -> Right ([], 0)
        ".section" -> Right ([], 0)
        ".word"    -> encodeDotWord tgt (splitOps (stOps st)) fp ln labels'
        ".str"     -> do ws <- encStr fp ln (stOps st)
                         Right (map RecWord ws, length ws)
        ".strz"    -> do ws <- encStrz fp ln (stOps st)
                         Right (map RecWord ws, length ws)
        ".fill"    -> do ws <- encFill tgt fp ln (splitOps (stOps st)) labels'
                         Right (map RecWord ws, length ws)
        ".align"   -> do ws <- encAlign tgt addr fp ln (splitOps (stOps st)) labels'
                         Right (map RecWord ws, length ws)
        _ ->
          let dStr   = T.dropWhileEnd (== ',') (stMnem st)
              opsStr = stOps st
              nImplicit = addr + tInstrWords tgt
          in case splitComma opsStr of
               [] -> do
                 ws <- mkWord dStr
                 Right (ws, 1)
               [_] -> Left $ AsmError fp ln "instructions take 1, 3, or 4 fields (d [, a, b [, n]])"
               [a, b] -> do
                 dWs <- mkWord dStr
                 aWs <- mkWord a
                 bWs <- mkWord b
                 let nWs = [RecWord nImplicit, RecReloc RkWordSelf "" 0]
                 Right (dWs ++ aWs ++ bWs ++ nWs, tInstrWords tgt)
               [a, b, n] -> do
                 dWs <- mkWord dStr
                 aWs <- mkWord a
                 bWs <- mkWord b
                 nWs <- mkWord n
                 Right (dWs ++ aWs ++ bWs ++ nWs, tInstrWords tgt)
               _ -> Left $ AsmError fp ln "too many operands"

encodeDotWord
  :: Target
  -> [Text]
  -> FilePath
  -> Int
  -> M.Map Text Int
  -> Either AsmError ([SecRecord], Int)
encodeDotWord tgt ops fp ln labels =
  if any needsReloc (map T.strip ops)
    then do
      recs <- concat <$> mapM oneWord ops
      Right (recs, length ops)
    else do
      ws <- encWord tgt fp ln ops labels
      Right (map RecWord ws, length ops)
  where
    needsReloc v =
      isSimpleLabel v || T.any (== '$') v
        || case parseSymPlusAddend (tWordMask tgt) v fp ln of
             Right (Just _) -> True
             _              -> False
    oneWord raw =
      let v = T.strip raw
       in if isSimpleLabel v
            then Right [RecWord 0, RecReloc RkWord v 0]
            else if T.any (== '$') v
                   then do
                     w <- evalExpr (tWordMask tgt) v labels fp ln
                     Right [RecWord (w .&. tWordMask tgt), RecReloc RkWordSelf "" 0]
                   else case parseSymPlusAddend (tWordMask tgt) v fp ln of
                     Right (Just (sym, addend)) ->
                       Right [RecWord 0, RecReloc RkWord sym addend]
                     _ -> do
                       w <- evalExpr (tWordMask tgt) v labels fp ln
                       Right [RecWord (w .&. tWordMask tgt)]

-- | Recognize @symbol [+/- expr]@ in a @.word@ operand and return
--   @(symbol, signed addend)@ so the emitter can write a relocation
--   instead of trying to fold the symbol to a value at assemble time.
parseSymPlusAddend
  :: Int -> Text -> FilePath -> Int
  -> Either AsmError (Maybe (Text, Int))
parseSymPlusAddend wm raw fp ln =
  let s = T.strip raw
  in case T.uncons s of
       Just (c, _) | isAlpha c || c == '_' -> do
         let (sym, rest0) = T.span isLabelCont s
             rest = T.strip rest0
         if T.null rest
           then Right (Just (sym, 0))
           else case T.uncons rest of
             Just (op, after) | op == '+' || op == '-' -> do
               let addText = T.strip after
               if T.null addText
                 then Right Nothing
                 else do
                   v <- evalExpr wm addText M.empty fp ln
                   let signed = if op == '+' then v else negate v
                   Right (Just (sym, signed))
             _ -> Right Nothing
       _ -> Right Nothing
  where
    isAlpha c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
    isLabelCont c = isAlphaNum c || c == '_'

-- ---------------------------------------------------------------------------
-- Driver
-- ---------------------------------------------------------------------------

data AsmResult = AsmResult
  { arWords :: [Int]
  , arFlatLines :: [RawLine]
  , arListing :: [ListingEntry]
  , arLabels :: M.Map Text Int
  , arLitpool :: [(Text, LitKey)]
    -- ^ Litpool entries (name, key) in first-reference order.
  , arSections :: [(Text, Int, Int)]
    -- ^ (section name, base address, size in words) derived from listing.
  }

preFrontend
  :: Target
  -> Either Text FilePath
  -> [FilePath]
  -> M.Map Text Text
  -> IO (Either AsmError ([Stmt], M.Map Text Int, [RawLine], [(Text, LitKey)]))
preFrontend tgt src incDirs cliDefines = do
  (source, mPath, seen) <- case src of
    Left text -> return (text, Nothing, Set.empty)
    Right path -> do
      absPath <- resolvePath path
      text <- TIO.readFile absPath
      seen0 <- Set.singleton <$> resolvePath absPath
      return (text, Just absPath, seen0)
  eraw <- expandIncludes source mPath seen incDirs
  case eraw of
    Left e -> return (Left e)
    Right raw0 -> return $ do
      (raw1, macroTable) <- collectMacroDefs raw0
      (raw2, _gensymCount) <- expandMacros 0 raw1 macroTable Set.empty
      let flat = raw2
          slines0 = stripLines flat
      (slines1, definesFromFile) <- collectDefines slines0
      let defines = M.union cliDefines definesFromFile
      slines2 <- filterConditionals (tWordMask tgt) slines1 defines
      let slines3 = substitute slines2 defines
      (slines4, litpool) <- runLitpool tgt slines3
      (stmts0, labels) <- assignAddresses tgt slines4
      Right (stmts0, labels, flat, litpool)

assemble :: Target -> Either Text FilePath -> [FilePath] -> M.Map Text Text -> IO (Either AsmError AsmResult)
assemble tgt src incDirs cliDefines = do
  e <- preFrontend tgt src incDirs cliDefines
  case e of
    Left err -> return (Left err)
    Right (stmts, labels, flat, litpool) -> return $ do
      (words1, listing) <- encodeProgram tgt stmts labels
      let sections = sectionsFromListing listing
      Right $ AsmResult words1 flat listing labels litpool sections

-- | Compute (name, base, size) for each section from listing entries.
--   Base is the minimum address; size is (maxAddr + 1 - base) within the
--   section. Sections are returned in first-appearance order.
sectionsFromListing :: [ListingEntry] -> [(Text, Int, Int)]
sectionsFromListing entries =
  let order = collectOrder [] entries
      bySec = foldr addOne M.empty entries
      addOne le m =
        let a = leAddr le
        in M.insertWith combine (leSection le) (a, a) m
      combine (lo, hi) (lo', hi') = (min lo lo', max hi hi')
  in [ (nm, base, hi - base + 1)
     | nm <- order
     , Just (base, hi) <- [M.lookup nm bySec]
     ]
  where
    collectOrder acc [] = reverse acc
    collectOrder acc (le : rest)
      | leSection le `elem` acc = collectOrder acc rest
      | otherwise = collectOrder (leSection le : acc) rest

assembleToObject :: Target -> Either Text FilePath -> [FilePath] -> M.Map Text Text -> IO (Either AsmError ObjectFile)
assembleToObject tgt src incDirs cliDefines = do
  e <- preFrontend tgt src incDirs cliDefines
  case e of
    Left err -> return (Left err)
    Right (stmts, _, flat, _) -> return (encodeToObject tgt stmts flat)

assembleFile :: Target -> FilePath -> [FilePath] -> M.Map Text Text -> IO (Either AsmError AsmResult)
assembleFile tgt path = assemble tgt (Right path)

assembleText :: Target -> Text -> [FilePath] -> M.Map Text Text -> IO (Either AsmError AsmResult)
assembleText tgt source = assemble tgt (Left source)

assembleFileToObject :: Target -> FilePath -> [FilePath] -> M.Map Text Text -> IO (Either AsmError ObjectFile)
assembleFileToObject tgt path = assembleToObject tgt (Right path)

assembleTextToObject :: Target -> Text -> [FilePath] -> M.Map Text Text -> IO (Either AsmError ObjectFile)
assembleTextToObject tgt source = assembleToObject tgt (Left source)

formatListing :: [RawLine] -> [ListingEntry] -> IO Text
formatListing flatLines entries = do
  cwd <- getCurrentDirectory
  let byLoc = foldr addEntry M.empty entries
      addEntry (ListingEntry lix addr w _) m =
        M.insertWith (++) lix [(addr, w)] m
      fmtOct4 n =
        let s = showIntAtBase 8 intToDigit n ""
            s' = if null s then "0" else s
            pad = max 0 (4 - length s')
         in replicate pad '0' ++ s'
      go _prevFile seen [] _ = (seen, [] :: [Text])
      go prevFile seen (rl : rls) i =
        let fn = rlPath rl
            ln = rlLineNo rl
            raw = rlText rl
            (header, seen0, prev0) =
              if fn == prevFile
                then ("", seen, prevFile)
                else
                  let rel = T.pack (makeRelative cwd fn)
                      tag = if Set.member fn seen then " (continued)" else ""
                   in ("; ==== " <> rel <> tag <> " ====", Set.insert fn seen, fn)
            lnStr = T.pack (printf "%4d" ln)
            content =
              case M.lookup i byLoc of
                Nothing -> [lnStr <> "              " <> raw]
                Just [] -> [lnStr <> "              " <> raw]
                Just ((a0, w0) : rest) ->
                  ( lnStr <> "  " <> T.pack (fmtOct4 a0) <> "  " <> T.pack (fmtOct4 w0) <> "  " <> raw
                  )
                    : [T.pack $ "      " ++ fmtOct4 a ++ "  " ++ fmtOct4 w | (a, w) <- rest]
            block = if T.null header then content else (header : content)
            (seen1, restLines) = go prev0 seen0 rls (i + 1)
         in (seen1, block ++ restLines)
      (_, linesOut) = go "" Set.empty flatLines 0
  return $ T.intercalate "\n" linesOut

binaryBytes :: Target -> [Int] -> [Word8]
binaryBytes _ ws = concatMap bytes ws
  where
    bytes w = map (\s -> fromIntegral ((w `shiftR` s) .&. 0xFF)) [0, 8, 16, 24]

writeBinary :: Target -> FilePath -> [Int] -> IO ()
writeBinary tgt path = BS.writeFile path . BS.pack . binaryBytes tgt
