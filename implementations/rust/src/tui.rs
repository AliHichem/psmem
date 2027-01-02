//! Interactive terminal UI: the same table as static mode, redrawn on each
//! scan. Reuses `render` verbatim (ANSI converted to ratatui text), so the
//! two displays cannot drift. `q`/Esc/Ctrl-C quits; `/` opens a search
//! prompt that filters by program name live. The refresh interval comes
//! from the caller (config file, CLI flag, or default).

use std::error::Error;
use std::io::{self, IsTerminal};
use std::time::{Duration, Instant};

use ansi_to_tui::IntoText;
use crossterm::event::{self, Event, KeyCode, KeyEvent, KeyEventKind, KeyModifiers};
use ratatui::layout::{Constraint, Layout};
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
            let text = text.into_text().unwrap_or_else(|_| text.as_str().into());
            frame.render_widget(Paragraph::new(text), chunks[0]);
            let line = status_line(mode, &query, status);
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

fn status_line(mode: Mode, query: &str, status: &str) -> String {
    match mode {
        Mode::Search => format!("/{query}▌  [enter] done  [esc] clear"),
        Mode::Normal if query.is_empty() => format!("{status}  [/] search"),
        Mode::Normal => format!("{status}  [/] search  filter: /{query}"),
    }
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
        assert_eq!(status_line(Mode::Normal, "", HINT), "[q] quit  [/] search");
        assert_eq!(
            status_line(Mode::Normal, "fire", HINT),
            "[q] quit  [/] search  filter: /fire"
        );
        assert_eq!(
            status_line(Mode::Search, "fire", HINT),
            "/fire▌  [enter] done  [esc] clear"
        );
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
