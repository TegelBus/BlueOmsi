//! BlueOmsi.exe, the program players start. The engine itself keeps its name
//! (openomsi.exe): the launcher, the updater and the crash reporter find it by that name, so
//! this small program starts it from its own folder with the same arguments and exits. A plain
//! start opens the BlueOmsi launcher, just as a plain start of openomsi.exe does.
#![cfg_attr(windows, windows_subsystem = "windows")]

use std::path::PathBuf;
use std::process::{Command, ExitCode};

fn game() -> Option<PathBuf> {
    let dir = std::env::current_exe().ok()?.parent()?.to_path_buf();
    let exe = dir.join(if cfg!(windows) {
        "openomsi.exe"
    } else {
        "openomsi"
    });
    exe.is_file().then_some(exe)
}

fn main() -> ExitCode {
    let Some(exe) = game() else {
        eprintln!("BlueOmsi: openomsi.exe is missing from this folder; reinstall BlueOmsi.");
        return ExitCode::FAILURE;
    };
    let mut cmd = Command::new(&exe);
    cmd.args(std::env::args_os().skip(1));
    if let Some(dir) = exe.parent() {
        cmd.current_dir(dir);
    }
    match cmd.spawn() {
        Ok(_) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("BlueOmsi: could not start {}: {e}", exe.display());
            ExitCode::FAILURE
        }
    }
}
