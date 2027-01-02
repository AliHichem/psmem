//! Interactive terminal UI: the same table as static mode, redrawn on each
//! scan. Reuses `render` verbatim (ANSI converted to ratatui text), so the
//! two displays cannot drift. `q`/Esc/Ctrl-C quits; `/` opens a search
//! prompt in the bottom status line that filters by program name live,
//! with matched text in program names highlighted; `t` toggles a
//! per-process tree (ppid from `/proc/<pid>/stat`, `j`/`k` scroll). The
//! refresh interval comes from the caller (config file, CLI flag, or
//! default).

use std::collections::{HashMap, HashSet};
use std::error::Error;
use std::io::{self, IsTerminal};
use std::time::{Duration, Instant};

use ansi_to_tui::IntoText;
use crossterm::event::{self, Event, KeyCode, KeyEvent, KeyEventKind, KeyModifiers};
use ratatui::layout::{Constraint, Layout};
use ratatui::style::{Color, Modifier, Style};
use ratatui::text::{Line, Span, Text};
use ratatui::widgets::Paragraph;

use crate::collect::{Process, Report, Sort};
use crate::render;

const POLL: Duration = Duration::from_millis(200);
const HINT: &str = "[q] quit";

/// Normal mode: `q`/Esc quits, `/` searches. Search mode: printable keys
/// edit the query instead of quitting.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Mode {
    Normal,
    Search,
}

/// Which listing fills the body: aggregated programs or the process tree.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Screen {
    Programs,
    Tree,
}

/// How the table is drawn and how often it rescans.
struct View {
    top: usize,
    pretty: bool,
    refresh: Duration,
    sort: Sort,
}

/// Runs the TUI until quit. `load` performs one scan (+ filter); it is called
/// once before the alternate screen is entered, then on every refresh.
pub fn run<F, G>(
    top: usize,
    pretty: bool,
    refresh: Duration,
    sort: Sort,
    base_filter: Option<&str>,
    load: F,
    load_tree: G,
) -> Result<(), Box<dyn Error>>
where
    F: Fn() -> Result<Report, Box<dyn Error>>,
    G: Fn() -> Result<Vec<Process>, Box<dyn Error>>,
{
    if !io::stdout().is_terminal() || !io::stdin().is_terminal() {
        return Err("--tui requires a terminal on stdin and stdout".into());
    }

    let mut report = load()?;
    let mut status = String::from(HINT);

    let view = View { top, pretty, refresh, sort };
    let mut terminal = ratatui::init();
    let result = event_loop(
        &mut terminal,
        &view,
        base_filter,
        &mut report,
        &mut status,
        &load,
        &load_tree,
    );
    ratatui::restore();
    result
}

