//! User configuration: defaults for the Rust implementation.
//!
//! Read from `${XDG_CONFIG_HOME:-$HOME/.config}/psmem/config.toml` — the
//! same directory the launcher keeps its `impl` default in. A missing file
//! means defaults; a malformed one is an error, never silently ignored.
//! CLI flags override every key here.

use std::env;
use std::error::Error;
use std::ffi::OsStr;
use std::fmt;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::time::Duration;

use serde::Deserialize;

use crate::collect::Sort;

pub const DEFAULT_REFRESH: Duration = Duration::from_secs(2);
pub const DEFAULT_TOP: i64 = 50;

/// Validated configuration. `None` keys mean "no config default; the
/// built-in default applies".
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Config {
    pub refresh_interval: Duration,
    pub top_n: Option<i64>,
    pub filter: Option<String>,
    pub sort: Sort,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            refresh_interval: DEFAULT_REFRESH,
            top_n: None,
            filter: None,
            sort: Sort::Memory,
        }
    }
}

impl Config {
    /// CLI flag wins over the config file.
    pub fn resolve(&self, cli: Option<Duration>) -> Duration {
        cli.unwrap_or(self.refresh_interval)
    }

    /// CLI `-n` wins over `top_n`; final fallback is 50. Negative means
    /// all, as on the CLI, converted to the renderer's 0 for "all".
    pub fn resolve_top(&self, cli: Option<i64>) -> usize {
        usize::try_from(cli.or(self.top_n).unwrap_or(DEFAULT_TOP)).unwrap_or(0)
    }

    /// CLI `-p` wins over `filter`; an empty filter filters nothing.
    pub fn resolve_filter(&self, cli: Option<String>) -> Option<String> {
        cli.or_else(|| self.filter.clone()).filter(|s| !s.is_empty())
    }

    /// CLI `--sort` wins over `sort`.
    pub fn resolve_sort(&self, cli: Option<Sort>) -> Sort {
        cli.unwrap_or(self.sort)
    }
}

#[derive(Debug)]
pub enum ConfigError {
    Io { path: PathBuf, source: io::Error },
    Parse { path: PathBuf, source: toml::de::Error },
    Invalid { path: PathBuf, message: String },
}

impl fmt::Display for ConfigError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io { path, source } => write!(f, "read {}: {source}", path.display()),
            Self::Parse { path, source } => write!(f, "parse {}: {source}", path.display()),
            Self::Invalid { path, message } => write!(f, "{}: {message}", path.display()),
        }
    }
}

impl Error for ConfigError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            Self::Io { source, .. } => Some(source),
            Self::Parse { source, .. } => Some(source),
            Self::Invalid { .. } => None,
        }
    }
}

/// The config file as written by the user; unknown keys are rejected so a
/// typo cannot silently do nothing.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RawConfig {
    refresh_interval_secs: Option<f64>,
    top_n: Option<i64>,
    filter: Option<String>,
    sort: Option<String>,
}

/// Loads the user config, or the defaults when no file exists.
pub fn load() -> Result<Config, ConfigError> {
    match config_path() {
        Some(path) => load_from(&path),
        None => Ok(Config::default()),
    }
}

fn load_from(path: &Path) -> Result<Config, ConfigError> {
    let text = match fs::read_to_string(path) {
        Ok(text) => text,
        Err(source) if source.kind() == io::ErrorKind::NotFound => return Ok(Config::default()),
        Err(source) => return Err(ConfigError::Io { path: path.to_path_buf(), source }),
    };
    parse_with_path(&text, path)
}

fn parse_with_path(text: &str, path: &Path) -> Result<Config, ConfigError> {
    let raw: RawConfig =
        toml::from_str(text).map_err(|source| ConfigError::Parse { path: path.to_path_buf(), source })?;
    let invalid = |message: String| ConfigError::Invalid { path: path.to_path_buf(), message };
    let refresh_interval = match raw.refresh_interval_secs {
        Some(secs) => validate_interval(secs).map_err(invalid)?,
        None => DEFAULT_REFRESH,
    };
    let sort = match raw.sort.as_deref() {
        Some(s) => Sort::parse(s).map_err(invalid)?,
        None => Sort::Memory,
    };
    // An empty filter filters nothing, matching `-p ""` on the CLI.
    let filter = raw.filter.filter(|s| !s.is_empty());
    Ok(Config { refresh_interval, top_n: raw.top_n, filter, sort })
}

