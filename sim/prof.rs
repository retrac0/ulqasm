// prof.rs — profiling OISC-32 simulator.
//
// Same semantics as sim.rs but: flat Vec memory (fast), a per-PC execution
// histogram, and a total cycle count. Writes the histogram to a file
// (--hist PATH, default prof.hist) as "pc count" lines for nonzero buckets.
//
// Build: rustc -C opt-level=3 prof.rs -o prof

use std::env;
use std::fs;
use std::io::{self, Read, Write};
use std::process;

const HALT_ADDR: i32 = -1i32;
const UART_CHAR_OUT_ADDR: i32 = -6i32;
const UART_OUT_READY_ADDR: i32 = -5i32;
const UART_CHAR_IN_ADDR: i32 = -4i32;
const UART_IN_READY_ADDR: i32 = -3i32;

struct Sim {
    mem: Vec<i32>,
    pc: i32,
    cycles: u64,
    max_cycles: u64,
    hist: Vec<u64>,
    input: Vec<u8>,
    in_pos: usize,
}

impl Sim {
    fn new(words: Vec<i32>, max_cycles: u64, input: Vec<u8>) -> Self {
        // Generous flat space; addresses used by lisp fit under 0x100000.
        let mut mem = vec![0i32; 0x100000];
        for (i, w) in words.into_iter().enumerate() {
            mem[i] = w;
        }
        Sim {
            mem,
            pc: 0,
            cycles: 0,
            max_cycles,
            hist: vec![0u64; 0x4000],
            input,
            in_pos: 0,
        }
    }

    #[inline(always)]
    fn rd_mem(&self, addr: i32) -> i32 {
        let a = addr as usize;
        if a < self.mem.len() {
            unsafe { *self.mem.get_unchecked(a) }
        } else {
            0
        }
    }

    #[inline(always)]
    fn rd_operand(&mut self, addr: i32) -> i32 {
        match addr {
            UART_CHAR_OUT_ADDR => 0,
            UART_OUT_READY_ADDR => 1,
            UART_CHAR_IN_ADDR => {
                if self.in_pos < self.input.len() {
                    let b = self.input[self.in_pos];
                    self.in_pos += 1;
                    b as i32
                } else {
                    0
                }
            }
            UART_IN_READY_ADDR => {
                if self.in_pos < self.input.len() {
                    1
                } else {
                    0
                }
            }
            _ => self.rd_mem(addr),
        }
    }

    #[inline(always)]
    fn wr(&mut self, addr: i32, val: i32) {
        match addr {
            UART_CHAR_OUT_ADDR => {
                let b = val as u8;
                let mut out = io::stdout();
                let _ = out.write_all(&[b]);
            }
            UART_OUT_READY_ADDR | UART_CHAR_IN_ADDR | UART_IN_READY_ADDR => {}
            _ => {
                let a = addr as usize;
                if a < self.mem.len() {
                    unsafe {
                        *self.mem.get_unchecked_mut(a) = val;
                    }
                }
            }
        }
    }

    fn run(&mut self) -> bool {
        loop {
            if self.cycles >= self.max_cycles {
                return false;
            }
            let pc = self.pc;
            let d = self.rd_mem(pc);
            if d == HALT_ADDR {
                return true;
            }
            let a = self.rd_mem(pc + 1);
            let b = self.rd_mem(pc + 2);
            let n = self.rd_mem(pc + 3);

            let pcu = pc as usize;
            if pcu < self.hist.len() {
                unsafe {
                    *self.hist.get_unchecked_mut(pcu) += 1;
                }
            }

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
        let mut s = String::new();
        for (pc, &c) in self.hist.iter().enumerate() {
            if c > 0 {
                s.push_str(&format!("{} {}\n", pc, c));
            }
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
        eprintln!("usage: prof <binary.bin> [--maxcycles N] [--hist PATH]");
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
