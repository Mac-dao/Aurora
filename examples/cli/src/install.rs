use std::{
    fs,
    path::PathBuf,
    sync::Mutex,
};

use aurora::{
    sideload::{
        archive::{INSTALL_TEMP_PREFIX, TempWorkspace, extract_ipa_safely},
        cancellation,
        install::install_app,
    },
    util::device::IdeviceInfo,
};
use clap::Args;
use idevice::provider::UsbmuxdProvider;
use rootcause::prelude::*;

use crate::{
    sign::{ipa_has_code_signature, validate_ipa},
    utils::device::get_provider,
};

#[derive(Debug, Args)]
pub(crate) struct InstallArgs {
    /// One or more already signed .IPA files to install (installed in order)
    #[arg(required = true, value_name = "IPA_PATH")]
    ipa_paths: Vec<String>,
    /// Optional UDID of the device to install to. Defaults to the first connected device.
    #[arg(short, long)]
    udid: Option<String>,
}

pub async fn run_install_command(args: &InstallArgs) -> Result<(), Report> {
    let total = args.ipa_paths.len();
    let mut valid_paths: Vec<&str> = Vec::new();
    let mut failed = 0usize;

    if cancellation::is_cancelled() {
        bail!("Installation cancelled.");
    }

    // Validate local files first so bad/unsigned IPAs fail before we touch the device.
    for ipa_path in &args.ipa_paths {
        if cancellation::is_cancelled() {
            bail!("Installation cancelled.");
        }
        if let Err(err) = validate_ipa(ipa_path) {
            eprintln!("Failed to validate {ipa_path}: {err}");
            failed += 1;
            continue;
        }
        match ipa_has_code_signature(ipa_path) {
            Ok(true) => valid_paths.push(ipa_path),
            Ok(false) => {
                eprintln!(
                    "This IPA does not contain a detectable app signature (_CodeSignature/CodeResources): {ipa_path}. Sign it first (with Sign only or Sign & Install), then use Install only. The device still performs the final signature verification."
                );
                failed += 1;
            }
            Err(err) => {
                eprintln!("Failed to inspect {ipa_path}: {err}");
                failed += 1;
            }
        }
    }

    let mut installed = 0usize;
    if !valid_paths.is_empty() {
        if cancellation::is_cancelled() {
            bail!("Installation cancelled.");
        }
        let provider = get_provider(args.udid.clone()).await?;
        if let Ok(info) = IdeviceInfo::from_device(&provider).await {
            println!(
                "Device connected: {} (UDID: {}, iOS {})",
                info.name, info.udid, info.version
            );
        }
        for (index, ipa_path) in valid_paths.iter().enumerate() {
            if cancellation::is_cancelled() {
                bail!("Installation cancelled.");
            }
            if total > 1 {
                println!("Installing {}/{}: {}", index + 1, total, ipa_path);
            }
            match install_ipa(&provider, ipa_path).await {
                Ok(()) => {
                    println!("App installed successfully");
                    installed += 1;
                }
                Err(err) => {
                    eprintln!("Failed to install {ipa_path}: {err}");
                    failed += 1;
                    if cancellation::is_cancelled() {
                        bail!("Installation cancelled.");
                    }
                }
            }
        }
    }

    if total > 1 {
        println!("Installed {} of {} IPA file(s).", installed, total);
    }

    if failed > 0 {
        bail!("Failed to install {} of {} IPA file(s).", failed, total);
    }

    Ok(())
}

async fn install_ipa(provider: &UsbmuxdProvider, ipa_path: &str) -> Result<(), Report> {
    let ipa = PathBuf::from(ipa_path);
    let workspace = TempWorkspace::new(INSTALL_TEMP_PREFIX)?;
    let temp_root = workspace.path().to_path_buf();
    extract_ipa_safely(&ipa, &temp_root).context("Could not extract the IPA file.")?;

    let payload = temp_root.join("Payload");
    let mut apps: Vec<PathBuf> = Vec::new();
    for entry in fs::read_dir(&payload).context("No Payload folder found in the IPA")?.flatten() {
        let path = entry.path();
        let is_app = path
            .extension()
            .map(|ext| ext.eq_ignore_ascii_case("app"))
            .unwrap_or(false);
        if path.is_dir() && is_app {
            apps.push(path);
        }
    }
    if apps.len() != 1 {
        bail!("Expected exactly one .app folder in Payload, found {}.", apps.len());
    }

    let last_logged = Mutex::new(0u64);
    install_app(provider, &apps[0], |progress| {
        if let Ok(mut last) = last_logged.lock() {
            if progress >= *last + 10 {
                *last = progress;
                println!("Installing: {}%", progress);
            }
        }
    })
    .await
    .context("Failed to install app on device")?;

    // `workspace` drops here and removes the temporary extraction directory.
    Ok(())
}
