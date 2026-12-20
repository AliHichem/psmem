//! Scans a proc filesystem and aggregates PSS per program name.

use std::collections::HashMap;
use std::ffi::OsStr;
use std::error::Error;
use std::fmt;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use crate::parse::{self, ParseError};

/// Aggregate memory footprint of all processes sharing a name.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Program {
    pub name: String,
    pub procs: usize,
    pub pss_kb: u64,
}

/// Result of one scan. `programs` is sorted by PSS descending, then name.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Report {
    pub programs: Vec<Program>,
    /// Sum of PSS over `programs`.
    pub used_kb: u64,
    /// MemTotal from meminfo.
    pub total_kb: u64,
    /// Processes that vanished or could not be read.
    pub skipped: usize,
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
/// and `meminfo` under it provides the total.
pub fn scan(proc_root: &Path) -> Result<Report, ScanError> {
    let meminfo_path = proc_root.join("meminfo");
    let meminfo = read_text(&meminfo_path)?;
    let total_kb = parse::mem_total(&meminfo)
        .map_err(|source| ScanError::Parse { path: meminfo_path, source })?;

    let entries = fs::read_dir(proc_root)
        .map_err(|source| ScanError::Io { path: proc_root.to_path_buf(), source })?;

    let mut by_name: HashMap<String, Program> = HashMap::new();
    let mut skipped = 0;
    for entry in entries {
        // An entry that cannot be listed is a process we cannot inspect.
        let Ok(entry) = entry else {
            skipped += 1;
            continue;
        };
        if !is_pid(&entry.file_name()) {
            continue;
        }
        let (name, pss_kb) = match read_process(&entry.path()) {
            ProcRead::Counted { name, pss_kb } => (name, pss_kb),
            // Kernel threads and zombies have no address space, so no Pss line.
            ProcRead::NoAddressSpace => continue,
            ProcRead::Unreadable => {
                skipped += 1;
                continue;
            }
        };
        let program = by_name.entry(name).or_insert_with_key(|name| Program {
            name: name.clone(),
            procs: 0,
            pss_kb: 0,
        });
        program.procs += 1;
        program.pss_kb += pss_kb;
    }

    let mut programs: Vec<Program> = by_name.into_values().collect();
    programs.sort_by(|a, b| b.pss_kb.cmp(&a.pss_kb).then_with(|| a.name.cmp(&b.name)));
    let used_kb = programs.iter().map(|p| p.pss_kb).sum();

    Ok(Report { programs, used_kb, total_kb, skipped })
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
    let comm = match fs::read(dir.join("comm")) {
        Ok(comm) => comm,
        Err(e) if is_esrch(&e) => return ProcRead::NoAddressSpace,
        Err(_) => return ProcRead::Unreadable,
    };
    let rollup = match fs::read_to_string(dir.join("smaps_rollup")) {
        Ok(text) => text,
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
            let dir = std::env::temp_dir().join(format!("rsmem-{}-{tag}", std::process::id()));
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
    fn pid_names_are_all_ascii_digits() {
        assert!(is_pid(OsStr::new("1234")));
        assert!(!is_pid(OsStr::new("")));
        assert!(!is_pid(OsStr::new("12a")));
        assert!(!is_pid(OsStr::new("self")));
    }
}
