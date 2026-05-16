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
  SimOptions (..),
  defaultSimOptions,
  simulate,
  simulateWith,
  formatTraceLine,
) where

import Data.Bits ((.&.))
import Data.List (intercalate)
import qualified Data.IntMap.Strict as IM
import Numeric (showHex)

data SimResult
  = SimOK
      { srMem       :: IM.IntMap Int
      , srOutput    :: String
      , srInputUsed :: !Int
      , srCycles    :: !Int
      , srTrace     :: [String]
      }
  | SimMaxCycles
      { srMem       :: IM.IntMap Int
      , srOutput    :: String
      , srInputUsed :: !Int
      , srTrace     :: [String]
      }
  | SimError String
  deriving (Show)

data SimOptions = SimOptions
  { soMaxCycles  :: !Int
  , soTrace      :: !Bool
  , soTraceLimit :: !(Maybe Int)
  }
  deriving (Show, Eq)

defaultSimOptions :: Int -> SimOptions
defaultSimOptions maxCycles =
  SimOptions
    { soMaxCycles = maxCycles
    , soTrace = False
    , soTraceLimit = Nothing
    }

haltAddr, uartCharOutAddr, uartOutReadyAddr, uartCharInAddr, uartInReadyAddr :: Int
haltAddr         = 0xFFFFFFFF
uartCharOutAddr  = 0xFFFFFFFA
uartOutReadyAddr = 0xFFFFFFFB
uartCharInAddr   = 0xFFFFFFFC
uartInReadyAddr  = 0xFFFFFFFD

-- | @simulate maxCycles program input@ — see 'simulateWith' with tracing off.
simulate :: Int -> [Int] -> String -> SimResult
simulate maxCycles ws input =
  let r = simulateWith (defaultSimOptions maxCycles) ws input
   in case r of
        SimOK m o u c _ -> SimOK m o u c []
        SimMaxCycles m o u _ -> SimMaxCycles m o u []
        e -> e

-- | Run the program with optional instruction tracing (see 'soTrace').
simulateWith :: SimOptions -> [Int] -> String -> SimResult
simulateWith opts ws input0 = go mem0 0 0 [] input0 0 []
  where
    mem0 = IM.fromList (zip [0 ..] ws)
    maxCycles = soMaxCycles opts
    wantTrace = soTrace opts
    traceLim = soTraceLimit opts

    go mem !pc !cycles !outRev inRem !inUsed !traceRev
      | cycles >= maxCycles =
          SimMaxCycles mem (reverse outRev) inUsed (reverse traceRev)
      | otherwise =
          let d = rdMemRaw mem pc
              a = rdMemRaw mem (pc + 1)
              b = rdMemRaw mem (pc + 2)
              n = rdMemRaw mem (pc + 3)
           in if d == haltAddr
                then
                  let tr =
                        if wantTrace && withinTraceLimit traceRev
                          then haltLine cycles pc d : traceRev
                          else traceRev
                   in SimOK mem (reverse outRev) inUsed cycles (reverse tr)
                else
                  let (va, inRem1, inUsed1, noteA) = rdAddr mem a inRem inUsed
                      (vb, inRem2, inUsed2, noteB) = rdAddr mem b inRem1 inUsed1
                      res = (va - vb) .&. 0xFFFFFFFF
                      (mem', outRev', noteW) = wrAddr mem d res outRev
                      branch = va <= vb
                      pc' = if branch then n else pc + 4
                      trLine =
                        formatTraceLine cycles pc d a b n va vb res branch pc' $
                          compactNotes (noteA ++ noteB ++ noteW)
                      traceRev' =
                        if wantTrace && withinTraceLimit traceRev
                          then trLine : traceRev
                          else traceRev
                   in go mem' pc' (cycles + 1) outRev' inRem2 inUsed2 traceRev'

    withinTraceLimit traceRev =
      case traceLim of
        Nothing -> True
        Just lim -> length traceRev < lim

    haltLine cyc pc d =
      formatTraceLine cyc pc d 0 0 0 0 0 0 True pc ["halt"]

    rdMemRaw mem addr = IM.findWithDefault 0 addr mem

    rdAddr mem addr inRem inUsed
      | addr == uartCharOutAddr = (0, inRem, inUsed, [])
      | addr == uartOutReadyAddr = (1, inRem, inUsed, [])
      | addr == uartCharInAddr =
          case inRem of
            (c : cs) ->
              let b = fromEnum c .&. 0xFF
               in (b, cs, inUsed + 1, ["uart_in=" ++ show b ++ "('" ++ escChar c ++ "')"])
            [] -> (0, [], inUsed, ["uart_in=0(EOF)"])
      | addr == uartInReadyAddr =
          (if null inRem then 0 else 1, inRem, inUsed, [])
      | otherwise =
          (rdMemRaw mem addr, inRem, inUsed, [])

    wrAddr mem addr val outRev
      | addr == uartCharOutAddr =
          let c = toEnum (val .&. 0xFF)
           in (mem, c : outRev, ["uart_out='" ++ escChar c ++ "'"])
      | addr == uartOutReadyAddr = (mem, outRev, [])
      | addr == uartCharInAddr = (mem, outRev, [])
      | addr == uartInReadyAddr = (mem, outRev, [])
      | otherwise = (IM.insert addr val mem, outRev, [])

    escChar c
      | c == '\n' = "\\n"
      | c == '\r' = "\\r"
      | c == '\t' = "\\t"
      | c == '\'' = "\\'"
      | c == '\\' = "\\\\"
      | c < ' ' || c > '~' = '\\' : showHex (fromEnum c) (";" :: String)
      | otherwise = [c]

    compactNotes [] = []
    compactNotes ns = [intercalate " " ns]

-- | One line of instruction trace (same format as the Rust @sim@ --trace output).
formatTraceLine ::
  Int ->
  Int ->
  Int ->
  Int ->
  Int ->
  Int ->
  Int ->
  Int ->
  Int ->
  Bool ->
  Int ->
  [String] ->
  String
formatTraceLine cyc pc d a b n va vb res branch pc' notes =
  let addr x = fmtAddr x
      br = if branch then "br" else "seq"
      extra =
        case notes of
          [] -> ""
          _ -> "  " ++ unwords notes
   in concat
        [ pad6 cyc
        , " pc="
        , addr pc
        , " [d="
        , addr d
        , " a="
        , addr a
        , " b="
        , addr b
        , " n="
        , addr n
        , "]"
        , " va="
        , show va
        , " vb="
        , show vb
        , " res="
        , show res
        , " "
        , br
        , " ->"
        , addr pc'
        , extra
        ]

pad6 :: Int -> String
pad6 n =
  let s = show n
      pad = max 0 (6 - length s)
   in replicate pad ' ' ++ s

fmtAddr :: Int -> String
fmtAddr a
  | a == haltAddr = "halt"
  | a == uartCharOutAddr = "uart_out"
  | a == uartOutReadyAddr = "uart_out_ready"
  | a == uartCharInAddr = "uart_in"
  | a == uartInReadyAddr = "uart_in_ready"
  | a < 0x10000 = show a
  | otherwise = "0x" ++ showHex a ("" :: String)
