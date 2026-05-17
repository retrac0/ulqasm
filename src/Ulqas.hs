{-# LANGUAGE OverloadedStrings #-}
module Main where

import Data.List (isPrefixOf)
import Data.Maybe (fromMaybe)
import qualified Data.Map.Strict as M
import qualified Data.Text as T
import qualified Data.Text.IO as TIO
import System.Environment (getArgs)
import System.Exit (ExitCode (..), exitWith)
import System.FilePath ((-<.>))
import System.IO (hPutStrLn, stderr)

import Ulqasm.Assemble
import Ulqasm.Listing (renderTUListing, renderLitpoolFromAsm)
import Ulqasm.Object (writeObjectFile)
import Ulqasm.Target (oisc32Target)

data Opts = Opts
  { optOutput       :: Maybe FilePath
  , optIncDirs      :: [FilePath]
  , optDefines      :: M.Map T.Text T.Text
  , optCompile      :: Bool
  , optInput        :: Maybe FilePath
  , optList         :: Bool
  , optDumpLitpool  :: Bool
  }

defaultOpts :: Opts
defaultOpts = Opts Nothing [] M.empty False Nothing False False

main :: IO ()
main = do
  args <- getArgs
  opts <- either die return (parseArgs args defaultOpts)
  run opts

die :: String -> IO a
die msg = hPutStrLn stderr ("ulqas: " ++ msg) >> exitWith (ExitFailure 1)

parseArgs :: [String] -> Opts -> Either String Opts
parseArgs [] opts = case optInput opts of
  Nothing -> Left "no input file"
  Just _  -> Right opts
parseArgs (a:as) opts = case a of
  "-c"             -> parseArgs as opts{optCompile = True}
  "--list"         -> parseArgs as opts{optList = True}
  "--dump-litpool" -> parseArgs as opts{optDumpLitpool = True}
  "-o" -> case as of
    (o:rest) -> parseArgs rest opts{optOutput = Just o}
    []       -> Left "-o requires an argument"
  _ | "-I" `isPrefixOf` a ->
        let d = drop 2 a
        in if null d
           then case as of
                  (d':rest) -> parseArgs rest opts{optIncDirs = optIncDirs opts ++ [d']}
                  []        -> Left "-I requires an argument"
           else parseArgs as opts{optIncDirs = optIncDirs opts ++ [d]}
    | "-D" `isPrefixOf` a ->
        let def = drop 2 a
            (k, v) = case break (== '=') def of
                       (k', '=':v') -> (T.pack k', T.pack v')
                       (k', _)      -> (T.pack k', "1")
        in if null def
           then Left "-D requires an argument"
           else parseArgs as opts{optDefines = M.insert k v (optDefines opts)}
    | otherwise ->
        case optInput opts of
          Just _  -> Left ("unexpected argument: " ++ a)
          Nothing -> parseArgs as opts{optInput = Just a}

run :: Opts -> IO ()
run opts = do
  let src = fromMaybe (error "impossible") (optInput opts)
  -- We always assemble the flat form so AsmResult is available for --list /
  -- --dump-litpool; if -c is set we also produce the object file.
  ar <- assembleFile oisc32Target src (optIncDirs opts) (optDefines opts)
  case ar of
    Left err -> die (T.unpack (formatAsmError err))
    Right result -> do
      -- Print listing/litpool to stdout (regardless of -c).
      let writeListing = optList opts
          writeLitpool = optDumpLitpool opts
      if optCompile opts
        then do
          objRes <- assembleFileToObject oisc32Target src (optIncDirs opts) (optDefines opts)
          case objRes of
            Left err -> die (T.unpack (formatAsmError err))
            Right obj -> do
              let out = fromMaybe (src -<.> "o") (optOutput opts)
              writeObjectFile out obj
        else do
          let out = fromMaybe (src -<.> "bin") (optOutput opts)
          writeBinary oisc32Target out (arWords result)
      when writeListing  $ TIO.putStr (renderTUListing result)
      when writeLitpool  $ do
        TIO.putStr (renderLitpoolFromAsm result)

when :: Monad m => Bool -> m () -> m ()
when True  m = m
when False _ = return ()
