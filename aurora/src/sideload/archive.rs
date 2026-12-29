use rootcause::prelude::*;
use std::collections::HashSet;
use std::fs::{self, File, OpenOptions};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use zip::ZipArchive;

use crate::sideload::cancellation;

/// Maximum compressed IPA size accepted by Aurora.
pub const MAX_IPA_FILE_BYTES: u64 = 8 * 1024 * 1024 * 1024;
/// Maximum total uncompressed bytes actually extracted from an IPA.
pub const MAX_IPA_UNCOMPRESSED_BYTES: u64 = 16 * 1024 * 1024 * 1024;
/// Maximum uncompressed bytes for a single entry.
pub const MAX_IPA_ENTRY_BYTES: u64 = 4 * 1024 * 1024 * 1024;
/// Maximum size of an application's Info.plist. The GUI reads and rewrites this
/// file, so reject oversized entries before extracting the rest of the IPA.
pub const MAX_IPA_INFO_PLIST_BYTES: u64 = 4 * 1024 * 1024;
/// Maximum number of entries accepted in an IPA.
pub const MAX_IPA_ENTRIES: usize = 50_000;
/// Maximum ZIP central directory size accepted before constructing a ZipArchive.
pub const MAX_CENTRAL_DIRECTORY_BYTES: u64 = 64 * 1024 * 1024;
/// Prefix used for ephemeral sign-only workspaces.
pub const SIGN_TEMP_PREFIX: &str = "aurora-sign-";
/// Prefix used for ephemeral install-only workspaces.
pub const INSTALL_TEMP_PREFIX: &str = "aurora-install-";

const COPY_BUF_SIZE: usize = 64 * 1024;
const EOCD_SIG: [u8; 4] = [0x50, 0x4b, 0x05, 0x06];
const ZIP64_LOCATOR_SIG: [u8; 4] = [0x50, 0x4b, 0x06, 0x07];
const ZIP64_EOCD_SIG: [u8; 4] = [0x50, 0x4b, 0x06, 0x06];

#[derive(Debug, Clone)]
pub struct IPAEntryInfo {
    pub name: String,
    pub size: u64,
    pub is_directory: bool,
}

#[derive(Debug, Clone)]
pub struct IPAArchiveInfo {
    pub entries: Vec<IPAEntryInfo>,
    pub uncompressed_size: u64,
}

/// Owns a uniquely named private temporary workspace and removes it on drop unless kept.
pub struct TempWorkspace {
    path: PathBuf,
    keep: bool,
}

impl TempWorkspace {
    pub fn new(prefix: &str) -> Result<Self, Report> {
        let path = std::env::temp_dir().join(format!(
            "{prefix}{}-{}",
            std::process::id(),
            uuid::Uuid::new_v4()
        ));
        fs::create_dir_all(&path).context("Failed to create temporary directory")?;
        secure_permissions(&path, 0o700)?;
        Ok(Self { path, keep: false })
    }

    pub fn adopt(path: PathBuf) -> Self {
        Self { path, keep: false }
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    /// Disarm automatic cleanup and return the workspace path.
    pub fn keep(mut self) -> PathBuf {
        self.keep = true;
        self.path.clone()
    }
}

impl Drop for TempWorkspace {
    fn drop(&mut self) {
        if !self.keep {
            let _ = fs::remove_dir_all(&self.path);
        }
    }
}

fn secure_permissions(path: &Path, mode: u32) -> Result<(), Report> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(path, fs::Permissions::from_mode(mode))
            .context("Failed to set private permissions")?;
    }
    #[cfg(not(unix))]
    {
        let _ = (path, mode);
    }
    Ok(())
}

fn entry_path_is_safe(name: &str) -> bool {
    if name.is_empty()
        || name.starts_with('/')
        || name.contains('\\')
        || name.contains('\0')
    {
        return false;
    }
    let trimmed = name.strip_suffix('/').unwrap_or(name);
    if trimmed.is_empty() {
        return false;
    }
    let mut saw_component = false;
    for component in trimmed.split('/') {
        // A trailing slash is allowed for directory entries, but empty interior
        // components would resolve to the same path as the normalized form.
        if component.is_empty() {
            return false;
        }
        if component == "." || component == ".." {
            return false;
        }
        saw_component = true;
    }
    saw_component
}

fn is_info_plist_entry(name: &str) -> bool {
    name.trim_end_matches('/')
        .rsplit('/')
        .next()
        .map(|component| component.eq_ignore_ascii_case("Info.plist"))
        .unwrap_or(false)
}