fn event_loop<F, G>(
    terminal: &mut ratatui::Terminal<ratatui::backend::CrosstermBackend<io::Stdout>>,
    view: &View,
    base_filter: Option<&str>,
    report: &mut Report,
    status: &mut String,
    load: &F,
    load_tree: &G,
) -> Result<(), Box<dyn Error>>
where
    F: Fn() -> Result<Report, Box<dyn Error>>,
    G: Fn() -> Result<Vec<Process>, Box<dyn Error>>,
{
    let mut mode = Mode::Normal;
    let mut query = String::new();
    let mut screen = Screen::Programs;
    let mut tree: Vec<Process> = Vec::new();
    let mut tree_stale = true;
    let mut scroll = 0usize;
    let mut selected = 0usize;
    let mut last_refresh = Instant::now();
    loop {
        if screen == Screen::Tree && tree_stale {
            match load_tree() {
                Ok(fresh) => tree = fresh,
                Err(err) => *status = format!("tree failed: {err}"),
            }
            tree_stale = false;
        }
        terminal.draw(|frame| {
            let chunks = Layout::vertical([Constraint::Min(0), Constraint::Length(1)])
                .split(frame.area());
            let shown = visible(report, &query);
            let flat = if screen == Screen::Tree {
                flatten(&tree, base_filter.unwrap_or(""), &query)
            } else {
                Vec::new()
            };
            let matches = if screen == Screen::Tree { flat.len() } else { shown.programs.len() };
            let rendered = if screen == Screen::Tree {
                // Same table as the programs view; rows are a scrollable
                // window of the flattened tree (title/header pinned) that
                // follows the selected row.
                let budget = effective_top(0, chunks[0].height, view.pretty);
                follow_scroll(&mut selected, &mut scroll, flat.len(), budget);
                render::render_tree(
                    &flat,
                    scroll,
                    &render::Options {
                        top: budget,
                        width: chunks[0].width as usize,
                        pretty: view.pretty,
                        sort: view.sort,
                    },
                    report.total_kb,
                    (!flat.is_empty()).then_some(selected),
                )
            } else {
                let rows_top = effective_top(view.top, chunks[0].height, view.pretty);
                render::render(
                    &shown,
                    &render::Options {
                        top: rows_top,
                        width: chunks[0].width as usize,
                        pretty: view.pretty,
                        sort: view.sort,
                    },
                )
            };
            // ansi-to-tui only fails on malformed escape sequences; our own
            // renderer emits well-formed ones. Fall back to plain text.
            let text = rendered.into_text().unwrap_or_else(|_| rendered.as_str().into());
            let text = highlight_matches(text, &query, view.pretty);
            // In plain mode the selected tree row is reversed instead of
            // purple. Plain render: title + header, rows start at line 2.
            let text = if screen == Screen::Tree && !view.pretty && !flat.is_empty() {
                let line = 2 + selected.saturating_sub(scroll);
                highlight_selected_line(text, line, highlight_style(false))
            } else {
                text
            };
            frame.render_widget(Paragraph::new(text), chunks[0]);
            let line = status_line(mode, &query, matches, status, screen);
            frame.render_widget(Paragraph::new(status_text(&shown, &line)), chunks[1]);
        })?;

        if event::poll(POLL)? && let Event::Key(key) = event::read()? {
            if on_key(&mut mode, &mut query, &mut screen, &mut selected, &mut tree_stale, key) {
                return Ok(());
            }
            continue; // other keys: redraw so search edits show immediately
        }

        if last_refresh.elapsed() >= view.refresh {
            match load() {
                Ok(fresh) => {
                    *report = fresh;
                    *status = String::from(HINT);
                }
                // Keep the last good report on screen; the error rides the
                // status line until a refresh succeeds again.
                Err(err) => *status = format!("refresh failed: {err}"),
            }
            if screen == Screen::Tree {
                match load_tree() {
                    Ok(fresh) => tree = fresh,
                    Err(err) => *status = format!("tree refresh failed: {err}"),
                }
            }
            last_refresh = Instant::now();
        }
    }
}

/// Clamps `selected` into range and adjusts `scroll` so the selected row
/// stays inside the visible window of `budget` rows.
fn follow_scroll(selected: &mut usize, scroll: &mut usize, len: usize, budget: usize) {
    if len == 0 {
        *selected = 0;
        *scroll = 0;
        return;
    }
    if *selected >= len {
        *selected = len - 1;
    }
    let budget = budget.max(1);
    if *selected < *scroll {
        *scroll = *selected;
    } else if *selected >= *scroll + budget {
        *scroll = *selected + 1 - budget;
    }
    let max_scroll = len.saturating_sub(budget);
    if *scroll > max_scroll {
        *scroll = max_scroll;
    }
}

/// Restyles every span on one line (the selected tree row in plain mode).
fn highlight_selected_line<'a>(mut text: Text<'a>, line_idx: usize, style: Style) -> Text<'a> {
    if let Some(line) = text.lines.get_mut(line_idx) {
        for span in &mut line.spans {
            span.style = span.style.patch(style);
        }
    }
    text
}

/// Rows that fit in `body_height` lines: the render adds a title (3 lines
/// boxed when pretty, 1 plain) plus 4 table-chrome lines (pretty) or 1
/// (plain header row). At least 1 so `top == 0` ("all") never stays 0 here,
/// which render would read as "all" and overflow a tiny terminal.
fn effective_top(top: usize, body_height: u16, pretty: bool) -> usize {
    let chrome = if pretty { 7 } else { 2 };
    let budget = (body_height as usize).saturating_sub(chrome).max(1);
    if top == 0 { budget } else { top.min(budget) }
}

/// The report as shown: the base report narrowed by the search query
/// (case-insensitive substring, same as `-p`). Empty query is the base.
fn visible(report: &Report, query: &str) -> Report {
    if query.is_empty() {
        report.clone()
    } else {
        report.clone().filter(query)
    }
}

