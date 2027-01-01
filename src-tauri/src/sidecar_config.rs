//! Pure building blocks for the sidecar supervisor: cloudflared arguments,
//! the generated FRP client config, and the log-line classification used to
//! turn tunnel output into UI events.
//!
//! Kept free of Tauri types so everything here can be unit tested.

/// Port ApexKit listens on inside the desktop app.
pub const APEX_PORT: u16 = 5000;
/// FRP server used when the user does not override it.
pub const DEFAULT_FRP_SERVER: &str = "apexkit.io";

/// A single line of tunnel output, already classified.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TunnelEvent {
    /// Tunnel reports it is up; carries the public URL when one is known.
    Connected(Option<String>),
    /// Credentials or domain were rejected.
    Unauthorized,
    /// Nothing the UI needs to act on.
    Ignored,
}

/// Arguments for the `cloudflared` sidecar.
///
/// A non-empty token runs a named (Zero Trust) tunnel, otherwise a quick
/// tunnel is opened for the local ApexKit port.
pub fn cloudflared_args(token: Option<&str>) -> Vec<String> {
    match token.map(str::trim).filter(|t| !t.is_empty()) {
        Some(token) => vec![
            "tunnel".to_string(),
            "--no-autoupdate".to_string(),
            "run".to_string(),
            "--token".to_string(),
            token.to_string(),
        ],
        None => vec![
            "tunnel".to_string(),
            "--url".to_string(),
            format!("http://localhost:{}", APEX_PORT),
        ],
    }
}

/// `true` when `domain` is a bare label that has to be completed with the FRP
/// server host, e.g. `demo` -> `https://demo.apexkit.io`.
pub fn is_subdomain(domain: &str) -> bool {
    !domain.contains('.')
}

/// Public URL users reach the tunnel on.
pub fn frpc_public_url(domain: &str, server_addr: &str) -> String {
    if is_subdomain(domain) {
        format!("https://{}.{}", domain, server_addr)
    } else {
        format!("https://{}", domain)
    }
}

/// Builds the `frpc.toml` written before starting the FRP client.
pub fn frpc_config(server_addr: &str, token: &str, domain: &str, proxy_id: &str) -> String {
    let domain_config = if is_subdomain(domain) {
        format!("subdomain = \"{}\"", domain)
    } else {
        format!("customDomains = [\"{}\"]", domain)
    };

    format!(
        r#"
serverAddr = "{}"
serverPort = 443
user = "{}"

[transport]
protocol = "wss"

[[proxies]]
name = "apexkit-tunnel-{}"
type = "http"
localPort = {}
{}
"#,
        server_addr, token, proxy_id, APEX_PORT, domain_config
    )
}

/// Extracts a quick-tunnel (`*.trycloudflare.com`) URL from a log line.
pub fn quick_tunnel_url(line: &str) -> Option<String> {
    line.split_whitespace()
        .map(|word| word.trim_end_matches(|c: char| !c.is_ascii_graphic() || c == ')' || c == ']'))
        .find(|word| word.starts_with("https://") && word.contains(".trycloudflare.com"))
        .map(str::to_string)
}

/// Classifies a `cloudflared` log line.
pub fn classify_cloudflared_line(line: &str, managed: bool) -> TunnelEvent {
    if managed {
        if line.contains("Registered tunnel connection") || line.contains("Connection") {
            return TunnelEvent::Connected(None);
        }
        return TunnelEvent::Ignored;
    }
    match quick_tunnel_url(line) {
        Some(url) => TunnelEvent::Connected(Some(url)),
        None => TunnelEvent::Ignored,
    }
}

