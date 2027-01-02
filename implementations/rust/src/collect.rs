//! Scans a proc filesystem and aggregates PSS per program name.

use std::collections::HashMap;
use std::ffi::OsStr;
use std::error::Error;
use std::fmt;
use std::fs;
use std::io;
use std::num::NonZero;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};

use crate::parse::{self, ParseError};

/// Aggregate memory footprint of all processes sharing a name.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Program {
    pub name: String,
    pub procs: usize,
    pub pss_kb: u64,
}

/// Result of one scan. `programs` is sorted by PSS descending, then name.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Report {
    pub programs: Vec<Program>,
    /// Sum of PSS over `programs`.
    pub used_kb: u64,
    /// MemTotal from meminfo.
    pub total_kb: u64,
    /// Processes that vanished or could not be read.
    pub skipped: usize,
}

/// One process, for the TUI tree view. The program scan aggregates these
/// by name and discards pid/ppid.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Process {
    pub pid: u32,
    pub ppid: u32,
    pub name: String,
    pub pss_kb: u64,
}

/// Presentation order. Selection (filter, top N) always happens by memory
/// first; this only reorders what is shown. `Memory` is the scan order.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Sort {
    #[default]
    Memory,
    Name,
    Procs,
}

impl Sort {
    pub fn parse(s: &str) -> Result<Self, String> {
        match s {
            "memory" => Ok(Self::Memory),
            "name" => Ok(Self::Name),
            "procs" => Ok(Self::Procs),
            other => Err(format!("unknown sort {other:?} (expected memory, name, or procs)")),
        }
    }

    /// `programs` in presentation order: memory/procs descending (ties by
    /// memory descending, then name), name ascending case-insensitively.
    pub fn order(&self, programs: &[Program]) -> Vec<Program> {
        let mut out = programs.to_vec();
        match self {
            Self::Memory => {
                out.sort_by(|a, b| b.pss_kb.cmp(&a.pss_kb).then_with(|| a.name.cmp(&b.name)))
            }
            Self::Procs => out.sort_by(|a, b| {
                b.procs
                    .cmp(&a.procs)
                    .then_with(|| b.pss_kb.cmp(&a.pss_kb))
                    .then_with(|| a.name.cmp(&b.name))
            }),
            Self::Name => out.sort_by(|a, b| {
                a.name.to_lowercase().cmp(&b.name.to_lowercase()).then_with(|| a.name.cmp(&b.name))
            }),
        }
        out
    }
}

/// Failure to read or parse the global files. Per-process failures never
/// reach this type; they are counted in `Report::skipped`.
#[derive(Debug)]
pub enum ScanError {
    Io { path: PathBuf, source: io::Error },
    Parse { path: PathBuf, source: ParseError },
}

impl fmt::Display for ScanError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io { path, source } => write!(f, "read {}: {source}", path.display()),
            Self::Parse { path, source } => write!(f, "parse {}: {source}", path.display()),
        }
    }
}

impl Error for ScanError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            Self::Io { source, .. } => Some(source),
            Self::Parse { source, .. } => Some(source),
        }
    }
}

/// Reads `proc_root` (normally `/proc`): every numeric entry is a process,
/// and `meminfo` under it provides the total. Processes are read on one
/// thread per available core.
pub fn scan(proc_root: &Path) -> Result<Report, ScanError> {
    let threads = std::thread::available_parallelism().map_or(1, NonZero::get);
    scan_with_threads(proc_root, threads)
}

