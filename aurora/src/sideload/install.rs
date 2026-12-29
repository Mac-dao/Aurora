use idevice::{
    IdeviceService, RsdService,
    afc::AfcClient,
    installation_proxy::InstallationProxyClient,
    provider::{IdeviceProvider, RsdProvider},
    rsd::RsdHandshake,
};
use plist_macro::plist;
use rootcause::option_ext::OptionExt;
use rootcause::prelude::*;

use crate::SideloadError as Error;
use crate::sideload::cancellation;
use std::io::Read;
use std::pin::Pin;
use std::{future::Future, path::Path};

const AFC_UPLOAD_CHUNK_SIZE: usize = if cfg!(target_arch = "wasm32") {
    8 * 1024
} else {
    1024 * 1024
};

/// Installs an ***already signed*** app onto your device.
/// To sign and install an app, see [`crate::sideload::sideload_app`]
pub async fn install_app(
    provider: &impl IdeviceProvider,
    app_path: &Path,
    progress_callback: impl Fn(u64) + Send + Sync,
) -> Result<(), Report> {
    if cancellation::is_cancelled() {
        bail!("Installation cancelled.");
    }
    let mut afc_client = AfcClient::connect(provider)
        .await
        .map_err(Error::IdeviceError)?;

    let app_name = app_path.file_name().ok_or_report()?.to_string_lossy();
    let stem = app_name.strip_suffix(".app").unwrap_or(&app_name);
    let suffix = uuid::Uuid::new_v4().simple().to_string();
    let dir = format!("PublicStaging/{}-{}.app", stem, &suffix[..8]);
    let total_size = get_dir_size(app_path).unwrap_or(1) as f64;
    let mut uploaded = 0;
    let cb = |progress: f64| {
        progress_callback((progress * 70.0) as u64);
    };
    if cancellation::is_cancelled() {
        bail!("Installation cancelled.");
    }
    if let Err(err) = afc_upload_dir(
        &mut afc_client,
        app_path,
        &dir,
        &cb,
        &mut uploaded,
        total_size,
    )
    .await
    {
        let _ = afc_client.remove_all(dir.clone()).await;
        if cancellation::is_cancelled() {
            bail!("Installation cancelled.");
        }
        bail!("Failed to upload app to device: {err}");
    }

    let connect_result = tokio::select! {
        biased;
        result = InstallationProxyClient::connect(provider) => Some(result),
        _ = cancellation::wait_for_cancel() => None,
    };
    let mut instproxy_client = match connect_result {
        Some(Ok(client)) => client,
        Some(Err(err)) => {
            let _ = afc_client.remove_all(dir.clone()).await;
            bail!("Failed to connect to installation service: {err}");
        }
        None => {
            let _ = afc_client.remove_all(dir.clone()).await;
            bail!("Installation cancelled.");
        }
    };

    let options = plist!(dict {
        "PackageType": "Developer"
    });

    let install_result = tokio::select! {
        biased;
        result = instproxy_client.install_with_callback(
            dir.clone(),
            Some(plist::Value::Dictionary(options)),
            async |(percentage, _)| {
                progress_callback((70.0 + 0.3 * percentage as f64) as u64);
            },
            (),
        ) => Some(result),
        _ = cancellation::wait_for_cancel() => None,
    };
    let _ = afc_client.remove_all(dir).await;
    let Some(install_result) = install_result else {
        bail!("Installation cancelled.");
    };
    if let Err(err) = install_result {
        bail!("Failed to install app on device: {err}");
    }

    Ok(())
}

