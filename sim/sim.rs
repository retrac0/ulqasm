// sim.rs — OISC-32 simulator
//
// Machine: mem[d] = mem[a] - mem[b]; if mem[a] <= mem[b] (zero or borrow): pc = n else: pc += 4
// All addresses are 32-bit values.
//
// MMIO (top of 32-bit address space):
//   0xFFFFFFFF : halt        — write D=halt to terminate cleanly
//   0xFFFFFFFA : char out    — write low byte to stdout
//   0xFFFFFFFB : out ready   — read returns 1 (stdout always ready)
//   0xFFFFFFFC : char in     — read consumes & returns next stdin byte (blocking)
//   0xFFFFFFFD : in ready    — read returns 1 if stdin has a byte, else 0
//
// Usage: sim <binary.bin> [--maxcycles N] [--dump]
//
// Build: rustc sim.rs -o sim

use std::collections::HashMap;
use std::env;
use std::fs;
use std::io::{self, Read, Write};
use std::process;

const HALT_ADDR:           i32 = -1i32;  // 0xFFFFFFFF
const UART_CHAR_OUT_ADDR:  i32 = -6i32;  // 0xFFFFFFFA
const UART_OUT_READY_ADDR: i32 = -5i32;  // 0xFFFFFFFB
const UART_CHAR_IN_ADDR:   i32 = -4i32;  // 0xFFFFFFFC
const UART_IN_READY_ADDR:  i32 = -3i32;  // 0xFFFFFFFD

struct Sim {
    mem: HashMap<i32, i32>,
    pc: i32,
    cycles: u64,
    max_cycles: u64,
}

impl Sim {
    fn new(words: Vec<i32>, max_cycles: u64) -> Self {
        let mut mem = HashMap::new();
        for (i, w) in words.into_iter().enumerate() {
            mem.insert(i as i32, w);
        }
        Sim { mem, pc: 0, cycles: 0, max_cycles }
    }

    fn rd(&self, addr: i32) -> i32 {
        match addr {
            UART_CHAR_OUT_ADDR  => 0,
            UART_OUT_READY_ADDR => 1,
            UART_CHAR_IN_ADDR   => read_stdin_byte() as i32,
            UART_IN_READY_ADDR  => if stdin_has_byte() { 1 } else { 0 },
            _ => *self.mem.get(&addr).unwrap_or(&0),
        }
    }

    fn wr(&mut self, addr: i32, val: i32) {
        match addr {
            UART_CHAR_OUT_ADDR => {
                let ch = (val as u8) as char;
                print!("{}", ch);
                let _ = io::stdout().flush();
            }
            UART_OUT_READY_ADDR => {}  // read-only
            UART_CHAR_IN_ADDR   => {}  // read-only
            UART_IN_READY_ADDR  => {}  // read-only
            _ => {
                self.mem.insert(addr, val);
            }
        }
    }

    fn run(&mut self) -> RunResult {
        loop {
            if self.cycles >= self.max_cycles {
                return RunResult::MaxCycles;
            }
            let d = self.rd(self.pc);
            let a = self.rd(self.pc + 1);
            let b = self.rd(self.pc + 2);
            let n = self.rd(self.pc + 3);

            if d == HALT_ADDR {
                return RunResult::Halted;
            }

            let va = self.rd(a);
            let vb = self.rd(b);
            let result = va.wrapping_sub(vb);
            self.wr(d, result);
            self.pc = if (va as u32) <= (vb as u32) { n } else { self.pc.wrapping_add(4) };
            self.cycles += 1;
        }
    }

    fn dump(&self) {
        let mut pairs: Vec<(i32, i32)> = self
            .mem
            .iter()
            .filter(|(&a, _)| a >= 0)
            .map(|(&a, &v)| (a, v))
            .collect();
        pairs.sort_by_key(|&(a, _)| a);
        for (addr, val) in pairs {
            println!("{} {}", addr, val);
        }
    }
}

enum RunResult {
    Halted,
    MaxCycles,
}

