//! Interactive terminal UI: the same table as static mode, redrawn on each
//! scan. Reuses `render` verbatim (ANSI converted to ratatui text), so the
//! two displays cannot drift. `q`/Esc/Ctrl-C quits; the refresh interval
//! comes from the caller (config file, CLI flag, or default).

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
    let mut last_refresh = Instant::now();
    loop {
        terminal.draw(|frame| {
            let chunks = Layout::vertical([Constraint::Min(0), Constraint::Length(1)])
                .split(frame.area());
            let rows_top = effective_top(view.top, chunks[0].height, view.pretty);
            let text = render::render(
                report,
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
            frame.render_widget(Paragraph::new(status_text(report, status)), chunks[1]);
        })?;

        if event::poll(POLL)? && let Event::Key(key) = event::read()? {
            if is_quit(key) {
                return Ok(());
            }
            continue; // other keys: redraw below, no state to change yet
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

fn status_text(report: &Report, status: &str) -> String {
    // Hint first: the skipped-process note is long and the status row is
    // clipped at terminal width, so a trailing hint would be cut off.
    match render::footer(report) {
        Some(note) => format!("{status} · {note}"),
        None => status.to_string(),
    }
}

fn is_quit(key: KeyEvent) -> bool {
    if key.kind == KeyEventKind::Release {
        return false;
    }
    match key.code {
        KeyCode::Char('q') | KeyCode::Esc => key.modifiers.is_empty(),
        KeyCode::Char('c') => key.modifiers.contains(KeyModifiers::CONTROL),
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn key(code: KeyCode, modifiers: KeyModifiers) -> KeyEvent {
        KeyEvent::new(code, modifiers)
    }

    #[test]
    fn quit_keys() {
        assert!(is_quit(key(KeyCode::Char('q'), KeyModifiers::NONE)));
        assert!(is_quit(key(KeyCode::Esc, KeyModifiers::NONE)));
        assert!(is_quit(key(KeyCode::Char('c'), KeyModifiers::CONTROL)));
        assert!(!is_quit(key(KeyCode::Char('c'), KeyModifiers::NONE)));
        assert!(!is_quit(key(KeyCode::Char('x'), KeyModifiers::NONE)));
        assert!(!is_quit(key(KeyCode::Char('q'), KeyModifiers::CONTROL)));
    }

    #[test]
    fn release_events_do_not_quit() {
        let mut rel = key(KeyCode::Char('q'), KeyModifiers::NONE);
        rel.kind = KeyEventKind::Release;
        assert!(!is_quit(rel));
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
