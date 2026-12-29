use std::{
    fs,
    io::Write,
    path::{Path, PathBuf},
    process::Command,
};

use aurora::{
    dev::devices::DevicesApi,
    sideload::archive::{cleanup_ipa_temp_root, inspect_ipa_archive, read_ipa_entry},
    util::device::IdeviceInfo,
};
use clap::Args;
use rootcause::{option_ext::OptionExt, prelude::*};

use crate::{
    auth::OptionalAuthArgs,
    sideload::ExtensionsBehaviorArg,
    utils::{account::get_sideloader, device::get_provider},
};

#[derive(Debug, Args)]
pub(crate) struct SignArgs {
    #[command(flatten)]
    auth: OptionalAuthArgs,
    /// One or more .IPA files to sign
    #[arg(required = true, value_name = "IPA_PATH")]
    ipa_paths: Vec<String>,
    /// If specified, the device will be registered if it is not already registered. This must be done once for all devices that you wish to install the signed app on, but is automatically done when you use the `sideload` command.
    #[arg(short, long, default_value_t = false)]
    register_device: bool,
    /// Read device info (UDID and name to register the device and/or sign apps like AltStore) from a connected device. Will be read from the first connected device if no UDID is specified.
    #[arg(short = 'd', long, default_value_t = false)]
    read_device: bool,
    /// Optional UDID of the device, used to register the device if --register-device is specified and to sign apps like AltStore which require the device UDID.
    #[arg(short, long)]
    udid: Option<String>,
    /// Optional device name, used to register the device if --register-device is specified. Find with the `devices list` command.
    #[arg(short = 'n', long)]
    device_name: Option<String>,
    /// Optional pairing file to sign apps like AltStore which want the pairing file embedded in the .IPA
    #[arg(short = 'f', long)]
    pairing_file_path: Option<String>,
    /// Behavior used when an app contains sub bundles
    #[arg(short = 'x', long, value_enum, default_value_t = ExtensionsBehaviorArg::RegisterAll)]
    extensions_behavior: ExtensionsBehaviorArg,
    /// Directory where the signed .ipa is saved (default: ~/Documents)
    #[arg(short = 'o', long)]
    output_dir: Option<String>,
    /// Do not reveal the signed IPA(s) in Finder after signing
    #[arg(long, default_value_t = false)]
    no_reveal: bool,
}

const MAX_PLIST_BYTES: usize = 4 * 1024 * 1024;

pub(crate) fn validate_ipa(path: &str) -> Result<(), Report> {
    let ipa = PathBuf::from(path);
    let meta = fs::metadata(&ipa).ok();
    let Some(meta) = meta.filter(|m| m.is_file()) else {
        bail!("IPA file not found: {path}");
    };
    if meta.len() == 0 {
        bail!("This file is damaged or not a valid IPA file.");
    }
    let info = inspect_ipa_archive(&ipa)?;
    let Some(info_entry) = info.entries.iter().find(|entry| {
        entry.name.starts_with("Payload/")
            && entry.name.ends_with("/Info.plist")
            && entry.name.split('/').count() == 3
    }) else {
        bail!("No Info.plist found inside the IPA — it may not be a valid app.");
    };

    let info_bytes = read_ipa_entry(&ipa, &info_entry.name, MAX_PLIST_BYTES)
        .context("Could not read the IPA's Info.plist — it may be damaged.")?;
    let value = plist::Value::from_reader(std::io::Cursor::new(info_bytes))
        .context("Could not read the IPA's Info.plist — it may be damaged.")?;
    let has_identifier = value
        .as_dictionary()
        .and_then(|dict| dict.get("CFBundleIdentifier"))
        .and_then(|value| value.as_string())
        .is_some();
    if !has_identifier {
        bail!("Could not read the IPA's Info.plist — it may be damaged.");
    }
    Ok(())
}

/// Returns whether the main app bundle contains a code signature
/// (`_CodeSignature/CodeResources`). This is a structural presence check only;
/// the device remains the authority for full signature verification.
pub(crate) fn ipa_has_code_signature(path: &str) -> Result<bool, Report> {
    let info = inspect_ipa_archive(&PathBuf::from(path))?;
    Ok(info.entries.iter().any(|entry| {
        entry.name.starts_with("Payload/")
            && entry.name.ends_with("/_CodeSignature/CodeResources")
            && entry.name.split('/').count() == 4
    }))
}

fn signed_output_path(out_dir: &Path, stem: &str, counter: usize) -> PathBuf {
    let suffix = if counter <= 1 {
        "-signed.ipa".to_string()
    } else {
        format!("-signed-{counter}.ipa")
    };
    let budget = 255usize.saturating_sub(suffix.len()).max(1);
    let mut base = String::new();
    for ch in stem.chars() {
        if base.len() + ch.len_utf8() > budget {
            break;
        }
        base.push(ch);
    }
    if base.is_empty() {
        base.push_str("app");
    }
    out_dir.join(format!("{base}{suffix}"))
}

fn link_signed_output(temp_zip: &Path, out_dir: &Path, stem: &str) -> Result<PathBuf, Report> {
    let mut counter = 1usize;
    loop {
        let candidate = signed_output_path(out_dir, stem, counter);
        match fs::hard_link(temp_zip, &candidate) {
            Ok(()) => return Ok(candidate),
            Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => {
                counter += 1;
            }
            Err(_) if candidate.exists() => {
                counter += 1;
            }
            Err(err) => {
                // Filesystems without hard-link support: reserve the name
                // exclusively, then move the finished archive into place.
                match fs::OpenOptions::new().write(true).create_new(true).open(&candidate) {
                    Ok(_) => {
                        if let Err(err) = fs::rename(temp_zip, &candidate) {
                            let _ = fs::remove_file(&candidate);
                            bail!("Failed to create signed IPA: {err}");
                        }
                        return Ok(candidate);
                    }
                    Err(open_err) if open_err.kind() == std::io::ErrorKind::AlreadyExists => {
                        counter += 1;
                    }
                    Err(open_err) => {
                        bail!("Failed to create signed IPA: {err}; {open_err}");
                    }
                }
            }
        }
        if counter > 100_000 {
            bail!("Could not find an available output file name.");
        }
    }
}

