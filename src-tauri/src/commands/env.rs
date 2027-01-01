use crate::envfile::{parse_env, serialize_env};
use crate::models::EnvVar;
use std::fs;
use tauri::{AppHandle, Manager};

fn env_path(app: &AppHandle) -> Result<std::path::PathBuf, String> {
    app.path()
        .resource_dir()
        .map(|dir| dir.join(".env"))
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub fn get_env_vars(app: AppHandle) -> Result<Vec<EnvVar>, String> {
    let content = fs::read_to_string(env_path(&app)?).unwrap_or_default();
    Ok(parse_env(&content))
}

#[tauri::command]
pub fn save_env_vars(app: AppHandle, vars: Vec<EnvVar>) -> Result<(), String> {
    fs::write(env_path(&app)?, serialize_env(&vars)).map_err(|e| e.to_string())
}
