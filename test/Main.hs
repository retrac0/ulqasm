module Main (main) where

import Test.Tasty (defaultMain, testGroup)

import Tests.Assembler
import Tests.Linker
import Tests.Lisp
import Tests.Listing
import Tests.Monitor
import Tests.Protolisp
import Tests.Sim

main :: IO ()
main =
  defaultMain $
    testGroup
      "ulqasm"
      [ testGroup "errors"       errorTests
      , testGroup "words"        wordTests
      , testGroup "charlit"      charLitTests
      , testGroup "binary"       binaryTests
      , testGroup "objects"      objectTests
      , testGroup "preprocess"   preprocessTests
      , testGroup "linker"       linkerTests
      , testGroup "litpool"      litpoolTests
      , testGroup "sim"          simTests
      , testGroup "lib"          libTests
      , testGroup "monitor"      monitorTests
      , testGroup "lisp"         protolispTests
      , testGroup "lisp-decimal" lispDecimalTests
      , testGroup "lisp-typed"   lispTypedTests
      , testGroup "sim-ext"      simExtTests
      , testGroup "listing"      listingTests
      ]
