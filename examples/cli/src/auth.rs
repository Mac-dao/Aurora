use clap::{Args, Subcommand};
use aurora::{
    anisette::remote_v3::ANISETTE_STATE_KEY,
    dev::developer_session::DeveloperSession,
    util::{fs_storage::FsStorage, storage::SideloadingStorage},
};
use rootcause::prelude::*;

use crate::utils::account::{ADSID_KEY, APPLE_ID_KEY, TOKEN_KEY, get_apple_account};

#[derive(Debug, Args)]
pub(crate) struct AuthArgs {
    #[command(subcommand)]
    action: AuthAction,
}

#[derive(Debug, Subcommand)]
enum AuthAction {
    /// Log in to your Apple account
    Login(LoginArgs),
    /// Log out of your Apple account
    Logout,
    /// Reset stored anisette state (will require 2FA on next login)
    ResetAnisette,
}

#[derive(Debug, Args)]
struct LoginArgs {
    /// Apple ID email to log in with
    #[arg(short, long, env = "APPLE_ID")]
    email: String,
    /// The Anisette server hostname (HTTPS is required; plain http:// is rejected)
    #[arg(
        short = 's',
        long,
        env = "ANISETTE_SERVER",
        global = true,
        default_value = "mac-ani.jkcoxson.com"
    )]
    pub anisette_server: String,
}

#[derive(Debug, Args)]
pub(crate) struct OptionalAuthArgs {
    /// Apple ID email to use. If you specify an email and password and are already logged in, this will be used instead.
    #[arg(short, long, env = "APPLE_ID", global = true)]
    pub email: Option<String>,
    /// The Anisette server hostname (HTTPS is required; plain http:// is rejected)
    #[arg(
        short = 's',
        long,
        env = "ANISETTE_SERVER",
        global = true,
        default_value = "mac-ani.jkcoxson.com"
    )]
    pub anisette_server: String,
}

impl OptionalAuthArgs {
    /// Passwords are never accepted as command-line arguments (so they do not show up in `ps`).
    pub fn password_from_env(&self) -> Option<String> {
        std::env::var("APPLE_PASSWORD")
            .ok()
            .filter(|s| !s.is_empty())
    }
}

pub async fn run_auth_command(args: &AuthArgs) -> Result<(), Report> {
    let storage = FsStorage::new(crate::utils::state::state_dir());
    match &args.action {
        AuthAction::Login(login_args) => {
            let password = std::env::var("APPLE_PASSWORD")
                .ok()
                .filter(|s| !s.is_empty());
            let Some(password) = password else {
                bail!("APPLE_PASSWORD is not set. Run ./bin/aurora and choose 1 to log in.");
            };
            let mut account = get_apple_account(
                &login_args.email,
                &password,
                &login_args.anisette_server,
            )
            .await?;
            let dev_session = DeveloperSession::from_account(&mut account).await?;
            storage.store(ADSID_KEY, &dev_session.adsid)?;
            storage.store(TOKEN_KEY, &serde_json::to_string(&dev_session.token)?)?;
            storage.store(APPLE_ID_KEY, &login_args.email)?;
            let (first_name, last_name) = account.get_name()?;
            println!("Sucessfully logged in as {} {}", first_name, last_name);
        }
        AuthAction::Logout => {
            // Attempt every deletion; report success only when all requested files are gone.
            let mut deleted_any = false;
            let mut failures: Vec<(&str, String)> = Vec::new();
            for key in [ADSID_KEY, TOKEN_KEY, APPLE_ID_KEY] {
                match storage.delete(key) {
                    Ok(true) => deleted_any = true,
                    Ok(false) => {}
                    Err(err) => failures.push((key, err.to_string())),
                }
            }
            if !failures.is_empty() {
                for (key, err) in &failures {
                    eprintln!("Failed to delete {key}: {err}");
                }
                bail!("Could not fully log out; some saved credentials remain.");
            }
            if deleted_any {
                println!("Successfully logged out.");
            } else {
                println!("No existing session found.");
            }
        }
        AuthAction::ResetAnisette => {
            if storage.delete(ANISETTE_STATE_KEY)? {
                println!("Anisette state reset.");
            } else {
                println!("No stored anisette state found.");
            }
        }
    }
    Ok(())
}