#[cfg(test)]
fn parse(text: &str) -> Result<Config, ConfigError> {
    parse_with_path(text, Path::new("config.toml"))
}

/// Seconds (fractional allowed) to a Duration; the shared check behind the
/// config key and the `--refresh-interval` flag.
fn validate_interval(secs: f64) -> Result<Duration, String> {
    if !secs.is_finite() || secs <= 0.0 {
        return Err(format!("refresh interval must be a positive number of seconds, got {secs}"));
    }
    Ok(Duration::from_secs_f64(secs))
}

/// Clap value parser for `--refresh-interval`.
pub fn parse_interval_secs(s: &str) -> Result<Duration, String> {
    let secs: f64 = s.parse().map_err(|_| format!("not a number: {s}"))?;
    validate_interval(secs)
}

fn config_path() -> Option<PathBuf> {
    config_path_from(env::var_os("XDG_CONFIG_HOME").as_deref(), env::var_os("HOME").as_deref())
}

/// `${XDG_CONFIG_HOME}/psmem/config.toml`, falling back to
/// `$HOME/.config/psmem/config.toml`. Per the XDG spec, empty or relative
/// values are ignored.
fn config_path_from(xdg: Option<&OsStr>, home: Option<&OsStr>) -> Option<PathBuf> {
    let base = xdg.filter(|v| !v.is_empty()).map(PathBuf::from).filter(|p| p.is_absolute());
    let base = match base {
        Some(base) => Some(base),
        None => home
            .filter(|v| !v.is_empty())
            .map(PathBuf::from)
            .filter(|p| p.is_absolute())
            .map(|h| h.join(".config")),
    };
    base.map(|b| b.join("psmem").join("config.toml"))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn secs(d: Duration) -> f64 {
        d.as_secs_f64()
    }

    #[test]
    fn defaults_without_keys() {
        let cfg = parse("").unwrap();
        assert_eq!(cfg.refresh_interval, DEFAULT_REFRESH);
        assert_eq!(cfg.top_n, None);
        assert_eq!(cfg.filter, None);
        assert_eq!(cfg.sort, Sort::Memory);
        assert_eq!(cfg.resolve_top(None), 50);
        let cfg = parse("# only a comment\n").unwrap();
        assert_eq!(cfg.refresh_interval, DEFAULT_REFRESH);
    }

    #[test]
    fn reads_top_filter_and_sort() {
        let cfg = parse("top_n = 10\nfilter = \"firefox\"\nsort = \"name\"\n").unwrap();
        assert_eq!(cfg.top_n, Some(10));
        assert_eq!(cfg.filter.as_deref(), Some("firefox"));
        assert_eq!(cfg.sort, Sort::Name);
        assert_eq!(cfg.resolve_top(None), 10);
        // Negative top_n means all, like the CLI.
        let cfg = parse("top_n = -1\n").unwrap();
        assert_eq!(cfg.resolve_top(None), 0);
        // Empty filter filters nothing.
        let cfg = parse("filter = \"\"\n").unwrap();
        assert_eq!(cfg.filter, None);
    }

    #[test]
    fn rejects_unknown_sort_value() {
        assert!(matches!(parse("sort = \"size\"\n"), Err(ConfigError::Invalid { .. })));
        assert!(matches!(parse("sort = \"Name\"\n"), Err(ConfigError::Invalid { .. })));
    }

    #[test]
    fn cli_wins_for_top_filter_and_sort() {
        let cfg = parse("top_n = 10\nfilter = \"firefox\"\nsort = \"name\"\n").unwrap();
        assert_eq!(cfg.resolve_top(Some(3)), 3);
        assert_eq!(cfg.resolve_top(Some(0)), 0);
        assert_eq!(cfg.resolve_filter(Some("sh".into())).as_deref(), Some("sh"));
        assert_eq!(cfg.resolve_filter(None).as_deref(), Some("firefox"));
        assert_eq!(cfg.resolve_filter(Some(String::new())), None);
        assert_eq!(cfg.resolve_sort(Some(Sort::Procs)), Sort::Procs);
        assert_eq!(cfg.resolve_sort(None), Sort::Name);
    }

    #[test]
    fn reads_fractional_and_integer_seconds() {
        assert_eq!(secs(parse("refresh_interval_secs = 5\n").unwrap().refresh_interval), 5.0);
        assert_eq!(secs(parse("refresh_interval_secs = 0.5\n").unwrap().refresh_interval), 0.5);
    }

    #[test]
    fn rejects_unknown_keys_bad_toml_and_bad_values() {
        assert!(matches!(parse("refres_interval_secs = 5\n"), Err(ConfigError::Parse { .. })));
        assert!(matches!(parse("refresh_interval_secs = [\n"), Err(ConfigError::Parse { .. })));
        assert!(matches!(parse("refresh_interval_secs = \"5\"\n"), Err(ConfigError::Parse { .. })));
        for bad in ["0", "-1", "inf", "nan"] {
            assert!(
                matches!(parse(&format!("refresh_interval_secs = {bad}\n")), Err(ConfigError::Invalid { .. })),
                "{bad}"
            );
        }
    }

    #[test]
    fn cli_value_parser_shares_validation() {
        assert_eq!(parse_interval_secs("1.5").unwrap(), Duration::from_millis(1500));
        assert!(parse_interval_secs("0").is_err());
        assert!(parse_interval_secs("-2").is_err());
        assert!(parse_interval_secs("soon").is_err());
    }

    #[test]
    fn cli_overrides_config() {
        let cfg = parse("refresh_interval_secs = 9\n").unwrap();
        assert_eq!(cfg.resolve(None), Duration::from_secs(9));
        assert_eq!(cfg.resolve(Some(Duration::from_secs(1))), Duration::from_secs(1));
    }

    #[test]
    fn path_resolution_prefers_absolute_xdg_then_home() {
        let xdg = OsStr::new("/xdg");
        let home = OsStr::new("/home/u");
        assert_eq!(
            config_path_from(Some(xdg), Some(home)),
            Some(PathBuf::from("/xdg/psmem/config.toml"))
        );
        assert_eq!(
            config_path_from(None, Some(home)),
            Some(PathBuf::from("/home/u/.config/psmem/config.toml"))
        );
        // Empty or relative XDG falls back to HOME; nothing usable means no file.
        assert_eq!(config_path_from(Some(OsStr::new("")), Some(home)), config_path_from(None, Some(home)));
        assert_eq!(config_path_from(Some(OsStr::new("rel")), Some(home)), config_path_from(None, Some(home)));
        assert_eq!(config_path_from(None, None), None);
        assert_eq!(config_path_from(Some(OsStr::new("rel")), None), None);
    }

    #[test]
    fn missing_file_is_defaults_and_present_file_is_read() {
        let mut dir = std::env::temp_dir();
        dir.push(format!("psmem_rust-config-{}-{}", std::process::id(), std::thread::current().name().unwrap_or("t")));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("config.toml");
        assert_eq!(load_from(&path).unwrap(), Config::default());

        fs::write(&path, "refresh_interval_secs = 7\n").unwrap();
        assert_eq!(load_from(&path).unwrap().refresh_interval, Duration::from_secs(7));

        fs::write(&path, "nope = 1\n").unwrap();
        match load_from(&path) {
            Err(ConfigError::Parse { path: p, .. }) => assert_eq!(p, path),
            other => panic!("expected parse error naming the file, got {other:?}"),
        }
        let _ = fs::remove_dir_all(&dir);
    }
}
