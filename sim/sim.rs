// sim.rs — OISC-32 simulator with a ROM / RAM / IO memory map.
//
// Machine: mem[d] = mem[a] - mem[b]; if mem[a] <= mem[b] (zero or borrow): pc = n else: pc += 4
// All addresses are 32-bit values, decoded as unsigned (u32).
//
// Memory map (word-addressed — each address selects one 32-bit word):
//   ROM : 0x0000_0000 .. 0x000F_FFFF   1 megaword, read-only (writes ignored)
//   RAM : 0x4000_0000 .. 0x403F_FFFF   4 megaword, read-write
//   IO  : 0x8000_0000 ..               device page
//
// IO devices:
//   0x8000_0000 : halt        — write D=halt to terminate cleanly
//   0x8000_1000 : 16550-like UART (functional subset), word-offset registers:
//       +0 THR (write) / RBR (read)    transmit / receive data
//       +1 IER   +2 IIR/FCR   +3 LCR   +4 MCR   +6 MSR   +7 SCR  (inert)
//       +5 LSR (read): bit0 DR (rx byte ready), bit5 THRE, bit6 TEMT
//          (THRE/TEMT are always set — the simulated transmitter never stalls)
//
// On reset pc = 0, so execution begins in ROM. The ROM boot stub copies its
// payload into RAM and jumps there.
//
// Usage: sim <rom.bin> [--maxcycles N] [--dump] [--trace] [--trace-limit N]
//
// Build: make -C sim   (rustc -C opt-level=3 sim.rs -o sim)

use std::env;
use std::fs;
use std::io::{self, IsTerminal, Read, Write};
use std::process;

// --- memory map (word addresses) ---
const ROM_BASE: u32 = 0x0000_0000;
const ROM_WORDS: usize = 0x10_0000; // 1 MW
const RAM_BASE: u32 = 0x4000_0000;
const RAM_WORDS: usize = 0x40_0000; // 4 MW
const IO_BASE: u32 = 0x8000_0000;

// --- IO registers ---
const HALT_ADDR: u32 = 0x8000_0000;
const UART_BASE: u32 = 0x8000_1000;
const UART_NREGS: u32 = 8;
// 16550 register offsets.
const UART_RBR_THR: u32 = 0; // read: RBR (rx), write: THR (tx)
const UART_LSR: u32 = 5; // line status register
// LSR bits.
const LSR_DR: i32 = 0x01; // data ready (rx byte available)
const LSR_THRE: i32 = 0x20; // transmit holding register empty
const LSR_TEMT: i32 = 0x40; // transmitter empty

enum Region {
    Rom(usize),
    Ram(usize),
    Io(u32),
    Unmapped,
}

