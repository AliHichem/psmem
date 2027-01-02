//! Pure parsers for the /proc text formats psmem_rust reads. No I/O, so every
//! format is unit-tested on sample text.

use std::fmt;

#[derive(Debug, PartialEq, Eq)]
pub enum ParseError {
    /// The key does not occur in the text.
    Missing { key: &'static str },
    /// The key occurs but has no value after it.
    NoValue { key: &'static str },
    /// The first field after the key is not an integer.
    BadValue { key: &'static str, value: String },
}

impl fmt::Display for ParseError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Missing { key } => write!(f, "{key} not found"),
            Self::NoValue { key } => write!(f, "{key} has no value"),
            Self::BadValue { key, value } => write!(f, "{key} is not a number: {value:?}"),
        }
    }
}

impl std::error::Error for ParseError {}

/// The `Pss:` value in kB from `/proc/<pid>/smaps_rollup`.
pub fn smaps_rollup_pss(text: &str) -> Result<u64, ParseError> {
    kb_field(text, "Pss:")
}

/// The `MemTotal:` value in kB from `/proc/meminfo`.
pub fn mem_total(text: &str) -> Result<u64, ParseError> {
    kb_field(text, "MemTotal:")
}

/// The parent pid from `/proc/<pid>/stat`. The comm field is parenthesized
/// and may itself contain spaces or parens, so fields are read from the
/// last `)`: state, then ppid.
pub fn ppid(text: &str) -> Result<u32, ParseError> {
    let close = text.rfind(')').ok_or(ParseError::Missing { key: "stat" })?;
    let value =
        text[close + 1..].split_whitespace().nth(1).ok_or(ParseError::NoValue { key: "ppid" })?;
    value.parse().map_err(|_| ParseError::BadValue { key: "ppid", value: value.to_owned() })
}

/// The process name from `/proc/<pid>/comm` without its trailing newline.
/// The kernel truncates comm to 15 bytes, and names may contain spaces.
pub fn comm(text: &str) -> &str {
    text.strip_suffix('\n').unwrap_or(text)
}

/// Parses the first integer after the first line starting with `key`.
fn kb_field(text: &str, key: &'static str) -> Result<u64, ParseError> {
    let rest = text
        .lines()
        .find_map(|line| line.strip_prefix(key))
        .ok_or(ParseError::Missing { key })?;
    let value = rest.split_whitespace().next().ok_or(ParseError::NoValue { key })?;
    value
        .parse()
        .map_err(|_| ParseError::BadValue { key, value: value.to_owned() })
}

#[cfg(test)]
mod tests {
    use super::*;

    const SMAPS_ROLLUP: &str = "\
Rss:               52344 kB
Pss:               12345 kB
Pss_Dirty:          1024 kB
Pss_Anon:           8000 kB
Shared_Clean:      20000 kB
";

    const MEMINFO: &str = "\
MemTotal:       32684568 kB
MemFree:         1234567 kB
MemAvailable:   20000000 kB
";

    #[test]
    fn pss_is_the_exact_pss_line_not_a_prefix_match() {
        assert_eq!(smaps_rollup_pss(SMAPS_ROLLUP), Ok(12345));
    }

    #[test]
    fn pss_without_pss_line_is_missing_even_with_pss_variants() {
        let text = "Pss_Anon:  8000 kB\nPss_File:  4000 kB\n";
        assert_eq!(smaps_rollup_pss(text), Err(ParseError::Missing { key: "Pss:" }));
    }

    #[test]
    fn pss_without_value_is_no_value() {
        assert_eq!(smaps_rollup_pss("Pss:\n"), Err(ParseError::NoValue { key: "Pss:" }));
    }

    #[test]
    fn pss_non_numeric_value_is_bad_value() {
        assert_eq!(
            smaps_rollup_pss("Pss: abc kB\n"),
            Err(ParseError::BadValue { key: "Pss:", value: "abc".to_owned() })
        );
    }

    #[test]
    fn mem_total_reads_meminfo_in_kb() {
        assert_eq!(mem_total(MEMINFO), Ok(32_684_568));
    }

    #[test]
    fn mem_total_missing_from_meminfo() {
        assert_eq!(
            mem_total("MemFree:  1 kB\n"),
            Err(ParseError::Missing { key: "MemTotal:" })
        );
    }

    #[test]
    fn ppid_follows_state_after_the_last_paren() {
        assert_eq!(ppid("123 (firefox) S 456 123 0 -1"), Ok(456));
        assert_eq!(ppid("123 (Isolated Web Co) S 45 123"), Ok(45));
        assert_eq!(ppid("1 (a)b) R 0 1"), Ok(0));
        assert_eq!(ppid("no parens here"), Err(ParseError::Missing { key: "stat" }));
        assert_eq!(ppid("123 (x) S"), Err(ParseError::NoValue { key: "ppid" }));
        assert_eq!(
            ppid("123 (x) S -1 0"),
            Err(ParseError::BadValue { key: "ppid", value: "-1".into() })
        );
    }

    #[test]
    fn comm_strips_only_the_trailing_newline() {
        assert_eq!(comm("firefox\n"), "firefox");
        assert_eq!(comm("Isolated Web Co\n"), "Isolated Web Co");
        assert_eq!(comm("no-newline"), "no-newline");
        assert_eq!(comm("trailing spaces \n"), "trailing spaces ");
    }
}
