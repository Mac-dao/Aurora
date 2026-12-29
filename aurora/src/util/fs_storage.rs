use std::path::{Path, PathBuf};

use rootcause::prelude::*;

use crate::util::storage::SideloadingStorage;

pub struct FsStorage {
    path: PathBuf,
}

impl FsStorage {
    pub fn new(path: PathBuf) -> Self {
        FsStorage { path }
    }
}

impl Default for FsStorage {
    fn default() -> Self {
        Self::new(PathBuf::from("."))
    }
}

impl SideloadingStorage for FsStorage {
    fn store_data(&self, key: &str, data: &[u8]) -> Result<(), Report> {
        let path = self.path.join(key);
        let parent = path
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
            .unwrap_or(Path::new("."));

        #[cfg(unix)]
        {
            use std::io::Write;
            use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};

            // State contains login tokens and anisette data; create it private
            // from the start instead of chmodding after writing.
            let mut builder = std::fs::DirBuilder::new();
            builder.recursive(true).mode(0o700);
            builder
                .create(parent)
                .context("Failed to create private storage directory")?;
            std::fs::set_permissions(parent, std::fs::Permissions::from_mode(0o700))
                .context("Failed to secure storage directory")?;

            let mut options = std::fs::OpenOptions::new();
            options.write(true).create(true).truncate(true).mode(0o600);
            let mut file = options
                .open(&path)
                .context("Failed to create private storage file")?;
            file.write_all(data).context("Failed to write data to file")?;
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))
                .context("Failed to secure storage file")?;
            Ok(())
        }

        #[cfg(not(unix))]
        {
            isideload_vfs::fs::create_dir_all(parent)
                .context("Failed to create storage directory")?;
            isideload_vfs::fs::write(&path, data).context("Failed to write data to file")?;
            Ok(())
        }
    }

    fn retrieve_data(&self, key: &str) -> Result<Option<Vec<u8>>, Report> {
        let path = self.path.join(key);
        match isideload_vfs::fs::read(&path) {
            Ok(data) => Ok(Some(data)),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(e) => Err(report!(e).context("Failed to read data from file").into()),
        }
    }

    fn store(&self, key: &str, value: &str) -> Result<(), Report> {
        self.store_data(key, value.as_bytes())
    }

    fn retrieve(&self, key: &str) -> Result<Option<String>, Report> {
        match self.retrieve_data(key) {
            Ok(Some(data)) => Ok(Some(String::from_utf8_lossy(&data).into_owned())),
            Ok(None) => Ok(None),
            Err(e) => Err(e),
        }
    }

    fn delete(&self, key: &str) -> Result<bool, Report> {
        let path = self.path.join(key);
        if isideload_vfs::fs::metadata(&path).is_ok() {
            isideload_vfs::fs::remove_file(&path)?;
            Ok(true)
        } else {
            Ok(false)
        }
    }
}
