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
// Usage: sim <binary.bin> [--maxcycles N] [--dump] [--trace] [--trace-limit N]
//
// Build: make -C sim   (rustc -C opt-level=3 sim.rs -o sim)

use std::env;
use std::fs;
use std::io::{self, Read, Write};
use std::process;

const HALT_ADDR: i32 = -1i32; // 0xFFFFFFFF
const UART_CHAR_OUT_ADDR: i32 = -6i32; // 0xFFFFFFFA
const UART_OUT_READY_ADDR: i32 = -5i32; // 0xFFFFFFFB
const UART_CHAR_IN_ADDR: i32 = -4i32; // 0xFFFFFFFC
const UART_IN_READY_ADDR: i32 = -3i32; // 0xFFFFFFFD

// Initial flat-memory size in words (grows on demand for higher writes). The
// Lisp interpreter's map tops out at 0xFFFFF, so this covers it without growth.
const INIT_MEM_WORDS: usize = 0x100000;

struct Sim {
    // Flat word-addressed memory. Index == address for all non-negative
    // addresses; the four negative (MMIO) addresses are handled specially in
    // rd_operand/wr and never touch this Vec. A flat Vec replaces the old
    // HashMap<i32,i32>: it removes a hash per access (~7 per instruction),
    // which dominated wall-clock time.
    mem: Vec<i32>,
    pc: i32,
    cycles: u64,
    max_cycles: u64,
    trace: bool,
    trace_limit: Option<u64>,
    trace_count: u64,
    // Buffered stdout: flushed on halt / maxcycles / before each blocking read.
    out: io::BufWriter<io::Stdout>,
}

impl Sim {
    fn new(words: Vec<i32>, max_cycles: u64, trace: bool, trace_limit: Option<u64>) -> Self {
        let mut mem = vec![0i32; INIT_MEM_WORDS.max(words.len())];
        mem[..words.len()].copy_from_slice(&words);
        Sim {
            mem,
            pc: 0,
            cycles: 0,
            max_cycles,
            trace,
            trace_limit,
            trace_count: 0,
            out: io::BufWriter::new(io::stdout()),
        }
    }

    #[inline(always)]
    fn rd_mem(&self, addr: i32) -> i32 {
        let a = addr as usize;
        // Non-negative in-range addresses hit the flat array. Out-of-range
        // (including all negative MMIO addresses) read as 0, matching the old
        // HashMap default. MMIO reads go through rd_operand, not here.
        if a < self.mem.len() {
            unsafe { *self.mem.get_unchecked(a) }
        } else {
            0
        }
    }