#[cfg(target_os = "macos")]
fn macos_path_key(name: &str) -> Option<String> {
    use core_foundation_sys::base::{CFRange, CFRelease, kCFAllocatorDefault};
    use core_foundation_sys::string::{
        CFStringCreateMutableCopy, CFStringCreateWithBytes, CFStringFold, CFStringGetCharacters,
        CFStringGetLength, CFStringNormalize, kCFCompareCaseInsensitive, kCFStringEncodingUTF8,
        kCFStringNormalizationFormC,
    };

    unsafe {
        let cf_string = CFStringCreateWithBytes(
            kCFAllocatorDefault,
            name.as_ptr(),
            name.len() as isize,
            kCFStringEncodingUTF8,
            0,
        );
        if cf_string.is_null() {
            return None;
        }
        let mutable = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, cf_string);
        CFRelease(cf_string as _);
        if mutable.is_null() {
            return None;
        }
        // Match APFS/HFS+ equivalence as closely as CoreFoundation exposes it:
        // canonical normalization plus case-insensitive Unicode folding.
        CFStringNormalize(mutable, kCFStringNormalizationFormC);
        CFStringFold(mutable, kCFCompareCaseInsensitive, std::ptr::null_mut());
        CFStringNormalize(mutable, kCFStringNormalizationFormC);
        let length = CFStringGetLength(mutable);
        if length < 0 {
            CFRelease(mutable as _);
            return None;
        }
        let mut characters = vec![0u16; length as usize];
        CFStringGetCharacters(
            mutable,
            CFRange {
                location: 0,
                length,
            },
            characters.as_mut_ptr(),
        );
        CFRelease(mutable as _);
        Some(String::from_utf16_lossy(&characters))
    }
}

fn path_conflict_key(name: &str) -> String {
    let trimmed = name.trim_end_matches('/');
    #[cfg(target_os = "macos")]
    if let Some(key) = macos_path_key(trimmed) {
        return key;
    }
    // Non-macOS builds keep the portable case-insensitive check.
    trimmed.to_lowercase()
}

fn entry_type_is_allowed(is_symlink: bool, unix_mode: Option<u32>) -> bool {
    if is_symlink {
        return false;
    }
    if let Some(mode) = unix_mode {
        let kind = mode & 0o170000;
        // 0 (unknown) and regular file / directory are allowed. Reject FIFOs,
        // device nodes, sockets, and any other special entry.
        if kind != 0 && kind != 0o100000 && kind != 0o040000 {
            return false;
        }
    }
    true
}

fn u16_at(buf: &[u8], off: usize) -> Option<u16> {
    buf.get(off..off + 2)
        .map(|b| u16::from_le_bytes([b[0], b[1]]))
}
fn u32_at(buf: &[u8], off: usize) -> Option<u32> {
    buf.get(off..off + 4)
        .map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
}
fn u64_at(buf: &[u8], off: usize) -> Option<u64> {
    buf.get(off..off + 8).map(|b| {
        u64::from_le_bytes([b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]])
    })
}

