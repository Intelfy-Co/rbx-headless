//! Native Play mode runs independently of headless workers. One clip owns
//! exactly one temporary place, Studio child and capture session.
use super::Args;
#[cfg(any(target_os = "macos", windows))]
use anyhow::Context;
use anyhow::{Result, ensure};
use std::path::PathBuf;

#[derive(clap::Args)]
pub struct Options {
    /// New local MP4 file, never overwritten
    #[arg(short, long)]
    output: PathBuf,
    /// Length of the clip in wall seconds
    #[arg(long,default_value_t=10,value_parser=clap::value_parser!(u32).range(1..=600))]
    seconds: u32,
    /// Extra wall seconds after the viewport is ready
    #[arg(long,default_value_t=1,value_parser=clap::value_parser!(u32).range(0..=600))]
    delay: u32,
    /// Path to RobloxStudio on macOS or RobloxStudioBeta.exe on Windows
    #[arg(long)]
    studio: Option<PathBuf>,
}

/// The content folder of an installed Studio, which holds its fonts and textures.
pub fn content() -> Option<PathBuf> {
    #[cfg(target_os = "macos")]
    let dir = PathBuf::from("/Applications/RobloxStudio.app/Contents/Resources/content");
    #[cfg(windows)]
    let dir = platform::installed()?.parent()?.join("content");
    #[cfg(not(any(target_os = "macos", windows)))]
    let dir = PathBuf::new();
    dir.is_dir().then_some(dir)
}

pub fn run(args: &Args, opts: &Options) -> Result<()> {
    ensure!(
        !args.empty && !args.check && args.eval.is_none() && args.paths.is_empty(),
        "Native recording requires a Studio place or Rojo project, not a Luau test"
    );
    ensure!(
        opts.output
            .extension()
            .is_some_and(|x| x.eq_ignore_ascii_case("mp4")),
        "Use an .mp4 output"
    );
    ensure!(
        !opts.output.try_exists()?,
        "Output already exists: {}",
        opts.output.display()
    );
    #[cfg(not(any(target_os = "macos", windows)))]
    let _ = (&opts.studio, opts.seconds, opts.delay);
    #[cfg(any(target_os = "macos", windows))]
    return platform::run(args, opts);
    #[cfg(not(any(target_os = "macos", windows)))]
    anyhow::bail!("Native Studio capture requires macOS 15+ or Windows 10 1903+");
}

#[cfg(any(target_os = "macos", windows))]
mod platform {
    use super::*;
    use crate::{prepare, supervisor};
    use std::{
        fs,
        path::Path,
        process::{Child, Command, Stdio},
        time::Duration,
    };

    struct Studio(Child);
    impl Drop for Studio {
        fn drop(&mut self) {
            let _ = self.0.kill();
            let _ = self.0.wait();
        }
    }

    #[cfg(target_os = "macos")]
    fn installed() -> Option<PathBuf> {
        Some("/Applications/RobloxStudio.app/Contents/MacOS/RobloxStudio".into())
    }
    #[cfg(windows)]
    pub(super) fn installed() -> Option<PathBuf> {
        let mut candidates = Vec::new();
        for base in ["LOCALAPPDATA", "ProgramFiles", "ProgramFiles(x86)"]
            .iter()
            .filter_map(std::env::var_os)
        {
            let dir = PathBuf::from(base).join("Roblox/Versions");
            if let Ok(entries) = fs::read_dir(dir) {
                for e in entries.flatten() {
                    let exe = e.path().join("RobloxStudioBeta.exe");
                    if exe.is_file() {
                        candidates.push(exe)
                    }
                }
            }
        }
        candidates
            .into_iter()
            .max_by_key(|p| p.metadata().and_then(|m| m.modified()).ok())
    }

    #[cfg(target_os = "macos")]
    fn compile(dir: &Path) -> Result<PathBuf> {
        let helper = dir.join("record");
        let src = dir.join("record.swift");
        fs::write(&src, include_str!("native/record.swift"))?;
        let target = format!(
            "{}-apple-macosx15.0",
            if cfg!(target_arch = "aarch64") {
                "arm64"
            } else {
                "x86_64"
            }
        );
        supervisor::execute(
            Command::new("/usr/bin/xcrun")
                .args(["swiftc", "-target", &target, "-O"])
                .arg(src)
                .arg("-o")
                .arg(&helper),
            Duration::from_secs(120),
        )
        .context("Building ScreenCaptureKit helper with Xcode Command Line Tools")?;
        supervisor::execute(Command::new(&helper).arg("check"), Duration::from_secs(10))?;
        Ok(helper)
    }

