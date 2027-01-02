//! Renders a Report as a comfy-table, with owo-colors bar fills in pretty
//! mode and a plain, colorless layout for pipes and NO_COLOR.

use comfy_table::presets::{NOTHING, UTF8_FULL};
use comfy_table::{
    Attribute, Cell, CellAlignment, Color, ContentLineStyle, LineStyle, Table, TableStyle,
};
use owo_colors::{AnsiColors, OwoColorize};

use crate::collect::{Process, Report, Sort};

const NAME_CAP: usize = 32; // longest program name shown before truncation
const BAR_MIN: usize = 10;
const BAR_MAX: usize = 60;
const PCT_WIDTH: usize = 6; // widest percent cell, "100.0%"
const COLUMNS: usize = 5;
const CELL_PAD: usize = 2; // one space each side of every cell
const BORDER_COLS: usize = 6; // vertical rules for five columns, pretty only

/// Frame matching the Go table: rounded outer corners, one header rule, and
/// no rules between rows.
const PRETTY_TABLE: TableStyle = TableStyle::new()
    .top_border(LineStyle::new('┌', '─', '┬', '┐'))
    .header_lines(ContentLineStyle::new('│', '│', '│'))
    .header_separator(LineStyle::new('├', '─', '┼', '┤'))
    .content_lines(ContentLineStyle::new('│', '│', '│'))
    .bottom_border(LineStyle::new('└', '─', '┴', '┘'));

/// Controls one rendering.
pub struct Options {
    /// Rows to show; 0 means all.
    pub top: usize,
    /// Terminal columns the table should fit in.
    pub width: usize,
    /// Color and rounded borders; false yields a plain, border-free layout.
    pub pretty: bool,
    /// Presentation order of the selected rows.
    pub sort: Sort,
}

/// Share band: green below 10%, yellow up to 25%, red above.
#[derive(Clone, Copy)]
enum Level {
    Good,
    Warn,
    Bad,
}

impl Level {
    fn of(pct: f64) -> Self {
        if pct < 10.0 {
            Self::Good
        } else if pct <= 25.0 {
            Self::Warn
        } else {
            Self::Bad
        }
    }

    fn table_color(self) -> Color {
        match self {
            Self::Good => Color::DarkGreen,
            Self::Warn => Color::DarkYellow,
            Self::Bad => Color::DarkRed,
        }
    }

    fn ansi(self) -> AnsiColors {
        match self {
            Self::Good => AnsiColors::Green,
            Self::Warn => AnsiColors::Yellow,
            Self::Bad => AnsiColors::Red,
        }
    }
}

/// The full report: a title above the program table.
pub fn render(rep: &Report, opt: &Options) -> String {
    let shown = rep.top(opt.top);
    let title = title_text(rep.programs.len(), rep.used_kb, rep.total_kb, "program");

    let name_w = shown
        .iter()
        .map(|p| p.name.chars().count().min(NAME_CAP))
        .fold("PROGRAM".len(), usize::max);
    let procs_w = shown
        .iter()
        .map(|p| p.procs.to_string().len())
        .fold("PROCS".len(), usize::max);
    let mem_w = shown
        .iter()
        .map(|p| format_kb(p.pss_kb).len())
        .fold("MEMORY".len(), usize::max);
    let fixed = name_w
        + procs_w
        + mem_w
        + PCT_WIDTH
        + COLUMNS * CELL_PAD
        + if opt.pretty { BORDER_COLS } else { 0 };
    let bar_w = opt.width.saturating_sub(fixed).clamp(BAR_MIN, BAR_MAX);
    let max_pss = shown.iter().map(|p| p.pss_kb).max().unwrap_or(0).max(1);

    let mut table = Table::new();
    table.load_style(if opt.pretty {
        PRETTY_TABLE.with_rounded_corners()
    } else {
        NOTHING
    });

    let header = ["PROGRAM", "PROCS", "MEMORY", "SHARE", "USE%"]
        .into_iter()
        .enumerate()
        .map(|(col, text)| {
            let cell = Cell::new(text);
            let cell = if opt.pretty {
                cell.fg(Color::DarkGrey).add_attribute(Attribute::Bold)
            } else {
                cell
            };
            align(cell, col)
        })
        .collect::<Vec<_>>();
    table.set_header(header);

    // Memory/procs order is descending, so the table lists those smallest
    // first, largest last; name order already reads top to bottom.
    let mut ordered = opt.sort.order(shown);
    if opt.sort != Sort::Name {
        ordered.reverse();
    }
    for p in &ordered {
        let share = rep.share(p);
        let level = Level::of(share);
        let pct = format!("{share:>5.1}%");
        let pct = if opt.pretty {
            Cell::new(pct).fg(level.table_color())
        } else {
            Cell::new(pct)
        };
        table.add_row(vec![
            align(Cell::new(truncate(&p.name, name_w)), 0),
            align(Cell::new(p.procs), 1),
            align(Cell::new(format_kb(p.pss_kb)), 2),
            Cell::new(bar(p.pss_kb, max_pss, bar_w, level, opt.pretty)),
            align(pct, 4),
        ]);
    }

    wrap_title(&title, table.to_string(), opt.pretty)
}

