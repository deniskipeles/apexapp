use serde::{Deserialize, Serialize};


#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct PlatformInfo {
    pub platform: String,
    pub arch: String,
    pub os_version: String,
    pub hostname: String,
    pub app_version: String,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
pub struct EnvVar {
    pub key: String,
    pub value: String,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct PrinterInfo {
    pub id: String,
    pub name: String,
    #[serde(rename = "Name")]
    pub system_name: String,
    pub is_default: bool,
    #[serde(rename = "Priority")]
    pub priority: u32,
    #[serde(rename = "PrinterStatus")]
    pub printer_status: u32,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct SavePdfPayload {
    pub file_name: String,
    pub pdf_base64: String,
    #[serde(default)]
    pub custom_dir: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct ExportFilePayload {
    pub file_name: String,
    pub base64_data: String,
    #[serde(default)]
    pub custom_dir: Option<String>,
    #[serde(default)]
    pub auto_open: Option<bool>,
}

// ── NEW OS TELEMETRY & PERIPHERAL MODELS ────────────────────────────────────

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct BatteryStatus {
    pub has_battery: bool,
    pub percentage: u8,
    pub is_charging: bool,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct NetworkStatus {
    pub is_online: bool,
    pub local_ip: String,
    pub gateway_ping_ms: Option<u64>,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct ScaleReading {
    pub success: bool,
    pub raw: String,
    pub weight: Option<f64>,
    pub unit: Option<String>,
    pub stable: bool,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn env_var_serializes_key_and_value() {
        let var = EnvVar {
            key: "HOST".to_string(),
            value: "0.0.0.0".to_string(),
        };
        let json = serde_json::to_string(&var).unwrap();
        assert_eq!(json, r#"{"key":"HOST","value":"0.0.0.0"}"#);
    }

    #[test]
    fn printer_info_uses_legacy_field_names() {
        let printer = PrinterInfo {
            id: "p1".to_string(),
            name: "Front Counter".to_string(),
            system_name: "Front Counter".to_string(),
            is_default: true,
            priority: 1,
            printer_status: 0,
        };
        let json = serde_json::to_value(&printer).unwrap();
        assert_eq!(json["Name"], "Front Counter");
        assert_eq!(json["Priority"], 1);
        assert_eq!(json["PrinterStatus"], 0);
        assert_eq!(json["is_default"], true);
    }

    #[test]
    fn printer_info_round_trips() {
        let printer = PrinterInfo {
            id: "p1".to_string(),
            name: "Bar".to_string(),
            system_name: "Bar".to_string(),
            is_default: false,
            priority: 0,
            printer_status: 3,
        };
        let json = serde_json::to_string(&printer).unwrap();
        let parsed: PrinterInfo = serde_json::from_str(&json).unwrap();
        assert_eq!(parsed.name, "Bar");
        assert_eq!(parsed.printer_status, 3);
    }

    #[test]
    fn save_pdf_payload_defaults_missing_custom_dir() {
        let payload: SavePdfPayload =
            serde_json::from_str(r#"{"file_name":"receipt.pdf","pdf_base64":"AAAA"}"#).unwrap();
        assert_eq!(payload.file_name, "receipt.pdf");
        assert_eq!(payload.custom_dir, None);
    }

    #[test]
    fn export_file_payload_defaults_optional_fields() {
        let payload: ExportFilePayload =
            serde_json::from_str(r#"{"file_name":"a.csv","base64_data":"AAAA"}"#).unwrap();
        assert_eq!(payload.custom_dir, None);
        assert_eq!(payload.auto_open, None);
    }

    #[test]
    fn export_file_payload_accepts_optional_fields() {
        let payload: ExportFilePayload = serde_json::from_str(
            r#"{"file_name":"a.csv","base64_data":"AAAA","custom_dir":"/tmp","auto_open":true}"#,
        )
        .unwrap();
        assert_eq!(payload.custom_dir.as_deref(), Some("/tmp"));
        assert_eq!(payload.auto_open, Some(true));
    }

    #[test]
    fn scale_reading_deserializes_optional_weight() {
        let reading: ScaleReading =
            serde_json::from_str(r#"{"success":true,"raw":"1.25 kg","weight":1.25,"stable":true}"#)
                .unwrap();
        assert_eq!(reading.weight, Some(1.25));
        assert_eq!(reading.unit, None);

        let failed: ScaleReading =
            serde_json::from_str(r#"{"success":false,"raw":"timeout","stable":false}"#).unwrap();
        assert_eq!(failed.weight, None);
    }

    #[test]
    fn network_status_serializes_optional_latency() {
        let status = NetworkStatus {
            is_online: true,
            local_ip: "192.168.1.20".to_string(),
            gateway_ping_ms: None,
        };
        let json = serde_json::to_value(&status).unwrap();
        assert_eq!(json["is_online"], true);
        assert_eq!(json["local_ip"], "192.168.1.20");
        assert!(json["gateway_ping_ms"].is_null());
    }

    #[test]
    fn battery_status_round_trips() {
        let status = BatteryStatus {
            has_battery: true,
            percentage: 82,
            is_charging: false,
        };
        let json = serde_json::to_string(&status).unwrap();
        let parsed: BatteryStatus = serde_json::from_str(&json).unwrap();
        assert_eq!(parsed.percentage, 82);
        assert!(!parsed.is_charging);
    }
}
