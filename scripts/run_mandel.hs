#!/usr/bin/env runhaskell
-- Run mandelbrot.lisp through the Haskell reference simulator.
{-# LANGUAGE OverloadedStrings #-}
import qualified Data.ByteString as BS
import qualified Data.Map.Strict as M
import System.Environment (getArgs)
import System.IO (getContents)
import Ulqasm.Assemble (assembleFile, arWords, binaryBytes)
import Ulqasm.Sim (SimResult(..), simulate)
import Ulqasm.Target (oisc32Target)

main :: IO ()
main = do
  maxCycles <- read . head <$> getArgs
  inp <- getContents
  r <- assembleFile oisc32Target "lisp/lisp.s" ["demos"] M.empty
  case r of
    Left e -> fail (show e)
    Right ar -> case simulate maxCycles (arWords ar) inp of
      SimError msg -> fail msg
      SimMaxCycles _ out _ _ -> putStr out >> fail "maxcycles"
      SimOK { srOutput = out } -> putStr out
