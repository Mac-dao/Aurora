use aurora::sideload::archive::extract_ipa_safely;
use clap::Args;
use rootcause::prelude::*;
use std::path::PathBuf;

#[derive(Debug, Args)]
pub(crate) struct ExtractArgs {
    /// IPA file to extract (hidden helper for GUI patching)
    #[arg(value_name = "IPA_PATH")]
    ipa_path: String,
    /// Destination directory
    #[arg(short = 'o', long, value_name = "DIRECTORY")]
    output_dir: String,
}

pub fn run_extract_command(args: &ExtractArgs) -> Result<(), Report> {
    extract_ipa_safely(
        &PathBuf::from(&args.ipa_path),
        &PathBuf::from(&args.output_dir),
    )
}
