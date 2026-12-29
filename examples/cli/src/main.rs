use clap::{Parser, Subcommand, ValueEnum};
use tracing::Level;
use tracing_subscriber::FmtSubscriber;

use crate::{
    account::AccountArgs, auth::AuthArgs, device::DeviceArgs, extract::ExtractArgs,
    install::InstallArgs, sideload::SideloadArgs, sign::SignArgs,
};

mod account;
mod auth;
mod device;
mod extract;
mod install;
mod interactive;
mod sideload;
mod sign;
mod utils;

/// Aurora — sign and install IPA files with your Apple ID.
///
/// Run without arguments for the simple guided menu.
#[derive(Debug, Parser)]
#[command(name = "aurora", version, after_help = "Just run:   ./bin/aurora\nThen type a number, for example 1 for 中文 or 2 for English.")]
struct Cli {
    /// The log level to use, defaults to INFO if not specified
    #[arg(short = 'L', long, global = true, value_enum, default_value_t = LogLevel::Info, hide = true)]
    log_level: LogLevel,

    #[command(subcommand)]
    command: Option<Command>,
}

#[derive(Debug, ValueEnum, Clone)]
enum LogLevel {
    Error,
    Warn,
    Info,
    Debug,
    Trace,
}

#[derive(Debug, Subcommand)]
enum Command {
    /// Sideloading related iDevice utilities
    #[command(name = "device", hide = true)]
    Device(DeviceArgs),
    /// Log in or out of your Apple account
    #[command(name = "auth", hide = true)]
    Auth(AuthArgs),
    /// Interact with Apple Developer APIs
    #[command(name = "account", hide = true)]
    Account(AccountArgs),
    /// Sideload apps
    #[command(name = "sideload", hide = true)]
    Sideload(SideloadArgs),
    /// Sign .IPA files
    #[command(name = "sign", hide = true)]
    Sign(SignArgs),
    /// Install an already signed .IPA file (no Apple ID required)
    #[command(name = "install", hide = true)]
    Install(InstallArgs),
    /// Safely extract an IPA archive (hidden helper for GUI patching)
    #[command(name = "extract", hide = true)]
    Extract(ExtractArgs),
}

#[tokio::main]
async fn main() {
    let cli = Cli::parse();
    #[allow(deprecated)]
    rustls::crypto::ring::default_provider()
        .install_default()
        .expect("Failed to install rustls crypto provider");
    aurora::init().expect("Failed to initialize error reporting");
    cleanup_stale_temp_workspaces();
    watch_cancel_file();
    let subscriber = FmtSubscriber::builder()
        .with_max_level(match cli.log_level {
            LogLevel::Error => Level::ERROR,
            LogLevel::Warn => Level::WARN,
            LogLevel::Info => Level::INFO,
            LogLevel::Debug => Level::DEBUG,
            LogLevel::Trace => Level::TRACE,
        })
        .finish();
    tracing::subscriber::set_global_default(subscriber).expect("setting default subscriber failed");

    let res = match &cli.command {
        Some(Command::Auth(auth_args)) => auth::run_auth_command(auth_args).await,
        Some(Command::Account(account_args)) => account::run_account_command(account_args).await,
        Some(Command::Device(device_args)) => device::run_device_command(device_args).await,
        Some(Command::Sideload(sideload_args)) => sideload::run_sideload_command(sideload_args).await,
        Some(Command::Sign(sign_args)) => sign::run_sign_command(sign_args).await,
        Some(Command::Install(install_args)) => install::run_install_command(install_args).await,
        Some(Command::Extract(extract_args)) => extract::run_extract_command(extract_args),
        None => interactive::run_interactive().await,
    };

    if let Err(err) = res {
        eprintln!("{}", err);
        std::process::exit(1);
    }
}

/// The GUI asks for a cooperative cancel by creating a marker file. The watcher
/// sets a process-wide flag that upload/install loops check while unwinding, so
/// device-side staging directories can still be removed.
fn watch_cancel_file() {
    let Ok(path) = std::env::var("AURORA_CANCEL_FILE") else {
        return;
    };
    if path.is_empty() {
        return;
    }
    tokio::spawn(async move {
        let marker = std::path::Path::new(&path);
        while !marker.exists() {
            tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        }
        aurora::sideload::cancellation::request_cancel();
    });
}

/// Remove leftover Aurora temporary workspaces whose owning process is gone.
/// Normal exits clean up through RAII; this handles forced termination.
fn cleanup_stale_temp_workspaces() {
    #[cfg(unix)]
    {
        const PREFIXES: [&str; 2] = ["aurora-sign-", "aurora-install-"];
        let Ok(entries) = std::fs::read_dir(std::env::temp_dir()) else {
            return;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if !path.is_dir() {
                continue;
            }
            let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
                continue;
            };
            let Some(rest) = PREFIXES.iter().find_map(|prefix| name.strip_prefix(prefix)) else {
                continue;
            };
            let Some(pid_str) = rest.split('-').next() else {
                continue;
            };
            let Ok(pid) = pid_str.parse::<u32>() else {
                continue;
            };
            let alive = std::process::Command::new("/bin/kill")
                .arg("-0")
                .arg(pid.to_string())
                .stdout(std::process::Stdio::null())
                .stderr(std::process::Stdio::null())
                .status()
                .map(|status| status.success())
                .unwrap_or(true);
            if !alive {
                let _ = std::fs::remove_dir_all(&path);
            }
        }
    }
}
