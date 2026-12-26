//! psmem_rust: memory (PSS) per program name on Linux, read-only, from /proc.

mod collect;
mod json;
mod parse;
mod render;
mod term;

use std::env;
use std::error::Error;
use std::io::{self, Write};
use std::path::Path;
use std::process;

use clap::Parser;

use collect::Report;

const PROC_ROOT: &str = "/proc";
const FALLBACK_WIDTH: usize = 80;

/// Memory (PSS) per program name on Linux, read-only, from /proc.
#[derive(Parser)]
#[command(name = "psmem_rust", version, about)]
struct Cli {
    /// Show the top N programs (0 shows all).
    #[arg(short = 'n', default_value_t = 50, allow_negative_numbers = true)]
    top: i64,

    /// Only programs whose name contains NAME (case-insensitive).
    #[arg(short = 'p', value_name = "NAME")]
    filter: Option<String>,

    /// Print JSON instead of a table.
    #[arg(long)]
    json: bool,
}

fn main() {
    if let Err(err) = run() {
        eprintln!("psmem_rust: {err}");
        process::exit(1);
    }
}

fn run() -> Result<(), Box<dyn Error>> {
    let cli = Cli::parse();

    let mut rep = collect::scan(Path::new(PROC_ROOT))?;
    if let Some(needle) = cli.filter.as_deref().filter(|s| !s.is_empty()) {
        rep = rep.filter(needle);
    }
    // Negative N means "all", the same as 0, as in the Go version.
    let top = usize::try_from(cli.top).unwrap_or(0);

    let output = if cli.json {
        format!("{}\n", json::render(&rep, top)?)
    } else {
        table_output(&rep, top)
    };

    // A closed pipe (e.g. `psmem_rust | head`) is not an error for a reader that
    // has stopped; anything else is.
    match io::stdout().lock().write_all(output.as_bytes()) {
        Err(err) if err.kind() != io::ErrorKind::BrokenPipe => Err(err.into()),
        _ => Ok(()),
    }
}

fn table_output(rep: &Report, top: usize) -> String {
    let pretty = io::IsTerminal::is_terminal(&io::stdout()) && !no_color();
    let width = term::stdout_width().unwrap_or(FALLBACK_WIDTH);
    let opt = render::Options { top, width, pretty };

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