    pub(super) fn run(args: &Args, opts: &Options) -> Result<()> {
        let exe = opts
            .studio
            .clone()
            .or_else(installed)
            .filter(|p| p.is_file())
            .context("Roblox Studio not found. Supply --studio PATH")?;
        let dir = tempfile::Builder::new().prefix("rbx-native-").tempdir()?;
        let root = dir.path();
        let src = prepare(args, root)?.context("Use -p with a local place or Rojo project")?;
        let place = root
            .join(root.file_name().unwrap())
            .with_extension(src.extension().unwrap());
        fs::copy(&src, &place)?;
        let script = root.join("play.luau");
        fs::write(&script, include_str!("native/play.luau"))?;
        let parent = opts
            .output
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
            .unwrap_or(Path::new("."));
        let out = tempfile::Builder::new()
            .prefix(".rbx-native-")
            .tempdir_in(parent)?;
        let movie = out.path().join("recording.mp4");
        supervisor::execute(
            Command::new("ffmpeg").arg("-version"),
            Duration::from_secs(10),
        )?;
        #[cfg(target_os = "macos")]
        let helper = compile(root)?;
        #[cfg(windows)]
        rbx_window_capture::check()?;
        let mut cmd = Command::new(exe);
        #[cfg(target_os = "macos")]
        cmd.arg("--background");
        let mut studio = Studio(
            cmd.args(["--task", "RunScript", "--localPlaceFile"])
                .arg(&place)
                .arg("--runScriptFile")
                .arg(script)
                // Studio can finish RunScript while Play is still starting.
                // The Studio guard owns shutdown once recording ends.
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()
                .context("Launching temporary Studio Play session")?,
        );
        let pid = studio.0.id();
        let timeout = Duration::from_secs(args.timeout);
        #[cfg(target_os = "macos")]
        {
            let raw = root.join("capture.mov");
            let report = supervisor::execute(
                Command::new(helper)
                    .arg(pid.to_string())
                    .arg(opts.seconds.to_string())
                    .arg(opts.delay.to_string())
                    .arg(args.fps.to_string())
                    .arg(args.timeout.to_string())
                    .arg(&raw),
                timeout + Duration::from_secs((opts.seconds + opts.delay + 15).into()),
            )?;
            let crop = report
                .lines()
                .find(|s| s.starts_with("crop="))
                .context("Missing Studio viewport bounds")?;
            ensure!(
                studio.0.try_wait()?.is_none(),
                "Studio exited during recording"
            );
            drop(studio);
            supervisor::execute(
                Command::new("ffmpeg")
                    .args(["-nostdin", "-v", "error", "-n", "-i"])
                    .arg(raw)
                    .args([
                        "-an",
                        "-vf",
                        &format!(
                            "{crop},fps={},tpad=stop_mode=clone:stop_duration=1",
                            args.fps
                        ),
                        "-t",
                        &opts.seconds.to_string(),
                        "-pix_fmt",
                        "yuv420p",
                        "-c:v",
                        "libx264",
                        "-crf",
                        "17",
                        "-preset",
                        "veryfast",
                        "-movflags",
                        "+faststart",
                    ])
                    .arg(&movie),
                Duration::from_secs(600),
            )?;
        }
        #[cfg(windows)]
        {
            rbx_window_capture::record(pid, &movie, opts.seconds, opts.delay, args.fps, timeout)?;
            ensure!(
                studio.0.try_wait()?.is_none(),
                "Studio exited during recording"
            );
            drop(studio);
        }
        ensure!(movie.metadata()?.len() > 0, "Empty movie");
        fs::hard_link(&movie, &opts.output)
            .context("Saving MP4 without overwriting an existing file")?;
        println!("Saved Studio recording to {}", opts.output.display());
        Ok(())
    }
}
