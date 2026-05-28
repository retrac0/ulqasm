-- | Per-target parameters for the OISC-32 assembler and linker.
module Ulqasm.Target (
  Target (..),
  oisc32Target,
) where

-- | Per-target parameters threaded through the assembler and linker. Today
--   only 'oisc32Target' exists, but this record is the intended seam for
--   supporting additional word sizes or instruction widths without rewriting
--   the encode/layout/link passes.
data Target = Target
  { tWordMask   :: !Int  -- 0xFFFFFFFF — used by evalExpr for masking
  , tInstrWords :: !Int  -- words emitted per full instruction (4)
  }

oisc32Target :: Target
oisc32Target = Target { tWordMask = 0xFFFFFFFF, tInstrWords = 4 }