/// Reject archives with absurd ZIP metadata before the ZIP library can
/// allocate memory based on attacker-controlled entry counts / central
/// directory sizes. This supports ZIP and ZIP64 end-of-central-directory
/// records.
fn preflight_central_directory(file: &mut File) -> Result<(), Report> {
    let file_len = file.metadata().context("Failed to read IPA metadata")?.len();
    if file_len < 22 {
        bail!("This file is damaged or not a valid IPA file.");
    }
    let tail_len = file_len.min(65_557) as usize;
    file.seek(SeekFrom::Start(file_len - tail_len as u64))
        .context("Failed to read IPA archive")?;
    let mut tail = vec![0u8; tail_len];
    file.read_exact(&mut tail)
        .context("This file is damaged or not a valid IPA file.")?;

    let mut eocd_pos = None;
    if tail.len() >= 22 {
        for i in (0..=tail.len() - 22).rev() {
            if tail[i..i + 4] == EOCD_SIG {
                let comment_len = u16_at(&tail, i + 20).unwrap_or(0) as usize;
                if i + 22 + comment_len == tail.len() {
                    eocd_pos = Some(i);
                    break;
                }
            }
        }
    }
    let eocd = eocd_pos.ok_or_else(|| report!("This file is damaged or not a valid IPA file."))?;

    let disk = u16_at(&tail, eocd + 4).unwrap_or(0);
    let cd_disk = u16_at(&tail, eocd + 6).unwrap_or(0);
    if disk != 0 || cd_disk != 0 {
        bail!("Multi-volume ZIP archives are not supported.");
    }
    let mut entries = u16_at(&tail, eocd + 10).unwrap_or(0) as u64;
    let mut cd_size = u32_at(&tail, eocd + 12).unwrap_or(u32::MAX) as u64;
    let mut cd_offset = u32_at(&tail, eocd + 16).unwrap_or(u32::MAX) as u64;

    let needs_zip64 = entries == 0xFFFF
        || cd_size == u32::MAX as u64
        || cd_offset == u32::MAX as u64;
    if needs_zip64 {
        if eocd < 20 {
            bail!("This file is damaged or not a valid IPA file.");
        }
        let loc = &tail[eocd - 20..eocd];
        if loc[0..4] != ZIP64_LOCATOR_SIG {
            bail!("This file is damaged or not a valid IPA file.");
        }
        let locator_disk = u32_at(loc, 4).unwrap_or(1);
        let total_disks = u32_at(loc, 16).unwrap_or(0);
        let zip64_offset = u64_at(loc, 8).unwrap_or(u64::MAX);
        if locator_disk != 0 || total_disks > 1 {
            bail!("Multi-volume ZIP archives are not supported.");
        }
        if zip64_offset == u64::MAX
            || zip64_offset.checked_add(56).map_or(true, |end| end > file_len)
        {
            bail!("This file is damaged or not a valid IPA file.");
        }
        let mut rec = [0u8; 56];
        file.seek(SeekFrom::Start(zip64_offset))
            .context("Failed to read ZIP64 metadata")?;
        file.read_exact(&mut rec)
            .context("This file is damaged or not a valid IPA file.")?;
        if rec[0..4] != ZIP64_EOCD_SIG {
            bail!("This file is damaged or not a valid IPA file.");
        }
        let zip64_disk = u32_at(&rec, 16).unwrap_or(1);
        let zip64_cd_disk = u32_at(&rec, 20).unwrap_or(1);
        if zip64_disk != 0 || zip64_cd_disk != 0 {
            bail!("Multi-volume ZIP archives are not supported.");
        }
        entries = u64_at(&rec, 32).unwrap_or(u64::MAX);
        cd_size = u64_at(&rec, 40).unwrap_or(u64::MAX);
        cd_offset = u64_at(&rec, 48).unwrap_or(u64::MAX);
    }

    if entries == 0 {
        bail!("This file is damaged or not a valid IPA file.");
    }
    if entries > MAX_IPA_ENTRIES as u64 {
        bail!("IPA contains too many files to validate safely.");
    }
    if cd_size == 0 || cd_size > MAX_CENTRAL_DIRECTORY_BYTES {
        bail!("IPA central directory is too large to validate safely.");
    }
    let eocd_global = (file_len - tail_len as u64) + eocd as u64;
    if cd_offset
        .checked_add(cd_size)
        .map_or(true, |end| end > eocd_global || end > file_len)
    {
        bail!("This file is damaged or not a valid IPA file.");
    }
    Ok(())
}

fn validate_archive(archive: &mut ZipArchive<File>) -> Result<Vec<IPAEntryInfo>, Report> {
    let entry_count = archive.len();
    if entry_count == 0 {
        bail!("This file is damaged or not a valid IPA file.");
    }
    if entry_count > MAX_IPA_ENTRIES {
        bail!("IPA contains too many files to validate safely.");
    }
    archive
        .validate_header_consistency()
        .context("This file is damaged or not a valid IPA file.")?;

    let mut entries = Vec::with_capacity(entry_count);
    let mut total: u64 = 0;
    let mut seen_paths = HashSet::with_capacity(entry_count);

    for index in 0..entry_count {
        let entry = archive
            .by_index(index)
            .context("This file is damaged or not a valid IPA file.")?;
        let name = entry
            .name()
            .map(|n| n.into_owned())
            .context("This file is damaged or not a valid IPA file.")?;
        if !entry_path_is_safe(&name) {
            bail!("IPA contains unsafe file paths.");
        }
        // APFS/HFS+ are case- and normalization-insensitive by default. Reject
        // paths that only differ by case, Unicode normalization, or a trailing
        // directory slash so extraction has the same result on every filesystem.
        let folded = path_conflict_key(&name);
        if !seen_paths.insert(folded) {
            bail!("IPA contains paths that collide on a case-insensitive or Unicode-normalizing file system.");
        }
        if !entry_type_is_allowed(entry.is_symlink(), entry.unix_mode()) {
            bail!("IPA contains unsupported symbolic links or special file types.");
        }
        let size = entry.size();
        if is_info_plist_entry(&name) && size > MAX_IPA_INFO_PLIST_BYTES {
            bail!("IPA contains an Info.plist larger than 4 MiB and cannot be validated safely.");
        }
        if size > MAX_IPA_ENTRY_BYTES {
            bail!("IPA contains a file larger than 4 GB and cannot be validated safely.");
        }
        total = total.saturating_add(size);
        if total > MAX_IPA_UNCOMPRESSED_BYTES {
            bail!("IPA expands to more than 16 GB and cannot be validated safely.");
        }
        entries.push(IPAEntryInfo {
            name,
            size,
            is_directory: entry.is_dir(),
        });
    }
    Ok(entries)
}