// Blocking read of one byte from stdin. Returns 0 on EOF or error.
fn read_stdin_byte() -> u8 {
    let mut buf = [0u8; 1];
    match io::stdin().lock().read_exact(&mut buf) {
        Ok(()) => buf[0],
        Err(_) => 0,
    }
}

fn stdin_has_byte() -> bool {
    #[cfg(unix)]
    {
        use std::os::unix::io::AsRawFd;
        use select_ffi::{FdSet, Timeval};
        let fd = io::stdin().as_raw_fd();
        unsafe {
            let mut rfds: FdSet = std::mem::zeroed();
            fd_set(&mut rfds, fd);
            let mut tv = Timeval { tv_sec: 0, tv_usec: 0 };
            let ret = select(fd + 1, &mut rfds, std::ptr::null_mut(), std::ptr::null_mut(), &mut tv);
            ret > 0
        }
    }
    #[cfg(not(unix))]
    { false }
}

fn load_binary(path: &str) -> Result<Vec<i32>, String> {
    let data = fs::read(path).map_err(|e| format!("{}: {}", path, e))?;
    if data.len() % 4 != 0 {
        eprintln!("warning: {} has {} trailing byte(s) (not a multiple of 4)", path, data.len() % 4);
    }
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

// Minimal inline libc bindings for select(2) on Unix — avoids a Cargo dependency.
#[cfg(unix)]
mod select_ffi {
    pub const FD_SETSIZE: usize = 1024;

    #[repr(C)]
    pub struct FdSet {
        bits: [u64; FD_SETSIZE / 64],
    }

    impl FdSet {
        pub fn set(&mut self, fd: i32) {
            let fd = fd as usize;
            self.bits[fd / 64] |= 1u64 << (fd % 64);
        }
    }

    #[repr(C)]
    pub struct Timeval {
        pub tv_sec: i64,
        pub tv_usec: i64,
    }

    extern "C" {
        pub fn select(
            nfds: i32,
            readfds: *mut FdSet,
            writefds: *mut FdSet,
            exceptfds: *mut FdSet,
            timeout: *mut Timeval,
        ) -> i32;
    }
}

#[cfg(unix)]
use select_ffi::{FdSet, Timeval};

#[cfg(unix)]
fn fd_set(set: &mut FdSet, fd: i32) {
    set.set(fd);
}

#[cfg(unix)]
unsafe fn select(nfds: i32, r: *mut FdSet, w: *mut FdSet, e: *mut FdSet, tv: *mut Timeval) -> i32 {
    select_ffi::select(nfds, r, w, e, tv)
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let mut filename: Option<&str> = None;
    let mut max_cycles: u64 = u64::MAX;
    let mut do_dump = false;

    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--maxcycles" => {
                i += 1;
                if i >= args.len() {
                    eprintln!("sim: --maxcycles requires an argument");
                    process::exit(1);
                }
                max_cycles = args[i].parse().unwrap_or_else(|_| {
                    eprintln!("sim: invalid --maxcycles value: {}", args[i]);
                    process::exit(1);
                });
            }
            "--dump" => do_dump = true,
            "--help" | "-h" => {
                eprintln!("usage: sim <binary.bin> [--maxcycles N] [--dump]");
                process::exit(0);
            }
            arg => {
                if filename.is_some() {
                    eprintln!("sim: unexpected argument: {}", arg);
                    process::exit(1);
                }
                filename = Some(arg);
            }
        }
        i += 1;
    }

    let filename = filename.unwrap_or_else(|| {
        eprintln!("usage: sim <binary.bin> [--maxcycles N] [--dump]");
        process::exit(1);
    });

    let words = load_binary(filename).unwrap_or_else(|e| {
        eprintln!("sim: {}", e);
        process::exit(1);
    });

    let mut sim = Sim::new(words, max_cycles);
    match sim.run() {
        RunResult::Halted => {
            if do_dump {
                sim.dump();
            }
        }
        RunResult::MaxCycles => {
            eprintln!("sim: error: maxcycles {} reached without halt", max_cycles);
            if do_dump {
                sim.dump();
            }
            process::exit(1);
        }
    }
}
