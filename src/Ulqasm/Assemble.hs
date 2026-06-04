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

import Ulqasm.Assemble.Ast (
  Body (..),
  Directive (..),
  Insn (..),
  Parsed (..),
  classify,
 )
import Ulqasm.Assemble.Expr (evalExpr)
import Ulqasm.Assemble.Preprocess (
  collectMacroDefs,
  expandIncludes,
  expandMacros,
  resolveDefines,
  parseStringLiteral,
  resolvePath,
  stripLines,
  substitute,
  tokenizeLine,
 )
import Ulqasm.Assemble.Litpool (LitKey (..), runLitpool)
import Ulqasm.Assemble.Types
import Ulqasm.Object
import Ulqasm.Target (Target (..))

-- ---------------------------------------------------------------------------
-- Layout
-- ---------------------------------------------------------------------------

stringToUtf8' :: String -> [Word8]
stringToUtf8' = BS.unpack . TE.encodeUtf8 . T.pack

-- | Tokenize, classify, and lay out every source line, assigning each
--   statement its address and section. Address-counter directives (@.org@,
--   @.align@) and the section directive are interpreted here; @.org@ emits no
--   statement (matching the historical behaviour). All other statements
--   advance the counter by 'sizeOf'.
assignAddresses :: Target -> [SourceLine] -> Either AsmError ([Parsed], M.Map Text Int)
assignAddresses tgt sls = go 0 "text" [] M.empty sls
  where
    wm = tWordMask tgt
    go !_addr !_curSec acc labels [] = Right (reverse acc, labels)
    go !addr !curSec acc labels (sl : rest) =
      case tokenizeLine (slPath sl) (slLineNo sl) (slText sl) (slSourceIx sl) of
        Nothing -> go addr curSec acc labels rest
        Just stmt0 -> do
          parsed0 <- classify stmt0
          case pBody parsed0 of
            BDir (DSection rawName) -> do
              let name = T.strip rawName
              when (T.null name) $
                Left $ AsmError fp ln ".section requires a section name"
              let parsed = retag parsed0 addr name
              go addr name (parsed : acc) labels rest
            body -> do
              let parsed = retag parsed0 addr curSec
              labels' <- foldM (addLabel fp ln addr) labels (stLabels (pStmt parsed))
              case body of
                BDir (DOrg e) -> do
                  when (T.null (T.strip e)) $
                    Left $ AsmError fp ln ".org requires an address"
                  newAddr <- evalExpr wm e labels' fp ln
                  if newAddr < 0 || newAddr > wm
                    then Left $ AsmError fp ln $
                      ".org address " <> T.pack (show newAddr)
                        <> " out of range (0.." <> T.pack (show wm) <> ")"
                    else go newAddr curSec acc labels' rest  -- .org emits no statement
                BDir (DAlign e) -> do
                  let es = T.strip e
                  when (T.null es) $ Left $ AsmError fp ln ".align requires an argument"
                  a <- evalExpr wm es labels' fp ln
                  when (a < 1) $ Left $ AsmError fp ln $
                    ".align argument " <> T.pack (show a) <> " must be >= 1"
                  let newAddr = (addr + a - 1) `div` a * a
                  go newAddr curSec (parsed : acc) labels' rest
                _ -> do
                  d <- sizeOf tgt labels' parsed
                  go (addr + d) curSec (parsed : acc) labels' rest
      where
        fp = slPath sl
        ln = slLineNo sl

    retag p addr sec =
      p {pStmt = (pStmt p) {stAddr = addr, stSection = sec}}

    addLabel fp ln addr m l =
      if M.member l m
        then Left $ AsmError fp ln $ "duplicate label '" <> l <> "'"
        else Right (M.insert l addr m)

