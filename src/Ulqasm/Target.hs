-- | Per-target parameters for the OISC-32 assembler and linker.
module Ulqasm.Target (
  Target (..),
  oisc32Target,
) where

data Target = Target
  { tWordMask   :: !Int  -- 0xFFFFFFFF — used by evalExpr for masking
  , tInstrWords :: !Int  -- words emitted per full instruction (4)
  }

oisc32Target :: Target
oisc32Target = Target { tWordMask = 0xFFFFFFFF, tInstrWords = 4 }
