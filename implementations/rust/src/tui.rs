//! Interactive terminal UI: the same table as static mode, redrawn on each
//! scan. Reuses `render` verbatim (ANSI converted to ratatui text), so the
//! two displays cannot drift. `q`/Esc/Ctrl-C quits; `/` opens a search
//! prompt in the bottom status line that filters by program name live,
//! with matched text in program names highlighted. The
//! refresh interval comes from the caller (config file, CLI flag, or
//! default).

use std::error::Error;
use std::io::{self, IsTerminal};
use std::time::{Duration, Instant};

use ansi_to_tui::IntoText;
use crossterm::event::{self, Event, KeyCode, KeyEvent, KeyEventKind, KeyModifiers};
use ratatui::layout::{Constraint, Layout};
use ratatui::style::{Color, Modifier, Style};
use ratatui::text::{Line, Span, Text};
use ratatui::widgets::Paragraph;

use crate::collect::{Report, Sort};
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

/// How the table is drawn and how often it rescans.
struct View {
    top: usize,
    pretty: bool,
    refresh: Duration,
    sort: Sort,
}

/// Runs the TUI until quit. `load` performs one scan (+ filter); it is called
/// once before the alternate screen is entered, then on every refresh.
pub fn run<F>(
    top: usize,
    pretty: bool,
    refresh: Duration,
    sort: Sort,
    load: F,
) -> Result<(), Box<dyn Error>>
where
    F: Fn() -> Result<Report, Box<dyn Error>>,
{
    if !io::stdout().is_terminal() || !io::stdin().is_terminal() {
        return Err("--tui requires a terminal on stdin and stdout".into());
    }

    let mut report = load()?;
    let mut status = String::from(HINT);

    let view = View { top, pretty, refresh, sort };
    let mut terminal = ratatui::init();
    let result = event_loop(&mut terminal, &view, &mut report, &mut status, &load);
    ratatui::restore();
    result
}

fn event_loop<F>(
    terminal: &mut ratatui::Terminal<ratatui::backend::CrosstermBackend<io::Stdout>>,
    view: &View,
    report: &mut Report,
    status: &mut String,
    load: &F,
) -> Result<(), Box<dyn Error>>
where
    F: Fn() -> Result<Report, Box<dyn Error>>,
{
    let mut mode = Mode::Normal;
    let mut query = String::new();
    let mut last_refresh = Instant::now();
    loop {
        terminal.draw(|frame| {
            let chunks = Layout::vertical([Constraint::Min(0), Constraint::Length(1)])
                .split(frame.area());
            let shown = visible(report, &query);
            let rows_top = effective_top(view.top, chunks[0].height, view.pretty);
            let text = render::render(
                &shown,
                &render::Options {
                    top: rows_top,
                    width: chunks[0].width as usize,
                    pretty: view.pretty,
                    sort: view.sort,
                },
            );
            // ansi-to-tui only fails on malformed escape sequences; our own
            // renderer emits well-formed ones. Fall back to plain text.
            let mut text = text.into_text().unwrap_or_else(|_| text.as_str().into());
            if !query.is_empty() {
                text = highlight_matches(text, &query, view.pretty);
            }
            frame.render_widget(Paragraph::new(text), chunks[0]);
            let line = status_line(mode, &query, shown.programs.len(), status);
            frame.render_widget(Paragraph::new(status_text(&shown, &line)), chunks[1]);
        })?;

        if event::poll(POLL)? && let Event::Key(key) = event::read()? {
            if on_key(&mut mode, &mut query, key) {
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
            last_refresh = Instant::now();
        }
    }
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

fn status_line(mode: Mode, query: &str, matches: usize, status: &str) -> String {
    match mode {
        // Plain prompt in the status line; only row matches are colored.
        Mode::Search => {
            let noun = if matches == 1 { "match" } else { "matches" };
            format!("/{query}▌  {matches} {noun}  [enter] done  [esc] clear")
        }
        Mode::Normal if query.is_empty() => format!("{status}  [/] search"),
        Mode::Normal => format!("{status}  [/] search  filter: /{query}"),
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
    let mut text = text;
    if query.is_empty() {
        return text;
    }
    let style = highlight_style(pretty);
    // Pretty render: 3-line title box + border/header/separator, rows from
    // line 6, bottom border last. Plain: title + header, rows from line 2.
    let (start, end) = if pretty {
        (6, text.height().saturating_sub(1))
    } else {
        (2, text.height())
    };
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

/// Applies one keypress to the mode/query; returns true when the TUI
/// should quit. Ctrl-C quits in both modes; in search mode `q` types into
/// the query, Enter keeps the filter, and Esc clears it.
fn on_key(mode: &mut Mode, query: &mut String, key: KeyEvent) -> bool {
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

    fn press(mode: &mut Mode, query: &mut String, code: KeyCode) -> bool {
        on_key(mode, query, key(code, KeyModifiers::NONE))
    }

    #[test]
    fn normal_mode_quits_and_opens_search() {
        let (mut mode, mut query) = (Mode::Normal, String::new());
        assert!(press(&mut mode, &mut query, KeyCode::Char('q')));
        assert!(press(&mut mode, &mut query, KeyCode::Esc));
        assert!(on_key(&mut mode, &mut query, key(KeyCode::Char('c'), KeyModifiers::CONTROL)));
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
        assert!(on_key(&mut mode, &mut query, key(KeyCode::Char('c'), KeyModifiers::CONTROL)));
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
        assert!(!on_key(&mut mode, &mut query, rel));
        let alt = key(KeyCode::Char('x'), KeyModifiers::ALT);
        assert!(!on_key(&mut mode, &mut query, alt));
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
        assert_eq!(status_line(Mode::Normal, "", 0, HINT), "[q] quit  [/] search");
        assert_eq!(
            status_line(Mode::Normal, "fire", 2, HINT),
            "[q] quit  [/] search  filter: /fire"
        );
        assert_eq!(
            status_line(Mode::Search, "fire", 1, HINT),
            "/fire▌  1 match  [enter] done  [esc] clear"
        );
        assert_eq!(
            status_line(Mode::Search, "fire", 3, HINT),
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