fn status_line(mode: Mode, query: &str, matches: usize, status: &str, screen: Screen) -> String {
    match mode {
        // Plain prompt in the status line; only row matches are colored.
        Mode::Search => {
            let noun = if matches == 1 { "match" } else { "matches" };
            format!("/{query}▌  {matches} {noun}  [enter] done  [esc] clear")
        }
        Mode::Normal if query.is_empty() => match screen {
            Screen::Programs => format!("{status}  [/] search  [t] tree"),
            Screen::Tree => format!("{status}  [/] search  [t] table  [j/k] scroll"),
        },
        Mode::Normal => format!("{status}  [/] search  [t] toggle  filter: /{query}"),
    }
}

/// Depth-first flattening of the process forest: roots and children by
/// PSS descending. Each row carries its branch prefix (`└─ ` for a last
/// child, `├─ ` otherwise, `│  `/spaces for ancestors above it). With a
/// query, only matches and their ancestors remain. Cycles (impossible in
/// a real ppid chain, cheap to guard) still terminate.
fn flatten<'a>(procs: &'a [Process], base: &str, query: &str) -> Vec<(String, &'a Process)> {
    let by_pid: HashMap<u32, usize> =
        procs.iter().enumerate().map(|(i, p)| (p.pid, i)).collect();
    let keep: HashSet<usize> = if base.is_empty() && query.is_empty() {
        (0..procs.len()).collect()
    } else {
        let base = base.to_lowercase();
        let needle = query.to_lowercase();
        let matches = |name: &str| {
            let name = name.to_lowercase();
            (base.is_empty() || name.contains(&base)) && (needle.is_empty() || name.contains(&needle))
        };
        let mut keep = HashSet::new();
        for (i, _) in procs.iter().enumerate().filter(|(_, p)| matches(&p.name)) {
            let mut cur = Some(i);
            let mut seen = HashSet::new();
            while let Some(idx) = cur.filter(|idx| seen.insert(*idx)) {
                keep.insert(idx);
                cur = by_pid.get(&procs[idx].ppid).copied().filter(|&pi| pi != idx);
            }
        }
        keep
    };
    let mut children: HashMap<u32, Vec<usize>> = HashMap::new();
    let mut roots: Vec<usize> = Vec::new();
    for (i, p) in procs.iter().enumerate().filter(|(i, _)| keep.contains(i)) {
        match by_pid.get(&p.ppid) {
            Some(&parent) if parent != i && keep.contains(&parent) => {
                children.entry(p.ppid).or_default().push(i);
            }
            _ => roots.push(i),
        }
    }
    let by_pss = |a: &usize, b: &usize| {
        procs[*b]
            .pss_kb
            .cmp(&procs[*a].pss_kb)
            .then_with(|| procs[*a].name.cmp(&procs[*b].name))
            .then_with(|| procs[*a].pid.cmp(&procs[*b].pid))
    };
    roots.sort_by(by_pss);
    for kids in children.values_mut() {
        kids.sort_by(by_pss);
    }
    let mut walker = Walker { procs, children: &children, seen: HashSet::new(), out: Vec::new() };
    for &root in &roots {
        walker.walk(root, String::new(), String::new(), 0);
    }
    // Kept nodes unreachable from any root sit on a parent cycle; show
    // each remaining one as its own root rather than dropping it.
    let mut rest: Vec<usize> = keep.difference(&walker.seen).copied().collect();
    rest.sort_by(by_pss);
    for root in rest {
        walker.walk(root, String::new(), String::new(), 0);
    }
    walker.out
}

