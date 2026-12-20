//! JSON output with the same schema and number formatting as the Go psmem,
//! so the two tools' outputs can be diffed directly.

use serde::Serialize;
use serde_json::value::RawValue;

use crate::collect::Report;

#[derive(Serialize)]
struct JsonReport<'a> {
    total_kb: u64,
    used_kb: u64,
    program_count: usize,
    skipped: usize,
    programs: Vec<JsonProgram<'a>>,
}

#[derive(Serialize)]
struct JsonProgram<'a> {
    name: &'a str,
    procs: usize,
    pss_kb: u64,
    share_percent: Box<RawValue>,
}

/// Pretty-printed report whose `programs` are limited to `top` (0 = all).
/// `program_count` counts every program in `rep`, not just the ones shown.
pub fn render(rep: &Report, top: usize) -> serde_json::Result<String> {
    let programs = rep
        .top(top)
        .iter()
        .map(|p| {
            Ok(JsonProgram {
                name: &p.name,
                procs: p.procs,
                pss_kb: p.pss_kb,
                share_percent: share_json(rep.share(p))?,
            })
        })
        .collect::<serde_json::Result<Vec<_>>>()?;

    serde_json::to_string_pretty(&JsonReport {
        total_kb: rep.total_kb,
        used_kb: rep.used_kb,
        program_count: rep.programs.len(),
        skipped: rep.skipped,
        programs,
    })
}

/// Formats a share the way Go's encoding/json does: shortest decimal, no
/// trailing ".0" for integral values, and exponent form below 1e-6. serde_json
/// would print `0.0` and `100.0`, which would break the diff against psmem.
fn share_json(share: f64) -> serde_json::Result<Box<RawValue>> {
    let text = if share != 0.0 && share.abs() < 1e-6 {
        format!("{share:e}")
    } else {
        format!("{share}")
    };
    RawValue::from_string(text)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn share_matches_go_float_encoding() {
        let text = |v| share_json(v).expect("valid json number").to_string();
        assert_eq!(text(0.0), "0");
        assert_eq!(text(100.0), "100");
        assert_eq!(text(31.25), "31.25");
        assert_eq!(text(1e-7), "1e-7");
    }
}
