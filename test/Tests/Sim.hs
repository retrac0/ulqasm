{-# LANGUAGE OverloadedStrings #-}
-- Simulation tests (core ISA), library op tests (bitwise, shifts, division,
-- signed branches), and external simulator cross-check.
module Tests.Sim
  ( simTests
  , libTests
  , simExtTests
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import Test.Tasty (TestTree)
import Test.Tasty.HUnit (testCase)

import Tests.Helpers

-- ---------------------------------------------------------------------------
-- Simulation tests
-- ---------------------------------------------------------------------------

-- Halt convention: an instruction whose d field = 0xFFFFFFFF halts the machine.
-- A minimal halt instruction: .word 0xFFFFFFFF, 0, 0, 0
-- Programs branch to the halt instruction after completing their work.

-- Store 42 at address 100, then halt.
-- Layout:
--   addr 0..3: instr [100, 10, 11, 4]  ; mem[100] = mem[10] - mem[11]; if 42>0 → pc=4
--   addr 4..7: halt  [0xFFFFFFFF, 0, 0, 0]
--   addr 10:   42
--   addr 11:   0
storeVal42 :: Text
storeVal42 = T.unlines
  [ ".word 100, 10, 11, 4"
  , ".word 0xFFFFFFFF, 0, 0, 0"
  , ".org 10"
  , ".word 42"
  , ".word 0"
  ]

-- Subtract 58 from 100 and store result (42) at address 10, then halt.
-- Layout:
--   addr 0..3: instr [10, 11, 12, 4]   ; mem[10] = mem[11] - mem[12]; if 100>58 → pc=4
--   addr 4..7: halt  [0xFFFFFFFF, 0, 0, 0]
--   addr 10:   0 (will be overwritten)
--   addr 11:   100
--   addr 12:   58
sub42 :: Text
sub42 = T.unlines
  [ ".word 10, 11, 12, 4"
  , ".word 0xFFFFFFFF, 0, 0, 0"
  , ".org 10"
  , ".word 0"
  , ".word 100"
  , ".word 58"
  ]

-- Read one byte from UART in (0xFFFFFFFC) into addr 10, then halt.
--   addr 0..3: [10, 0xFFFFFFFC, 11, 4]  ; mem[10] = uart_in - mem[11] = byte - 0
--   addr 4..7: halt
--   addr 10:   destination (initially 0)
--   addr 11:   zero (initially 0)
readByte :: Text
readByte = T.unlines
  [ ".word 10, 0xFFFFFFFC, 11, 4"
  , ".word 0xFFFFFFFF, 0, 0, 0"
  , ".org 10"
  , ".word 0"
  , ".word 0"
  ]

-- Echo: read a byte from UART in and write it to UART out, then halt.
--   addr 0..3: [0xFFFFFFFA, 0xFFFFFFFC, 11, 4]  ; uart_out = uart_in - 0
--   addr 4..7: halt
--   addr 11:   zero
echoOne :: Text
echoOne = T.unlines
  [ ".word 0xFFFFFFFA, 0xFFFFFFFC, 11, 4"
  , ".word 0xFFFFFFFF, 0, 0, 0"
  , ".org 11"
  , ".word 0"
  ]

simTests :: [TestTree]
simTests =
  [ testCase "store 42 via subtract" $
      assertSimMem storeVal42 100 [(100, 42)]
  , testCase "subtraction result" $
      assertSimMem sub42 100 [(10, 42)]
  , testCase "halt address 0xFFFFFFFF triggers halt" $
      assertSimMem ".word 0xFFFFFFFF, 0, 0, 0" 10 []
  , testCase "uart in: read one byte into mem" $
      assertSimIO readByte 10 "A" [(10, 65)] ""
  , testCase "uart in: empty input reads as 0" $
      assertSimIO readByte 10 "" [(10, 0)] ""
  , testCase "uart in/out: echo one byte" $
      assertSimIO echoOne 10 "Z" [] "Z"
  , testCase "demo 07_rpn: multiply and print" $
      assertDemoIO "demos/07_rpn.s" 500000 "2 3 * p\n" "6\n"
  , testCase "demo 07_rpn: add and print" $
      assertDemoIO "demos/07_rpn.s" 500000 "3 4 + p\n" "7\n"
  , testCase "demo 07_rpn: two-digit result prints MSB-first" $
      assertDemoIO "demos/07_rpn.s" 500000 "5 7 + p\n" "12\n"
  , testCase "demo 07_rpn: three-digit result" $
      assertDemoIO "demos/07_rpn.s" 1000000 "11 12 * p\n" "132\n"
  , testCase "demo 08_stc: subroutine-threaded add and print" $
      assertDemoIO "demos/08_stc.s" 100000 "" "12\n"
  , testCase "demo 09_rpn_stc: basic addition" $
      assertDemoIO "demos/09_rpn_stc.s" 5000000 "5 7 + p\n" "12\n"
  , testCase "demo 09_rpn_stc: compound expression" $
      assertDemoIO "demos/09_rpn_stc.s" 5000000 "3 4 + 2 * p\n" "14\n"
  , testCase "demo 10_fib: fib(10) = 55" $
      assertDemoIO "demos/10_fib.s" 10000000 "" "55\n"
  , testCase "demo 11_bubblesort: sorts [5,3,8,1,9] ascending" $
      assertDemoIO "demos/11_bubblesort.s" 5000000 "" "5\n3\n8\n1\n9\n1\n3\n5\n8\n9\n"
  ]

-- ---------------------------------------------------------------------------
-- Library op tests (bitwise, shifts, division, signed branches)
-- ---------------------------------------------------------------------------

libTests :: [TestTree]
libTests =
  [ testCase "and/or/xor/not/eq/neq" $
      assertFixtureIO "test/fixtures/t_bitwise.s" 500000
        "8\n12\n10\n4294967295\n1\n0\n1\n0\n"
  , testCase "shl/shr/sar" $
      assertFixtureIO "test/fixtures/t_shifts.s" 500000
        "8\n1\n2\n4294967294\n"
  , testCase "div/mod/idiv/imod" $
      assertFixtureIO "test/fixtures/t_divmod.s" 500000
        "3\n2\n4294967292\n4294967295\n"
  , testCase "signed branches and cmps" $
      assertFixtureIO "test/fixtures/t_signed.s" 500000
        "1\n0\n1\n4294967295\n"
  , testCase "demo 05_indirect: ld/st via pointer" $
      assertDemoIO "demos/05_indirect.s" 50000 "" ""
  , testCase "puts: emits a strz string" $
      assertFixtureIO "test/fixtures/t_puts.s" 50000
        "hello world\n"
  , testCase "hex: puthex32 and gethex_word round-trip" $
      assertFixtureIO "test/fixtures/t_hex.s" 500000
        "deadbeef\n00000000\nffffffff\n12345678\ndeadbeef\n"
  , testCase "line: readline echoes captured line" $
      assertFixtureIOInput "test/fixtures/t_line.s" 500000
        "hello world\n"
        "hello world\n"
  ]

-- ---------------------------------------------------------------------------
-- External simulator tests (skipped if ULQSIM not set)
-- ---------------------------------------------------------------------------

simExtTests :: [TestTree]
simExtTests =
  [ testCase "ext: store 42" $
      assertSimMemExt storeVal42 100 [(100, 42)]
  , testCase "ext: subtraction" $
      assertSimMemExt sub42 100 [(10, 42)]
  ]