/// `scan` with an explicit worker count. The report does not depend on it.
fn scan_with_threads(proc_root: &Path, threads: usize) -> Result<Report, ScanError> {
    let meminfo_path = proc_root.join("meminfo");
    let meminfo = read_text(&meminfo_path)?;
    let total_kb = parse::mem_total(&meminfo)
        .map_err(|source| ScanError::Parse { path: meminfo_path, source })?;

    let entries = fs::read_dir(proc_root)
        .map_err(|source| ScanError::Io { path: proc_root.to_path_buf(), source })?;
    let mut pids = Vec::new();
    let mut skipped = 0;
    for entry in entries {
        // An entry that cannot be listed is a process we cannot inspect.
        let Ok(entry) = entry else {
            skipped += 1;
            continue;
        };
        if is_pid(&entry.file_name()) {
            pids.push(entry.path());
        }
    }

    let part = scan_parallel(&pids, threads);
    skipped += part.skipped;
    let mut programs: Vec<Program> = part.by_name.into_values().collect();
    programs.sort_by(|a, b| b.pss_kb.cmp(&a.pss_kb).then_with(|| a.name.cmp(&b.name)));
    let used_kb = programs.iter().map(|p| p.pss_kb).sum();

    Ok(Report { programs, used_kb, total_kb, skipped })
}

/// Reads `proc_root` (normally `/proc`) into one record per readable
/// process: pid, ppid (from `stat`), comm name, and PSS. Unreadable
/// processes are simply absent. Parallel like `scan`. Sorted by pid.
pub fn scan_processes(proc_root: &Path) -> Result<Vec<Process>, ScanError> {
    let entries = fs::read_dir(proc_root)
        .map_err(|source| ScanError::Io { path: proc_root.to_path_buf(), source })?;
    let mut pids = Vec::new();
    for entry in entries.flatten() {
        if is_pid(&entry.file_name()) {
            pids.push(entry.path());
        }
    }
    let threads = std::thread::available_parallelism().map_or(1, NonZero::get).clamp(1, pids.len().max(1));
    let next = AtomicUsize::new(0);
    let mut out: Vec<Process> = std::thread::scope(|scope| {
        let handles: Vec<_> = (0..threads)
            .map(|_| {
                scope.spawn(|| {
                    let mut mine = Vec::new();
                    loop {
                        let i = next.fetch_add(1, Ordering::Relaxed);
                        let Some(dir) = pids.get(i) else { break };
                        if let Some(p) = read_tree_process(dir) {
                            mine.push(p);
                        }
                    }
                    mine
                })
            })
            .collect();
        let mut all = Vec::new();
        for h in handles {
            match h.join() {
                Ok(mut mine) => all.append(&mut mine),
                Err(payload) => std::panic::resume_unwind(payload),
            }
        }
        all
    });
    out.sort_by_key(|p| p.pid);
    Ok(out)
}

/// Reads one process dir for the tree scan; `None` when any file is
/// unreadable or malformed (the process vanished, is a kernel thread, or
/// belongs to another user).
fn read_tree_process(dir: &Path) -> Option<Process> {
    let pid: u32 = dir.file_name()?.to_str()?.parse().ok()?;
    let rollup = fs::read_to_string(dir.join("smaps_rollup")).ok()?;
    let pss_kb = parse::smaps_rollup_pss(&rollup).ok()?;
    let comm = fs::read(dir.join("comm")).ok()?;
    let stat = fs::read_to_string(dir.join("stat")).ok()?;
    Some(Process {
        pid,
        ppid: parse::ppid(&stat).ok()?,
        name: parse::comm(&String::from_utf8_lossy(&comm)).to_owned(),
        pss_kb,
    })
}

/// Per-name totals and skip count for a set of processes. Partials from
/// disjoint slices merge into the same result as one serial pass.
#[derive(Default)]
struct Partial {
    by_name: HashMap<String, Program>,
    skipped: usize,
}

impl Partial {
    fn merge(&mut self, other: Partial) {
        self.skipped += other.skipped;
        for (name, p) in other.by_name {
            self.by_name
                .entry(name)
                .and_modify(|mine| {
                    mine.procs += p.procs;
                    mine.pss_kb += p.pss_kb;
                })
                .or_insert(p);
        }
    }
}

