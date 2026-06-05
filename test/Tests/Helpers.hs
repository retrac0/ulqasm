module Tests.Helpers
  ( assertErr
  , assertWords
  , assertWordsOrigin
  , assertBinary
  , assertObject
  , assertSimMem
  , assertSimIO
  , assertSimOnWords
  , assertDemoIO
  , assertDemoIODefs
  , assertDemoLispFile
  , assertLispTestSuite
  , assertFixtureIO
  , assertFixtureIOInput
  , assertDemoIOPrefix
  , assertLispDecimal
  , assertSimMemExt
  , parseSimDump
  ) where

import Control.Monad (forM_)
import Data.List (isPrefixOf, isSuffixOf, sort)
import qualified Data.ByteString as BS
import qualified Data.IntMap.Strict as IM
import qualified Data.Map.Strict as M
import Data.Text (Text)
import qualified Data.Text as T
import Data.Word (Word8)
import System.Directory (listDirectory)
import System.Environment (lookupEnv)
import System.FilePath ((</>))
import System.IO (hClose)
import System.IO.Temp (withSystemTempFile)
import System.Process (readProcessWithExitCode)
import System.Exit (ExitCode (..))
import Test.Tasty.HUnit (Assertion, assertFailure, (@?=))

import Ulqasm.Assemble
  ( AsmError (..)
  , AsmResult (..)
  , assembleFile
  , assembleText
  , assembleTextToObject
  , binaryBytes
  , formatAsmError
  )
import Ulqasm.Object (ObjectFile)
import Ulqasm.Sim (SimResult (..), simulate)
import Ulqasm.Target (oisc32Target)

assertErr :: Text -> Text -> Assertion
assertErr src expectedMsg = do
  r <- assembleText oisc32Target src [] M.empty
  case r of
    Right _ -> assertFailure "expected assembly error, got success"
    Left (AsmError _ _ msg) -> msg @?= expectedMsg

assertWords :: Text -> [Int] -> Assertion
assertWords src expected = do
  r <- assembleText oisc32Target src [] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> arWords ar @?= expected

-- | Like 'assertWords' but also checks the flat-image origin (the address of
--   @arWords !! 0@). The flat image begins at the lowest emitted address, so a
--   leading @.org N@ yields origin N with no leading zero padding; internal
--   gaps are still zero-filled.
assertWordsOrigin :: Text -> Int -> [Int] -> Assertion
assertWordsOrigin src expectedOrigin expected = do
  r <- assembleText oisc32Target src [] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> do
      arOrigin ar @?= expectedOrigin
      arWords ar @?= expected

assertBinary :: Text -> [Word8] -> Assertion
assertBinary src expected = do
  r <- assembleText oisc32Target src [] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> binaryBytes oisc32Target (arWords ar) @?= expected

assertObject :: Text -> ObjectFile -> Assertion
assertObject src expected = do
  r <- assembleTextToObject oisc32Target src [] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right obj -> obj @?= expected

assertSimMem :: Text -> Int -> [(Int, Int)] -> Assertion
assertSimMem src maxCycles checks = assertSimIO src maxCycles "" checks ""

assertSimIO :: Text -> Int -> String -> [(Int, Int)] -> String -> Assertion
assertSimIO src maxCycles input checks expectedOutput = do
  r <- assembleText oisc32Target src [] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> assertSimOnWords (arWords ar) maxCycles input checks expectedOutput

assertSimOnWords :: [Int] -> Int -> String -> [(Int, Int)] -> String -> Assertion
assertSimOnWords words maxCycles input checks expectedOutput =
  case simulate maxCycles words input of
    SimError msg -> assertFailure ("simulator error: " ++ msg)
    SimMaxCycles {} -> assertFailure "simulator exceeded max cycles without halting"
    SimOK { srMem = mem, srOutput = out } -> do
      forM_ checks $ \(addr, expected) ->
        IM.findWithDefault 0 addr mem @?= expected
      out @?= expectedOutput

assertDemoIO :: FilePath -> Int -> String -> String -> Assertion
assertDemoIO path maxCycles input expectedOutput = do
  r <- assembleFile oisc32Target path ["demos"] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> assertSimOnWords (arWords ar) maxCycles input [] expectedOutput

assertDemoIODefs :: FilePath -> [(Text, Text)] -> Int -> String -> String -> Assertion
assertDemoIODefs path defs maxCycles input expectedOutput = do
  r <- assembleFile oisc32Target path ["demos"] (M.fromList defs)
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> assertSimOnWords (arWords ar) maxCycles input [] expectedOutput

assertDemoLispFile :: Int -> FilePath -> String -> Assertion
assertDemoLispFile maxCycles script expectedOutput = do
  src <- readFile script
  assertDemoIO "lisp/lisp.s" maxCycles src expectedOutput