-- | Number of words a statement advances the address counter. Only called for
--   statements other than @.section@/@.org@/@.align@ (those are handled in
--   'assignAddresses'). Errors here mirror the historical layout-time errors.
sizeOf :: Target -> M.Map Text Int -> Parsed -> Either AsmError Int
sizeOf tgt labels p = case pBody p of
  BEmpty -> Right 0
  BInsn (InsnRaw _) -> Right 1
  BInsn Insn3 {} -> Right (tInstrWords tgt)
  BInsn Insn4 {} -> Right (tInstrWords tgt)
  BDir d -> case d of
    DWord ops -> Right (max 1 (length ops))
    DStr s -> length . stringToUtf8' <$> parseStringLiteral s fp ln
    DStrz s -> (1 +) . length . stringToUtf8' <$> parseStringLiteral s fp ln
    DFill ops -> case ops of
      [] -> Left $ AsmError fp ln ".fill requires a count"
      (countStr : _) -> do
        c <- evalExpr (tWordMask tgt) countStr labels fp ln
        if c < 0
          then Left $ AsmError fp ln $ ".fill count " <> T.pack (show c) <> " must be non-negative"
          else Right c
    DLinkage {} -> Right 0
    DSection {} -> Right 0  -- handled in assignAddresses
    DOrg {} -> Right 0      -- handled in assignAddresses
    DAlign {} -> Right 0    -- handled in assignAddresses
  where
    fp = stPath (pStmt p)
    ln = stLine (pStmt p)

labelsFromStmts :: [Parsed] -> M.Map Text Int
labelsFromStmts = foldl addLabels M.empty
  where
    addLabels m p =
      let s = pStmt p
       in foldl (\m' l -> M.insert l (stAddr s) m') m (stLabels s)

isSimpleLabel :: Text -> Bool
isSimpleLabel t
  | T.null t = False
  | otherwise =
      let c0 = T.index t 0
       in (isAlpha c0 || c0 == '_') && T.all isLabelChar t
  where
    isAlpha c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
    isLabelChar c = isAlphaNum c || c == '_'

linkageMapFromStmts :: [Parsed] -> M.Map Text Linkage
linkageMapFromStmts = foldl apply M.empty
  where
    apply m p = case pBody p of
      BDir (DLinkage lk names) -> foldl (\m' n -> M.insert n lk m') m names
      _ -> m

-- ---------------------------------------------------------------------------
-- Lowering: one statement -> a list of pieces (words and relocations)
-- ---------------------------------------------------------------------------

-- | A lowered output unit: a literal word, or a relocation that patches the
--   immediately-preceding word. The flat backend never produces 'PReloc'.
data Piece = PWord !Int | PReloc !RelocKind !Text !Int

-- | Which backend we are lowering for. They share the directive/instruction
--   dispatch and differ only in how a single operand word is produced: the
--   flat backend resolves symbols to values, the object backend emits
--   relocations against a placeholder word.
data Backend = Flat | Obj

pieceWord :: Piece -> Maybe Int
pieceWord (PWord w) = Just w
pieceWord _ = Nothing

-- | Lower one classified statement into pieces. Directive emission (.str /
--   .strz / .fill / .align) is identical for both backends; only the operand
--   words of .word and of instruction fields differ, controlled by 'Backend'.
lower :: Target -> Backend -> M.Map Text Int -> Parsed -> Either AsmError [Piece]
lower tgt be labels p = case pBody p of
  BEmpty -> Right []
  BDir d -> lowerDir d
  BInsn i -> lowerInsn i
  where
    st = pStmt p
    fp = stPath st
    ln = stLine st
    addr = stAddr st
    wm = tWordMask tgt
    labels' = M.insert "$" addr labels

    lowerDir d = case d of
      DSection {} -> Right []
      DOrg {} -> Right []
      DLinkage {} -> Right []
      DWord ops -> do
        when (null ops) $ Left $ AsmError fp ln ".word requires a value"
        concat <$> mapM wordVal ops
      DStr s -> map PWord <$> encStr fp ln s
      DStrz s -> map PWord <$> encStrz fp ln s
      DFill ops -> map PWord <$> encFill tgt fp ln ops labels'
      DAlign ops -> map PWord <$> encAlign tgt addr fp ln ops labels'

    lowerInsn i = case i of
      InsnRaw dStr -> field dStr
      Insn3 dStr a b -> do
        ds <- field dStr
        as <- field a
        bs <- field b
        Right (ds ++ as ++ bs ++ implicitN (addr + tInstrWords tgt))
      Insn4 dStr a b n -> do
        ds <- field dStr
        as <- field a
        bs <- field b
        ns <- field n
        Right (ds ++ as ++ bs ++ ns)

    -- A single instruction field (d/a/b/n). Flat resolves to a value (masked
    -- at storage time); object emits a placeholder plus an optional reloc.
    field t = case be of
      Flat -> (\v -> [PWord v]) <$> evalExpr wm (T.strip t) labels' fp ln
      Obj -> objField wm labels' fp ln t

    -- A single .word value. Flat masks the value; object emits a reloc for a
    -- symbol (optionally with a signed addend) or a masked literal otherwise.
    wordVal t = case be of
      Flat -> (\v -> [PWord (v .&. wm)]) <$> evalExpr wm (T.strip t) labels' fp ln
      Obj -> objWordVal wm labels' fp ln t

    -- The implicit fall-through target n of a 3-field instruction.
    implicitN n = case be of
      Flat -> [PWord n]
      Obj -> [PWord n, PReloc RkWordSelf "" 0]