/// The process tree as table rows: one row per process under its parent
/// in the PROGRAM column (`└─ name (pid N)`), same chrome as `render`.
/// Only the window starting at `scroll` (at most `opt.top` rows, 0 = all)
/// is drawn; the title and share scale use the full flattened set. Rows
/// whose name contains `highlight` (case-insensitive) get a purple
/// background in pretty mode.
pub fn render_tree(
    flat: &[(String, &Process)],
    scroll: usize,
    opt: &Options,
    total_kb: u64,
    highlight: &str,
) -> String {
    let used_kb: u64 = flat.iter().map(|(_, p)| p.pss_kb).sum();
    let title = title_text(flat.len(), used_kb, total_kb, "process");
    let start = scroll.min(flat.len());
    let end = if opt.top == 0 { flat.len() } else { (start + opt.top).min(flat.len()) };
    let window = &flat[start..end];

    let displays: Vec<String> = window
        .iter()
        .map(|(prefix, p)| format!("{prefix}{} (pid {})", truncate(&p.name, NAME_CAP), p.pid))
        .collect();
    let name_w = displays
        .iter()
        .map(|d| d.chars().count())
        .fold("PROGRAM".len(), usize::max);
    let mem_w = window
        .iter()
        .map(|(_, p)| format_kb(p.pss_kb).len())
        .fold("MEMORY".len(), usize::max);
    let fixed = name_w
        + "PROCS".len()
        + mem_w
        + PCT_WIDTH
        + COLUMNS * CELL_PAD
        + if opt.pretty { BORDER_COLS } else { 0 };
    let bar_w = opt.width.saturating_sub(fixed).clamp(BAR_MIN, BAR_MAX);
    let max_pss = flat.iter().map(|(_, p)| p.pss_kb).max().unwrap_or(0).max(1);

    let mut table = Table::new();
    table.load_style(if opt.pretty {
        PRETTY_TABLE.with_rounded_corners()
    } else {
        NOTHING
    });
    let header = ["PROGRAM", "PROCS", "MEMORY", "SHARE", "USE%"]
        .into_iter()
        .enumerate()
        .map(|(col, text)| {
            let cell = Cell::new(text);
            let cell = if opt.pretty {
                cell.fg(Color::DarkGrey).add_attribute(Attribute::Bold)
            } else {
                cell
            };
            align(cell, col)
        })
        .collect::<Vec<_>>();
    table.set_header(header);

    for ((_, p), display) in window.iter().zip(&displays) {
        let share = if used_kb == 0 { 0.0 } else { p.pss_kb as f64 * 100.0 / used_kb as f64 };
        let level = Level::of(share);
        let pct = format!("{share:>5.1}%");
        let pct = if opt.pretty {
            Cell::new(pct).fg(level.table_color())
        } else {
            Cell::new(pct)
        };
        let name_cell = Cell::new(display.as_str());
        let name_cell =
            if opt.pretty && !highlight.is_empty() && p.name.to_lowercase().contains(&highlight.to_lowercase()) {
                name_cell.fg(Color::White).bg(Color::Magenta)
            } else {
                name_cell
            };
        table.add_row(vec![
            align(name_cell, 0),
            align(Cell::new(1), 1),
            align(Cell::new(format_kb(p.pss_kb)), 2),
            Cell::new(bar(p.pss_kb, max_pss, bar_w, level, opt.pretty)),
            align(pct, 4),
        ]);
    }

    wrap_title(&title, table.to_string(), opt.pretty)
}

