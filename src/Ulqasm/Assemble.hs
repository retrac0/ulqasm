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
  writeReadmemb,
  ListingEntry (..),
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
import Ulqasm.Assemble.Types
import Ulqasm.Object
import Ulqasm.RRisc12.Literals (encodeSixbit, fromFloat)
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
        "li" -> Right 2
        ".word" -> Right $ max 1 (length (splitComma ops))
        ".float" -> Right $ max 1 (length (splitComma ops)) * 4
        ".sixbit" -> do
          s <- parseStringLiteral ops fp ln
          Right $ length s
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
        ".base" -> Left $ AsmError fp ln "'.base' is not supported by this assembler"
        "or" -> Right 3
        "xor" -> Right 4
        _ -> Right 1

splitComma :: Text -> [Text]
splitComma t
  | T.null (T.strip t) = []
  | otherwise = map T.strip (T.splitOn "," t)

relaxBranches :: Target -> [Stmt] -> Either AsmError ([Stmt], M.Map Text Int)
relaxBranches tgt stmts0 =
  let chunks = groupContigBySection stmts0
      blo = tBranchLo tgt
      bhi = tBranchHi tgt
   in do
        resolved <- mapM (relaxBranchesChunk tgt blo bhi) chunks
        let merged = concat resolved
        Right (merged, labelsFromStmts merged)

groupContigBySection :: [Stmt] -> [[Stmt]]
groupContigBySection [] = []
groupContigBySection stmts@(s : _) =
  let sec = stSection s
      (as, bs) = span ((== sec) . stSection) stmts
   in as : groupContigBySection bs