fn open_archive_checked(path: &Path) -> Result<(ZipArchive<File>, Vec<IPAEntryInfo>), Report> {
    let meta = fs::metadata(path).ok();
    let Some(meta) = meta.filter(|m| m.is_file()) else {
        bail!("IPA file not found: {}", path.display());
    };
    if meta.len() == 0 {
        bail!("This file is damaged or not a valid IPA file.");
    }
    if meta.len() > MAX_IPA_FILE_BYTES {
        bail!("IPA file is larger than 8 GB and cannot be validated safely.");
    }

    let mut file = File::open(path).context("Failed to open application archive")?;
    preflight_central_directory(&mut file)?;
    file.seek(SeekFrom::Start(0))
        .context("Failed to open application archive")?;
    let mut archive =
        ZipArchive::new(file).context("This file is damaged or not a valid IPA file.")?;
    let entries = validate_archive(&mut archive)?;
    Ok((archive, entries))
}

/// Validate an IPA archive without extracting it to disk.
pub fn inspect_ipa_archive(path: &Path) -> Result<IPAArchiveInfo, Report> {
    let (_archive, entries) = open_archive_checked(path)?;
    let uncompressed_size = entries.iter().map(|e| e.size).sum();
    Ok(IPAArchiveInfo {
        entries,
        uncompressed_size,
    })
}

fn ensure_private_empty_destination(dest: &Path) -> Result<(), Report> {
    match fs::symlink_metadata(dest) {
        Ok(meta) => {
            if meta.file_type().is_symlink() || !meta.is_dir() {
                bail!("Extraction destination must be a real directory.");
            }
            let mut entries = fs::read_dir(dest).context("Failed to inspect extraction destination")?;
            if entries.next().is_some() {
                bail!("Extraction destination must be an empty directory.");
            }
            secure_permissions(dest, 0o700)?;
        }
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => {
            fs::create_dir_all(dest).context("Failed to create temporary directory")?;
            secure_permissions(dest, 0o700)?;
        }
        Err(err) => return Err(report!(err).context("Failed to inspect extraction destination").into()),
    }
    Ok(())
}

fn ensure_secure_directory(path: &Path) -> Result<(), Report> {
    match fs::symlink_metadata(path) {
        Ok(meta) => {
            if meta.file_type().is_symlink() || !meta.is_dir() {
                bail!("Refusing to extract through a non-directory or symbolic link.");
            }
            secure_permissions(path, 0o700)?;
        }
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => {
            fs::create_dir(path).context("Failed to extract application archive")?;
            secure_permissions(path, 0o700)?;
        }
        Err(err) => return Err(report!(err).context("Failed to extract application archive").into()),
    }
    Ok(())
}

fn secure_extracted_tree(root: &Path) -> Result<(), Report> {
    let entries = fs::read_dir(root).context("Failed to secure extracted files")?;
    for entry in entries {
        let entry = entry.context("Failed to secure extracted files")?;
        let path = entry.path();
        let meta = fs::symlink_metadata(&path).context("Failed to secure extracted files")?;
        if meta.file_type().is_symlink() {
            bail!("Refusing symbolic links in extracted output.");
        }
        if meta.is_dir() {
            secure_permissions(&path, 0o700)?;
            secure_extracted_tree(&path)?;
        }
    }
    secure_permissions(root, 0o700)?;
    Ok(())
}

