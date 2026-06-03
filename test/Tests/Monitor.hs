-- Interactive monitor tests (demos/12_monitor.s).
module Tests.Monitor (monitorTests) where

import Test.Tasty (TestTree)
import Test.Tasty.HUnit (testCase)

import Tests.Helpers

monitorTests :: [TestTree]
monitorTests =
  [ testCase "monitor: quit immediately" $
      assertDemoIO "demos/12_monitor.s" 200000
        "q\n"
        "ULQ monitor. ? for help.\n> "
  , testCase "monitor: empty line reprompts" $
      assertDemoIO "demos/12_monitor.s" 200000
        "\nq\n"
        "ULQ monitor. ? for help.\n> > "
  , testCase "monitor: help" $
      assertDemoIO "demos/12_monitor.s" 200000
        "?\nq\n"
        (  "ULQ monitor. ? for help.\n> "
        ++ "commands (hex args; abbreviate to a unique prefix):\n"
        ++ "  memdump ADDR [LEN]   hex memory dump (m)\n"
        ++ "  print ADDR [LEN]     decimal memory dump\n"
        ++ "  disasm ADDR [LEN]    disassemble\n"
        ++ "  :ADDR W...           load words\n"
        ++ "  write ADDR VAL       write one word\n"
        ++ "  string ADDR text     store ASCII text\n"
        ++ "  fill ADDR LEN VAL    fill range with VAL\n"
        ++ "  copy SRC DST LEN     copy range\n"
        ++ "  test ADDR LEN [VAL]  write+verify range\n"
        ++ "  sum ADDR LEN         xor checksum\n"
        ++ "  go ADDR              call user code (retl/rets)\n"
        ++ "  regs                 dump runtime cells\n"
        ++ "  help / ?             this help\n"
        ++ "  quit                 halt\n"
        ++ "> ")
  , testCase "monitor: ambiguous prefix" $
      assertDemoIO "demos/12_monitor.s" 200000
        "s\nq\n"
        "ULQ monitor. ? for help.\n> ? ambiguous\n> "
  , testCase "monitor: long name (disassemble) works" $
      assertDemoIO "demos/12_monitor.s" 2000000
        ":8000 ffffffff 0 0 0\ndisasm 8000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00008000:  ffffffff 00000000 00000000 00000000      (0xffffffff, zero, zero, zero)\n> "
  , testCase "monitor: print (decimal dump)" $
      assertDemoIO "demos/12_monitor.s" 2000000
        ":4000 1 2 3 4\nprint 4000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00004000: 1 2 3 4 \n> "
  , testCase "monitor: memdump abbreviates to m" $
      assertDemoIO "demos/12_monitor.s" 2000000
        ":4000 deadbeef cafebabe 12345678 00000000\nm 4000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00004000: deadbeef cafebabe 12345678 00000000  ..x.\n> "
  , testCase "monitor: string entry then dump" $
      assertDemoIO "demos/12_monitor.s" 2000000
        "string 4000 Hi\nmemdump 4000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00004000: 00000048 00000069 00000000 00000000  Hi..\n> "
  , testCase "monitor: memory test ok" $
      assertDemoIO "demos/12_monitor.s" 2000000
        "test 4000 4\nq\n"
        "ULQ monitor. ? for help.\n> ok\n> "
  , testCase "monitor: continue from last dump" $
      assertDemoIO "demos/12_monitor.s" 2000000
        "f 4000 8 0\nm 4000 4\nm\nq\n"
        (  "ULQ monitor. ? for help.\n> > "
        ++ "00004000: 00000000 00000000 00000000 00000000  ....\n"
        ++ "> 00004004: 00000000 00000000 00000000 00000000  ....\n> ")
  , testCase "monitor: unknown command" $
      assertDemoIO "demos/12_monitor.s" 200000
        "z\nq\n"
        "ULQ monitor. ? for help.\n> ?\n> "
  , testCase "monitor: load and dump one row" $
      assertDemoIO "demos/12_monitor.s" 2000000
        ":4000 deadbeef cafebabe 12345678 00000000\nmemdump 4000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00004000: deadbeef cafebabe 12345678 00000000  ..x.\n> "
  , testCase "monitor: write single word" $
      assertDemoIO "demos/12_monitor.s" 2000000
        "w 2000 abcd1234\nmemdump 2000 1\nq\n"
        "ULQ monitor. ? for help.\n> > 00002000: abcd1234                             4...\n> "
  , testCase "monitor: fill" $
      assertDemoIO "demos/12_monitor.s" 2000000
        "f 3000 4 41\nmemdump 3000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00003000: 00000041 00000041 00000041 00000041  AAAA\n> "
  , testCase "monitor: copy" $
      assertDemoIO "demos/12_monitor.s" 2000000
        ":4000 11 22 33 44\nc 4000 5000 4\nmemdump 5000 4\nq\n"
        "ULQ monitor. ? for help.\n> > > 00005000: 00000011 00000022 00000033 00000044  .\"3D\n> "
  , testCase "monitor: xor sum" $
      assertDemoIO "demos/12_monitor.s" 2000000
        ":6000 ff 0f f0\nsu 6000 3\nq\n"
        "ULQ monitor. ? for help.\n> > 00000000\n> "
  , testCase "monitor: regs (stable cells)" $
      assertDemoIOPrefix "demos/12_monitor.s" 3000000
        "r\nq\n"
        "ULQ monitor. ? for help.\n> zero=00000000\nneg1=ffffffff\none=00000001\n"
  , testCase "monitor: go calls and returns via retl" $
      assertDemoIO "demos/12_monitor.s" 3000000
        ":7000 7007 8 0 7004 0 0 0 0\ng 7000\nq\n"
        "ULQ monitor. ? for help.\n> > > "
  , testCase "monitor: disassemble a halt" $
      assertDemoIO "demos/12_monitor.s" 2000000
        ":8000 ffffffff 0 0 0\ndi 8000 4\nq\n"
        "ULQ monitor. ? for help.\n> > 00008000:  ffffffff 00000000 00000000 00000000      (0xffffffff, zero, zero, zero)\n> "
  , testCase "monitor: disassemble inc/dec/jmp" $
      assertDemoIO "demos/12_monitor.s" 2000000
        ":9000 6 6 4 9004\n:9004 6 6 5 9008\n:9008 0 0 0 8000\ndi 9000 c\nq\n"
        "ULQ monitor. ? for help.\n> > > > 00009000:  00000006 00000006 00000004 00009004*     (tmp1, tmp1, neg1, 0x00009004)\n00009004:  00000006 00000006 00000005 00009008*     (tmp1, tmp1, one, 0x00009008)\n00009008:  00000000 00000000 00000000 00008000      (zero, zero, zero, 0x00008000)\n> "
  ]
