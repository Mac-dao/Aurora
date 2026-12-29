use std::path::PathBuf;

/// Directory used for Apple ID / anisette state.
///
/// On macOS this is the same folder the Aurora GUI uses, so the GUI and the
/// command-line tool can share one signed-in session and the same simulated
/// Mac identity.
pub fn state_dir() -> PathBuf {
    if let Ok(dir) = std::env::var("AURORA_STATE_DIR") {
        if !dir.is_empty() {
            let path = PathBuf::from(dir);
            harden_state(&path);
            return path;
        }
    }

    let dir = default_state_dir();

    // One-time migration from the old per-working-directory state folder.
    // Only copy when the new folder has no token yet, so a fresh GUI or CLI
    // login is never overwritten by an old copy.
    let legacy = PathBuf::from("isideload-state");
    if legacy != dir && legacy.join("token").is_file() && !dir.join("token").is_file() {
        let _ = copy_dir_all(&legacy, &dir);
    }

    harden_state(&dir);
    dir
}

fn harden_state(dir: &std::path::Path) {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        if dir.is_dir() {
            let _ = std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700));
            if let Ok(entries) = std::fs::read_dir(dir) {
                for entry in entries.flatten() {
                    let path = entry.path();
                    if path.is_file() {
                        let _ = std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600));
                    }
                }
            }
        }
    }
    #[cfg(not(unix))]
    let _ = dir;
}

fn default_state_dir() -> PathBuf {
    #[cfg(target_os = "macos")]
    {
        if let Some(home) = std::env::var_os("HOME") {
            return PathBuf::from(home)
                .join("Library")
                .join("Application Support")
                .join("Aurora")
                .join("isideload-state");
        }
    }
    PathBuf::from("isideload-state")
}

fn copy_dir_all(src: &PathBuf, dst: &PathBuf) -> std::io::Result<()> {
    std::fs::create_dir_all(dst)?;
    for entry in std::fs::read_dir(src)? {
        let entry = entry?;
        let target = dst.join(entry.file_name());
        if entry.file_type()?.is_dir() {
            copy_dir_all(&entry.path(), &target)?;
        } else {
            std::fs::copy(entry.path(), target)?;
        }
    }
    Ok(())
}
