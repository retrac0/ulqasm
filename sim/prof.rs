// prof.rs — profiling OISC-32 simulator.
//
// Same memory map and semantics as sim.rs (ROM / RAM / IO with a 16550-like
// UART) but: a per-PC execution histogram and a total cycle count. UART input
// is the whole of stdin, read up front. Writes the histogram to a file
// (--hist PATH, default prof.hist) as "pc count" lines for nonzero buckets.
//
// Build: rustc -C opt-level=3 prof.rs -o prof

use std::collections::HashMap;
use std::env;
use std::fs;
use std::io::{self, Read, Write};
use std::process;

const ROM_BASE: u32 = 0x0000_0000;
const ROM_WORDS: usize = 0x10_0000;
const RAM_BASE: u32 = 0x4000_0000;
const RAM_WORDS: usize = 0x40_0000;
const IO_BASE: u32 = 0x8000_0000;

const HALT_ADDR: u32 = 0x8000_0000;
const UART_BASE: u32 = 0x8000_1000;
const UART_NREGS: u32 = 8;
const UART_RBR_THR: u32 = 0;
const UART_LSR: u32 = 5;
const LSR_DR: i32 = 0x01;
const LSR_THRE: i32 = 0x20;
const LSR_TEMT: i32 = 0x40;

enum Region {
    Rom(usize),
    Ram(usize),
    Io(u32),
    Unmapped,
}

#[inline(always)]
fn decode(addr: u32) -> Region {
    if (addr - ROM_BASE) < ROM_WORDS as u32 {
        Region::Rom((addr - ROM_BASE) as usize)
    } else if addr >= RAM_BASE && (addr - RAM_BASE) < RAM_WORDS as u32 {
        Region::Ram((addr - RAM_BASE) as usize)
    } else if addr >= IO_BASE {
        Region::Io(addr)
    } else {
        Region::Unmapped
    }
}

struct Sim {
    rom: Vec<i32>,
    ram: Vec<i32>,
    uart_regs: [i32; UART_NREGS as usize],
    pc: u32,
    cycles: u64,
    max_cycles: u64,
    hist: HashMap<u32, u64>,
    input: Vec<u8>,
    in_pos: usize,
}

impl Sim {
    fn new(rom_image: Vec<i32>, max_cycles: u64, input: Vec<u8>) -> Self {
        let mut rom = vec![0i32; ROM_WORDS];
        let n = rom_image.len().min(ROM_WORDS);
        rom[..n].copy_from_slice(&rom_image[..n]);
        Sim {
            rom,
            ram: vec![0i32; RAM_WORDS],
            uart_regs: [0i32; UART_NREGS as usize],
            pc: 0,
            cycles: 0,
            max_cycles,
            hist: HashMap::new(),
            input,
            in_pos: 0,
        }
    }

    #[inline(always)]
    fn rd_mem(&self, addr: u32) -> i32 {
        match decode(addr) {
            Region::Rom(i) => unsafe { *self.rom.get_unchecked(i) },
            Region::Ram(i) => unsafe { *self.ram.get_unchecked(i) },
            _ => 0,
        }
    }

    #[inline(always)]
    fn rd_operand(&mut self, addr: u32) -> i32 {
        match decode(addr) {
            Region::Rom(i) => unsafe { *self.rom.get_unchecked(i) },
            Region::Ram(i) => unsafe { *self.ram.get_unchecked(i) },
            Region::Io(a) => self.io_read(a),
            Region::Unmapped => 0,
        }
    }

    #[inline(always)]
    fn io_read(&mut self, addr: u32) -> i32 {
        if addr >= UART_BASE && (addr - UART_BASE) < UART_NREGS {
            match addr - UART_BASE {
                UART_RBR_THR => {
                    if self.in_pos < self.input.len() {
                        let b = self.input[self.in_pos];
                        self.in_pos += 1;
                        b as i32
                    } else {
                        0
                    }
                }
                UART_LSR => {
                    let dr = if self.in_pos < self.input.len() {
                        LSR_DR
                    } else {
                        0
                    };
                    LSR_THRE | LSR_TEMT | dr
                }
                off => self.uart_regs[off as usize],
            }
        } else {
            0
        }
    }