assertLispTestSuite :: FilePath -> Int -> Assertion
assertLispTestSuite dir maxCycles = do
  harness  <- readFile "lisp/harness.lisp"
  prelude  <- readFile "lisp/prelude.lisp"
  numerics <- readFile "lisp/numerics.lisp"
  names    <- sort . filter (".lisp" `isSuffixOf`) <$> listDirectory dir
  suites   <- mapM (\n -> readFile (dir </> n)) names
  let src = concat (harness : prelude : numerics : suites)
  r <- assembleFile oisc32Target "lisp/lisp.s" ["demos"] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar ->
      case simulate maxCycles (arWords ar) src of
        SimError msg -> assertFailure ("simulator error: " ++ msg)
        SimMaxCycles {} ->
          assertFailure "simulator exceeded max cycles without halting"
        SimOK { srOutput = out } -> do
          let ls = lines out
          if null ls
            then assertFailure "test suites produced no output"
            else last ls @?= "0"
          let failLines = filter ("(fail " `isPrefixOf`) ls
          assertBool
            ("failures in test-suite output:\n" ++ out)
            (null failLines)
  where
    assertBool msg False = assertFailure msg
    assertBool _   True  = return ()

assertFixtureIO :: FilePath -> Int -> String -> Assertion
assertFixtureIO path maxCycles expectedOutput = do
  r <- assembleFile oisc32Target path ["test/fixtures"] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> assertSimOnWords (arWords ar) maxCycles "" [] expectedOutput

assertFixtureIOInput :: FilePath -> Int -> String -> String -> Assertion
assertFixtureIOInput path maxCycles input expectedOutput = do
  r <- assembleFile oisc32Target path ["test/fixtures"] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> assertSimOnWords (arWords ar) maxCycles input [] expectedOutput

assertDemoIOPrefix :: FilePath -> Int -> String -> String -> Assertion
assertDemoIOPrefix path maxCycles input expectedPrefix = do
  r <- assembleFile oisc32Target path ["demos"] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> case simulate maxCycles (arWords ar) input of
      SimError msg -> assertFailure ("simulator error: " ++ msg)
      SimMaxCycles {} -> assertFailure "simulator exceeded max cycles without halting"
      SimOK { srOutput = out } ->
        if expectedPrefix `isPrefixOfStr` out
          then return ()
          else assertFailure $
            "expected prefix:\n" ++ show expectedPrefix ++
            "\nactual output:\n" ++ show out
  where
    isPrefixOfStr p s = take (length p) s == p

assertLispDecimal :: String -> String -> Assertion
assertLispDecimal queries expectedSuffix = do
  lib <- readFile "demos/decimal.lisp"
  r <- assembleFile oisc32Target "demos/13_protolisp.s" ["demos"] M.empty
  case r of
    Left e -> assertFailure (T.unpack (formatAsmError e))
    Right ar -> case simulate 600000000 (arWords ar) (lib ++ queries) of
      SimError msg -> assertFailure ("simulator error: " ++ msg)
      SimMaxCycles {} -> assertFailure "simulator exceeded max cycles without halting"
      SimOK { srOutput = out } ->
        if expectedSuffix `isSuffixOf` out
          then return ()
          else assertFailure $
            "expected output to end with:\n" ++ show expectedSuffix
              ++ "\nactual tail:\n" ++ show (reverse (take 240 (reverse out)))

assertSimMemExt :: Text -> Int -> [(Int, Int)] -> Assertion
assertSimMemExt src maxCycles checks = do
  mbin <- lookupEnv "ULQSIM"
  case mbin of
    Nothing -> return ()
    Just bin -> do
      r <- assembleText oisc32Target src [] M.empty
      case r of
        Left e -> assertFailure (T.unpack (formatAsmError e))
        Right ar -> withSystemTempFile "ulqasm.bin" $ \fp h -> do
          BS.hPut h (BS.pack (binaryBytes oisc32Target (arWords ar)))
          hClose h
          (ec, out, err) <- readProcessWithExitCode bin
            [fp, "--maxcycles", show maxCycles, "--dump"] ""
          case ec of
            ExitFailure _ -> assertFailure ("external sim failed: " ++ err)
            ExitSuccess -> do
              let pairs = parseSimDump out
              forM_ checks $ \(addr, expected) ->
                case lookup addr pairs of
                  Just v  -> v @?= expected
                  Nothing -> 0 @?= expected

parseSimDump :: String -> [(Int, Int)]
parseSimDump s =
  [ (read a, read b)
  | line <- lines s
  , (a:b:_) <- [words line]
  ]