struct Walker<'a, 'b> {
    procs: &'a [Process],
    children: &'b HashMap<u32, Vec<usize>>,
    seen: HashSet<usize>,
    out: Vec<(String, &'a Process)>,
}

impl Walker<'_, '_> {
    /// `prefix` is this node's branch prefix; `base` is the indentation
    /// its children's prefixes build on. Depth past 16 stops the base
    /// from growing further.
    fn walk(&mut self, idx: usize, prefix: String, base: String, depth: usize) {
        if !self.seen.insert(idx) {
            return;
        }
        self.out.push((prefix, &self.procs[idx]));
        // Clone the kid list so recursion can borrow self mutably.
        let kids: Vec<usize> =
            self.children.get(&self.procs[idx].pid).cloned().unwrap_or_default();
        for (pos, kid) in kids.iter().enumerate() {
            let last = pos + 1 == kids.len();
            let connector = if last { "└─ " } else { "├─ " };
            let kid_base = if depth >= 15 {
                base.clone()
            } else {
                format!("{base}{}", if last { "   " } else { "│  " })
            };
            self.walk(*kid, format!("{base}{connector}"), kid_base, depth + 1);
        }
    }
}

/// Style for the query and matched text: yellow bold in pretty mode,
/// reversed video when color is off (NO_COLOR / pipe-style rendering).
fn highlight_style(pretty: bool) -> Style {
    if pretty {
        Style::default().fg(Color::Yellow).add_modifier(Modifier::BOLD)
    } else {
        Style::default().add_modifier(Modifier::REVERSED)
    }
}

/// Highlights the first case-insensitive occurrence of `query` in each
/// table row line (title/header lines and the bottom border are skipped),
/// preserving the styles `render` already put on the text.
fn highlight_matches<'a>(text: Text<'a>, query: &str, pretty: bool) -> Text<'a> {
    // Pretty render: 3-line title box + border/header/separator, rows from
    // line 6, bottom border last. Plain: title + header, rows from line 2.
    let (start, end) = if pretty {
        (6, text.height().saturating_sub(1))
    } else {
        (2, text.height())
    };
    highlight_range(text, query, pretty, start, end)
}

fn highlight_range<'a>(
    mut text: Text<'a>,
    query: &str,
    pretty: bool,
    start: usize,
    end: usize,
) -> Text<'a> {
    if query.is_empty() {
        return text;
    }
    let style = highlight_style(pretty);
    let needle: Vec<char> = query.chars().collect();
    for line in text.lines.iter_mut().take(end).skip(start) {
        if let Some((from, to)) = find_match(line, &needle) {
            highlight_span_range(line, from, to, style);
        }
    }
    text
}

/// Byte range of the first case-insensitive match of `needle` in the
/// line's concatenated span contents.
fn find_match(line: &Line<'_>, needle: &[char]) -> Option<(usize, usize)> {
    let concat: String = line.spans.iter().map(|s| s.content.as_ref()).collect();
    let chars: Vec<(usize, char)> = concat.char_indices().collect();
    let hit = chars.windows(needle.len()).position(|w| {
        w.iter()
            .zip(needle)
            .all(|((_, c), n)| c.to_lowercase().eq(n.to_lowercase()))
    })?;
    let from = chars[hit].0;
    let to = chars.get(hit + needle.len()).map_or(concat.len(), |(b, _)| *b);
    Some((from, to))
}

/// Restyles the byte range `[from, to)` of a line with `style`, splitting
/// spans at the range boundaries.
fn highlight_span_range(line: &mut Line<'_>, from: usize, to: usize, style: Style) {
    let mut out: Vec<Span<'static>> = Vec::with_capacity(line.spans.len() + 2);
    let mut offset = 0usize;
    for span in line.spans.drain(..) {
        let len = span.content.len();
        let span_end = offset + len;
        let piece = |r: std::ops::Range<usize>| {
            Span::styled(span.content[r].to_string(), span.style)
        };
        if to <= offset || from >= span_end {
            out.push(Span::styled(span.content.into_owned(), span.style));
        } else {
            if from > offset {
                out.push(piece(0..from - offset));
            }
            let m_from = from.max(offset) - offset;
            let m_to = to.min(span_end) - offset;
            out.push(Span::styled(span.content[m_from..m_to].to_string(), span.style.patch(style)));
            if to < span_end {
                out.push(piece(to - offset..len));
            }
        }
        offset = span_end;
    }
    line.spans = out;
}

fn status_text(report: &Report, status: &str) -> String {
    // Hint first: the skipped-process note is long and the status row is
    // clipped at terminal width, so a trailing hint would be cut off.
    match render::footer(report) {
        Some(note) => format!("{status} · {note}"),
        None => status.to_string(),
    }
}