pub async fn run_sign_command(args: &SignArgs) -> Result<(), Report> {
    for path in &args.ipa_paths {
        validate_ipa(path)?;
    }

    let mut sideloader = get_sideloader(
        args.auth.email.clone(),
        args.auth.password_from_env(),
        args.extensions_behavior.to_extensions_behavior(),
        &args.auth.anisette_server,
    )
    .await?;

    let (name, udid) = if args.read_device {
        let device_provider = get_provider(args.udid.clone()).await?;
        let device_info = IdeviceInfo::from_device(&device_provider).await?;
        (Some(device_info.name), Some(device_info.udid))
    } else {
        (args.device_name.clone(), args.udid.clone())
    };

    if args.register_device {
        let name = name.ok_or_report().context(
            "Device name must be specified (or read from device, --read-device) to register device",
        )?;
        let udid = udid.clone().ok_or_report().context(
            "Device UDID must be specified (or read from device, --read-device) to register device",
        )?;
        let team = sideloader.get_team().await?;
        sideloader
            .get_dev_session()
            .ensure_device_registered(&team, &name, &udid, None)
            .await?;
    }

    let pairing_file: Option<Vec<u8>> = args
        .pairing_file_path
        .as_ref()
        .map(|path| {
            fs::read(PathBuf::from(path)).context("Failed to read pairing file from specified path")
        })
        .transpose()?;

    let out_dir = match args.output_dir.as_ref() {
        Some(d) => PathBuf::from(d),
        None => PathBuf::from(std::env::var("HOME").unwrap_or_else(|_| ".".to_string())).join("Documents"),
    };
    fs::create_dir_all(&out_dir).context("Failed to create signed output directory")?;
    let out_dir = fs::canonicalize(&out_dir).context("Failed to resolve signed output directory")?;

    let result_file = std::env::var_os("AURORA_RESULT_PATH").map(PathBuf::from);
    if let Some(result_path) = &result_file {
        let _ = fs::write(result_path, "");
    }

    let total = args.ipa_paths.len();
    let mut signed_outputs = Vec::new();
    let mut failed = 0usize;

    for (index, ipa_path) in args.ipa_paths.iter().enumerate() {
        if total > 1 {
            println!("Signing {}/{}: {}", index + 1, total, ipa_path);
        }

        let signed_bundle = match sideloader
            .sign_app(
                PathBuf::from(ipa_path),
                None,
                None::<fn(f32) -> std::future::Ready<()>>,
                pairing_file.as_deref(),
                udid.as_deref(),
            )
            .await
        {
            Ok((bundle, _)) => bundle,
            Err(err) => {
                eprintln!("Failed to sign {ipa_path}: {err}");
                failed += 1;
                continue;
            }
        };

        // Package the signed bundle back into an .ipa next to the input file.
        let payload_dir = signed_bundle.parent().ok_or_report()?.to_path_buf();
        let stage_dir = payload_dir.parent().ok_or_report()?.to_path_buf();
        let input = PathBuf::from(ipa_path);
        let stem = input
            .file_stem()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_else(|| "app".to_string());
        let temp_zip = out_dir.join(format!(".aurora-signed-{}.ipa", uuid::Uuid::new_v4()));
        let zip_status = Command::new("/usr/bin/zip")
            .current_dir(&stage_dir)
            .arg("-qry")
            .arg(&temp_zip)
            .arg("Payload")
            .status()
            .context("Failed to run zip");
        cleanup_ipa_temp_root(&signed_bundle);
        let status = match zip_status {
            Ok(status) => status,
            Err(err) => {
                let _ = fs::remove_file(&temp_zip);
                return Err(err.into());
            }
        };
        if !status.success() {
            let _ = fs::remove_file(&temp_zip);
            eprintln!("Failed to package {ipa_path}: zip failed to create the signed IPA");
            failed += 1;
            continue;
        }
        let out_path = match link_signed_output(&temp_zip, &out_dir, &stem) {
            Ok(path) => path,
            Err(err) => {
                let _ = fs::remove_file(&temp_zip);
                eprintln!("Failed to package {ipa_path}: {err}");
                failed += 1;
                continue;
            }
        };
        let _ = fs::remove_file(&temp_zip);
        println!("Signed IPA: {}", out_path.display());
        println!("App signed successfully");
        if let Some(result_path) = &result_file {
            if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(result_path) {
                let _ = writeln!(f, "{}", out_path.display());
            }
        }
        signed_outputs.push(out_path);
    }

    if total > 1 {
        println!("Signed {} of {} IPA file(s).", signed_outputs.len(), total);
    }

    #[cfg(target_os = "macos")]
    if !args.no_reveal && !signed_outputs.is_empty() {
        let mut finder = Command::new("/usr/bin/open");
        finder.arg("-R");
        for output in &signed_outputs {
            finder.arg(output);
        }
        let _ = finder.status();
    }

    if failed > 0 {
        bail!("Failed to sign {} of {} IPA file(s).", failed, total);
    }
    Ok(())
}
