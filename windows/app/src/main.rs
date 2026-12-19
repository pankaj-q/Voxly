#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod coordinator;
mod model_manager;
mod transcription;

use coordinator::{AppCoordinator, UiStateSnapshot, UpdateCheckResponse};
use std::sync::Arc;
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{Manager, State, WindowEvent};
use voxly_core::models::AppConfig;
use voxly_win32::acquire_single_instance_or_focus;
use voxly_win32::permissions::{
    open_windows_settings_uri, restart_application, reveal_exe_in_explorer,
};
use voxly_win32::sounds::play_cue_by_name;

fn maybe_play_ui_cue(coord: &AppCoordinator, cue: &str) {
    let enabled = coord
        .config
        .lock()
        .map(|g| g.ui_sound_effects_enabled)
        .unwrap_or(true);
    if enabled {
        play_cue_by_name(cue);
    }
}

#[tauri::command]
fn get_state(coord: State<'_, Arc<AppCoordinator>>) -> UiStateSnapshot {
    coord.snapshot()
}

#[tauri::command]
fn save_config(coord: State<'_, Arc<AppCoordinator>>, config: AppConfig) -> Result<UiStateSnapshot, String> {
    maybe_play_ui_cue(&coord, "kenney:toggle_001");
    coord.update_config(config)
}

#[tauri::command]
fn save_secrets(
    coord: State<'_, Arc<AppCoordinator>>,
    groq_api_key: String,
    open_ai_api_key: String,
    cloud_llm_api_key: String,
) -> Result<UiStateSnapshot, String> {
    maybe_play_ui_cue(&coord, "kenney:confirmation_002");
    coord.update_secrets(groq_api_key, open_ai_api_key, cloud_llm_api_key)
}

#[tauri::command]
fn clear_secret(
    coord: State<'_, Arc<AppCoordinator>>,
    provider: String,
) -> Result<UiStateSnapshot, String> {
    maybe_play_ui_cue(&coord, "kenney:toggle_001");
    coord.clear_secret(&provider)
}

#[tauri::command]
fn toggle_recording(coord: State<'_, Arc<AppCoordinator>>) -> UiStateSnapshot {
    maybe_play_ui_cue(&coord, "kenney:click_004");
    coord.toggle_manual_recording();
    coord.snapshot()
}

#[tauri::command]
fn clear_history(coord: State<'_, Arc<AppCoordinator>>) -> Result<UiStateSnapshot, String> {
    let mut next = coord.config.lock().map(|g| g.clone()).unwrap_or_default();
    next.history.clear();
    coord.update_config(next)
}

#[tauri::command]
fn preview_sound(sound_name: String) {
    play_cue_by_name(&sound_name);
}

#[tauri::command]
fn select_model(coord: State<'_, Arc<AppCoordinator>>, model_id: String) -> Result<UiStateSnapshot, String> {
    maybe_play_ui_cue(&coord, "kenney:click_001");
    coord.select_model(model_id)
}

#[tauri::command]
async fn download_model(
    coord: State<'_, Arc<AppCoordinator>>,
    model_id: String,
) -> Result<UiStateSnapshot, String> {
    maybe_play_ui_cue(&coord, "kenney:confirmation_002");
    coord.download_model_async(model_id).await
}

#[tauri::command]
fn delete_model(
    coord: State<'_, Arc<AppCoordinator>>,
    model_id: String,
) -> Result<UiStateSnapshot, String> {
    maybe_play_ui_cue(&coord, "kenney:toggle_001");
    coord.delete_model_entry(&model_id)
}

#[tauri::command]
fn refresh_permissions(coord: State<'_, Arc<AppCoordinator>>) -> UiStateSnapshot {
    maybe_play_ui_cue(&coord, "kenney:tick_001");
    coord.restart_hotkey_hook()
}

#[tauri::command]
fn open_windows_settings(uri: String) -> Result<(), String> {
    open_windows_settings_uri(&uri)
}

#[tauri::command]
fn reveal_app_in_explorer() -> Result<(), String> {
    reveal_exe_in_explorer()
}

#[tauri::command]
fn restart_app() -> Result<(), String> {
    transcription::shutdown_whisper_server();
    restart_application()
}

#[tauri::command]
async fn check_updates(coord: State<'_, Arc<AppCoordinator>>) -> Result<UpdateCheckResponse, String> {
    Ok(coord.check_updates_async().await)
}

#[tauri::command]
async fn install_update(
    coord: State<'_, Arc<AppCoordinator>>,
    version: Option<String>,
) -> Result<String, String> {
    maybe_play_ui_cue(&coord, "kenney:confirmation_002");
    coord.install_update_async(version).await
}

fn main() {
    if !acquire_single_instance_or_focus() {
        return;
    }

    tauri::Builder::default()
        .setup(|app| {
            let coord = AppCoordinator::new(app.handle().clone());
            app.manage(Arc::clone(&coord));

            let open_item = MenuItem::with_id(app, "open", "Open Voxly Dashboard", true, None::<&str>)?;
            let rec_item = MenuItem::with_id(app, "toggle", "Start / Stop Dictation", true, None::<&str>)?;
            let quit_item = MenuItem::with_id(app, "quit", "Quit Voxly", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&open_item, &rec_item, &quit_item])?;

            let mut tray_builder = TrayIconBuilder::new()
                .menu(&menu)
                .tooltip("Voxly — Voice Flow")
                .on_menu_event({
                    let c = Arc::clone(&coord);
                    move |app, event| match event.id.as_ref() {
                        "open" => {
                            if let Some(win) = app.get_webview_window("main") {
                                let _ = win.show();
                                let _ = win.set_focus();
                            }
                        }
                        "toggle" => c.toggle_manual_recording(),
                        "quit" => {
                            transcription::shutdown_whisper_server();
                            std::process::exit(0);
                        }
                        _ => {}
                    }
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        ..
                    } = event
                    {
                        if let Some(win) = tray.app_handle().get_webview_window("main") {
                            let _ = win.show();
                            let _ = win.set_focus();
                        }
                    }
                });

            if let Some(icon) = app.default_window_icon() {
                tray_builder = tray_builder.icon(icon.clone());
            }
            tray_builder.build(app)?;
            Ok(())
        })
        .on_window_event(|window, event| {
            if let WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
                let _ = window.hide();
            }
        })
        .invoke_handler(tauri::generate_handler![
            get_state,
            save_config,
            save_secrets,
            clear_secret,
            toggle_recording,
            clear_history,
            preview_sound,
            select_model,
            download_model,
            delete_model,
            refresh_permissions,
            open_windows_settings,
            reveal_app_in_explorer,
            restart_app,
            check_updates,
            install_update
        ])
        .run(tauri::generate_context!())
        .expect("Failed to launch Voxly Windows application");
}