/// Classifies an `frpc` log line.
pub fn classify_frpc_line(line: &str) -> TunnelEvent {
    if line.contains("Unauthorized") || line.contains("not authorized") {
        return TunnelEvent::Unauthorized;
    }
    if line.contains("start proxy success") {
        return TunnelEvent::Connected(None);
    }
    TunnelEvent::Ignored
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn quick_tunnel_uses_local_apex_port() {
        assert_eq!(
            cloudflared_args(None),
            vec![
                "tunnel".to_string(),
                "--url".to_string(),
                "http://localhost:5000".to_string()
            ]
        );
    }

    #[test]
    fn blank_token_falls_back_to_quick_tunnel() {
        assert_eq!(cloudflared_args(Some("   ")), cloudflared_args(None));
        assert_eq!(cloudflared_args(Some("")), cloudflared_args(None));
    }

    #[test]
    fn managed_tunnel_passes_trimmed_token() {
        assert_eq!(
            cloudflared_args(Some("  secret-token\n")),
            vec![
                "tunnel".to_string(),
                "--no-autoupdate".to_string(),
                "run".to_string(),
                "--token".to_string(),
                "secret-token".to_string()
            ]
        );
    }

    #[test]
    fn bare_labels_are_subdomains() {
        assert!(is_subdomain("demo"));
        assert!(!is_subdomain("demo.example.com"));
    }

    #[test]
    fn public_url_uses_server_for_subdomains() {
        assert_eq!(frpc_public_url("demo", "apexkit.io"), "https://demo.apexkit.io");
        assert_eq!(
            frpc_public_url("shop.example.com", "apexkit.io"),
            "https://shop.example.com"
        );
    }

    #[test]
    fn frpc_config_contains_connection_details() {
        let config = frpc_config("apexkit.io", "tok-123", "demo", "abcd1234");
        assert!(config.contains("serverAddr = \"apexkit.io\""));
        assert!(config.contains("serverPort = 443"));
        assert!(config.contains("user = \"tok-123\""));
        assert!(config.contains("protocol = \"wss\""));
        assert!(config.contains("name = \"apexkit-tunnel-abcd1234\""));
        assert!(config.contains("type = \"http\""));
        assert!(config.contains("localPort = 5000"));
        assert!(config.contains("subdomain = \"demo\""));
        assert!(!config.contains("customDomains"));
    }

    #[test]
    fn frpc_config_uses_custom_domains_for_fqdn() {
        let config = frpc_config("frp.example.com", "tok", "shop.example.com", "id");
        assert!(config.contains("customDomains = [\"shop.example.com\"]"));
        assert!(!config.contains("subdomain ="));
    }

    #[test]
    fn frpc_config_is_valid_toml() {
        let config = frpc_config("apexkit.io", "tok", "demo", "abcd1234");
        for line in config.lines() {
            let line = line.trim();
            assert!(
                line.is_empty()
                    || line.starts_with('[')
                    || line.contains('=')
                    || line.starts_with('#'),
                "unexpected frpc.toml line: {line}"
            );
        }
    }

    #[test]
    fn extracts_quick_tunnel_url() {
        let line = "2026-01-01T07:28:00Z INF |  https://brave-otter-cake.trycloudflare.com  |";
        assert_eq!(
            quick_tunnel_url(line).as_deref(),
            Some("https://brave-otter-cake.trycloudflare.com")
        );
    }

    #[test]
    fn trims_trailing_punctuation_from_url() {
        let line = "INF Your quick Tunnel is at: https://brave-otter-cake.trycloudflare.com)";
        assert_eq!(
            quick_tunnel_url(line).as_deref(),
            Some("https://brave-otter-cake.trycloudflare.com")
        );
    }

    #[test]
    fn ignores_urls_without_the_quick_tunnel_host() {
        assert_eq!(quick_tunnel_url("INF Registered tunnel connection connIndex=0"), None);
        assert_eq!(quick_tunnel_url("https://example.com"), None);
    }

    #[test]
    fn cloudflared_quick_tunnel_reports_url() {
        let line = "INF https://brave-otter-cake.trycloudflare.com";
        assert_eq!(
            classify_cloudflared_line(line, false),
            TunnelEvent::Connected(Some(
                "https://brave-otter-cake.trycloudflare.com".to_string()
            ))
        );
    }

    #[test]
    fn cloudflared_managed_tunnel_reports_connection() {
        assert_eq!(
            classify_cloudflared_line("INF Registered tunnel connection connIndex=0", true),
            TunnelEvent::Connected(None)
        );
        assert_eq!(
            classify_cloudflared_line("INF https://brave.trycloudflare.com", true),
            TunnelEvent::Ignored
        );
    }

    #[test]
    fn frpc_success_and_auth_failures_are_detected() {
        assert_eq!(
            classify_frpc_line("[apexkit-tunnel-abcd] start proxy success"),
            TunnelEvent::Connected(None)
        );
        assert_eq!(
            classify_frpc_line("login to server failed: Unauthorized"),
            TunnelEvent::Unauthorized
        );
        assert_eq!(
            classify_frpc_line("token in login is not authorized"),
            TunnelEvent::Unauthorized
        );
        assert_eq!(classify_frpc_line("try to connect to server..."), TunnelEvent::Ignored);
    }
}
