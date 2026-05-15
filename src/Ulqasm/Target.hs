{-# LANGUAGE OverloadedStrings #-}
-- | Per-target parameters for assembly, linking, and flat image emission.
--   'rrisc12Target' matches the legacy RRISC 12-bit word-oriented ISA.
module Ulqasm.Target (
  Target (..),
  rrisc12Target,
  -- Re-exported RRISC12 ISA names for the simulator disassembler.
  andOp,
  subOp,
  addOp,
  addcOp,
  luiOp,
  addiOp,
  subiOp,
  specOp,
  jalrRb,
  rorRb,
  rolRb,
  lwrRb,
  swrRb,
  encodeR3,
  encodeRI,
  wordMask,
  imm6Mask,
) where

import Data.Bits ((.&.), (.|.), shiftL)

data Target = Target
  { tWordMask :: !Int
  , tImm6Mask :: !Int
  , tEncodeR3 :: Int -> Int -> Int -> Int -> Int
  , tEncodeRI :: Int -> Int -> Int -> Int
  , tAndOp :: !Int
  , tSubOp :: !Int
  , tAddOp :: !Int
  , tAddcOp :: !Int
  , tLuiOp :: !Int
  , tAddiOp :: !Int
  , tSubiOp :: !Int
  , tSpecOp :: !Int
  , tJalrRb :: !Int
  , tRorRb :: !Int
  , tRolRb :: !Int
  , tLwrRb :: !Int
  , tSwrRb :: !Int
  , tBranchLo :: !Int
  , tBranchHi :: !Int
  , tReadmembBits :: !Int
  , tBrelInvBkBt :: !Int
  , tBrelInvBkBf :: !Int
  }

andOp, subOp, addOp, addcOp, luiOp, addiOp, subiOp, specOp :: Int
andOp = 0
subOp = 1
addOp = 2
addcOp = 3
luiOp = 4
addiOp = 5
subiOp = 6
specOp = 7

jalrRb, rorRb, rolRb, lwrRb, swrRb :: Int
jalrRb = 0
rorRb = 1
rolRb = 2
lwrRb = 3
swrRb = 4

wordMask, imm6Mask :: Int
wordMask = 0o7777
imm6Mask = 0o77

encodeR3 :: Int -> Int -> Int -> Int -> Int
encodeR3 op rd ra rb =
  ((op .&. 7) `shiftL` 9) .|. ((rd .&. 7) `shiftL` 6) .|. ((ra .&. 7) `shiftL` 3) .|. (rb .&. 7)

encodeRI :: Int -> Int -> Int -> Int
encodeRI op rd imm6 =
  ((op .&. 7) `shiftL` 9) .|. ((rd .&. 7) `shiftL` 6) .|. (imm6 .&. imm6Mask)

rrisc12Target :: Target
rrisc12Target =
  Target
    { tWordMask = wordMask
    , tImm6Mask = imm6Mask
    , tEncodeR3 = encodeR3
    , tEncodeRI = encodeRI
    , tAndOp = andOp
    , tSubOp = subOp
    , tAddOp = addOp
    , tAddcOp = addcOp
    , tLuiOp = luiOp
    , tAddiOp = addiOp
    , tSubiOp = subiOp
    , tSpecOp = specOp
    , tJalrRb = jalrRb
    , tRorRb = rorRb
    , tRolRb = rolRb
    , tLwrRb = lwrRb
    , tSwrRb = swrRb
    , tBranchLo = -64
    , tBranchHi = 63
    , tReadmembBits = 12
    , tBrelInvBkBt = luiOp
    , tBrelInvBkBf = addiOp
    }