relaxBranchesChunk :: Target -> Int -> Int -> [Stmt] -> Either AsmError [Stmt]
relaxBranchesChunk tgt blo bhi stmts0 = go (0 :: Int) stmts0
  where
    go !n stmts =
      let labels = labelsFromStmts stmts
          violations =
            [ i
            | (i, s) <- zip [0 ..] stmts,
              stMnem s == "bt" || stMnem s == "bf",
              let o = T.strip (stOps s),
              isSimpleLabel o,
              Just t <- [M.lookup o labels],
              let off = t - stAddr s,
              off < blo || off > bhi
            ]
       in if null violations
            then Right stmts
            else
              let i = maximum violations
                  stmt = stmts !! i
                  target = T.strip (stOps stmt)
                  skipLbl = "__br_" <> T.pack (show n)
                  inv = if stMnem stmt == "bt" then "bf" else "bt"
                  f = stPath stmt
                  ln = stLine stmt
                  si = stSourceIx stmt
                  sec = stSection stmt
                  replacement =
                    [ Stmt f ln [] inv skipLbl (-1) si sec,
                      Stmt f ln [] "li" ("r4, " <> target) (-1) si sec,
                      Stmt f ln [] "jalr" "r0, r4" (-1) si sec,
                      Stmt f ln [skipLbl] "" "" (-1) si sec
                    ]
                  stmts' = take i stmts ++ replacement ++ drop (i + 1) stmts
               in go (n + 1) (recomputeStmtAddrs tgt stmts')

labelsFromStmts :: [Stmt] -> M.Map Text Int
labelsFromStmts = foldl addLabels M.empty
  where
    addLabels m s = foldl (\m' l -> M.insert l (stAddr s) m') m (stLabels s)

recomputeStmtAddrs :: Target -> [Stmt] -> [Stmt]
recomputeStmtAddrs tgt stmts = snd $ mapAccumL step 0 stmts
  where
    step !running stmt =
      let addr =
            if stAddr stmt /= -1 && stAddr stmt > running
              then stAddr stmt
              else running
          sz = stmtSize tgt stmt
       in (addr + sz, stmt {stAddr = addr})

mapAccumL :: (acc -> x -> (acc, y)) -> acc -> [x] -> (acc, [y])
mapAccumL f z xs = go z xs
  where
    go a [] = (a, [])
    go a (x : xs') =
      let (a', y) = f a x
          (a'', ys) = go a' xs'
       in (a'', y : ys)

stmtSize :: Target -> Stmt -> Int
stmtSize tgt stmt =
  let mnem = stMnem stmt
      ops = stOps stmt
      f = stPath stmt
      n = stLine stmt
      wm = tWordMask tgt
   in case T.unpack mnem of
        "" -> 0
        _ | isLinkageDirective mnem -> 0
        ".section" -> 0
        ".align" -> 0
        "li" -> 2
        ".word" -> max 1 (length (splitComma ops))
        ".float" -> max 1 (length (splitComma ops)) * 4
        ".sixbit" ->
          case parseStringLiteral ops f n of
            Left _ -> 0
            Right s -> length s
        ".str" ->
          case parseStringLiteral ops f n of
            Left _ -> 0
            Right s -> length (stringToUtf8' s)
        ".strz" ->
          case parseStringLiteral ops f n of
            Left _ -> 0
            Right s -> 1 + length (stringToUtf8' s)
        ".fill" ->
          let countStr = T.strip $ fst $ T.break (== ',') ops
           in if T.null countStr
                then 0
                else case evalExpr wm countStr M.empty f n of
                  Left _ -> 0
                  Right c -> max 0 c
        "or" -> 3
        "xor" -> 4
        _ -> 1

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
            ".globl" -> foldl (\m' n -> M.insert n LkGlobal m') m names
            ".local" -> foldl (\m' n -> M.insert n LkLocal m') m names
            _ -> m

isLinkageDirective :: Text -> Bool
isLinkageDirective m =
  case T.toLower (T.strip m) of
    ".global" -> True
    ".globl" -> True
    ".local" -> True
    _ -> False

-- ---------------------------------------------------------------------------
-- Encode
-- ---------------------------------------------------------------------------

data ListingEntry = ListingEntry
  { leSourceIx :: !Int
  , leAddr :: !Int
  , leWord :: !Int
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
          wsM = zip [0 ..] ws
          im' = foldl (\m (i, w) -> IM.insert (addr + i) (w .&. wm) m) im wsM
          es' = es ++ [ListingEntry (stSourceIx stmt) (addr + i) (w .&. wm) | (i, w) <- wsM]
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
encMnem tgt mnem ops opsStr fp ln addr labels =
  let encR3 = tEncodeR3 tgt
      andO = tAndOp tgt
      subO = tSubOp tgt
      addO = tAddOp tgt
      addcO = tAddcOp tgt
      luiO = tLuiOp tgt
      addiO = tAddiOp tgt
      specO = tSpecOp tgt
      jalr = tJalrRb tgt
      ror = tRorRb tgt
      rol = tRolRb tgt
      lwr = tLwrRb tgt
      swr = tSwrRb tgt
      op0 w = expectCount fp ln mnem ops 0 >> Right [w]
      r3 op = do
        expectCount fp ln mnem ops 3
        rd <- reg fp ln (ops !! 0)
        ra <- reg fp ln (ops !! 1)
        rb <- reg fp ln (ops !! 2)
        Right [encR3 op rd ra rb]
      spec rb = do
        expectCount fp ln mnem ops 2
        rd <- reg fp ln (ops !! 0)
        ra <- reg fp ln (ops !! 1)
        Right [encR3 specO rd ra rb]
   in case T.unpack (T.toLower mnem) of
        "nop" -> op0 0o0000
        "clrt" -> op0 0o3000
        "halt" -> op0 0o7777
        ".word" -> encWord tgt fp ln ops labels
        ".sixbit" -> encSixbit fp ln opsStr
        ".str" -> encStr fp ln opsStr
        ".strz" -> encStrz fp ln opsStr
        ".float" -> encFloat fp ln ops
        ".fill" -> encFill tgt fp ln ops labels
        ".align" -> encAlign tgt addr fp ln ops labels
        "and" -> r3 andO
        "add" -> r3 addO
        "addc" -> r3 addcO
        "sub" -> r3 subO
        "lui" -> encLui tgt fp ln ops labels
        "addi" -> encAddi tgt fp ln ops labels
        "subi" -> encSubi tgt fp ln ops labels
        "bf" -> encBranch tgt luiO fp ln addr ops labels
        "bt" -> encBranch tgt addiO fp ln addr ops labels
        "jalr" -> spec jalr
        "ror" -> spec ror
        "rol" -> spec rol
        "lwr" -> spec lwr
        "swr" -> spec swr
        "lw" ->
          Left $ AsmError fp ln "'lw' is not part of this ISA; use lwr/swr (register-addressed)"
        "sw" ->
          Left $ AsmError fp ln "'sw' is not part of this ISA; use lwr/swr (register-addressed)"
        "li" -> encLi tgt fp ln ops labels
        "mov" -> do
          expectCount fp ln mnem ops 3
          rd <- reg fp ln (ops !! 0)
          ra <- reg fp ln (ops !! 1)
          rz <- reg fp ln (ops !! 2)
          Right [encR3 andO rd ra rz]
        "clr" -> do
          expectCount fp ln mnem ops 1
          rd <- reg fp ln (ops !! 0)
          Right [encR3 andO rd 0 0]
        "neg" -> do
          expectCount fp ln mnem ops 2
          rd <- reg fp ln (ops !! 0)
          rb <- reg fp ln (ops !! 1)
          Right [encR3 subO rd 0 rb]
        "not" -> do
          expectCount fp ln mnem ops 2
          rd <- reg fp ln (ops !! 0)
          rb <- reg fp ln (ops !! 1)
          Right [encR3 subO rd 7 rb]
        "ret" -> do
          expectCount fp ln mnem ops 0
          Right [encR3 specO 0 5 jalr]
        "test" -> do
          expectCount fp ln mnem ops 1
          rb <- reg fp ln (ops !! 0)
          Right [encR3 subO 0 0 rb]
        "set" -> do
          expectCount fp ln mnem ops 0
          Right [encR3 subO 0 0 7]
        "or" -> encOr tgt fp ln ops
        "xor" -> encXor tgt fp ln ops
        ".global" -> Right []
        ".globl" -> Right []
        ".local" -> Right []
        ".section" -> Right []
        _ -> Left $ AsmError fp ln $ "unknown mnemonic '" <> mnem <> "'"

expectCount :: FilePath -> Int -> Text -> [Text] -> Int -> Either AsmError ()
expectCount fp ln mnem ops n =
  when (length ops /= n) $
    Left $
      AsmError fp ln $
        "'" <> mnem <> "' expects " <> T.pack (show n) <> " operand(s), got " <> T.pack (show (length ops))

splitOps :: Text -> [Text]
splitOps t
  | T.null (T.strip t) = []
  | otherwise = map T.strip (T.splitOn "," t)

reg :: FilePath -> Int -> Text -> Either AsmError Int
reg fp ln s =
  let t = T.strip s
   in case T.unpack t of
        ['r', d]
          | d >= '0' && d <= '7' ->
              Right (fromEnum d - fromEnum '0')
        _ -> Left $ AsmError fp ln $ "invalid register '" <> t <> "'"

imm6u :: Target -> FilePath -> Int -> Int -> Either AsmError Int
imm6u tgt fp ln val =
  let im6 = tImm6Mask tgt
   in if val < 0 || val > 63
        then Left $ AsmError fp ln $ "immediate " <> T.pack (show val) <> " out of 6-bit unsigned range (0..63)"
        else Right (val .&. im6)

encWord :: Target -> FilePath -> Int -> [Text] -> M.Map Text Int -> Either AsmError [Int]
encWord tgt fp ln ops labels = do
  let wm = tWordMask tgt
  when (null ops) $ Left $ AsmError fp ln ".word requires a value"
  traverse (\v -> (.&. wm) <$> evalExpr wm v labels fp ln) ops

encSixbit :: FilePath -> Int -> Text -> Either AsmError [Int]
encSixbit fp ln opsStr = do
  s <- parseStringLiteral (T.strip opsStr) fp ln
  traverse
    ( \c -> case encodeSixbit c of
        Nothing -> Left $ AsmError fp ln $ "character " <> T.pack (show c) <> " has no SIXBIT representation"
        Just v -> Right v
    )
    s

encStr :: FilePath -> Int -> Text -> Either AsmError [Int]
encStr fp ln opsStr = do
  s <- parseStringLiteral (T.strip opsStr) fp ln
  let bs = BS.unpack (TE.encodeUtf8 (T.pack s))
  Right (map fromIntegral bs)

encStrz :: FilePath -> Int -> Text -> Either AsmError [Int]
encStrz fp ln opsStr = (++ [0]) <$> encStr fp ln opsStr

encFloat :: FilePath -> Int -> [Text] -> Either AsmError [Int]
encFloat fp ln ops = do
  when (null ops) $ Left $ AsmError fp ln ".float requires a value"
  concat <$> traverse (oneFloat fp ln) ops

oneFloat :: FilePath -> Int -> Text -> Either AsmError [Int]
oneFloat fp ln v =
  let v' = T.strip v
   in case reads (T.unpack v') of
        [(d :: Double, "")] -> Right (fromFloat d)
        _ -> Left $ AsmError fp ln $ "invalid float literal '" <> v' <> "'"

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

encLui :: Target -> FilePath -> Int -> [Text] -> M.Map Text Int -> Either AsmError [Int]
encLui tgt fp ln ops labels = do
  let encRI = tEncodeRI tgt
      luiO = tLuiOp tgt
  expectCount fp ln "lui" ops 2
  rd <- reg fp ln (ops !! 0)
  when (rd == 0) $ Left $ AsmError fp ln "lui cannot target r0 (use bf for branches)"
  when (rd == 7) $ Left $ AsmError fp ln "lui cannot target r7 (use bf for branches)"
  v <- evalExpr (tWordMask tgt) (ops !! 1) labels fp ln >>= imm6u tgt fp ln
  Right [encRI luiO rd v]

encAddi :: Target -> FilePath -> Int -> [Text] -> M.Map Text Int -> Either AsmError [Int]
encAddi tgt fp ln ops labels = do
  let encRI = tEncodeRI tgt
      addiO = tAddiOp tgt
  expectCount fp ln "addi" ops 2
  rd <- reg fp ln (ops !! 0)
  when (rd == 0) $ Left $ AsmError fp ln "addi cannot target r0 (use bt for branches)"
  when (rd == 7) $ Left $ AsmError fp ln "addi cannot target r7 (use bt for branches)"
  v <- evalExpr (tWordMask tgt) (ops !! 1) labels fp ln >>= imm6u tgt fp ln
  Right [encRI addiO rd v]

encSubi :: Target -> FilePath -> Int -> [Text] -> M.Map Text Int -> Either AsmError [Int]
encSubi tgt fp ln ops labels = do
  let encRI = tEncodeRI tgt
      subiO = tSubiOp tgt
  expectCount fp ln "subi" ops 2
  rd <- reg fp ln (ops !! 0)
  when (rd == 0) $ Left $ AsmError fp ln "subi cannot target r0"
  when (rd == 7) $ Left $ AsmError fp ln "subi cannot target r7"
  v <- evalExpr (tWordMask tgt) (ops !! 1) labels fp ln >>= imm6u tgt fp ln
  Right [encRI subiO rd v]

encBranch :: Target -> Int -> FilePath -> Int -> Int -> [Text] -> M.Map Text Int -> Either AsmError [Int]
encBranch tgt op fp ln instrAddr ops labels = do
  let encRI = tEncodeRI tgt
      im6 = tImm6Mask tgt
  expectCount fp ln (if op == tLuiOp tgt then "bf" else "bt") ops 1
  off <- branchOperand tgt (T.strip (head ops)) instrAddr fp ln labels
  let rd = if off < 0 then 7 else 0
  Right [encRI op rd (off .&. im6)]

branchOperand :: Target -> Text -> Int -> FilePath -> Int -> M.Map Text Int -> Either AsmError Int
branchOperand tgt operand instrAddr fp ln labels =
  let blo = tBranchLo tgt
      bhi = tBranchHi tgt
      wm = tWordMask tgt
      checkOff offset =
        if offset < blo || offset > bhi
          then
            Left $
              AsmError fp ln $
                "branch offset "
                  <> (if offset > 0 then "+" else "")
                  <> T.pack (show offset)
                  <> " out of range (-64..63)"
          else Right offset
   in if isSimpleLabel operand
        then case M.lookup operand labels of
          Nothing -> Left $ AsmError fp ln $ "undefined label '" <> operand <> "'"
          Just t -> checkOff (t - instrAddr)
        else checkOff =<< evalExpr wm operand labels fp ln

encLi :: Target -> FilePath -> Int -> [Text] -> M.Map Text Int -> Either AsmError [Int]
encLi tgt fp ln ops labels = do
  let encRI = tEncodeRI tgt
      luiO = tLuiOp tgt
      addiO = tAddiOp tgt
      wm = tWordMask tgt
      im6 = tImm6Mask tgt
  expectCount fp ln "li" ops 2
  rd <- reg fp ln (ops !! 0)
  when (rd == 0) $ Left $ AsmError fp ln "li cannot target r0"
  val0 <- evalExpr wm (ops !! 1) labels fp ln
  if val0 < -2048 || val0 > wm
    then Left $ AsmError fp ln $ "li value " <> T.pack (show val0) <> " out of 12-bit range"
    else
      let val = val0 .&. wm
          lower = val .&. im6
          upper = (val `shiftR` 6) .&. im6
       in Right [encRI luiO rd upper, encRI addiO rd lower]

encOr :: Target -> FilePath -> Int -> [Text] -> Either AsmError [Int]
encOr tgt fp ln ops = do
  let encR3 = tEncodeR3 tgt
      andO = tAndOp tgt
      addO = tAddOp tgt
      subO = tSubOp tgt
  expectCount fp ln "or" ops 3
  rx <- reg fp ln (ops !! 0)
  ry <- reg fp ln (ops !! 1)
  rz <- reg fp ln (ops !! 2)
  when (rx == 4) $ Left $ AsmError fp ln "or: destination cannot be r4 (assembler scratch)"
  Right
    [ encR3 andO 4 ry rz,
      encR3 addO rx ry rz,
      encR3 subO rx rx 4
    ]

encXor :: Target -> FilePath -> Int -> [Text] -> Either AsmError [Int]
encXor tgt fp ln ops = do
  let encR3 = tEncodeR3 tgt
      andO = tAndOp tgt
      addO = tAddOp tgt
      subO = tSubOp tgt
  expectCount fp ln "xor" ops 3
  rx <- reg fp ln (ops !! 0)
  ry <- reg fp ln (ops !! 1)
  rz <- reg fp ln (ops !! 2)
  when (rx == 4) $ Left $ AsmError fp ln "xor: destination cannot be r4 (assembler scratch)"
  Right
    [ encR3 andO 4 ry rz,
      encR3 addO rx ry rz,
      encR3 subO rx rx 4,
      encR3 subO rx rx 4
    ]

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
  let mnem = T.toLower (stMnem st)
      ops = splitOps (stOps st)
      fp = stPath st
      ln = stLine st
      encRI = tEncodeRI tgt
      luiO = tLuiOp tgt
      addiO = tAddiOp tgt
   in case (mnem, ops) of
        (".global", _) -> Right ([], 0)
        (".globl", _) -> Right ([], 0)
        (".local", _) -> Right ([], 0)
        (".section", _) -> Right ([], 0)
        ("bt", [op]) | isSimpleLabel (T.strip op) ->
          Right ([RecBrel BkBt (T.strip op) 0], 1)
        ("bf", [op]) | isSimpleLabel (T.strip op) ->
          Right ([RecBrel BkBf (T.strip op) 0], 1)
        ("li", [rdTok, vTok])
          | isSimpleLabel (T.strip vTok) ->
              case parseReg fp ln rdTok of
                Right rd ->
                  let recs =
                        [ RecWord (encRI luiO rd 0)
                        , RecWord (encRI addiO rd 0)
                        , RecReloc RkLiImm12 (T.strip vTok) 0
                        ]
                   in Right (recs, 2)
                Left _ -> fallback
        (".word", _) ->
          encodeDotWord tgt ops fp ln labels
        _ -> fallback
  where
    fallback = do
      ws <- encodeStmt tgt st labels
      Right (map RecWord ws, length ws)

encodeDotWord
  :: Target
  -> [Text]
  -> FilePath
  -> Int
  -> M.Map Text Int
  -> Either AsmError ([SecRecord], Int)
encodeDotWord tgt ops fp ln labels =
  if any isSimpleLabel (map T.strip ops)
    then do
      recs <- concat <$> mapM oneWord ops
      Right (recs, length ops)
    else do
      ws <- encodeStmtRaw tgt fp ln labels ops
      Right (map RecWord ws, length ops)
  where
    oneWord raw =
      let v = T.strip raw
       in if isSimpleLabel v
            then Right [RecWord 0, RecReloc RkImm12 v 0]
            else do
              ws <- encodeStmtRaw tgt fp ln labels [raw]
              Right (map RecWord ws)

encodeStmtRaw
  :: Target
  -> FilePath
  -> Int
  -> M.Map Text Int
  -> [Text]
  -> Either AsmError [Int]
encodeStmtRaw tgt fp ln labels ops =
  let synthetic = Stmt
        { stPath = fp
        , stLine = ln
        , stLabels = []
        , stMnem = ".word"
        , stOps = T.intercalate ", " ops
        , stAddr = 0
        , stSourceIx = 0
        , stSection = "text"
        }
   in encodeStmt tgt synthetic labels

parseReg :: FilePath -> Int -> Text -> Either AsmError Int
parseReg fp ln s =
  let t = T.strip s
   in case T.unpack t of
        ['r', d]
          | d >= '0' && d <= '7' -> Right (fromEnum d - fromEnum '0')
        _ -> Left $ AsmError fp ln $ "invalid register '" <> t <> "'"

-- ---------------------------------------------------------------------------
-- Driver
-- ---------------------------------------------------------------------------

data AsmResult = AsmResult
  { arWords :: [Int]
  , arFlatLines :: [RawLine]
  , arListing :: [ListingEntry]
  , arLabels :: M.Map Text Int
  }

preFrontend
  :: Target
  -> Either Text FilePath
  -> [FilePath]
  -> M.Map Text Text
  -> IO (Either AsmError ([Stmt], M.Map Text Int, [RawLine]))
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
      raw2 <- expandMacros raw1 macroTable Set.empty
      let flat = raw2
          slines0 = stripLines flat
          (slines1, definesFromFile) = collectDefines slines0
          defines = M.union cliDefines definesFromFile
      slines2 <- filterConditionals (tWordMask tgt) slines1 defines
      let slines3 = substitute slines2 defines
      (stmts0, _) <- assignAddresses tgt slines3
      let labelsPre = labelsFromStmts stmts0
      Right (stmts0, labelsPre, flat)

assemble :: Target -> Either Text FilePath -> [FilePath] -> M.Map Text Text -> IO (Either AsmError AsmResult)
assemble tgt src incDirs cliDefines = do
  e <- preFrontend tgt src incDirs cliDefines
  case e of
    Left err -> return (Left err)
    Right (stmts0, _, flat) -> return $ do
      (stmts1, labels) <- relaxBranches tgt stmts0
      (words1, listing) <- encodeProgram tgt stmts1 labels
      Right $ AsmResult words1 flat listing labels

assembleToObject :: Target -> Either Text FilePath -> [FilePath] -> M.Map Text Text -> IO (Either AsmError ObjectFile)
assembleToObject tgt src incDirs cliDefines = do
  e <- preFrontend tgt src incDirs cliDefines
  case e of
    Left err -> return (Left err)
    Right (stmts0, _, flat) -> return (encodeToObject tgt stmts0 flat)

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
      addEntry (ListingEntry lix addr w) m =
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
binaryBytes tgt ws = concatMap wordBytes ws
  where
    wm = tWordMask tgt
    wordBytes w =
      let x = w .&. wm
       in [fromIntegral (x .&. 0xFF), fromIntegral ((x `shiftR` 8) .&. 0x0F)]

writeBinary :: Target -> FilePath -> [Int] -> IO ()
writeBinary tgt path = BS.writeFile path . BS.pack . binaryBytes tgt

writeReadmemb :: Target -> FilePath -> [Int] -> IO ()
writeReadmemb tgt path ws = writeFile path (unlines [pad (w .&. tWordMask tgt) | w <- ws])
  where
    bits = tReadmembBits tgt
    pad n =
      let s = showIntAtBase 2 intToDigit n ""
          s' = if null s then "0" else s
          padN = max 0 (bits - length s')
       in replicate padN '0' ++ s'