/// Applies one keypress; returns true when the TUI should quit. Ctrl-C
/// quits in both modes; in search mode `q`/`t` type into the query,
/// Enter keeps the filter, and Esc clears it. In normal mode `t` toggles
/// the tree screen (marking its data stale, selection back to the first
/// row) and `j`/`k`/arrows/PgUp/PgDn move the selected tree row (the
/// scroll window follows it in the draw loop).
fn on_key(
    mode: &mut Mode,
    query: &mut String,
    screen: &mut Screen,
    selected: &mut usize,
    tree_stale: &mut bool,
    key: KeyEvent,
) -> bool {
    if key.kind == KeyEventKind::Release {
        return false;
    }
    if key.code == KeyCode::Char('c') && key.modifiers.contains(KeyModifiers::CONTROL) {
        return true;
    }
    let plain = key.modifiers.is_empty() || key.modifiers == KeyModifiers::SHIFT;
    match *mode {
        Mode::Normal => match key.code {
            KeyCode::Char('q') | KeyCode::Esc => plain,
            KeyCode::Char('/') if plain => {
                *mode = Mode::Search;
                false
            }
            KeyCode::Char('t') if plain => {
                *screen = match *screen {
                    Screen::Programs => Screen::Tree,
                    Screen::Tree => Screen::Programs,
                };
                if *screen == Screen::Tree {
                    *tree_stale = true;
                }
                *selected = 0;
                false
            }
            KeyCode::Char('j') | KeyCode::Down if *screen == Screen::Tree => {
                *selected = selected.saturating_add(1);
                false
            }
            KeyCode::Char('k') | KeyCode::Up if *screen == Screen::Tree => {
                *selected = selected.saturating_sub(1);
                false
            }
            KeyCode::PageDown if *screen == Screen::Tree => {
                *selected = selected.saturating_add(10);
                false
            }
            KeyCode::PageUp if *screen == Screen::Tree => {
                *selected = selected.saturating_sub(10);
                false
            }
            KeyCode::Backspace => {
                query.pop();
                false
            }
            _ => false,
        },
        Mode::Search => match key.code {
            KeyCode::Esc => {
                query.clear();
                *mode = Mode::Normal;
                false
            }
            KeyCode::Enter => {
                *mode = Mode::Normal;
                false
            }
            KeyCode::Backspace => {
                query.pop();
                false
            }
            KeyCode::Char(c) if plain => {
                query.push(c);
                false
            }
            _ => false,
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn key(code: KeyCode, modifiers: KeyModifiers) -> KeyEvent {
        KeyEvent::new(code, modifiers)
    }

    fn press_key(mode: &mut Mode, query: &mut String, k: KeyEvent) -> bool {
        let (mut screen, mut selected, mut stale) = (Screen::Programs, 0, false);
        on_key(mode, query, &mut screen, &mut selected, &mut stale, k)
    }

    fn press(mode: &mut Mode, query: &mut String, code: KeyCode) -> bool {
        press_key(mode, query, key(code, KeyModifiers::NONE))
    }

    fn proc(pid: u32, ppid: u32, name: &str, pss_kb: u64) -> Process {
        Process { pid, ppid, name: name.into(), pss_kb }
    }

    #[test]
    fn t_toggles_tree_and_jk_scroll_only_there() {
        let (mut mode, mut query) = (Mode::Normal, String::new());
        let (mut screen, mut scroll, mut stale) = (Screen::Programs, 0, false);
        let hit = |mode: &mut Mode,
                   query: &mut String,
                   screen: &mut Screen,
                   scroll: &mut usize,
                   stale: &mut bool,
                   code: KeyCode| {
            on_key(mode, query, screen, scroll, stale, key(code, KeyModifiers::NONE))
        };
        // j/k do nothing in the programs view.
        assert!(!hit(&mut mode, &mut query, &mut screen, &mut scroll, &mut stale, KeyCode::Char('j')));
        assert_eq!(scroll, 0);
        assert!(!hit(&mut mode, &mut query, &mut screen, &mut scroll, &mut stale, KeyCode::Char('t')));
        assert_eq!(screen, Screen::Tree);
        assert!(stale);
        stale = false;
        assert!(!hit(&mut mode, &mut query, &mut screen, &mut scroll, &mut stale, KeyCode::Char('j')));
        assert!(!hit(&mut mode, &mut query, &mut screen, &mut scroll, &mut stale, KeyCode::Down));
        assert_eq!(scroll, 2);
        assert!(!hit(&mut mode, &mut query, &mut screen, &mut scroll, &mut stale, KeyCode::PageDown));
        assert_eq!(scroll, 12);
        assert!(!hit(&mut mode, &mut query, &mut screen, &mut scroll, &mut stale, KeyCode::Char('k')));
        assert!(!hit(&mut mode, &mut query, &mut screen, &mut scroll, &mut stale, KeyCode::PageUp));
        assert_eq!(scroll, 1);
        assert!(!hit(&mut mode, &mut query, &mut screen, &mut scroll, &mut stale, KeyCode::Char('t')));
        assert_eq!((screen, scroll), (Screen::Programs, 0));
        // In search mode t types instead of toggling.
        mode = Mode::Search;
        assert!(!hit(&mut mode, &mut query, &mut screen, &mut scroll, &mut stale, KeyCode::Char('t')));
        assert_eq!((screen, query.as_str()), (Screen::Programs, "t"));
    }

    #[test]
    fn follow_scroll_keeps_selection_visible_and_clamped() {
        // Moving down inside the window does not scroll.
        let (mut sel, mut scr) = (5, 0);
        follow_scroll(&mut sel, &mut scr, 100, 16);
        assert_eq!((sel, scr), (5, 0));
        // Crossing the bottom edge scrolls just enough.
        sel = 16;
        follow_scroll(&mut sel, &mut scr, 100, 16);
        assert_eq!((sel, scr), (16, 1));
        sel = 99;
        follow_scroll(&mut sel, &mut scr, 100, 16);
        assert_eq!((sel, scr), (99, 84));
        // Past the end clamps to the last row.
        sel = 250;
        follow_scroll(&mut sel, &mut scr, 100, 16);
        assert_eq!((sel, scr), (99, 84));
        // Moving up past the top edge scrolls back up.
        sel = 3;
        follow_scroll(&mut sel, &mut scr, 100, 16);
        assert_eq!((sel, scr), (3, 3));
        // Empty list and oversized budget collapse to the origin.
        follow_scroll(&mut sel, &mut scr, 0, 16);
        assert_eq!((sel, scr), (0, 0));
        sel = 2;
        scr = 9;
        follow_scroll(&mut sel, &mut scr, 3, 16);
        assert_eq!((sel, scr), (2, 0));
    }

    #[test]
    fn selected_line_is_restyled_in_place() {
        let text = text_of(vec!["title", "header", "row one", "row two"]);
        let out = highlight_selected_line(text, 3, highlight_style(false));
        assert!(out.lines[3]
            .spans
            .iter()
            .all(|s| s.style.add_modifier.contains(Modifier::REVERSED)));
        assert!(out.lines[2]
            .spans
            .iter()
            .all(|s| !s.style.add_modifier.contains(Modifier::REVERSED)));
        // Out-of-range line index is a no-op.
        let text = text_of(vec!["only"]);
        assert_eq!(highlight_selected_line(text.clone(), 9, highlight_style(false)), text);
    }

    #[test]
    fn flatten_orders_roots_and_children_by_pss() {
        let procs = vec![
            proc(1, 0, "init", 100),
            proc(10, 1, "sh", 50),
            proc(11, 1, "db", 900),
            proc(12, 10, "firefox", 800),
            proc(13, 10, "editor", 200),
            proc(99, 77, "orphan", 10),
        ];
        let flat = flatten(&procs, "", "");
        let got: Vec<(&str, &str)> =
            flat.iter().map(|(prefix, p)| (prefix.as_str(), p.name.as_str())).collect();
        assert_eq!(
            got,
            [
                ("", "init"),
                ("├─ ", "db"),
                ("└─ ", "sh"),
                ("   ├─ ", "firefox"),
                ("   └─ ", "editor"),
                ("", "orphan")
            ]
        );
    }

    #[test]
    fn flatten_with_query_keeps_matches_and_ancestors_only() {
        let procs = vec![
            proc(1, 0, "init", 100),
            proc(10, 1, "sh", 50),
            proc(11, 1, "db", 900),
            proc(12, 10, "firefox", 800),
            proc(13, 12, "content", 300),
        ];
        let flat = flatten(&procs, "", "FIRE");
        let got: Vec<(&str, &str)> =
            flat.iter().map(|(prefix, p)| (prefix.as_str(), p.name.as_str())).collect();
        assert_eq!(got, [("", "init"), ("└─ ", "sh"), ("   └─ ", "firefox")]);
        assert!(flatten(&procs, "", "zzz").is_empty());
        // The base (-p/config) filter narrows the tree the same way.
        let flat = flatten(&procs, "content", "");
        let got: Vec<(&str, &str)> =
            flat.iter().map(|(prefix, p)| (prefix.as_str(), p.name.as_str())).collect();
        assert_eq!(
            got,
            [("", "init"), ("└─ ", "sh"), ("   └─ ", "firefox"), ("      └─ ", "content")]
        );
        // A parent cycle must still terminate and keep both nodes.
        let cyclic = vec![proc(1, 2, "a", 10), proc(2, 1, "b", 20)];
        assert_eq!(flatten(&cyclic, "", "a").len(), 2);
    }

    #[test]
    fn normal_mode_quits_and_opens_search() {
        let (mut mode, mut query) = (Mode::Normal, String::new());
        assert!(press(&mut mode, &mut query, KeyCode::Char('q')));
        assert!(press(&mut mode, &mut query, KeyCode::Esc));
        assert!(press_key(&mut mode, &mut query, key(KeyCode::Char('c'), KeyModifiers::CONTROL)));
        assert!(!press(&mut mode, &mut query, KeyCode::Char('x')));
        assert!(!press(&mut mode, &mut query, KeyCode::Char('Q'))); // shift-Q: not a plain q
        assert!(!press(&mut mode, &mut query, KeyCode::Char('/')));
        assert_eq!(mode, Mode::Search);
    }

    #[test]
    fn search_mode_types_instead_of_quitting() {
        let (mut mode, mut query) = (Mode::Search, String::new());
        for c in "fireq".chars() {
            assert!(!press(&mut mode, &mut query, KeyCode::Char(c)), "{c}");
        }
        assert_eq!(query, "fireq"); // the q typed, it did not quit
        assert!(!press(&mut mode, &mut query, KeyCode::Backspace));
        assert_eq!(query, "fire");
        // Ctrl-C still quits from search; plain c types.
        assert!(!press(&mut mode, &mut query, KeyCode::Char('c')));
        assert_eq!(query, "firec");
        query.pop();
        assert!(press_key(&mut mode, &mut query, key(KeyCode::Char('c'), KeyModifiers::CONTROL)));
    }

    #[test]
    fn search_enter_keeps_and_esc_clears() {
        let (mut mode, mut query) = (Mode::Search, String::from("fire"));
        assert!(!press(&mut mode, &mut query, KeyCode::Enter));
        assert_eq!((mode, query.as_str()), (Mode::Normal, "fire"));
        // Backspace in normal mode edits the kept query.
        assert!(!press(&mut mode, &mut query, KeyCode::Backspace));
        assert_eq!(query, "fir");
        // Re-enter and Esc clears everything.
        assert!(!press(&mut mode, &mut query, KeyCode::Char('/')));
        assert!(!press(&mut mode, &mut query, KeyCode::Esc));
        assert_eq!((mode, query.as_str()), (Mode::Normal, ""));
    }

    #[test]
    fn release_and_modified_chars_do_not_act() {
        let (mut mode, mut query) = (Mode::Search, String::new());
        let mut rel = key(KeyCode::Char('x'), KeyModifiers::NONE);
        rel.kind = KeyEventKind::Release;
        assert!(!press_key(&mut mode, &mut query, rel));
        let alt = key(KeyCode::Char('x'), KeyModifiers::ALT);
        assert!(!press_key(&mut mode, &mut query, alt));
        assert_eq!(query, "");
    }

    #[test]
    fn visible_filters_by_query_and_recomputes_used() {
        use crate::collect::Program;
        let rep = Report {
            programs: vec![
                Program { name: "firefox".into(), procs: 8, pss_kb: 900 },
                Program { name: "sh".into(), procs: 2, pss_kb: 100 },
            ],
            used_kb: 1000,
            total_kb: 4096,
            skipped: 1,
        };
        assert_eq!(visible(&rep, ""), rep);
        let shown = visible(&rep, "FIRE");
        assert_eq!(shown.programs.len(), 1);
        assert_eq!(shown.programs[0].name, "firefox");
        assert_eq!(shown.used_kb, 900);
        assert_eq!(shown.skipped, 1);
    }

    #[test]
    fn status_line_shows_mode_and_query() {
        assert_eq!(
            status_line(Mode::Normal, "", 0, HINT, Screen::Programs),
            "[q] quit  [/] search  [t] tree"
        );
        assert_eq!(
            status_line(Mode::Normal, "", 0, HINT, Screen::Tree),
            "[q] quit  [/] search  [t] table  [j/k] scroll"
        );
        assert_eq!(
            status_line(Mode::Normal, "fire", 2, HINT, Screen::Programs),
            "[q] quit  [/] search  [t] toggle  filter: /fire"
        );
        assert_eq!(
            status_line(Mode::Search, "fire", 1, HINT, Screen::Tree),
            "/fire▌  1 match  [enter] done  [esc] clear"
        );
        assert_eq!(
            status_line(Mode::Search, "fire", 3, HINT, Screen::Programs),
            "/fire▌  3 matches  [enter] done  [esc] clear"
        );
    }

    fn text_of<'a>(lines: Vec<&'a str>) -> Text<'a> {
        Text::from(lines.into_iter().map(Line::from).collect::<Vec<_>>())
    }

    #[test]
    fn highlight_matches_marks_query_in_rows_only() {
        // Pretty layout: title box (3), border/header/separator (3), rows,
        // bottom border. The header must stay untouched even when the
        // query matches its text.
        let text = text_of(vec![
            "3 programs in title",
            "┌───┐",
            "│ x │",
            "└───┘",
            "┌ Prog ram ┐",
            "│ PROGRAM  │",
            "├──────────┤",
            "│ firefox  │",
            "│ sh       │",
            "└──────────┘",
        ]);
        let out = highlight_matches(text, "FIRE", true);
        let row = &out.lines[7];
        let marked: Vec<_> = row
            .spans
            .iter()
            .filter(|s| s.style.fg == Some(Color::Yellow))
            .map(|s| s.content.as_ref())
            .collect();
        assert_eq!(marked, ["fire"], "{row:?}");
        // Header (line 5) and the non-matching row keep their plain style.
        assert!(out.lines[5].spans.iter().all(|s| s.style.fg != Some(Color::Yellow)));
        assert!(out.lines[8].spans.iter().all(|s| s.style.fg != Some(Color::Yellow)));

        // A match spanning several spans is split across all of them.
        let split = Text::from(vec![
            Line::from(vec![Span::raw("title")]),
            Line::from(vec![Span::raw("PROGRAM")]),
            Line::from(vec![Span::raw("│ fire"), Span::raw("fox │")]),
        ]);
        let out = highlight_matches(split, "firefox", false);
        let marked: Vec<_> = out.lines[2]
            .spans
            .iter()
            .filter(|s| s.style.add_modifier.contains(Modifier::REVERSED))
            .map(|s| s.content.as_ref())
            .collect();
        assert_eq!(marked, ["fire", "fox"]);
    }

    #[test]
    fn highlight_with_empty_query_is_identity() {
        let text = text_of(vec!["a", "b", "firefox"]);
        assert_eq!(highlight_matches(text.clone(), "", true), text);
    }

    #[test]
    fn top_zero_is_capped_to_height_not_all() {
        // 24-line terminal: 1 status + 7 chrome (pretty) leaves 16 rows.
        assert_eq!(effective_top(0, 23, true), 16);
        assert_eq!(effective_top(0, 23, false), 21);
    }

    #[test]
    fn explicit_top_is_capped_but_not_grown() {
        assert_eq!(effective_top(10, 23, true), 10);
        assert_eq!(effective_top(50, 23, true), 16);
    }

    #[test]
    fn status_text_puts_hint_before_the_note() {
        let mut rep = Report::default();
        assert_eq!(status_text(&rep, HINT), HINT);
        rep.skipped = 3;
        let text = status_text(&rep, HINT);
        assert!(text.starts_with(HINT), "{text}");
        assert!(text.contains("skipped 3 process(es)"), "{text}");
    }

    #[test]
    fn tiny_terminal_keeps_one_row() {
        assert_eq!(effective_top(0, 3, true), 1);
        assert_eq!(effective_top(5, 0, false), 1);
    }
}
