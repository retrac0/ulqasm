{-# LANGUAGE OverloadedStrings #-}
module Main where

import Data.List (isPrefixOf)
import Data.Maybe (fromMaybe)
import qualified Data.Map.Strict as M
import qualified Data.Text as T
import System.Environment (getArgs)
import System.Exit (ExitCode (..), exitWith)
import System.FilePath ((-<.>))
import System.IO (hPutStrLn, stderr)

import Ulqasm.Assemble
import Ulqasm.Object (writeObjectFile)
import Ulqasm.Target (rrisc12Target)

data Opts = Opts
  { optOutput   :: Maybe FilePath
  , optIncDirs  :: [FilePath]
  , optDefines  :: M.Map T.Text T.Text
  , optCompile  :: Bool
  , optReadmemb :: Bool
  , optInput    :: Maybe FilePath
  }

defaultOpts :: Opts
defaultOpts = Opts Nothing [] M.empty False False Nothing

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
  "-c"         -> parseArgs as opts{optCompile = True}
  "--readmemb" -> parseArgs as opts{optReadmemb = True}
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
  if optCompile opts
    then do
      let out = fromMaybe (src -<.> "o") (optOutput opts)
      result <- assembleFileToObject rrisc12Target src (optIncDirs opts) (optDefines opts)
      case result of
        Left err  -> die (T.unpack (formatAsmError err))
        Right obj -> writeObjectFile rrisc12Target out obj
    else do
      let out = fromMaybe (src -<.> "bin") (optOutput opts)
      result <- assembleFile rrisc12Target src (optIncDirs opts) (optDefines opts)
      case result of
        Left err -> die (T.unpack (formatAsmError err))
        Right ar ->
          if optReadmemb opts
            then writeReadmemb rrisc12Target out (arWords ar)
            else writeBinary   rrisc12Target out (arWords ar)