    #[inline(always)]
    fn wr(&mut self, addr: u32, val: i32) {
        match decode(addr) {
            Region::Ram(i) => unsafe {
                *self.ram.get_unchecked_mut(i) = val;
            },
            Region::Rom(_) => {}
            Region::Io(a) => self.io_write(a, val),
            Region::Unmapped => {}
        }
    }

    #[inline(always)]
    fn io_write(&mut self, addr: u32, val: i32) {
        if addr >= UART_BASE && (addr - UART_BASE) < UART_NREGS {
            match addr - UART_BASE {
                UART_RBR_THR => {
                    let mut out = io::stdout();
                    let _ = out.write_all(&[val as u8]);
                }
                UART_LSR => {}
                off => self.uart_regs[off as usize] = val,
            }
        }
    }

    fn run(&mut self) -> bool {
        loop {
            if self.cycles >= self.max_cycles {
                return false;
            }
            let pc = self.pc;
            let d = self.rd_mem(pc) as u32;
            if d == HALT_ADDR {
                return true;
            }
            let a = self.rd_mem(pc.wrapping_add(1)) as u32;
            let b = self.rd_mem(pc.wrapping_add(2)) as u32;
            let n = self.rd_mem(pc.wrapping_add(3)) as u32;

            *self.hist.entry(pc).or_insert(0) += 1;

            let va = self.rd_operand(a);
            let vb = self.rd_operand(b);
            let result = va.wrapping_sub(vb);
            self.wr(d, result);
            let branch = (va as u32) <= (vb as u32);
            self.pc = if branch { n } else { pc.wrapping_add(4) };
            self.cycles += 1;
        }
    }

    fn write_hist(&self, path: &str) {
        let mut keys: Vec<u32> = self.hist.keys().copied().collect();
        keys.sort_unstable();
        let mut s = String::new();
        for pc in keys {
            s.push_str(&format!("{} {}\n", pc, self.hist[&pc]));
        }
        let _ = fs::write(path, s);
    }
}

fn load_binary(path: &str) -> Result<Vec<i32>, String> {
    let data = fs::read(path).map_err(|e| format!("{}: {}", path, e))?;
    let words = data
        .chunks(4)
        .map(|c| {
            let b = [
                *c.get(0).unwrap_or(&0),
                *c.get(1).unwrap_or(&0),
                *c.get(2).unwrap_or(&0),
                *c.get(3).unwrap_or(&0),
            ];
            i32::from_le_bytes(b)
        })
        .collect();
    Ok(words)
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let mut filename: Option<&str> = None;
    let mut max_cycles: u64 = u64::MAX;
    let mut hist_path = "prof.hist".to_string();

    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--maxcycles" => {
                i += 1;
                max_cycles = args[i].parse().unwrap();
            }
            "--hist" => {
                i += 1;
                hist_path = args[i].clone();
            }
            arg => filename = Some(arg),
        }
        i += 1;
    }

    let filename = filename.unwrap_or_else(|| {
        eprintln!("usage: prof <rom.bin> [--maxcycles N] [--hist PATH]");
        process::exit(1);
    });

    let words = load_binary(filename).unwrap_or_else(|e| {
        eprintln!("prof: {}", e);
        process::exit(1);
    });

    // Read all of stdin up front as the UART input buffer.
    let mut input = Vec::new();
    let _ = io::stdin().read_to_end(&mut input);

    let mut sim = Sim::new(words, max_cycles, input);
    let halted = sim.run();
    let _ = io::stdout().flush();
    sim.write_hist(&hist_path);
    eprintln!(
        "prof: {} after {} cycles; histogram -> {}",
        if halted { "halted" } else { "maxcycles" },
        sim.cycles,
        hist_path
    );
}
