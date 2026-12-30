//! `cargo doctor`: reports where this fork keeps its build artifacts and how
//! they are collected, and flags what usually goes wrong on a machine.
//!
//! It only reads: every fix it suggests is a `cargo clean --shared`, a config
//! edit or a reinstall the user runs themselves.

use std::path::Path;

use cargo::compiler::build_dir_gc;
use cargo::context;
use cargo::util::GlobalContext;
use cargo::util::HumanBytes;
use cargo_util::du;

use crate::command_prelude::*;

pub fn cli() -> Command {
    subcommand("doctor")
        .about("Report the state of the shared build directories (fork)")
        .arg_manifest_path()
        .after_help(color_print::cstr!(
            "Run `<bright-cyan,bold>cargo help doctor</>` for more detailed information.\n"
        ))
}

pub fn exec(gctx: &mut GlobalContext, args: &ArgMatches) -> CliResult {
    let ws = args.workspace(gctx)?;
    gctx.shell().status("Fork", cargo::version().to_string())?;

    let build_dir = ws.build_dir().into_path_unlocked();
    gctx.shell().status(
        "Build dir",
        format!("{} ({})", build_dir.display(), dir_state(&build_dir)),
    )?;

    let gc = gctx.build_config()?.gc.as_ref();
    let shared = context::shared_targets_dir(gctx);
    let env_home = gctx
        .get_env_os("CARGO_SHARED_HOME")
        .filter(|dir| !dir.is_empty())
        .map(|dir| dir.to_string_lossy().into_owned());
    let config_home = gc.and_then(|c| c.home.as_deref());
    gctx.shell().status(
        "Shared dir",
        format!(
            "{} ({})",
            shared.display(),
            match (&env_home, config_home) {
                (Some(home), _) => format!("CARGO_SHARED_HOME = {home:?}"),
                (None, Some(home)) => format!("build.gc.home = {home:?}"),
                (None, None) => "default".to_owned(),
            }
        ),
    )?;
    match ws.shared_deps_dir() {
        Some(deps) => gctx.shell().status(
            "Shared deps",
            format!("{} ({})", deps.display(), dir_state(&deps)),
        )?,
        None => gctx.shell().status(
            "Shared deps",
            "off (explicit --target-dir, CARGO_SHARED_DEPS=0, or the opt-out build)",
        )?,
    }
    gctx.shell().status(
        "GC",
        match gc {
            Some(c) if c.enabled == Some(false) => "off (build.gc.enabled = false)".to_owned(),
            Some(c) => format!(
                "on (max-unused {}, keep-incremental {})",
                c.max_unused.as_deref().unwrap_or("12h"),
                c.keep_incremental.map_or("2".to_owned(), |n| n.to_string()),
            ),
            None => "on (build.gc defaults)".to_owned(),
        },
    )?;

    let warnings = diagnose(&shared, config_home, env_home.is_some());
    for warning in &warnings {
        gctx.shell().warn(warning)?;
    }
    if warnings.is_empty() {
        gctx.shell().status("OK", "nothing to fix")?;
    }
    Ok(())
}

fn dir_state(dir: &Path) -> String {
    if !dir.is_dir() {
        return "missing".to_owned();
    }
    match du(dir, &[]) {
        Ok(bytes) => format!("{:.1}", HumanBytes(bytes)),
        Err(_) => "exists".to_owned(),
    }
}

/// What tends to go wrong on a machine.
fn diagnose(shared: &Path, config_home: Option<&str>, env_home: bool) -> Vec<String> {
    let mut warnings = Vec::new();
    if let Some((free, total)) = build_dir_gc::disk_space(shared) {
        let share = free as f64 / total as f64;
        if share < 0.05 {
            warnings.push(format!(
                "{} has {:.1} of {:.1} free ({:.0}%): a build there fails when the \
                 disk fills, and GC only removes what no build needs",
                shared.display(),
                HumanBytes(free),
                HumanBytes(total),
                share * 100.0
            ));
        }
    }
    if !env_home
        && let Some(home) = config_home
        && Path::new(home).is_relative()
    {
        warnings.push(format!(
            "build.gc.home = {home:?} is relative: it resolves against the working \
             directory, so builds started elsewhere share nothing"
        ));
    }
    warnings
}
