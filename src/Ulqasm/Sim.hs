{-# LANGUAGE OverloadedStrings #-}
-- | Pure Haskell OISC-32 simulator.
--   Machine: mem[d] = mem[a] - mem[b]; if mem[a] > mem[b]: pc = n else: pc += 4
--   All addresses are 32-bit word indices stored as non-negative Int (0 .. 0xFFFFFFFF).
--   MMIO sentinels (stored as non-negative values after masking):
--     0xFFFFFFFF = halt; 0xFFFFFFFA = UART char out; 0xFFFFFFFB = UART ready
module Ulqasm.Sim (
  SimResult (..),
  simulate,
) where

import qualified Data.IntMap.Strict as IM

data SimResult
  = SimOK       { srMem :: IM.IntMap Int, srCycles :: !Int }
  | SimMaxCycles { srMem :: IM.IntMap Int }
  | SimError    String
  deriving (Show)

haltAddr, uartCharAddr, uartReadyAddr :: Int
haltAddr      = 0xFFFFFFFF  -- write here to halt
uartCharAddr  = 0xFFFFFFFA  -- write a character; read returns 0 in pure sim
uartReadyAddr = 0xFFFFFFFB  -- read returns 0 in pure sim (no real I/O)

-- | Load @ws@ starting at word address 0 and simulate for up to @maxCycles@ steps.
--   Returns the final memory state and the halt reason.
simulate :: Int -> [Int] -> SimResult
simulate maxCycles ws = run mem0 0 0
  where
    mem0 = IM.fromList (zip [0 ..] ws)

    run mem !pc !cycles
      | cycles >= maxCycles = SimMaxCycles mem
      | otherwise =
          let d = rdMem mem pc
              a = rdMem mem (pc + 1)
              b = rdMem mem (pc + 2)
              n = rdMem mem (pc + 3)
          in if d == haltAddr
               then SimOK mem cycles   -- halt detected; do not execute the write
               else
                 let va   = rdMem mem a
                     vb   = rdMem mem b
                     res  = va - vb
                     mem' = wrMem mem d res
                     pc'  = if va > vb then n else pc + 4
                 in run mem' pc' (cycles + 1)

    rdMem mem addr = IM.findWithDefault 0 addr mem

    wrMem mem addr val
      | addr == uartCharAddr  = mem   -- pure sim: discard character output
      | addr == uartReadyAddr = mem   -- read-only in pure sim
      | otherwise             = IM.insert addr val mem
