//! psmem_rust: memory (PSS) per program name on Linux, read-only, from /proc.

mod collect;
mod config;
mod json;
mod parse;
mod render;
mod term;
mod tui;

use std::env;
use std::error::Error;
use std::io::{self, Write};
use std::path::Path;
use std::process;
use std::time::Duration;

use clap::Parser;

use collect::{Report, Sort};

const PROC_ROOT: &str = "/proc";
const FALLBACK_WIDTH: usize = 80;

/// Memory (PSS) per program name on Linux, read-only, from /proc.
#[derive(Parser)]
#[command(name = "psmem_rust", version, about)]
struct Cli {
    /// Show the top N programs (0 shows all; default from config, else 50).
    #[arg(short = 'n', value_name = "N", allow_negative_numbers = true)]
    top: Option<i64>,

    /// Only programs whose name contains NAME (case-insensitive).
    #[arg(short = 'p', value_name = "NAME")]
    filter: Option<String>,

    /// Print JSON instead of a table.
    #[arg(long)]
    json: bool,

    /// Interactive terminal UI that refreshes itself; quit with `q`.
    /// (`-tui` is also accepted.)
    #[arg(short = 't', long = "tui", conflicts_with = "json")]
    tui: bool,

    /// TUI refresh interval in seconds; overrides `refresh_interval_secs`
    /// in the config file.
    #[arg(long = "refresh-interval", value_name = "SECS", requires = "tui", value_parser = config::parse_interval_secs)]
    refresh_interval: Option<Duration>,

    /// Presentation order (overrides `sort` in the config file).
    #[arg(long = "sort", value_name = "ORDER", value_parser = Sort::parse)]
    sort: Option<Sort>,
}

fn main() {
    if let Err(err) = run() {
        eprintln!("psmem_rust: {err}");
        process::exit(1);
    }
}

fn run() -> Result<(), Box<dyn Error>> {
    let cli = Cli::parse_from(rewrite_tui_arg());

    // Config supplies defaults; CLI flags override it. Negative N means
    // "all", the same as 0, as in the Go version. Only the Rust impl reads
    // the config file, in every mode.
    let cfg = config::load()?;
    let top = cfg.resolve_top(cli.top);
    let sort = cfg.resolve_sort(cli.sort);
    let filter = cfg.resolve_filter(cli.filter);

    if cli.tui {
        let pretty = !no_color();
        let interval = cfg.resolve(cli.refresh_interval);
        return tui::run(top, pretty, interval, sort, filter.as_deref(), || load(filter.as_deref()), || {
            collect::scan_processes(Path::new(PROC_ROOT)).map_err(|e| -> Box<dyn Error> { Box::new(e) })
        });
    }

    let rep = load(filter.as_deref())?;

    let output = if cli.json {
        format!("{}\n", json::render(&rep, top, sort)?)
    } else {
        table_output(&rep, top, sort)
    };

    // A closed pipe (e.g. `psmem_rust | head`) is not an error for a reader that
    // has stopped; anything else is.
    match io::stdout().lock().write_all(output.as_bytes()) {
        Err(err) if err.kind() != io::ErrorKind::BrokenPipe => Err(err.into()),
        _ => Ok(()),
    }
}

fn load(filter: Option<&str>) -> Result<Report, Box<dyn Error>> {
    let mut rep = collect::scan(Path::new(PROC_ROOT))?;
    if let Some(needle) = filter.filter(|s| !s.is_empty()) {
        rep = rep.filter(needle);
    }
    Ok(rep)
}

/// `-tui` is the spelling users reach for, but clap reads a single-dash
/// cluster (`-t`, `-u`, `-i`), so rewrite that one argument to `--tui`
/// before parsing. Stops at `--`, after which everything is positional.
fn rewrite_tui_arg() -> Vec<std::ffi::OsString> {
    let mut rewritten = false;
    env::args_os()
        .map(|arg| {
            if !rewritten && arg == "--" {
                rewritten = true;
            }
            if !rewritten && arg == "-tui" {
                rewritten = true;
                std::ffi::OsString::from("--tui")
            } else {
                arg
            }
        })
        .collect()
}

fn table_output(rep: &Report, top: usize, sort: Sort) -> String {
    let pretty = io::IsTerminal::is_terminal(&io::stdout()) && !no_color();
    let width = term::stdout_width().unwrap_or(FALLBACK_WIDTH);
    let opt = render::Options { top, width, pretty, sort };

    let mut out = format!("{}\n", render::render(rep, &opt));
    if let Some(note) = render::footer(rep).filter(|_| !is_root()) {
        out.push_str(&note);
        out.push('\n');
    }
    out
}

/// True when the effective UID is 0. `/proc/self` is owned by the process's
/// effective UID, so its metadata needs no libc call.
fn is_root() -> bool {
    std::fs::metadata("/proc/self")
        .is_ok_and(|m| std::os::unix::fs::MetadataExt::uid(&m) == 0)
}

/// https://no-color.org: any non-empty NO_COLOR disables color.
fn no_color() -> bool {
    env::var_os("NO_COLOR").is_some_and(|v| !v.is_empty())
}
