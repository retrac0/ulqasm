{-# LANGUAGE OverloadedStrings #-}
module Ulqasm.Assemble.Preprocess (
  stripComment,
  parseStringLiteral,
  tokenizeLine,
  expandIncludes,
  collectMacroDefs,
  expandMacros,
  stripLines,
  resolveDefines,
  substitute,
  resolvePath,
) where

import Control.Exception (IOException, try)
import System.IO.Error (isDoesNotExistError)
import Control.Monad (foldM)
import Data.Char (isAlphaNum, isDigit, isSpace)
import Data.Set (Set)
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.IO as TIO
import qualified Data.Map.Strict as M
import System.Directory (doesPathExist, getCurrentDirectory)
import System.FilePath (isAbsolute, normalise, takeDirectory, (</>))

import Ulqasm.Assemble.Expr (evalExpr)
import Ulqasm.Assemble.Tokenize (splitTopComma)
import Ulqasm.Assemble.Types

-- | Lexical state while scanning for a comment: outside any literal, inside a
--   @\"...\"@ string, or inside a @'...'@ character literal.
data ScanMode = SNormal | SStr | SChar

-- | Drop a trailing @;@ comment, but only when the @;@ is outside a string or
--   character literal. Backslash escapes inside either literal are skipped, so
--   a literal may legitimately contain @;@, @'@, @"@, or @\\@.
stripComment :: Text -> Text
stripComment t =
  case go SNormal 0 of
    Nothing -> t
    Just i  -> T.take i t
  where
    n = T.length t
    go mode i
      | i >= n = Nothing
      | otherwise =
          let c = T.index t i
          in case mode of
               SNormal -> case c of
                 ';'  -> Just i
                 '"'  -> go SStr (i + 1)
                 '\'' -> go SChar (i + 1)
                 _    -> go SNormal (i + 1)
               SStr -> case c of
                 '\\' -> go SStr (i + 2)   -- skip the escaped character
                 '"'  -> go SNormal (i + 1)
                 _    -> go SStr (i + 1)
               SChar -> case c of
                 '\\' -> go SChar (i + 2)  -- skip the escaped character
                 '\'' -> go SNormal (i + 1)
                 _    -> go SChar (i + 1)

resolvePath :: FilePath -> IO FilePath
resolvePath p =
  if isAbsolute p
    then return (normalise p)
    else do
      cwd <- getCurrentDirectory
      return (normalise (cwd </> p))

parseStringLiteral :: Text -> FilePath -> Int -> Either AsmError String
parseStringLiteral s fp ln =
  let t = T.strip s
   in if T.length t < 2 || T.index t 0 /= '"' || T.index t (T.length t - 1) /= '"'
        then Left $ AsmError fp ln "expected a quoted string literal"
        else go (T.unpack (T.take (T.length t - 2) (T.tail t)))
  where
    go "" = Right ""
    go ('\\' : c : cs)
      | c == 'n' = ('\n' :) <$> go cs
      | c == '\\' = ('\\' :) <$> go cs
      | otherwise = Left $ AsmError fp ln $ "unknown escape '\\" <> T.singleton c <> "'"
    go (c : cs) = (c :) <$> go cs

tokenizeLine :: FilePath -> Int -> Text -> Int -> Maybe Stmt
tokenizeLine fp ln raw si =
  let line = T.strip raw
   in if T.null line
        then Nothing
        else peel [] line
  where
    peel labels l =
      case T.uncons l of
        Nothing -> finish labels ""
        Just (c, _)
          | isLabelStart c ->
              let (name, afterName) = T.span isLabelCont l
               in case T.uncons afterName of
                    Just (':', rest) -> peel (labels ++ [name]) (T.strip rest)
                    _ -> finish labels l
          | otherwise -> finish labels l
    finish labels l =
      if T.null l
        then Just $ Stmt fp ln labels "" "" 0 si "text"
        else
          let (mnem, rest) = T.break isSpace l
              ops = T.strip (T.dropWhile isSpace rest)
           in Just $ Stmt fp ln labels mnem ops 0 si "text"

isLabelStart :: Char -> Bool
isLabelStart c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'

isLabelCont :: Char -> Bool
isLabelCont c = isAlphaNum c || c == '_'

isMacroNameChar :: Char -> Bool
isMacroNameChar c = isAlphaNum c || c == '_'

expandIncludes ::
  Text ->
  Maybe FilePath ->
  Set FilePath ->
  [FilePath] ->
  IO (Either AsmError [RawLine])
expandIncludes source mSrcPath seen incDirs =
  go mSrcPath seen source
  where
    go mPath seen0 src = do
      absPath <- case mPath of
        Nothing -> return Nothing
        Just p -> Just <$> resolvePath p
      let srcDir = maybe "" takeDirectory absPath
          seen1 = maybe seen0 (\p -> Set.insert p seen0) absPath
      -- Accumulate lines reversed (cheap prepend) and flip to source order
      -- once this file is fully processed.
      res <-
        foldM
          (processLine absPath srcDir seen1)
          (Right [])
          (zip [1 ..] (T.lines src))
      return (reverse <$> res)

    processLine absPath srcDir seen1 acc (lineno, raw) = case acc of
      Left e -> return (Left e)
      Right accLines -> do
        let line = T.strip (stripComment raw)
        case parseInclude line of
          Nothing -> return $ Right (RawLine (maybe "" id absPath) lineno raw : accLines)
          Just incRel -> do
            let rl = RawLine (maybe "" id absPath) lineno raw
            pathToOpen <- pickIncludePath srcDir (T.unpack incRel) incDirs
            incResolved <- resolvePath pathToOpen
            if Set.member incResolved seen1
              then
                return $
                  Left $
                    AsmError (maybe "" id absPath) lineno $
                      "circular %include of '" <> incRel <> "'"
              else do
                eInner <- try (TIO.readFile pathToOpen)
                case eInner of
                  Left (e :: IOException) ->
                    let pyMsg =
                          if isDoesNotExistError e
                            then
                              "[Errno 2] No such file or directory: '"
                                <> T.pack pathToOpen
                                <> "'"
                            else T.pack (show e)
                     in return $
                          Left $
                            AsmError (maybe "" id absPath) lineno $
                              "cannot open included file '" <> incRel <> "': " <> pyMsg
                  Right inner -> do
                    sub <- go (Just pathToOpen) (Set.insert incResolved seen1) inner
                    case sub of
                      Left err -> return (Left err)
                      -- subLines is in source order; accLines is reversed, so
                      -- prepend the include block reversed.
                      Right subLines -> return $ Right (reverse subLines ++ (rl : accLines))

pickIncludePath :: FilePath -> FilePath -> [FilePath] -> IO FilePath
pickIncludePath srcDir rel incDirs =
  if isAbsolute rel
    then normalise <$> resolvePath rel
    else do
      let candidate = normalise (srcDir </> rel)
      ok <- doesPathExist candidate
      if ok
        then return candidate
        else tryDirs candidate incDirs
  where
    tryDirs fallback [] = return fallback
    tryDirs _fallback (d : ds) = do
      let alt = normalise (d </> rel)
      ok <- doesPathExist alt
      if ok then return alt else tryDirs _fallback ds

parseInclude :: Text -> Maybe Text
parseInclude line =
  let l = T.strip line
   in if not ("%include" `T.isPrefixOf` l)
        then Nothing
        else
          let rest = T.strip (T.drop (T.length "%include") l)
           in case T.uncons rest of
                Just ('"', _) ->
                  let inner = T.tail rest
                      (path, after) = T.break (== '"') inner
                   in if T.null after || T.strip (T.tail after) /= ""
                        then Nothing
                        else Just path
                _ -> Nothing

collectMacroDefs :: [RawLine] -> Either AsmError ([RawLine], M.Map Text MacroDef)
collectMacroDefs = go [] M.empty
  where
    -- 'acc' is accumulated in reverse and flipped once at the end, so the
    -- whole-stream walk avoids quadratic snoc.
    go acc mt [] = Right (reverse acc, mt)
    go acc mt (rl : rls) =
      let line = T.strip (stripComment (rlText rl))
       in if "%macro" `T.isPrefixOf` line
            then parseMacro acc mt rl rls line
            else
              if line == "%endm"
                then Left $ AsmError (rlPath rl) (rlLineNo rl) "unexpected %endm without matching %macro"
                else go (rl : acc) mt rls

    parseMacro acc mt defRl rls line =
      let after' = T.strip (T.drop (T.length "%macro") line)
       in case T.uncons after' of
            Nothing -> Left $ AsmError (rlPath defRl) (rlLineNo defRl) "malformed %macro directive"
            Just (c, _)
              | not (isMacroNameChar c) ->
                  Left $ AsmError (rlPath defRl) (rlLineNo defRl) "malformed %macro directive"
              | otherwise ->
                  let (name, rest0) = T.span isMacroNameChar after'
                      paramsStr = T.strip rest0
                   in if M.member name mt
                        then Left $ AsmError (rlPath defRl) (rlLineNo defRl) $ "redefinition of macro '" <> name <> "'"
                        else
                          case parseMacroParams (rlPath defRl) (rlLineNo defRl) name paramsStr of
                            Left e -> Left e
                            Right params -> scanBody acc mt defRl rls name params

    parseMacroParams fp ln name ps
      | not (T.null ps) && T.all isDigit ps =
          Right [T.pack ('%' : show i) | i <- [1 .. read (T.unpack ps) :: Int]]
      | T.null ps = Right []
      | otherwise =
          let parts = map T.strip (T.splitOn "," ps)
           in traverse
                ( \p ->
                    if T.null p || not (isLabelStart (T.index p 0)) || not (T.all isMacroNameChar p)
                      then Left $ AsmError fp ln $ "invalid parameter name '" <> p <> "' in %macro " <> name
                      else Right p
                )
                parts

    scanBody acc mt defRl rls name params =
      let defPath = rlPath defRl
          defLn = rlLineNo defRl
          walk _ _ [] =
            Left $ AsmError defPath defLn $ "unterminated %macro '" <> name <> "': missing %endm"
          walk bodyAcc outAcc (brl : brls') =
            let bline = T.strip (stripComment (rlText brl))
             in if "%macro" `T.isPrefixOf` bline
                  then Left $ AsmError (rlPath brl) (rlLineNo brl) "nested %macro definition is not allowed"
                  else
                    if bline == "%endm"
                      then
                        let mdef = MacroDef params bodyAcc defPath defLn
                         in go (reverse (outAcc ++ [brl]) ++ acc) (M.insert name mdef mt) brls'
                      else walk (bodyAcc ++ [brl]) (outAcc ++ [brl]) brls'
       in walk [] [defRl] rls

-- | Expand macro calls and resolve %gensym directives in macro bodies.
--
-- Threads a monotonic counter through expansion so each %gensym allocation
-- gets a globally unique label name across the whole compilation unit.
expandMacros :: Int -> [RawLine] -> M.Map Text MacroDef -> Set Text -> Either AsmError ([RawLine], Int)
expandMacros !c0 rlines macroTable expanding = go c0 rlines
  where
    go !cnt [] = Right ([], cnt)
    go !cnt (rl : rls) =
      let line = T.strip (stripComment (rlText rl))
       in if T.null line
            then do
              (rest, cnt') <- go cnt rls
              Right (rl : rest, cnt')
            else case tokenizeLine (rlPath rl) (rlLineNo rl) line 0 of
                  Nothing -> do
                    (rest, cnt') <- go cnt rls
                    Right (rl : rest, cnt')
                  Just stmt ->
                    case M.lookup (stMnem stmt) macroTable of
                      Nothing -> do
                        (rest, cnt') <- go cnt rls
                        Right (rl : rest, cnt')
                      Just mdef ->
                        if stMnem stmt `Set.member` expanding
                          then Left $ AsmError (rlPath rl) (rlLineNo rl) $ "recursive macro expansion of '" <> stMnem stmt <> "'"
                          else
                            let args = splitArgs (stOps stmt)
                             in if length args /= length (mdParams mdef)
                                  then
                                    Left $
                                      AsmError (rlPath rl) (rlLineNo rl) $
                                        "macro '" <> stMnem stmt <> "' expects "
                                          <> T.pack (show (length (mdParams mdef)))
                                          <> " argument(s), got "
                                          <> T.pack (show (length args))
                                  else
                                    let labelPrefix =
                                          if null (stLabels stmt)
                                            then ""
                                            else T.unwords (map (`T.snoc` ':') (stLabels stmt)) <> " "
                                        paramSubst = zip (mdParams mdef) args
                                        comment = RawLine (rlPath rl) (rlLineNo rl) ("; %expand " <> line)
                                     in do
                                          (expandedBody, cnt1) <- expandMacroBody mdef labelPrefix paramSubst cnt
                                          (mid, cnt2) <- expandMacros cnt1 expandedBody macroTable (Set.insert (stMnem stmt) expanding)
                                          (rest, cnt3) <- go cnt2 rls
                                          Right (comment : mid ++ rest, cnt3)

splitArgs :: Text -> [Text]
splitArgs = splitTopComma

-- | Expand a macro body: first pass collects %gensym declarations and
-- allocates unique names; second pass substitutes parameters and gensyms,
-- dropping the %gensym directive lines from the output.
expandMacroBody :: MacroDef -> Text -> [(Text, Text)] -> Int -> Either AsmError ([RawLine], Int)
expandMacroBody mdef labelPrefix paramSubst c0 = do
  (gensymSubst, cnt1) <- collectGensyms c0 (mdBody mdef)
  let subst = paramSubst ++ gensymSubst
  Right (emit subst (mdBody mdef), cnt1)
  where
    collectGensyms !c [] = Right ([], c)
    collectGensyms !c (brl : brls) =
      let bline = T.strip (stripComment (rlText brl))
       in case parseGensymNames (rlPath brl) (rlLineNo brl) bline of
            Right Nothing -> collectGensyms c brls
            Right (Just names) ->
              let (subs, c') =
                    foldl
                      (\(ss, ci) name ->
                         (ss ++ [(name, "__g_" <> name <> "_" <> T.pack (show ci))], ci + 1))
                      ([], c)
                      names
               in do
                 (rest, c'') <- collectGensyms c' brls
                 Right (subs ++ rest, c'')
            Left err -> Left err

    emit subst body = goEmit True body
      where
        goEmit _ [] = []
        goEmit firstNonEmpty (brl : brls) =
          let bline = T.strip (stripComment (rlText brl))
           in if T.null bline
                then brl : goEmit firstNonEmpty brls
                else case parseGensymNames (rlPath brl) (rlLineNo brl) bline of
                  Right (Just _) -> goEmit firstNonEmpty brls
                  _ ->
                    let expanded = applySubst subst bline
                        expanded' =
                          if firstNonEmpty && labelPrefix /= ""
                            then labelPrefix <> " " <> expanded
                            else expanded
                        nl = RawLine (mdPath mdef) (rlLineNo brl) expanded'
                     in nl : goEmit False brls

-- | Parse a `%gensym NAME[, NAME...]` line.
-- Returns Right (Just names) for a valid gensym, Right Nothing for any other
-- line, or Left on a malformed gensym directive.
parseGensymNames :: FilePath -> Int -> Text -> Either AsmError (Maybe [Text])
parseGensymNames fp ln line
  | "%gensym" `T.isPrefixOf` line
  , let after = T.drop (T.length "%gensym") line
  , T.null after || isSpace (T.head after) =
      let rest = T.strip after
       in if T.null rest
            then Left $ AsmError fp ln "%gensym requires at least one name"
            else
              let parts = map T.strip (T.splitOn "," rest)
                  bad = filter (not . validName) parts
               in if null bad
                    then Right (Just parts)
                    else Left $ AsmError fp ln $
                           "invalid %gensym name '" <> head bad <> "'"
  | otherwise = Right Nothing
  where
    validName p = not (T.null p)
               && isLabelStart (T.index p 0)
               && T.all isMacroNameChar p

applySubst :: [(Text, Text)] -> Text -> Text
applySubst pairs t = foldl (\acc (param, arg) -> subst1 param arg acc) t pairs
  where
    subst1 param arg txt
      | T.null param = txt
      | T.head param == '%' && T.all isDigit (T.tail param) = replacePosParam param arg txt
      | otherwise = replaceWholeWord param arg txt

replacePosParam :: Text -> Text -> Text -> Text
replacePosParam needle repl hay
  | T.null needle = hay
  | otherwise = go hay
  where
    nlen = T.length needle
    go s
      | T.null s = ""
      | needle `T.isPrefixOf` s =
          let after = T.drop nlen s
           in if not (T.null after) && isDigit (T.index after 0)
                then T.take 1 s <> go (T.tail s)
                else repl <> go after
      | otherwise = T.take 1 s <> go (T.tail s)

replaceWholeWord :: Text -> Text -> Text -> Text
replaceWholeWord needle repl hay
  | T.null needle = hay
  | otherwise = T.concat (go 0)
  where
    n = T.length needle
    hl = T.length hay
    isW c = isAlphaNum c || c == '_'
    wordMatch i =
      i + n <= hl
        && T.take n (T.drop i hay) == needle
        && (i == 0 || not (isW (T.index hay (i - 1))))
        && (i + n == hl || not (isW (T.index hay (i + n))))
    go i
      | i >= hl = []
      | wordMatch i = repl : go (i + n)
      | otherwise = T.singleton (T.index hay i) : go (i + 1)

stripLines :: [RawLine] -> [SourceLine]
stripLines rawLines = go False (zip [0 ..] rawLines)
  where
    go _ [] = []
    go inMacro ((ix, rl) : rls) =
      let line = T.strip (stripComment (rlText rl))
       in if "%macro" `T.isPrefixOf` line
            then go True rls
            else
              if line == "%endm"
                then go False rls
                else
                  if inMacro
                    then go True rls
                    else
                      if "%include" `T.isPrefixOf` line
                        then go False rls
                        else
                          if T.null line
                            then go False rls
                            else SourceLine (rlPath rl) (rlLineNo rl) line ix : go False rls

-- | Evaluate conditionals and collect defines in a single source-order pass.
--
-- Processing both together (rather than collecting every %define up front and
-- only then evaluating conditionals) is what makes an %ifdef/%ifndef observe
-- exactly the definitions that precede it. In particular a %define/%set/%undef
-- only takes effect inside an active branch, so the idiomatic default guard
--
--     %ifndef X
--     %define X <default>
--     %endif
--
-- leaves an earlier user definition of X intact — even when the guard is pulled
-- in later via %include. (Previously the guarded default was always collected
-- and, appearing later in the flattened stream, clobbered the user's value.)
--
-- CLI defines seed the table and are immutable: a file %define/%set/%undef of a
-- CLI-provided name is ignored, preserving the old left-biased CLI precedence.
--
-- Returns the surviving (active, non-directive) lines and the final define
-- table used for textual substitution.
resolveDefines
  :: Int
  -> M.Map Text Text
  -> [SourceLine]
  -> Either AsmError ([SourceLine], M.Map Text Text)
resolveDefines wordMask cliDefines = go [] [] cliDefines
  where
    cliKeys = M.keysSet cliDefines

    go out stack dm [] =
      case stack of
        [] -> Right (reverse out, dm)
        (openFn, openLn, _) : _ ->
          Left $ AsmError openFn openLn
            "unterminated %ifdef/%ifndef/%ifeq/%ifneq: missing %endif"
    go out stack dm (sl : sls) =
      let line   = slText sl
          active = all (\(_, _, a) -> a) stack
       in if "%ifndef" `T.isPrefixOf` line
            then case parseIfndef line of
              Nothing -> Left $ AsmError (slPath sl) (slLineNo sl) "malformed %ifndef directive"
              Just name ->
                go out ((slPath sl, slLineNo sl, active && not (name `M.member` dm)) : stack) dm sls
            else if "%ifdef" `T.isPrefixOf` line
            then case parseIfdef line of
              Nothing -> Left $ AsmError (slPath sl) (slLineNo sl) "malformed %ifdef directive"
              Just name ->
                go out ((slPath sl, slLineNo sl, active && (name `M.member` dm)) : stack) dm sls
            else case parseIfCmp line of
              Just (directive, operands) ->
                let operands' = foldl (\acc (k, v) -> replaceWholeWord k v acc) operands (M.toList dm)
                    tokens = T.words operands'
                 in if length tokens /= 2
                      then Left $ AsmError (slPath sl) (slLineNo sl) $
                             directive <> " requires exactly 2 operands, got " <> T.pack (show (length tokens))
                      else if not active
                        then go out ((slPath sl, slLineNo sl, False) : stack) dm sls
                        else case ( evalExpr wordMask (tokens !! 0) M.empty (slPath sl) (slLineNo sl)
                                  , evalExpr wordMask (tokens !! 1) M.empty (slPath sl) (slLineNo sl) ) of
                          (Right a, Right b) ->
                            let ok = if directive == "%ifeq" then a == b else a /= b
                             in go out ((slPath sl, slLineNo sl, ok) : stack) dm sls
                          (Left (AsmError _ _ msg), _) ->
                            Left $ AsmError (slPath sl) (slLineNo sl) $
                              msg <> " (note: assembly labels are not available in " <> directive <> ")"
                          (_, Left (AsmError _ _ msg)) ->
                            Left $ AsmError (slPath sl) (slLineNo sl) $
                              msg <> " (note: assembly labels are not available in " <> directive <> ")"
              Nothing ->
                if T.strip line == "%endif"
                  then case stack of
                    [] -> Left $ AsmError (slPath sl) (slLineNo sl) "%endif without matching %ifdef/%ifndef/%ifeq/%ifneq"
                    _ : st -> go out st dm sls
                  else case parseDefineDirective (slPath sl) (slLineNo sl) line of
                    Left err -> Left err
                    Right (Just (DefSet name val)) ->
                      let dm' = if active && not (name `Set.member` cliKeys)
                                  then M.insert name val dm else dm
                       in go out stack dm' sls
                    Right (Just (DefUndef name)) ->
                      let dm' = if active && not (name `Set.member` cliKeys)
                                  then M.delete name dm else dm
                       in go out stack dm' sls
                    Right Nothing ->
                      if active then go (sl : out) stack dm sls
                                else go out stack dm sls

data DefineDirective
  = DefSet !Text !Text
  | DefUndef !Text

-- | Parse `%define`, `%set`, or `%undef`.
-- Returns Right Nothing for any other line, Left for a malformed directive.
parseDefineDirective :: FilePath -> Int -> Text -> Either AsmError (Maybe DefineDirective)
parseDefineDirective fp ln t
  | "%define" `T.isPrefixOf` t = parseSet "%define" (T.drop (T.length "%define") t)
  | "%set"    `T.isPrefixOf` t = parseSet "%set"    (T.drop (T.length "%set") t)
  | "%undef"  `T.isPrefixOf` t = parseUndef         (T.drop (T.length "%undef") t)
  | otherwise = Right Nothing
  where
    parseSet directive after
      | not (T.null after) && not (isSpace (T.head after)) = Right Nothing
      | otherwise =
          let rest = T.stripStart after
              (name, afterName) = T.span isMacroNameChar rest
              val  = T.strip (T.dropWhile isSpace afterName)
              val' = if T.null val then "1" else val
           in if T.null name
                then Left $ AsmError fp ln $ "malformed " <> directive <> " directive"
                else Right (Just (DefSet name val'))
    parseUndef after
      | not (T.null after) && not (isSpace (T.head after)) = Right Nothing
      | otherwise =
          let rest = T.strip after
              (name, trail) = T.span isMacroNameChar rest
           in if T.null name || not (T.all isSpace trail)
                then Left $ AsmError fp ln "malformed %undef directive"
                else Right (Just (DefUndef name))

parseIfCmp :: Text -> Maybe (Text, Text)
parseIfCmp line
  | "%ifeq" `T.isPrefixOf` line =
      Just ("%ifeq", T.strip (T.drop (T.length "%ifeq") line))
  | "%ifneq" `T.isPrefixOf` line =
      Just ("%ifneq", T.strip (T.drop (T.length "%ifneq") line))
  | otherwise = Nothing

parseIfdef :: Text -> Maybe Text
parseIfdef line =
  let rest0 = T.strip (T.drop (T.length "%ifdef") line)
      (name, trail) = T.span isMacroNameChar rest0
   in if T.null name
        then Nothing
        else if T.all isSpace trail then Just name else Nothing

parseIfndef :: Text -> Maybe Text
parseIfndef line =
  let rest0 = T.strip (T.drop (T.length "%ifndef") line)
      (name, trail) = T.span isMacroNameChar rest0
   in if T.null name
        then Nothing
        else if T.all isSpace trail then Just name else Nothing

substitute :: [SourceLine] -> M.Map Text Text -> [SourceLine]
substitute sls dm = map go sls
  where
    go sl =
      let t = foldl (\acc (k, v) -> replaceWholeWord k v acc) (slText sl) (M.toList dm)
       in sl {slText = t}