/// Pulls `pids` from a shared counter, one per thread, and merges the results.
/// A counter (not static chunks) matters: `smaps_rollup` cost varies hugely
/// per process (browsers have thousands of VMAs), and readdir order puts the
/// expensive processes in one chunk's tail.
fn scan_parallel(pids: &[PathBuf], threads: usize) -> Partial {
    let threads = threads.clamp(1, pids.len().max(1));
    if threads == 1 {
        return scan_slice(pids);
    }
    let next = AtomicUsize::new(0);
    std::thread::scope(|scope| {
        let handles: Vec<_> = (0..threads)
            .map(|_| {
                scope.spawn(|| {
                    let mut part = Partial::default();
                    loop {
                        let i = next.fetch_add(1, Ordering::Relaxed);
                        let Some(dir) = pids.get(i) else { break };
                        add_process(&mut part, dir);
                    }
                    part
                })
            })
            .collect();
        let mut total = Partial::default();
        for handle in handles {
            match handle.join() {
                Ok(part) => total.merge(part),
                Err(payload) => std::panic::resume_unwind(payload),
            }
        }
        total
    })
}

fn scan_slice(pids: &[PathBuf]) -> Partial {
    let mut part = Partial::default();
    for dir in pids {
        add_process(&mut part, dir);
    }
    part
}

fn add_process(part: &mut Partial, dir: &Path) {
    match read_process(dir) {
        ProcRead::Counted { name, pss_kb } => {
            let program = part.by_name.entry(name).or_insert_with_key(|name| Program {
                name: name.clone(),
                procs: 0,
                pss_kb: 0,
            });
            program.procs += 1;
            program.pss_kb += pss_kb;
        }
        // Kernel threads and zombies have no address space, so no Pss line.
        ProcRead::NoAddressSpace => {}
        ProcRead::Unreadable => part.skipped += 1,
    }
}

fn read_text(path: &Path) -> Result<String, ScanError> {
    fs::read_to_string(path).map_err(|source| ScanError::Io { path: path.to_path_buf(), source })
}

/// Outcome of reading one `/proc/<pid>` directory.
enum ProcRead {
    Counted { name: String, pss_kb: u64 },
    /// `smaps_rollup` is readable but has no `Pss:` line: a kernel thread or zombie.
    NoAddressSpace,
    /// A file is missing, unreadable, or malformed.
    Unreadable,
}

/// Linux errno for "No such process", which `/proc` returns for kernel threads
/// (no mm) and for processes that exited mid-scan.
const ESRCH: i32 = 3;

/// True when a `/proc` read failed because the process is gone or has no mm.
fn is_esrch(e: &io::Error) -> bool {
    e.raw_os_error() == Some(ESRCH)
}

/// Reads the comm name and PSS (kB) of one `/proc/<pid>` directory.
fn read_process(dir: &Path) -> ProcRead {
    // smaps_rollup first: a skipped process then costs one failed read.
    let rollup = match fs::read_to_string(dir.join("smaps_rollup")) {
        Ok(text) => text,
        Err(e) if is_esrch(&e) => return ProcRead::NoAddressSpace,
        Err(_) => return ProcRead::Unreadable,
    };
    let comm = match fs::read(dir.join("comm")) {
        Ok(comm) => comm,
        Err(e) if is_esrch(&e) => return ProcRead::NoAddressSpace,
        Err(_) => return ProcRead::Unreadable,
    };
    match parse::smaps_rollup_pss(&rollup) {
        Ok(pss_kb) => {
            let comm = String::from_utf8_lossy(&comm);
            ProcRead::Counted { name: parse::comm(&comm).to_owned(), pss_kb }
        }
        Err(ParseError::Missing { .. }) => ProcRead::NoAddressSpace,
        Err(_) => ProcRead::Unreadable,
    }
}

fn is_pid(name: &OsStr) -> bool {
    name.to_str()
        .is_some_and(|s| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit()))
}

