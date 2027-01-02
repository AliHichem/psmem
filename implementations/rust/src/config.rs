//! User configuration, currently only the TUI refresh interval.
//!
//! Read from `${XDG_CONFIG_HOME:-$HOME/.config}/psmem/config.toml` — the
//! same directory the launcher keeps its `impl` default in. Consulted only
//! in TUI mode; static and JSON output never read it. A missing file means
//! defaults; a malformed one is an error, never silently ignored.

use std::env;
use std::error::Error;
use std::ffi::OsStr;
use std::fmt;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::time::Duration;

use serde::Deserialize;

pub const DEFAULT_REFRESH: Duration = Duration::from_secs(2);

/// Validated configuration.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Config {
    pub refresh_interval: Duration,
}

impl Default for Config {
    fn default() -> Self {
        Self { refresh_interval: DEFAULT_REFRESH }
    }
}

impl Config {
    /// CLI flag wins over the config file.
    pub fn resolve(self, cli: Option<Duration>) -> Duration {
        cli.unwrap_or(self.refresh_interval)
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
    let refresh_interval = match raw.refresh_interval_secs {
        Some(secs) => validate_interval(secs).map_err(|message| ConfigError::Invalid {
            path: path.to_path_buf(),
            message,
        })?,
        None => DEFAULT_REFRESH,
    };
    Ok(Config { refresh_interval })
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
        let cfg = parse("# only a comment\n").unwrap();
        assert_eq!(cfg.refresh_interval, DEFAULT_REFRESH);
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