fn wrap_title(title: &str, body: String, pretty: bool) -> String {
    if !pretty {
        return format!("{title}\n{body}");
    }

    // The title box spans the whole table: one padded cell, four columns
    // narrower than the top border (two borders, two padding spaces).
    let body_width = body.lines().next().map_or(0, |line| line.chars().count());
    let inner = body_width.saturating_sub(4);
    let mut title_box = Table::new();
    title_box
        .load_style(UTF8_FULL.with_rounded_corners())
        .add_row(vec![
            Cell::new(format!("{title:<inner$}")).add_attribute(Attribute::Bold),
        ]);
    format!("{title_box}\n{body}")
}

/// Note about skipped processes, or `None` when nothing was skipped.
pub fn footer(rep: &Report) -> Option<String> {
    (rep.skipped > 0).then(|| {
        format!(
            "note: skipped {} process(es) that vanished or were unreadable; run as root for full results",
            rep.skipped
        )
    })
}

fn title_text(n: usize, used_kb: u64, total_kb: u64, singular: &str) -> String {
    let noun = if n == 1 {
        singular.to_string()
    } else if singular.ends_with('s') {
        format!("{singular}es")
    } else {
        format!("{singular}s")
    };
    format!(
        "{n} {noun} · {} used · {} total",
        format_kb(used_kb),
        format_kb(total_kb)
    )
}

/// Right-aligns the numeric columns (PROCS, MEMORY, USE%), as the Go version does.
fn align(cell: Cell, col: usize) -> Cell {
    if matches!(col, 1 | 2 | 4) {
        cell.set_alignment(CellAlignment::Right)
    } else {
        cell
    }
}

/// Block bar scaled to `max_pss`. Pretty bars color the filled part by level
/// and draw the rest muted; plain bars use `#` and spaces.
fn bar(pss: u64, max_pss: u64, width: usize, level: Level, pretty: bool) -> String {
    let mut filled = (pss as f64 / max_pss as f64 * width as f64).round() as usize;
    if pss > 0 && filled == 0 {
        filled = 1;
    }
    let filled = filled.min(width);
    let empty = width - filled;
    if pretty {
        format!(
            "{}{}",
            "█".repeat(filled).color(level.ansi()),
            "░".repeat(empty).color(AnsiColors::BrightBlack)
        )
    } else {
        format!("{}{}", "#".repeat(filled), " ".repeat(empty))
    }
}

/// Shortens `s` to at most `width` chars, ending in "…" when cut.
fn truncate(s: &str, width: usize) -> String {
    if s.chars().count() <= width {
        return s.to_owned();
    }
    let mut out: String = s.chars().take(width.saturating_sub(1)).collect();
    out.push('…');
    out
}

