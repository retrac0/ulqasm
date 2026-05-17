{-# LANGUAGE OverloadedStrings #-}
module Main where

import Data.List (isPrefixOf, stripPrefix)
import Numeric (readDec, readHex, readOct)
import qualified Data.Text as T
import qualified Data.Text.IO as TIO
import System.Environment (getArgs)
import System.Exit (ExitCode (..), exitWith)
import System.IO (hPutStrLn, stderr)

import Ulqasm.Assemble (writeBinary)
import Ulqasm.Link
import Ulqasm.Listing (renderLinkMap, renderLitpoolFromLink)
import Ulqasm.Target (oisc32Target)

data Opts = Opts
  { optOutput       :: FilePath
  , optSectionBases :: [(T.Text, Int)]  -- section name → base address
  , optInputs       :: [FilePath]
  , optList         :: Bool
  , optDumpLitpool  :: Bool
  }

defaultOpts :: Opts
defaultOpts = Opts "a.out" [("text", 0)] [] False False

main :: IO ()
main = do
  args <- getArgs
  opts <- either die return (parseArgs args defaultOpts)
  if null (optInputs opts)
    then die "no input files"
    else run opts

die :: String -> IO a
die msg = hPutStrLn stderr ("ulqld: " ++ msg) >> exitWith (ExitFailure 1)

parseArgs :: [String] -> Opts -> Either String Opts
parseArgs [] opts = Right opts
parseArgs (a:as) opts = case a of
  "-o" -> case as of
    (o:rest) -> parseArgs rest opts{optOutput = o}
    []       -> Left "-o requires an argument"
  "--list"         -> parseArgs as opts{optList = True}
  "--map"          -> parseArgs as opts{optList = True}  -- alias
  "--dump-litpool" -> parseArgs as opts{optDumpLitpool = True}
  _ | Just val <- stripPrefix "--text=" a ->
        case parseAddr val of
          Just n  -> parseArgs as opts{optSectionBases = setBase "text" n (optSectionBases opts)}
          Nothing -> Left ("invalid address: " ++ val)
    | "--" `isPrefixOf` a ->
        let rest             = drop 2 a
            (secName, eqVal) = break (== '=') rest
        in if null eqVal || null secName
           then Left ("unknown flag: " ++ a)
           else case parseAddr (tail eqVal) of
                  Just n  -> parseArgs as opts{optSectionBases = setBase (T.pack secName) n (optSectionBases opts)}
                  Nothing -> Left ("invalid address for --" ++ secName ++ "=: " ++ tail eqVal)
    | otherwise ->
        parseArgs as opts{optInputs = optInputs opts ++ [a]}

-- Replace or add a section base entry (last --NAME= wins).
setBase :: T.Text -> Int -> [(T.Text, Int)] -> [(T.Text, Int)]
setBase nm n bases = filter ((/= nm) . fst) bases ++ [(nm, n)]

-- Parse an address: 0xHEX, 0XHEX, 0oOCT, 0OOCT, or decimal.
-- Bare leading zero is NOT octal (unlike C) — use 0o prefix for octal.
parseAddr :: String -> Maybe Int
parseAddr s = case s of
  '0':'x':h -> rd readHex h
  '0':'X':h -> rd readHex h
  '0':'o':h -> rd readOct h
  '0':'O':h -> rd readOct h
  _         -> rd readDec s
  where rd f t = case f t of { [(n, "")] -> Just n; _ -> Nothing }

run :: Opts -> IO ()
run opts = do
  let lopts = defaultLinkOptions{loSectionBases = optSectionBases opts}
  result <- linkFiles oisc32Target lopts (optInputs opts)
  case result of
    Left err -> die (T.unpack (formatLinkError err))
    Right lr -> do
      writeBinary oisc32Target (optOutput opts) (lrWords lr)
      when (optList opts)        $ TIO.putStr (renderLinkMap lr)
      when (optDumpLitpool opts) $ TIO.putStr (renderLitpoolFromLink lr)

when :: Monad m => Bool -> m () -> m ()
when True  m = m
when False _ = return ()
