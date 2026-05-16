{-# LANGUAGE OverloadedStrings #-}
-- | Bracket-aware operand tokenization.
module Ulqasm.Assemble.Tokenize (
  splitTopComma,
) where

import Data.Text (Text)
import qualified Data.Text as T

-- | Split on top-level commas only; commas nested inside @[...]@ are ignored.
--   Returns trimmed segments. An empty (or all-whitespace) input yields @[]@.
--   Unbalanced brackets are tolerated here; the bracket-expression parser
--   reports them later with a precise error.
splitTopComma :: Text -> [Text]
splitTopComma t
  | T.null (T.strip t) = []
  | otherwise = map T.strip (go 0 0 0)
  where
    n = T.length t
    slice start len = T.take len (T.drop start t)
    go !start !i !depth
      | i >= n = [slice start (n - start)]
      | otherwise =
          let c = T.index t i
          in case c of
               '[' -> go start (i + 1) (depth + 1)
               ']' -> go start (i + 1) (max 0 (depth - 1))
               ',' | depth == 0 ->
                     slice start (i - start) : go (i + 1) (i + 1) depth
               _   -> go start (i + 1) depth