-- | Object-mode lowering of an instruction field: a bare label becomes a
--   placeholder + absolute reloc, a @$@-bearing expression a self-reloc, and
--   anything else a literal (unmasked, matching the historical emitter).
objField :: Int -> M.Map Text Int -> FilePath -> Int -> Text -> Either AsmError [Piece]
objField wm labels fp ln t =
  let s = T.strip t
   in if isSimpleLabel s
        then Right [PWord 0, PReloc RkWord s 0]
        else
          if T.any (== '$') s
            then do
              w <- evalExpr wm s labels fp ln
              Right [PWord (w .&. wm), PReloc RkWordSelf "" 0]
            else (\w -> [PWord w]) <$> evalExpr wm s labels fp ln

-- | Object-mode lowering of a @.word@ value. Like 'objField' but also accepts
--   the @symbol +/- addend@ form and masks the literal fallback.
objWordVal :: Int -> M.Map Text Int -> FilePath -> Int -> Text -> Either AsmError [Piece]
objWordVal wm labels fp ln raw =
  let v = T.strip raw
   in if isSimpleLabel v
        then Right [PWord 0, PReloc RkWord v 0]
        else
          if T.any (== '$') v
            then do
              w <- evalExpr wm v labels fp ln
              Right [PWord (w .&. wm), PReloc RkWordSelf "" 0]
            else case parseSymPlusAddend wm v fp ln of
              Right (Just (sym, addend)) -> Right [PWord 0, PReloc RkWord sym addend]
              _ -> do
                w <- evalExpr wm v labels fp ln
                Right [PWord (w .&. wm)]

-- ---------------------------------------------------------------------------
-- Encode (flat binary)
-- ---------------------------------------------------------------------------

data ListingEntry = ListingEntry
  { leSourceIx :: !Int
  , leAddr :: !Int
  , leWord :: !Int
  , leSection :: !Text
  }

-- | Cap on the dense flat-image span (in words). RAM is 4 MW; a legitimate
--   single image never exceeds it. Anything larger means a stray low address.
maxFlatSpan :: Int
maxFlatSpan = 0x80_0000  -- 8 MW, generous headroom over the 4 MW RAM window

showHex' :: Int -> String
showHex' n
  | n < 0 = '-' : showIntAtBase 16 intToDigit (negate n) ""
  | otherwise = showIntAtBase 16 intToDigit n ""

