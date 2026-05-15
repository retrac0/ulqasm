{-# LANGUAGE OverloadedStrings #-}
module Main (main) where

import Data.Text (Text)
import qualified Data.Text as T
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertEqual, assertFailure, testCase)
import Ulqasm.Object (
  ObjectFile (..),
  SecRecord (..),
  Section (..),
  formatObjParseError,
  objVersion,
  parseObject,
  renderObject,
 )
import Ulqasm.Target (rrisc12Target)

minimalObj :: ObjectFile
minimalObj =
  ObjectFile
    { ofVersion = objVersion
    , ofSources = ["test.s"]
    , ofSections = [Section "text" [RecWord 1, RecWord 0o7777]]
    }

main :: IO ()
main =
  defaultMain $
    testGroup
      "ulqasm"
      [ testCase "object render/parse round-trip" $ do
          let txt = renderObject rrisc12Target minimalObj :: Text
          case parseObject "roundtrip.o" txt of
            Left e -> assertFailure (T.unpack (formatObjParseError e))
            Right o -> assertEqual "parsed object" minimalObj o
      ]