    #[inline(always)]
    fn rd_operand(&mut self, addr: i32) -> i32 {
        // Fast path: ordinary memory (addr >= 0). MMIO addresses are negative.
        if addr >= 0 {
            return self.rd_mem(addr);
        }
        match addr {
            UART_CHAR_OUT_ADDR => 0,
            UART_OUT_READY_ADDR => 1,
            UART_CHAR_IN_ADDR => {
                // Flush pending output so prompts appear before we block.
                let _ = self.out.flush();
                read_stdin_byte() as i32
            }
            UART_IN_READY_ADDR => {
                if stdin_has_byte() {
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
        if addr >= 0 {
            let a = addr as usize;
            if a >= self.mem.len() {
                self.mem.resize(a + 1, 0);
            }
            unsafe {
                *self.mem.get_unchecked_mut(a) = val;
            }
            return;
        }
        match addr {
            UART_CHAR_OUT_ADDR => {
                let _ = self.out.write_all(&[val as u8]);
                // Flush immediately so interactive / piped runs show output as
                // the guest program emits it. Without this, Mandelbrot (and
                // anything else that only writes, never reads) batches the
                // entire image until halt. Reader-driven define echoes still
                // appeared incrementally because UART in reads flush first.
                let _ = self.out.flush();
            }
            // The other MMIO addresses ignore writes.
            _ => {}
        }
    }

    fn should_trace(&self) -> bool {
        if !self.trace {
            return false;
        }
        match self.trace_limit {
            None => true,
            Some(lim) => self.trace_count < lim,
        }
    }

    fn trace_step(
        &mut self,
        d: i32,
        a: i32,
        b: i32,
        n: i32,
        va: i32,
        vb: i32,
        res: i32,
        branch: bool,
        pc_next: i32,
        notes: &[String],
    ) {
        if !self.should_trace() {
            return;
        }
        let br = if branch { "br" } else { "seq" };
        let extra = if notes.is_empty() {
            String::new()
        } else {
            format!("  {}", notes.join(" "))
        };
        eprintln!(
            "{:>6} pc={} [d={} a={} b={} n={}] va={} vb={} res={} {} -> {}{}",
            self.cycles,
            fmt_addr(self.pc),
            fmt_addr(d),
            fmt_addr(a),
            fmt_addr(b),
            fmt_addr(n),
            va,
            vb,
            res,
            br,
            fmt_addr(pc_next),
            extra
        );
        self.trace_count += 1;
    }

    fn trace_halt(&mut self, d: i32) {
        if !self.should_trace() {
            return;
        }
        eprintln!(
            "{:>6} pc={} [d={} a=0 b=0 n=0] halt",
            self.cycles,
            fmt_addr(self.pc),
            fmt_addr(d)
        );
        self.trace_count += 1;
    }

    fn run(&mut self) -> RunResult {
        loop {
            if self.cycles >= self.max_cycles {
                let _ = self.out.flush();
                return RunResult::MaxCycles;
            }
            let pc = self.pc;
            let d = self.rd_mem(pc);

            if d == HALT_ADDR {
                self.trace_halt(d);
                let _ = self.out.flush();
                return RunResult::Halted;
            }

            let a = self.rd_mem(pc + 1);
            let b = self.rd_mem(pc + 2);
            let n = self.rd_mem(pc + 3);

            let va = self.rd_operand(a);
            let vb = self.rd_operand(b);
            let result = va.wrapping_sub(vb);
            self.wr(d, result);
            let branch = (va as u32) <= (vb as u32);
            let pc_next = if branch { n } else { pc.wrapping_add(4) };

            if self.should_trace() {
                // Trace-note construction is kept off the hot path: it only
                // runs when tracing is enabled.
                let mut notes: Vec<String> = Vec::new();
                if a == UART_CHAR_IN_ADDR {
                    notes.push(if va == 0 {
                        "uart_in=0(EOF)".to_string()
                    } else {
                        format!("uart_in={}('{}')", va, esc_byte(va as u8))
                    });
                }
                if b == UART_CHAR_IN_ADDR {
                    notes.push(if vb == 0 {
                        "uart_in=0(EOF)".to_string()
                    } else {
                        format!("uart_in={}('{}')", vb, esc_byte(vb as u8))
                    });
                }
                if d == UART_CHAR_OUT_ADDR {
                    notes.push(format!("uart_out='{}'", esc_byte(result as u8)));
                }
                self.trace_step(d, a, b, n, va, vb, result, branch, pc_next, &notes);
            }
            self.pc = pc_next;
            self.cycles += 1;
        }
    }

    fn dump(&self) {
        // Print every non-negative address with a nonzero value, in order.
        // (The old HashMap also retained zero-valued program words, but the
        // consumers of --dump only inspect specific addresses and treat absent
        // ones as zero, so omitting zeros is equivalent.)
        let mut out = io::BufWriter::new(io::stdout());
        for (addr, &val) in self.mem.iter().enumerate() {
            if val != 0 {
                let _ = writeln!(out, "{} {}", addr, val);
            }
        }
    }
}

enum RunResult {
    Halted,
    MaxCycles,
}

fn fmt_addr(a: i32) -> String {
    if a == HALT_ADDR {
        "halt".to_string()
    } else if a == UART_CHAR_OUT_ADDR {
        "uart_out".to_string()
    } else if a == UART_OUT_READY_ADDR {
        "uart_out_ready".to_string()
    } else if a == UART_CHAR_IN_ADDR {
        "uart_in".to_string()
    } else if a == UART_IN_READY_ADDR {
        "uart_in_ready".to_string()
    } else if a >= 0 && a < 0x10000 {
        a.to_string()
    } else {
        format!("0x{:x}", a as u32)
    }
}

fn esc_byte(b: u8) -> String {
    let c = b as char;
    match c {
        '\n' => "\\n".to_string(),
        '\r' => "\\r".to_string(),
        '\t' => "\\t".to_string(),
        '\'' => "\\'".to_string(),
        '\\' => "\\\\".to_string(),
        c if c.is_ascii_graphic() => c.to_string(),
        _ => format!("\\x{:02x}", b),
    }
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
            let mut tv = Timeval {
                tv_sec: 0,
                tv_usec: 0,
            };
            let ret = select(
                fd + 1,
                &mut rfds,
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                &mut tv,
            );
            ret > 0
        }
    }
    #[cfg(not(unix))]
    {
        false
    }
}

fn load_binary(path: &str) -> Result<Vec<i32>, String> {
    let data = fs::read(path).map_err(|e| format!("{}: {}", path, e))?;
    if data.len() % 4 != 0 {
        eprintln!(
            "warning: {} has {} trailing byte(s) (not a multiple of 4)",
            path,
            data.len() % 4
        );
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

fn usage() {
    eprintln!("usage: sim <binary.bin> [--maxcycles N] [--dump] [--trace] [--trace-limit N]");
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let mut filename: Option<&str> = None;
    let mut max_cycles: u64 = u64::MAX;
    let mut do_dump = false;
    let mut do_trace = false;
    let mut trace_limit: Option<u64> = None;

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
            "--trace-limit" => {
                i += 1;
                if i >= args.len() {
                    eprintln!("sim: --trace-limit requires an argument");
                    process::exit(1);
                }
                trace_limit = Some(args[i].parse().unwrap_or_else(|_| {
                    eprintln!("sim: invalid --trace-limit value: {}", args[i]);
                    process::exit(1);
                }));
            }
            "--trace" => do_trace = true,
            "--dump" => do_dump = true,
            "--help" | "-h" => {
                usage();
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
        usage();
        process::exit(1);
    });

    let words = load_binary(filename).unwrap_or_else(|e| {
        eprintln!("sim: {}", e);
        process::exit(1);
    });

    let mut sim = Sim::new(words, max_cycles, do_trace, trace_limit);
    match sim.run() {
        RunResult::Halted => {
            if do_dump {
                sim.dump();
            }
        }
        RunResult::MaxCycles => {
            eprintln!(
                "sim: error: maxcycles {} reached without halt (trace showed {} steps)",
                max_cycles, sim.trace_count
            );
            if do_dump {
                sim.dump();
            }
            process::exit(1);
        }
    }
}