/// Binary units: `512 KiB`, `1.5 MiB`, `1.50 GiB`.
pub fn format_kb(kb: u64) -> String {
    if kb < 1024 {
        format!("{kb} KiB")
    } else if kb < 1024 * 1024 {
        format!("{:.1} MiB", kb as f64 / 1024.0)
    } else {
        format!("{:.2} GiB", kb as f64 / (1024.0 * 1024.0))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::collect::Program;

    #[test]
    fn format_kb_uses_binary_units_and_precision() {
        assert_eq!(format_kb(0), "0 KiB");
        assert_eq!(format_kb(1023), "1023 KiB");
        assert_eq!(format_kb(1024), "1.0 MiB");
        assert_eq!(format_kb(1536), "1.5 MiB");
        assert_eq!(format_kb(1024 * 1024), "1.00 GiB");
    }

    #[test]
    fn bar_rounds_and_keeps_tiny_nonzero_usage_visible() {
        assert_eq!(bar(0, 1000, 4, Level::Good, false), "    ");
        assert_eq!(bar(1, 1_000_000, 10, Level::Good, false), "#         ");
        assert_eq!(bar(500, 1000, 10, Level::Warn, false), "#####     ");
    }

    #[test]
    fn truncate_ends_with_ellipsis_when_cut() {
        assert_eq!(truncate("firefox", 7), "firefox");
        assert_eq!(truncate("Isolated Web Content", 8), "Isolate…");
    }

    #[test]
    fn title_is_singular_for_one_program() {
        assert_eq!(title_text(1, 1024, 2048, "program"), "1 program · 1.0 MiB used · 2.0 MiB total");
        assert_eq!(title_text(2, 0, 0, "program"), "2 programs · 0 KiB used · 0 KiB total");
        assert_eq!(title_text(1, 0, 0, "process"), "1 process · 0 KiB used · 0 KiB total");
    }

    #[test]
    fn tree_table_indents_rows_and_windows_by_scroll() {
        let init = Process { pid: 1, ppid: 0, name: "init".into(), pss_kb: 100 };
        let sh = Process { pid: 10, ppid: 1, name: "sh".into(), pss_kb: 300 };
        let flat = [(String::new(), &init), ("└─ ".to_string(), &sh)];
        let out = render_tree(
            &flat,
            0,
            &Options { top: 0, width: 80, pretty: false, sort: Sort::Memory },
            1000,
            "",
        );
        let mut lines = out.lines();
        assert_eq!(lines.next(), Some("2 processes · 400 KiB used · 1000 KiB total"));
        assert!(lines.next().is_some_and(|h| h.contains("PROGRAM") && h.contains("USE%")));
        let first = lines.next().unwrap();
        let second = lines.next().unwrap();
        assert!(first.contains("init (pid 1)") && first.contains("25.0%"), "{first}");
        assert!(second.contains("└─ sh (pid 10)") && second.contains("75.0%"), "{second}");

        // Scrolling drops the first row but keeps title and header.
        let out = render_tree(
            &flat,
            1,
            &Options { top: 1, width: 80, pretty: false, sort: Sort::Memory },
            1000,
            "",
        );
        assert!(out.contains("2 processes"), "{out}");
        assert!(!out.contains("init (pid 1)"), "{out}");
        assert!(out.contains("sh (pid 10)"), "{out}");
    }

    #[test]
    fn plain_render_has_title_then_header_and_rows() {
        let rep = Report {
            programs: vec![Program { name: "opera".into(), procs: 3, pss_kb: 2048 }],
            used_kb: 2048,
            total_kb: 4096,
            skipped: 0,
        };
        let out = render(&rep, &Options { top: 0, width: 80, pretty: false, sort: Sort::Memory });
        let mut lines = out.lines();
        assert_eq!(lines.next(), Some("1 program · 2.0 MiB used · 4.0 MiB total"));
        assert!(lines.next().is_some_and(|h| h.contains("PROGRAM") && h.contains("USE%")));
        assert!(lines.next().is_some_and(|r| r.contains("opera") && r.contains("100.0%")));
        assert_eq!(footer(&rep), None);
    }

    fn rows_in_order(out: &str) -> Vec<&str> {
        out.lines()
            .filter(|l| l.contains("KiB") || l.contains("MiB"))
            .skip(1) // title line also carries a size
            .filter_map(|l| l.split_whitespace().next())
            .collect()
    }

    #[test]
    fn name_sort_lists_alphabetically_top_to_bottom() {
        let rep = Report {
            programs: vec![
                Program { name: "gamma".into(), procs: 1, pss_kb: 900 },
                Program { name: "beta".into(), procs: 1, pss_kb: 100 },
                Program { name: "Alpha".into(), procs: 1, pss_kb: 500 },
            ],
            used_kb: 1500,
            total_kb: 4096,
            skipped: 0,
        };
        let out = render(&rep, &Options { top: 0, width: 80, pretty: false, sort: Sort::Name });
        assert_eq!(rows_in_order(&out), ["Alpha", "beta", "gamma"]);
    }

    #[test]
    fn memory_sort_keeps_largest_last() {
        let rep = Report {
            programs: vec![
                Program { name: "gamma".into(), procs: 1, pss_kb: 900 },
                Program { name: "beta".into(), procs: 1, pss_kb: 100 },
                Program { name: "Alpha".into(), procs: 1, pss_kb: 500 },
            ],
            used_kb: 1500,
            total_kb: 4096,
            skipped: 0,
        };
        let out = render(&rep, &Options { top: 0, width: 80, pretty: false, sort: Sort::Memory });
        assert_eq!(rows_in_order(&out), ["beta", "Alpha", "gamma"]);
    }
}