/// Installs an ***already signed*** app onto your device.
/// To sign and install an app, see [`crate::sideload::sideload_app`]
pub async fn install_app_rsd(
    provider: &mut impl RsdProvider,
    handshake: &mut RsdHandshake,
    app_path: &Path,
    progress_callback: impl Fn(u64) + Send + Sync,
) -> Result<(), Report> {
    if cancellation::is_cancelled() {
        bail!("Installation cancelled.");
    }
    let mut afc_client = AfcClient::connect_rsd(provider, handshake)
        .await
        .map_err(Error::IdeviceError)?;

    let app_name = app_path.file_name().ok_or_report()?.to_string_lossy();
    let stem = app_name.strip_suffix(".app").unwrap_or(&app_name);
    let suffix = uuid::Uuid::new_v4().simple().to_string();
    let dir = format!("PublicStaging/{}-{}.app", stem, &suffix[..8]);
    let total_size = get_dir_size(app_path).unwrap_or(1) as f64;
    let mut uploaded = 0;
    let cb = |pct: f64| {
        progress_callback((pct * 70.0) as u64);
    };
    if cancellation::is_cancelled() {
        bail!("Installation cancelled.");
    }
    if let Err(err) = afc_upload_dir(
        &mut afc_client,
        app_path,
        &dir,
        &cb,
        &mut uploaded,
        total_size,
    )
    .await
    {
        let _ = afc_client.remove_all(dir.clone()).await;
        if cancellation::is_cancelled() {
            bail!("Installation cancelled.");
        }
        bail!("Failed to upload app to device: {err}");
    }

    let connect_result = tokio::select! {
        biased;
        result = InstallationProxyClient::connect_rsd(provider, handshake) => Some(result),
        _ = cancellation::wait_for_cancel() => None,
    };
    let mut instproxy_client = match connect_result {
        Some(Ok(client)) => client,
        Some(Err(err)) => {
            let _ = afc_client.remove_all(dir.clone()).await;
            bail!("Failed to connect to installation service: {err}");
        }
        None => {
            let _ = afc_client.remove_all(dir.clone()).await;
            bail!("Installation cancelled.");
        }
    };

    let options = plist!(dict {
        "PackageType": "Developer"
    });

    let install_result = tokio::select! {
        biased;
        result = instproxy_client.install_with_callback(
            dir.clone(),
            Some(plist::Value::Dictionary(options)),
            async |(percentage, _)| {
                progress_callback((70.0 + 0.3 * percentage as f64) as u64);
            },
            (),
        ) => Some(result),
        _ = cancellation::wait_for_cancel() => None,
    };
    let _ = afc_client.remove_all(dir).await;
    let Some(install_result) = install_result else {
        bail!("Installation cancelled.");
    };
    if let Err(err) = install_result {
        bail!("Failed to install app on device: {err}");
    }

    Ok(())
}

fn get_dir_size(path: &Path) -> Result<u64, Report> {
    let mut size = 0;
    for entry in isideload_vfs::fs::read_dir(path)? {
        let entry = entry?;
        let path = entry.path();
        let meta = isideload_vfs::fs::symlink_metadata(&path)?;
        if meta.is_symlink() {
            bail!("Refusing to upload a symbolic link inside the app bundle.");
        }
        if meta.is_dir() {
            size += get_dir_size(&path)?;
        } else {
            size += meta.len();
        }
    }
    Ok(size)
}

fn afc_upload_dir<'a>(
    afc_client: &'a mut AfcClient,
    path: &'a Path,
    afc_path: &'a str,
    cb: &'a (dyn Fn(f64) + Send + Sync),
    uploaded: &'a mut u64,
    total: f64,
) -> Pin<Box<dyn Future<Output = Result<(), Report>> + Send + 'a>> {
    Box::pin(async move {
        if cancellation::is_cancelled() {
            bail!("Installation cancelled.");
        }
        let entries = isideload_vfs::fs::read_dir(path)?;
        afc_client
            .mk_dir(afc_path)
            .await
            .map_err(Error::IdeviceError)?;

        for entry in entries {
            if cancellation::is_cancelled() {
                bail!("Installation cancelled.");
            }
            let entry = entry?;
            let path = entry.path();
            let meta = isideload_vfs::fs::symlink_metadata(&path)?;
            if meta.is_symlink() {
                bail!("Refusing to upload a symbolic link inside the app bundle.");
            }
            if meta.is_dir() {
                let new_afc_path = format!(
                    "{}/{}",
                    afc_path,
                    path.file_name().ok_or_report()?.to_string_lossy()
                );
                afc_upload_dir(afc_client, &path, &new_afc_path, cb, uploaded, total).await?;
            } else {
                let mut file_handle = afc_client
                    .open(
                        format!(
                            "{}/{}",
                            afc_path,
                            path.file_name().ok_or_report()?.to_string_lossy()
                        ),
                        idevice::afc::opcode::AfcFopenMode::WrOnly,
                    )
                    .await
                    .map_err(Error::IdeviceError)?;

                let mut file = isideload_vfs::fs::File::open(&path)?;
                let mut buffer = vec![0u8; AFC_UPLOAD_CHUNK_SIZE];
                let mut cancelled = false;
                loop {
                    if cancellation::is_cancelled() {
                        cancelled = true;
                        break;
                    }
                    let n = file.read(&mut buffer)?;
                    if n == 0 {
                        break;
                    }
                    file_handle
                        .write_entire(&buffer[..n])
                        .await
                        .map_err(Error::IdeviceError)?;
                    *uploaded += n as u64;
                    cb(*uploaded as f64 / total);
                }
                file_handle.close().await.map_err(Error::IdeviceError)?;
                if cancelled {
                    bail!("Installation cancelled.");
                }
            }
        }
        Ok(())
    })
}