-- | Encode to the flat image. Returns @(words, origin, listing)@ where the
--   word list begins at @origin@ — the lowest emitted address — rather than at
--   address 0. Padding from 0 would be ruinous once code lives at RAM_BASE
--   (0x40000000): the list would hold a billion leading zeros. Internal gaps
--   (between the lowest and highest emitted address) are still zero-filled, so
--   @.org@/@.align@ holes inside the image are preserved. Programs whose lowest
--   address is 0 (anything that includes core.s's boot trampoline) get
--   @origin = 0@ and an unchanged image.
encodeProgram :: Target -> [Parsed] -> M.Map Text Int -> Either AsmError ([Int], Int, [ListingEntry])
encodeProgram tgt parsed labels = do
  (im, esRev) <- foldM step (IM.empty, []) parsed
  let (minAddr, maxAddr)
        | IM.null im = (0, -1)
        | otherwise = (fst (IM.findMin im), fst (IM.findMax im))
      span' = maxAddr - minAddr + 1
  -- Guard against a runaway flat image. The image is materialised as a dense
  -- list over [minAddr..maxAddr], so a stray low address mixed with RAM_BASE
  -- code (e.g. a forgotten `.org 0x40` instead of `.org RAM_BASE + 0x40`) would
  -- otherwise allocate ~1e9 words and exhaust memory. A real single image never
  -- spans more than RAM (4 MW); cap well above that.
  when (maxAddr >= 0 && span' > maxFlatSpan) $
    Left $
      AsmError "" 0 $
        "flat image span " <> T.pack (show span')
          <> " words is too large (min addr 0x" <> T.pack (showHex' minAddr)
          <> ", max addr 0x" <> T.pack (showHex' maxAddr)
          <> "); a low .org is likely mixing with RAM_BASE code"
  let arr
        | maxAddr < 0 = []
        | otherwise = [IM.findWithDefault 0 a im | a <- [minAddr .. maxAddr]]
  Right (arr, minAddr, reverse esRev)
  where
    wm = tWordMask tgt
    step (im, esRev) p = do
      pieces <- lower tgt Flat labels p
      let ws = [w | Just w <- map pieceWord pieces]  -- flat: every piece is a word
          st = pStmt p
          addr = stAddr st
          sec = stSection st
          six = stSourceIx st
          wsM = zip [0 ..] ws
          im' = foldl (\m (i, w) -> IM.insert (addr + i) (w .&. wm) m) im wsM
          newEs = [ListingEntry six (addr + i) (w .&. wm) sec | (i, w) <- wsM]
      Right (im', reverse newEs ++ esRev)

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

encAlign :: Target -> Int -> FilePath -> Int -> Text -> M.Map Text Int -> Either AsmError [Int]
encAlign tgt addr fp ln opsExpr labels = do
  let wm = tWordMask tgt
      opsStr = T.strip opsExpr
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
  -> [Parsed]
  -> [RawLine]
  -> Either AsmError ObjectFile
encodeToObject tgt parsed raws = do
  let linkage = linkageMapFromStmts parsed
      bySec =
        foldl
          (\m p -> M.insertWith (flip (++)) (stSection (pStmt p)) [p] m)
          M.empty
          parsed
      secNames = nub (map (stSection . pStmt) parsed)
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

normalizeSection :: [Parsed] -> [Parsed]
normalizeSection [] = []
normalizeSection ps =
  let b = minimum (map (stAddr . pStmt) ps)
   in map (\p -> p {pStmt = (pStmt p) {stAddr = stAddr (pStmt p) - b}}) ps

buildRecords :: Target -> [Parsed] -> M.Map Text Int -> M.Map Text Linkage -> Either AsmError [SecRecord]
buildRecords tgt parsed labels linkage = go 0 Nothing [] parsed
  where
    go _ _ acc [] = Right (reverse acc)
    go !cursor curLoc acc (p : rest) = do
      let st = pStmt p
          target = stAddr st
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
      pieces <- lower tgt Obj labels p
      let instrRecs = map pieceToRecord pieces
          advance = length [() | Just _ <- map pieceWord pieces]
          acc' = reverse instrRecs
                  ++ reverse locRecs
                  ++ reverse symRecs
                  ++ reverse gapRecs
                  ++ acc
      go (target + advance) curLoc' acc' rest

pieceToRecord :: Piece -> SecRecord
pieceToRecord (PWord w) = RecWord w
pieceToRecord (PReloc k sym addend) = RecReloc k sym addend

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
  , arOrigin :: Int
    -- ^ Address of @arWords !! 0@: the lowest emitted address. 0 unless the
    --   program's lowest @.org@ is nonzero (e.g. a RAM_BASE payload).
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
  -> IO (Either AsmError ([Parsed], M.Map Text Int, [RawLine], [(Text, LitKey)]))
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
      (slines2, defines) <- resolveDefines (tWordMask tgt) cliDefines slines0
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
      (words1, origin, listing) <- encodeProgram tgt stmts labels
      let sections = sectionsFromListing listing
      Right $ AsmResult words1 origin flat listing labels litpool sections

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
