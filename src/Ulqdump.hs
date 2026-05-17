{-# LANGUAGE OverloadedStrings #-}
-- | ulqdump - objdump-style introspection of OISC-32 .o files.
--
--   Default (no flags) prints everything. Individual sections can be
--   selected with --sections, --syms, --disasm, --contents, --dump-litpool.
--   Use --section=NAME to restrict per-section output to one section.
--   Use --code-section=NAME (repeatable) to add a section name that should
--   be disassembled as code (default: just 'text').
module Main where

import Data.List (isPrefixOf)
import qualified Data.Set as Set
import qualified Data.Text as T
import qualified Data.Text.IO as TIO
import System.Environment (getArgs)
import System.Exit (ExitCode (..), exitWith)
import System.IO (hPutStrLn, stderr)

import Ulqasm.Listing
  ( renderObjContents
  , renderObjDisasm
  , renderObjHeader
  , renderObjSections
  , renderObjSymbols
  )
import Ulqasm.Object
  ( ObjectFile (..)
  , Section (..)
  , formatObjParseError
  , readObjectFile
  )

data View
  = Sections
  | Syms
  | Disasm
  | Contents
  | DumpLitpool
  deriving (Eq, Ord, Show)

data Opts = Opts
  { optInputs       :: [FilePath]
  , optViews        :: Set.Set View
  , optAll          :: Bool
  , optSection      :: Maybe T.Text   -- restrict per-section output
  , optCodeSections :: Set.Set T.Text
  }

defaultOpts :: Opts
defaultOpts = Opts
  { optInputs = []
  , optViews = Set.empty
  , optAll = False
  , optSection = Nothing
  , optCodeSections = Set.singleton "text"
  }

main :: IO ()
main = do
  args <- getArgs
  opts <- either die return (parseArgs args defaultOpts)
  when (null (optInputs opts)) (die "no input files (expecting .o paths)")
  let opts'
        -- if no view selected and not explicitly --all, default to --all
        | Set.null (optViews opts) && not (optAll opts) =
            opts { optAll = True }
        | otherwise = opts
  mapM_ (run opts') (optInputs opts')

die :: String -> IO a
die msg = hPutStrLn stderr ("ulqdump: " ++ msg) >> exitWith (ExitFailure 1)

when :: Monad m => Bool -> m () -> m ()
when True  m = m
when False _ = return ()

parseArgs :: [String] -> Opts -> Either String Opts
parseArgs [] opts = Right opts
parseArgs (a:as) opts = case a of
  "--sections"     -> parseArgs as opts{ optViews = Set.insert Sections (optViews opts) }
  "--syms"         -> parseArgs as opts{ optViews = Set.insert Syms (optViews opts) }
  "--disasm"       -> parseArgs as opts{ optViews = Set.insert Disasm (optViews opts) }
  "--contents"     -> parseArgs as opts{ optViews = Set.insert Contents (optViews opts) }
  "--dump-litpool" -> parseArgs as opts{ optViews = Set.insert DumpLitpool (optViews opts) }
  "--all"          -> parseArgs as opts{ optAll = True }
  _ | Just s <- stripEq "--section=" a ->
        parseArgs as opts{ optSection = Just (T.pack s) }
    | Just s <- stripEq "--code-section=" a ->
        parseArgs as opts{ optCodeSections = Set.insert (T.pack s) (optCodeSections opts) }
    | "-" `isPrefixOf` a ->
        Left ("unknown flag: " ++ a)
    | otherwise ->
        parseArgs as opts{ optInputs = optInputs opts ++ [a] }
  where
    stripEq prefix x
      | prefix `isPrefixOf` x = Just (drop (length prefix) x)
      | otherwise = Nothing

run :: Opts -> FilePath -> IO ()
run opts path = do
  r <- readObjectFile path
  case r of
    Left err -> die (T.unpack (formatObjParseError err))
    Right obj -> do
      let obj' = case optSection opts of
            Nothing -> obj
            Just nm -> obj { ofSections = filter ((== nm) . secName) (ofSections obj) }
          wants v = optAll opts || v `Set.member` optViews opts
      TIO.putStr (renderObjHeader path obj')
      when (wants Sections)    $ TIO.putStr (renderObjSections obj')
      when (wants Syms)        $ TIO.putStr (renderObjSymbols obj')
      when (wants Disasm)      $ TIO.putStr (renderObjDisasm (optCodeSections opts) obj')
      when (wants Contents)    $ TIO.putStr (renderObjContents obj')
      when (wants DumpLitpool) $ dumpLitpoolView obj'

-- | Show the litpool section as labels + their word values (decoded keys
-- aren't preserved in the .o file, so we just print what's there).
dumpLitpoolView :: ObjectFile -> IO ()
dumpLitpoolView obj = do
  let litpoolSecs = filter ((== "litpool") . secName) (ofSections obj)
  case litpoolSecs of
    [] -> TIO.putStrLn "Litpool: (no litpool section)\n"
    _  -> TIO.putStr (renderObjContents (obj { ofSections = litpoolSecs }))