/// Safely extract an IPA into an empty private directory, enforcing actual
/// uncompressed bytes written to disk and rejecting symlinks / special files.
pub fn extract_ipa_safely(path: &Path, dest: &Path) -> Result<(), Report> {
    // One opened archive handle is validated and then used for extraction.
    let (mut archive, entries) = open_archive_checked(path)?;
    ensure_private_empty_destination(dest)?;
    let dest = fs::canonicalize(dest).context("Failed to resolve temporary directory")?;

    let mut buffer = vec![0u8; COPY_BUF_SIZE];
    let mut total_written: u64 = 0;

    for index in 0..archive.len() {
        if cancellation::is_cancelled() {
            bail!("Installation cancelled.");
        }
        let info = &entries[index];
        let mut entry = archive
            .by_index(index)
            .context("Failed to extract application archive")?;
        if !entry_path_is_safe(&info.name)
            || !entry_type_is_allowed(entry.is_symlink(), entry.unix_mode())
        {
            bail!("IPA contains unsafe entries.");
        }

        let mut out_path = dest.clone();
        for component in info.name.split('/').filter(|c| !c.is_empty()) {
            out_path.push(component);
        }
        if !out_path.starts_with(&dest) {
            bail!("IPA contains unsafe file paths.");
        }

        if info.is_directory {
            if let Some(parent) = out_path.parent() {
                // Create missing parents one component at a time with 0700.
                let rel_parent = parent.strip_prefix(&dest).unwrap_or(parent);
                let mut current = dest.clone();
                for comp in rel_parent.iter() {
                    current.push(comp);
                    ensure_secure_directory(&current)?;
                }
            }
            ensure_secure_directory(&out_path)?;
            continue;
        }

        if let Some(parent) = out_path.parent() {
            let rel_parent = parent.strip_prefix(&dest).unwrap_or(parent);
            let mut current = dest.clone();
            for comp in rel_parent.iter() {
                current.push(comp);
                ensure_secure_directory(&current)?;
            }
        }

        // `create_new` refuses existing files and symlinks (including dangling
        // symlinks), so extraction never overwrites anything in the destination.
        let mut out = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&out_path)
            .context("Failed to extract application archive")?;

        let declared_size = info.size;
        let info_plist = is_info_plist_entry(&info.name);
        let mut written: u64 = 0;
        loop {
            if cancellation::is_cancelled() {
                drop(out);
                let _ = fs::remove_file(&out_path);
                bail!("Installation cancelled.");
            }
            let n = entry
                .read(&mut buffer)
                .context("Failed to extract application archive")?;
            if n == 0 {
                break;
            }
            written = written.saturating_add(n as u64);
            total_written = total_written.saturating_add(n as u64);
            if written > declared_size
                || written > MAX_IPA_ENTRY_BYTES
                || total_written > MAX_IPA_UNCOMPRESSED_BYTES
                || (info_plist && written > MAX_IPA_INFO_PLIST_BYTES)
            {
                drop(out);
                let _ = fs::remove_file(&out_path);
                bail!("IPA expands beyond its declared or safe size limit.");
            }
            out.write_all(&buffer[..n])
                .context("Failed to extract application archive")?;
        }
        if written != declared_size {
            drop(out);
            let _ = fs::remove_file(&out_path);
            bail!("IPA entry size does not match its declared size.");
        }

        #[cfg(unix)]
        {
            let mode = entry.unix_mode().unwrap_or(0o600);
            let executable = mode & 0o111 != 0;
            let owner_only = if executable { 0o700 } else { 0o600 };
            secure_permissions(&out_path, owner_only)?;
        }
    }

    secure_extracted_tree(&dest)?;
    Ok(())
}

/// Read a single named entry from an IPA with a hard byte cap.
pub fn read_ipa_entry(path: &Path, entry_name: &str, max_bytes: usize) -> Result<Vec<u8>, Report> {
    let (mut archive, _entries) = open_archive_checked(path)?;
    let mut entry = archive
        .by_name(entry_name)
        .context("Could not read the IPA entry")?;
    if entry.size() > max_bytes as u64 {
        bail!("IPA entry is too large to read safely.");
    }
    let mut data = Vec::new();
    let mut buffer = [0u8; COPY_BUF_SIZE];
    loop {
        let n = entry.read(&mut buffer).context("Could not read the IPA entry")?;
        if n == 0 {
            break;
        }
        if data.len().saturating_add(n) > max_bytes {
            bail!("IPA entry is too large to read safely.");
        }
        data.extend_from_slice(&buffer[..n]);
    }
    Ok(data)
}

/// Remove the ephemeral workspace containing a signed app bundle, if any.
/// Only directories with our own prefix are removed.
pub fn cleanup_ipa_temp_root(app_bundle: &Path) {
    for ancestor in app_bundle.ancestors() {
        let Some(name) = ancestor.file_name().and_then(|n| n.to_str()) else {
            continue;
        };
        if name.starts_with(SIGN_TEMP_PREFIX) || name.starts_with(INSTALL_TEMP_PREFIX) {
            let _ = fs::remove_dir_all(ancestor);
            return;
        }
    }
}
