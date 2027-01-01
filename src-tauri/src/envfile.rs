//! Reading and writing the `.env` file that ApexKit consumes.
//!
//! Kept free of Tauri types so the parsing rules can be unit tested.

use crate::models::EnvVar;

/// Parses `KEY=VALUE` lines, skipping blanks and `#` comments.
///
/// Values may be wrapped in single or double quotes and the surrounding
/// whitespace is stripped. Everything after the first `=` belongs to the value.
pub fn parse_env(content: &str) -> Vec<EnvVar> {
    let mut vars = Vec::new();
    for line in content.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if let Some((key, value)) = trimmed.split_once('=') {
            vars.push(EnvVar {
                key: key.trim().to_string(),
                value: value.trim().trim_matches('"').trim_matches('\'').to_string(),
            });
        }
    }
    vars
}

/// Serializes variables back into the quoted form ApexKit reads.
pub fn serialize_env(vars: &[EnvVar]) -> String {
    let mut content = String::new();
    for var in vars {
        content.push_str(&format!("{}=\"{}\"\n", var.key, var.value));
    }
    content
}

#[cfg(test)]
mod tests {
    use super::*;

    fn var(key: &str, value: &str) -> EnvVar {
        EnvVar {
            key: key.to_string(),
            value: value.to_string(),
        }
    }

    #[test]
    fn parses_simple_pairs() {
        let parsed = parse_env("HOST=0.0.0.0\nPORT=5000\n");
        assert_eq!(parsed, vec![var("HOST", "0.0.0.0"), var("PORT", "5000")]);
    }

    #[test]
    fn skips_comments_and_blank_lines() {
        let content = "# comment\n\n   \nAPI_KEY=abc\n  # indented comment\n";
        assert_eq!(parse_env(content), vec![var("API_KEY", "abc")]);
    }

    #[test]
    fn strips_quotes_and_surrounding_whitespace() {
        let content = "A=\"quoted\"\nB='single'\nC = spaced \n";
        assert_eq!(
            parse_env(content),
            vec![var("A", "quoted"), var("B", "single"), var("C", "spaced")]
        );
    }

    #[test]
    fn keeps_everything_after_the_first_equals() {
        let parsed = parse_env("DATABASE_URL=postgres://u:p@host/db?x=1&y=2\n");
        assert_eq!(
            parsed,
            vec![var("DATABASE_URL", "postgres://u:p@host/db?x=1&y=2")]
        );
    }

    #[test]
    fn keeps_empty_values() {
        assert_eq!(parse_env("EMPTY=\n"), vec![var("EMPTY", "")]);
    }

    #[test]
    fn ignores_lines_without_an_equals_sign() {
        assert_eq!(parse_env("JUST_A_WORD\nKEY=value\n"), vec![var("KEY", "value")]);
    }

    #[test]
    fn serialize_quotes_every_value() {
        let vars = vec![var("HOST", "0.0.0.0"), var("EMPTY", "")];
        assert_eq!(serialize_env(&vars), "HOST=\"0.0.0.0\"\nEMPTY=\"\"\n");
    }

    #[test]
    fn serialize_then_parse_round_trips() {
        let vars = vec![var("HOST", "0.0.0.0"), var("PORT", "5000"), var("EMPTY", "")];
        assert_eq!(parse_env(&serialize_env(&vars)), vars);
    }

    #[test]
    fn serialize_empty_list_is_empty_string() {
        assert_eq!(serialize_env(&[]), "");
    }
}