#[inline(always)]
fn decode(addr: u32) -> Region {
    if addr >= ROM_BASE && (addr - ROM_BASE) < ROM_WORDS as u32 {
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
    // Two flat backing stores, indexed by (addr - base). The IO page is decoded
    // procedurally. A flat Vec per region keeps the per-access cost to one
    // bounds-checked index, which dominates wall-clock time in the hot loop.
    rom: Vec<i32>,
    ram: Vec<i32>,
    // 16550 register file for the inert registers (IER/FCR/LCR/MCR/MSR/SCR);
    // RBR/THR and LSR are handled specially.
    uart_regs: [i32; UART_NREGS as usize],
    pc: u32,
    cycles: u64,
    max_cycles: u64,
    rom_writes: u64, // count of (ignored) writes into the ROM window
    trace: bool,
    trace_limit: Option<u64>,
    trace_count: u64,
    // Buffered stdout: flushed on halt / maxcycles / before each blocking read.
    out: io::BufWriter<io::Stdout>,
    // Flush after each UART write only when stdout is a TTY (interactive REPL).
    // Piped / redirected runs batch output until halt — avoids a flush syscall
    // per character, which made Mandelbrot ~100× slower than the cycle count.
    stream_out: bool,
}

impl Sim {
    fn new(rom_image: Vec<i32>, max_cycles: u64, trace: bool, trace_limit: Option<u64>) -> Self {
        let mut rom = vec![0i32; ROM_WORDS];
        let n = rom_image.len().min(ROM_WORDS);
        rom[..n].copy_from_slice(&rom_image[..n]);
        if rom_image.len() > ROM_WORDS {
            eprintln!(
                "sim: warning: ROM image is {} words; truncated to {} (ROM size)",
                rom_image.len(),
                ROM_WORDS
            );
        }
        Sim {
            rom,
            ram: vec![0i32; RAM_WORDS],
            uart_regs: [0i32; UART_NREGS as usize],
            pc: 0,
            cycles: 0,
            max_cycles,
            rom_writes: 0,
            trace,
            trace_limit,
            trace_count: 0,
            out: io::BufWriter::new(io::stdout()),
            stream_out: io::stdout().is_terminal(),
        }
    }

    // Plain memory read (no IO side effects). Used for instruction fetch and for
    // the D field. Unmapped / IO addresses read as 0 here; operand reads that
    // need device input go through rd_operand.
    #[inline(always)]
    fn rd_mem(&self, addr: u32) -> i32 {
        match decode(addr) {
            Region::Rom(i) => unsafe { *self.rom.get_unchecked(i) },
            Region::Ram(i) => unsafe { *self.ram.get_unchecked(i) },
            _ => 0,
        }
    }

    // Operand read: like rd_mem but with UART receive side effects.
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
                    // Flush pending output so prompts appear before we block.
                    let _ = self.out.flush();
                    read_stdin_byte() as i32
                }
                UART_LSR => {
                    let dr = if stdin_has_byte() { LSR_DR } else { 0 };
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
            Region::Rom(_) => {
                // ROM is read-only on real hardware: writes are dropped.
                self.rom_writes = self.rom_writes.saturating_add(1);
            }
            Region::Io(a) => self.io_write(a, val),
            Region::Unmapped => {}
        }
    }

    #[inline(always)]
    fn io_write(&mut self, addr: u32, val: i32) {
        if addr >= UART_BASE && (addr - UART_BASE) < UART_NREGS {
            match addr - UART_BASE {
                UART_RBR_THR => {
                    let _ = self.out.write_all(&[val as u8]);
                    if self.stream_out {
                        let _ = self.out.flush();
                    }
                }
                UART_LSR => {} // status register: writes ignored
                off => self.uart_regs[off as usize] = val,
            }
        }
        // HALT_ADDR writes are caught as the D field in the run loop; a stray
        // write here (without D=halt) is simply dropped.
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

    #[allow(clippy::too_many_arguments)]
    fn trace_step(
        &mut self,
        d: u32,
        a: u32,
        b: u32,
        n: u32,
        va: i32,
        vb: i32,
        res: i32,
        branch: bool,
        pc_next: u32,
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

    fn trace_halt(&mut self, d: u32) {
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
            let d = self.rd_mem(pc) as u32;

            if d == HALT_ADDR {
                self.trace_halt(d);
                let _ = self.out.flush();
                return RunResult::Halted;
            }

            let a = self.rd_mem(pc.wrapping_add(1)) as u32;
            let b = self.rd_mem(pc.wrapping_add(2)) as u32;
            let n = self.rd_mem(pc.wrapping_add(3)) as u32;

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
                if is_uart_rx(a) {
                    notes.push(uart_in_note(va));
                }
                if is_uart_rx(b) {
                    notes.push(uart_in_note(vb));
                }
                if is_uart_tx(d) {
                    notes.push(format!("uart_out='{}'", esc_byte(result as u8)));
                }
                self.trace_step(d, a, b, n, va, vb, result, branch, pc_next, &notes);
            }
            self.pc = pc_next;
            self.cycles += 1;
        }
    }

    fn dump(&self) {
        // Print every mapped address with a nonzero value, in order: ROM first,
        // then RAM. (Consumers of --dump only inspect specific addresses and
        // treat absent ones as zero, so omitting zeros is equivalent.)
        let mut out = io::BufWriter::new(io::stdout());
        for (i, &val) in self.rom.iter().enumerate() {
            if val != 0 {
                let _ = writeln!(out, "{} {}", ROM_BASE as usize + i, val);
            }
        }
        for (i, &val) in self.ram.iter().enumerate() {
            if val != 0 {
                let _ = writeln!(out, "{} {}", RAM_BASE as usize + i, val);
            }
        }
    }
}

enum RunResult {
    Halted,
    MaxCycles,
}

#[inline(always)]
fn is_uart_rx(addr: u32) -> bool {
    addr == UART_BASE + UART_RBR_THR
}

#[inline(always)]
fn is_uart_tx(addr: u32) -> bool {
    addr == UART_BASE + UART_RBR_THR
}

fn uart_in_note(v: i32) -> String {
    if v == 0 {
        "uart_in=0(EOF)".to_string()
    } else {
        format!("uart_in={}('{}')", v, esc_byte(v as u8))
    }
}

fn fmt_addr(a: u32) -> String {
    if a == HALT_ADDR {
        "halt".to_string()
    } else if a >= UART_BASE && (a - UART_BASE) < UART_NREGS {
        match a - UART_BASE {
            UART_RBR_THR => "uart_data".to_string(),
            UART_LSR => "uart_lsr".to_string(),
            off => format!("uart_r{}", off),
        }
    } else if a >= RAM_BASE && (a - RAM_BASE) < RAM_WORDS as u32 {
        // RAM addresses print as RAM_BASE + offset for readability.
        format!("ram+0x{:x}", a - RAM_BASE)
    } else if a < ROM_WORDS as u32 {
        a.to_string()
    } else {
        format!("0x{:x}", a)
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
        use select_ffi::{FdSet, Timeval};
        use std::os::unix::io::AsRawFd;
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
    eprintln!("usage: sim <rom.bin> [--maxcycles N] [--dump] [--trace] [--trace-limit N]");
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
            // Accept --rom <file> as an explicit spelling of the positional arg.
            "--rom" => {
                i += 1;
                if i >= args.len() {
                    eprintln!("sim: --rom requires an argument");
                    process::exit(1);
                }
                filename = Some(&args[i]);
            }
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
