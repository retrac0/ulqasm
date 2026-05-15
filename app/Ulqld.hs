{-# LANGUAGE OverloadedStrings #-}
module Main where

import Data.List (stripPrefix)
import Numeric (readDec, readHex, readOct)
import qualified Data.Text as T
import System.Environment (getArgs)
import System.Exit (ExitCode (..), exitWith)
import System.IO (hPutStrLn, stderr)

import Ulqasm.Assemble (writeBinary, writeReadmemb)
import Ulqasm.Link
import Ulqasm.Target (rrisc12Target)

data Opts = Opts
  { optOutput   :: FilePath
  , optTextBase :: Int
  , optReadmemb :: Bool
  , optInputs   :: [FilePath]
  }

defaultOpts :: Opts
defaultOpts = Opts "a.out" 0 False []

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
  "--readmemb" -> parseArgs as opts{optReadmemb = True}
  "-o" -> case as of
    (o:rest) -> parseArgs rest opts{optOutput = o}
    []       -> Left "-o requires an argument"
  _ | Just val <- stripPrefix "--text=" a ->
        case parseAddr val of
          Just n  -> parseArgs as opts{optTextBase = n}
          Nothing -> Left ("invalid address: " ++ val)
    | otherwise ->
        parseArgs as opts{optInputs = optInputs opts ++ [a]}

parseAddr :: String -> Maybe Int
parseAddr s = case s of
  '0':'x':h -> rd readHex h
  '0':'o':h -> rd readOct h
  '0':h | not (null h) -> rd readOct h
  _ -> rd readDec s
  where rd f t = case f t of { [(n, "")] -> Just n; _ -> Nothing }

run :: Opts -> IO ()
run opts = do
  let lopts = defaultLinkOptions{loSectionBases = [("text", optTextBase opts)]}
  result <- linkFiles rrisc12Target lopts (optInputs opts)
  case result of
    Left err -> die (T.unpack (formatLinkError err))
    Right lr ->
      if optReadmemb opts
        then writeReadmemb rrisc12Target (optOutput opts) (lrWords lr)
        else writeBinary   rrisc12Target (optOutput opts) (lrWords lr)
