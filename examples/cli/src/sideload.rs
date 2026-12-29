use std::path::PathBuf;

use clap::{Args, ValueEnum};
use aurora::sideload::{builder::ExtensionsBehavior, cancellation};
use aurora::util::device::IdeviceInfo;
use rootcause::prelude::*;

use crate::{
    auth::OptionalAuthArgs,
    sign::validate_ipa,
    utils::{account::get_sideloader, device::get_provider},
};

#[derive(Debug, Args)]
pub(crate) struct SideloadArgs {
    #[command(flatten)]
    auth: OptionalAuthArgs,
    /// One or more .IPA files to sideload (installed in order)
    #[arg(required = true, value_name = "IPA_PATH")]
    ipa_paths: Vec<String>,
    /// Optional UDID of the device to interact with. If not specified, the first connected device will be used.
    #[arg(short, long)]
    udid: Option<String>,
    /// Behavior used when an app contains sub bundles
    #[arg(short = 'x', long, value_enum, default_value_t = ExtensionsBehaviorArg::RegisterAll)]
    extensions_behavior: ExtensionsBehaviorArg,
}

#[derive(Debug, Clone, ValueEnum)]
pub enum ExtensionsBehaviorArg {
    /// Use the main app id/profile for all sub-bundles
    ReuseMain,
    /// Create separate app ids/profiles for each sub-bundle
    RegisterAll,
    // Remove all sub-bundles
    // RemoveExtensions,
}

impl ExtensionsBehaviorArg {
    pub fn to_extensions_behavior(&self) -> ExtensionsBehavior {
        match self {
            ExtensionsBehaviorArg::ReuseMain => ExtensionsBehavior::ReuseMain,
            ExtensionsBehaviorArg::RegisterAll => ExtensionsBehavior::RegisterAll,
        }
    }
}

pub async fn run_sideload_command(args: &SideloadArgs) -> Result<(), Report> {
    if cancellation::is_cancelled() {
        bail!("Installation cancelled.");
    }
    let mut sideloader = get_sideloader(
        args.auth.email.clone(),
        args.auth.password_from_env(),
        args.extensions_behavior.to_extensions_behavior(),
        &args.auth.anisette_server,
    )
    .await?;

    let provider = get_provider(args.udid.clone()).await?;
    if let Ok(info) = IdeviceInfo::from_device(&provider).await {
        println!(
            "Device connected: {} (UDID: {}, iOS {})",
            info.name, info.udid, info.version
        );
    }

    let total = args.ipa_paths.len();
    let mut installed = 0usize;
    let mut failed = 0usize;

    for (index, ipa_path) in args.ipa_paths.iter().enumerate() {
        if cancellation::is_cancelled() {
            bail!("Installation cancelled.");
        }
        if total > 1 {
            println!("Installing {}/{}: {}", index + 1, total, ipa_path);
        }
        if let Err(err) = validate_ipa(ipa_path) {
            eprintln!("Failed to validate {ipa_path}: {err}");
            failed += 1;
            continue;
        }
        match sideloader
            .install_app(
                &provider,
                PathBuf::from(ipa_path),
                None::<fn(f32) -> std::future::Ready<()>>,
                None,
            )
            .await
        {
            Ok(_) => {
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

    if total > 1 {
        println!("Installed {} of {} IPA file(s).", installed, total);
    }

    if failed > 0 {
        bail!("Failed to install {} of {} IPA file(s).", failed, total);
    }

    Ok(())
}
