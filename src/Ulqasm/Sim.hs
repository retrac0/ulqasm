{-# LANGUAGE OverloadedStrings #-}
-- | Pure Haskell OISC-32 simulator.
--   Machine: mem[d] = mem[a] - mem[b]; branch to n if mem[a] <= mem[b] (zero or borrow), else pc += 4
--   All addresses are 32-bit word indices stored as non-negative Int (0 .. 0xFFFFFFFF).
--
--   MMIO sentinels (all 32-bit word addresses):
--     0xFFFFFFFF  halt          -- write D=halt to terminate
--     0xFFFFFFFA  char out      -- write: byte (low 8 bits) is queued into srOutput
--     0xFFFFFFFB  out ready     -- read: always 1 (stdout always ready)
--     0xFFFFFFFC  char in       -- read: consumes & returns the next input byte (0 if exhausted)
--     0xFFFFFFFD  in ready      -- read: 1 if a byte is buffered, 0 otherwise
--
--   Each instruction reads mem[A] then mem[B] in that order; if both fields name
--   the char-in address, two bytes are consumed.
module Ulqasm.Sim (
  SimResult (..),
  simulate,
) where

import Data.Bits ((.&.))
import qualified Data.IntMap.Strict as IM

data SimResult
  = SimOK
      { srMem       :: IM.IntMap Int
      , srOutput    :: String
      , srInputUsed :: !Int
      , srCycles    :: !Int
      }
  | SimMaxCycles
      { srMem       :: IM.IntMap Int
      , srOutput    :: String
      , srInputUsed :: !Int
      }
  | SimError String
  deriving (Show)

haltAddr, uartCharOutAddr, uartOutReadyAddr, uartCharInAddr, uartInReadyAddr :: Int
haltAddr         = 0xFFFFFFFF
uartCharOutAddr  = 0xFFFFFFFA
uartOutReadyAddr = 0xFFFFFFFB
uartCharInAddr   = 0xFFFFFFFC
uartInReadyAddr  = 0xFFFFFFFD

-- | @simulate maxCycles program input@: run @program@ (loaded at word 0) for
--   at most @maxCycles@ steps, feeding it @input@ byte-by-byte as the program
--   reads from the char-in MMIO address. Each @Char@ in the input is taken
--   modulo 256.
simulate :: Int -> [Int] -> String -> SimResult
simulate maxCycles ws input0 = run mem0 0 0 [] input0 0
  where
    mem0 = IM.fromList (zip [0 ..] ws)

    run mem !pc !cycles !outRev inRem !inUsed
      | cycles >= maxCycles = SimMaxCycles mem (reverse outRev) inUsed
      | otherwise =
          let d = rdMemRaw mem pc
              a = rdMemRaw mem (pc + 1)
              b = rdMemRaw mem (pc + 2)
              n = rdMemRaw mem (pc + 3)
          in if d == haltAddr
               then SimOK mem (reverse outRev) inUsed cycles
               else
                 let (va, inRem1, inUsed1) = rdAddr mem a inRem inUsed
                     (vb, inRem2, inUsed2) = rdAddr mem b inRem1 inUsed1
                     res                   = (va - vb) .&. 0xFFFFFFFF
                     (mem', outRev')       = wrAddr mem d res outRev
                     pc'                   = if va <= vb then n else pc + 4
                 in run mem' pc' (cycles + 1) outRev' inRem2 inUsed2

    rdMemRaw mem addr = IM.findWithDefault 0 addr mem

    -- Read an operand address. MMIO reads may consume input.
    rdAddr mem addr inRem inUsed
      | addr == uartCharOutAddr   = (0, inRem, inUsed)
      | addr == uartOutReadyAddr  = (1, inRem, inUsed)
      | addr == uartCharInAddr    =
          case inRem of
            (c:cs) -> (fromEnum c .&. 0xFF, cs, inUsed + 1)
            []     -> (0, [], inUsed)
      | addr == uartInReadyAddr   = (if null inRem then 0 else 1, inRem, inUsed)
      | otherwise                 = (rdMemRaw mem addr, inRem, inUsed)

    -- Write a result. Output to char-out is queued; other MMIO writes are no-ops.
    wrAddr mem addr val outRev
      | addr == uartCharOutAddr   = (mem, toEnum (val .&. 0xFF) : outRev)
      | addr == uartOutReadyAddr  = (mem, outRev)
      | addr == uartCharInAddr    = (mem, outRev)
      | addr == uartInReadyAddr   = (mem, outRev)
      | otherwise                 = (IM.insert addr val mem, outRev)