impl Report {
    /// The first `limit` programs; `limit == 0` means all of them.
    pub fn top(&self, limit: usize) -> &[Program] {
        if limit == 0 || limit > self.programs.len() {
            &self.programs
        } else {
            &self.programs[..limit]
        }
    }

    /// `p`'s percentage of `used_kb`, or 0 when nothing is used.
    pub fn share(&self, p: &Program) -> f64 {
        if self.used_kb == 0 {
            0.0
        } else {
            p.pss_kb as f64 * 100.0 / self.used_kb as f64
        }
    }

    /// Keeps programs whose name contains `needle` (case-insensitive) and
    /// recomputes `used_kb` over the kept set. `total_kb` and `skipped` stay.
    pub fn filter(mut self, needle: &str) -> Self {
        let needle = needle.to_lowercase();
        self.programs.retain(|p| p.name.to_lowercase().contains(&needle));
        self.used_kb = self.programs.iter().map(|p| p.pss_kb).sum();
        self
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A fake proc tree under the system temp dir, removed on drop.
    struct FakeProc(PathBuf);

    impl FakeProc {
        fn new(tag: &str) -> Self {
            let dir = std::env::temp_dir().join(format!("psmem_rust-{}-{tag}", std::process::id()));
            let _ = fs::remove_dir_all(&dir);
            fs::create_dir_all(&dir).expect("create fake proc root");
            Self(dir)
        }

        fn write(&self, rel: &str, text: &str) {
            let path = self.0.join(rel);
            fs::create_dir_all(path.parent().expect("parent")).expect("create dir");
            fs::write(path, text).expect("write fixture");
        }

        fn process(&self, pid: u32, comm: &str, pss_kb: u64) {
            self.write(&format!("{pid}/comm"), &format!("{comm}\n"));
            self.write(
                &format!("{pid}/smaps_rollup"),
                &format!("Rss: {pss_kb} kB\nPss: {pss_kb} kB\n"),
            );
        }
    }

    impl Drop for FakeProc {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn fixture() -> FakeProc {
        let proc = FakeProc::new("scan");
        proc.write("meminfo", "MemTotal:  1000 kB\n");
        proc.process(100, "firefox", 300);
        proc.process(101, "firefox", 200);
        proc.process(102, "sh", 50);
        // Unreadable: smaps_rollup is a directory, so reading it fails.
        proc.write("103/comm", "ghost\n");
        fs::create_dir_all(proc.0.join("103/smaps_rollup")).expect("create dir");
        // Not a process directory: ignored, not counted as skipped.
        proc.write("self/comm", "me\n");
        proc.write("uptime", "1.0 2.0\n");
        proc
    }

    #[test]
    fn scan_aggregates_by_name_and_counts_skips() {
        let proc = fixture();
        let rep = scan(&proc.0).expect("scan");
        assert_eq!(rep.total_kb, 1000);
        assert_eq!(rep.used_kb, 550);
        assert_eq!(rep.skipped, 1);
        assert_eq!(
            rep.programs,
            vec![
                Program { name: "firefox".into(), procs: 2, pss_kb: 500 },
                Program { name: "sh".into(), procs: 1, pss_kb: 50 },
            ]
        );
    }

    #[test]
    fn filter_recomputes_used_and_keeps_total_and_skipped() {
        let proc = fixture();
        let rep = scan(&proc.0).expect("scan").filter("FIRE");
        assert_eq!(rep.programs.len(), 1);
        assert_eq!(rep.used_kb, 500);
        assert_eq!(rep.total_kb, 1000);
        assert_eq!(rep.skipped, 1);
    }

    #[test]
    fn top_zero_means_all_and_share_is_relative_to_used() {
        let proc = fixture();
        let rep = scan(&proc.0).expect("scan");
        assert_eq!(rep.top(0).len(), 2);
        assert_eq!(rep.top(1).len(), 1);
        assert_eq!(rep.top(99).len(), 2);
        let firefox = &rep.programs[0];
        assert!((rep.share(firefox) - 500.0 * 100.0 / 550.0).abs() < 1e-9);
    }

    #[test]
    fn missing_meminfo_is_an_error_not_a_skip() {
        let proc = FakeProc::new("nometa");
        assert!(matches!(scan(&proc.0), Err(ScanError::Io { .. })));
    }

    #[test]
    fn thread_count_does_not_change_the_report() {
        let proc = FakeProc::new("threads");
        proc.write("meminfo", "MemTotal:  1000 kB\n");
        for pid in 1..=40u32 {
            let comm = if pid % 3 == 0 { "sh" } else { "firefox" };
            proc.process(pid, comm, u64::from(pid) * 10);
        }
        proc.write("500/comm", "ghost\n");
        fs::create_dir_all(proc.0.join("500/smaps_rollup")).expect("create dir");

        let serial = scan_with_threads(&proc.0, 1).expect("serial scan");
        let parallel = scan_with_threads(&proc.0, 7).expect("parallel scan");
        assert_eq!(parallel, serial);
        assert_eq!(serial.skipped, 1);
        assert_eq!(serial.programs.iter().map(|p| p.procs).sum::<usize>(), 40);
    }

    #[test]
    fn sort_orders_by_each_key_with_stable_ties() {
        let programs = vec![
            Program { name: "beta".into(), procs: 2, pss_kb: 300 },
            Program { name: "Alpha".into(), procs: 5, pss_kb: 100 },
            Program { name: "gamma".into(), procs: 5, pss_kb: 900 },
            Program { name: "delta".into(), procs: 1, pss_kb: 300 },
        ];
        let names = |s: Sort| {
            s.order(&programs).iter().map(|p| p.name.clone()).collect::<Vec<_>>()
        };
        // Memory: PSS descending, name breaks the 300 tie.
        assert_eq!(names(Sort::Memory), ["gamma", "beta", "delta", "Alpha"]);
        // Procs: count descending, then PSS descending breaks the 5 tie.
        assert_eq!(names(Sort::Procs), ["gamma", "Alpha", "beta", "delta"]);
        // Name: case-insensitive ascending.
        assert_eq!(names(Sort::Name), ["Alpha", "beta", "delta", "gamma"]);
        assert_eq!(Sort::default(), Sort::Memory);
        assert_eq!(Sort::parse("procs"), Ok(Sort::Procs));
        assert!(Sort::parse("size").is_err());
    }

    #[test]
    fn scan_processes_reads_pid_ppid_name_and_pss() {
        let proc = FakeProc::new("tree");
        proc.write("meminfo", "MemTotal:  1000 kB\n");
        for (pid, ppid, name, pss) in
            [(1u32, 0u32, "init", 100u64), (10, 1, "sh", 50), (11, 10, "firefox", 900)]
        {
            proc.process(pid, name, pss);
            proc.write(&format!("{pid}/stat"), &format!("{pid} ({name}) S {ppid} {pid} 0"));
        }
        // No stat file: unreadable for the tree scan.
        proc.process(12, "ghost", 10);
        let procs = scan_processes(&proc.0).expect("scan_processes");
        assert_eq!(
            procs,
            vec![
                Process { pid: 1, ppid: 0, name: "init".into(), pss_kb: 100 },
                Process { pid: 10, ppid: 1, name: "sh".into(), pss_kb: 50 },
                Process { pid: 11, ppid: 10, name: "firefox".into(), pss_kb: 900 },
            ]
        );
    }

    #[test]
    fn pid_names_are_all_ascii_digits() {
        assert!(is_pid(OsStr::new("1234")));
        assert!(!is_pid(OsStr::new("")));
        assert!(!is_pid(OsStr::new("12a")));
        assert!(!is_pid(OsStr::new("self")));
    }
}
