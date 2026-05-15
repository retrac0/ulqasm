module Main where

import Control.Monad (unless)
import Data.List (sort)
import qualified Data.Map.Strict as M
import qualified Data.Text as T
import System.Directory (doesFileExist, listDirectory, removeFile)
import System.FilePath ((</>), dropExtension, takeBaseName, takeExtension, takeFileName)
import System.IO (hClose, openTempFile)
import System.Process (callProcess, readProcessWithExitCode)

import Ulqasm.Assemble (AsmResult (..), assembleFile, formatAsmError, writeBinary)
import Ulqasm.Target (rrisc12Target)

main :: IO ()
main = do
  sim2Exists <- doesFileExist "sim2"
  unless sim2Exists $ callProcess "cc" ["-o", "sim2", "sim2.c"]
  allFiles <- listDirectory "oldtests"
  let srcs = sort ["oldtests" </> f | f <- allFiles, takeExtension f == ".s"]
  results <- mapM runTest srcs
  let passed = length (filter id results)
      total  = length results
  putStrLn $ show passed ++ "/" ++ show total ++ " passed"

runTest :: FilePath -> IO Bool
runTest srcPath = do
  let base = dropExtension srcPath
      name = takeBaseName srcPath
  hasErr <- doesFileExist (base ++ ".err.expect")
  hasOut <- doesFileExist (base ++ ".output.expect")
  if hasErr
    then runErrorTest name srcPath (base ++ ".err.expect")
    else if hasOut
      then runSimTest name srcPath base (base ++ ".output.expect")
      else putStrLn ("SKIP " ++ name) >> return True

runErrorTest :: String -> FilePath -> FilePath -> IO Bool
runErrorTest name srcPath expectPath = do
  result <- assembleFile rrisc12Target srcPath [] M.empty
  case result of
    Right _ -> putStrLn ("FAIL " ++ name ++ ": expected error, assembly succeeded") >> return False
    Left err -> do
      expected <- readFile expectPath
      let actual = normPath (T.unpack (formatAsmError err))
      check name actual (normPath expected)

runSimTest :: String -> FilePath -> String -> FilePath -> IO Bool
runSimTest name srcPath base expectPath = do
  result <- assembleFile rrisc12Target srcPath [] M.empty
  case result of
    Left err -> putStrLn ("FAIL " ++ name ++ ": " ++ T.unpack (formatAsmError err)) >> return False
    Right ar -> do
      (tmpPath, h) <- openTempFile "/tmp" "runner.bin"
      hClose h
      writeBinary rrisc12Target tmpPath (arWords ar)
      flagsExist <- doesFileExist (base ++ ".flags")
      flags <- if flagsExist then words <$> readFile (base ++ ".flags") else return []
      (_, out, _) <- readProcessWithExitCode "./sim2" ("--summary" : flags ++ [tmpPath]) ""
      removeFile tmpPath
      expected <- readFile expectPath
      check name out expected

check :: String -> String -> String -> IO Bool
check name actual expected =
  if rstrip actual == rstrip expected
    then putStrLn ("PASS " ++ name) >> return True
    else do
      putStrLn $ "FAIL " ++ name
      putStrLn $ "  exp: " ++ show (rstrip expected)
      putStrLn $ "  got: " ++ show (rstrip actual)
      return False

-- Normalize absolute paths anywhere in an error message to bare filenames so
-- tests pass regardless of where the source tree lives.
normPath :: String -> String
normPath = rstrip . unwords . map normWord . words
  where
    normWord w
      | '/' `notElem` w = w
      | otherwise =
          let (pre, rest) = span (`elem` "'\"") w
              (mid, suf)  = span (`notElem` "'\"") rest
              (fp, sfx)   = break (== ':') mid
          in pre ++ takeFileName fp ++ sfx ++ suf

rstrip :: String -> String
rstrip = reverse . dropWhile (== '\n') . reverse
