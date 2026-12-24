use crate::capture::{Job, Mode};
use crate::{Args, prepare, supervisor};
use anyhow::{Context, Result, bail, ensure};
use serde_json::{Value, json};
use std::{
    collections::{HashMap, VecDeque},
    env, fs,
    io::{BufRead, BufReader, Write},
    path::PathBuf,
    process::{Child, ChildStdin, Command, Stdio},
    sync::{
        Arc,
        mpsc::{self, Receiver},
    },
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

struct Worker {
    child: Child,
    input: ChildStdin,
    replies: Receiver<String>,
}

impl Drop for Worker {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}
impl Worker {
    fn launch(session: &Session) -> Result<Self> {
        let mut cmd = Command::new(env::current_exe()?);
        cmd.arg("--session-worker")
            .arg("--fps")
            .arg(session.fps.to_string())
            .arg("--players")
            .arg(session.players.to_string())
            .arg("--seed")
            .arg(session.seed.to_string())
            .env("RBX_SESSION_TIME", session.epoch.to_string());
        if let Some(p) = &session.place {
            cmd.arg("--project").arg(p);
        }
        cmd.arg("--heap-mib").arg(session.heap_mib.to_string());
        if let Some(root) = &session.assets {
            cmd.arg("--assets").arg(root);
        }
        if let Some(root) = &session.screenshots {
            cmd.arg("--screenshots").arg(root);
        }
        if let Some(root) = &session.recordings {
            cmd.arg("--recordings").arg(root);
        }
        let mut child = cmd
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::inherit())
            .spawn()?;
        let input = child.stdin.take().unwrap();
        let output = child.stdout.take().unwrap();
        let (tx, replies) = mpsc::sync_channel(1);
        thread::spawn(move || {
            for line in BufReader::new(output).lines().map_while(Result::ok) {
                if tx.send(line).is_err() {
                    break;
                }
            }
        });
        Ok(Self {
            child,
            input,
            replies,
        })
    }
    fn send(&mut self, request: &Value, deadline: Instant) -> Result<Value> {
        ensure!(Instant::now() < deadline, "Simulation timed out");
        writeln!(self.input, "{request}")?;
        self.input.flush()?;
        let line = self
            .replies
            .recv_timeout(deadline.saturating_duration_since(Instant::now()))
            .map_err(|e| match e {
                mpsc::RecvTimeoutError::Timeout => anyhow::anyhow!("Simulation timed out"),
                mpsc::RecvTimeoutError::Disconnected => {
                    anyhow::anyhow!("Simulation worker exited unexpectedly")
                }
            })?;
        let mut reply: Value = serde_json::from_str(&line)?;
        if let Some(error) = reply["error"].as_str() {
            bail!("{error}")
        }
        ensure!(reply["result"].is_object(), "Invalid simulation reply");
        Ok(reply["result"].take())
    }
}

// Replay the committed input journal into a clean, pinned place. A failed replay
// never replaces a healthy worker. Snapshots share entries across branches.
type Journal = Vec<Arc<(Value, Value)>>;
pub struct Session {
    worker: Option<Worker>,
    fps: u32,
    destination: Option<PathBuf>,
    capture: Option<(Mode, Job)>,
    _temp: tempfile::TempDir,
    place: Option<PathBuf>,
    players: u64,
    seed: u64,
    epoch: u64,
    timeout: Duration,
    heap_mib: u32,
    assets: Option<PathBuf>,
    screenshots: Option<PathBuf>,
    recordings: Option<PathBuf>,
    shots: u32,
    journal: Journal,
    snapshots: HashMap<String, Journal>,
    errors: VecDeque<String>,
}

impl Session {
    pub fn new(args: &Args, input: &Value) -> Result<Self> {
        let temp = tempfile::tempdir()?;
        let mut place = prepare(args, temp.path())?;
        if let Some(path) = &place
            && path.parent() != Some(temp.path())
        {
            let dest = temp.path().join("session.rbxl");
            fs::copy(path, &dest)?;
            place = Some(dest);
        }
        let assets = if let Some(root) = &args.assets {
            let snapshot = temp.path().join("assets");
            fs::create_dir(&snapshot)?;
            let pictures = crate::runtime::local_files(root, &["png"])?.into_values();
            for file in crate::runtime::local_models(root)?
                .into_values()
                .chain(pictures)
            {
                fs::copy(&file, snapshot.join(file.file_name().unwrap()))?;
            }
            Some(snapshot)
        } else {
            None
        };
        Ok(Self {
            assets,
            screenshots: args.screenshots.clone(),
            recordings: args.recordings.clone(),
            shots: 0,
            heap_mib: args.heap_mib,
            worker: None,
            fps: args.fps,
            destination: args.capture_dir.clone(),
            capture: None,
            _temp: temp,
            place,
            players: if input["play"] == true {
                0
            } else {
                input["players"].as_u64().unwrap_or(1)
            },
            seed: input["seed"].as_u64().unwrap_or(1),
            epoch: SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs(),
            timeout: Duration::from_secs(args.timeout),
            journal: vec![],
            snapshots: HashMap::new(),
            errors: VecDeque::new(),
        })
    }
    fn replay(&self, journal: &Journal, deadline: Instant) -> Result<Worker> {
        let mut worker = Worker::launch(self)?;
        for (i, entry) in journal.iter().enumerate() {
            let result = worker
                .send(&entry.0, deadline)
                .context("Replaying session")?;
            ensure!(
                result == entry.1,
                "Replay diverged at step {}. Use deterministic returns and logs.",
                i + 1
            );
        }
        Ok(worker)
    }
    pub fn call(&mut self, tool: &str, args: Value) -> Result<Value> {
        let result = self.apply(tool, args);
        if let Err(err) = &result {
            if self.errors.len() >= 32 {
                self.errors.pop_front();
            }
            self.errors.push_back(format!("{tool}: {err:#}"));
        }
        result
    }
    pub fn recording(&self) -> bool {
        self.capture.is_some()
    }
    // Capture is observational. Never include it in the command journal, even
    // when recovering a failed command or replaying a named snapshot.
    fn switch(&mut self, mode: Mode, deadline: Instant) -> Result<Value> {
        let mut result = json!({"mode":mode});
        if self.capture.as_ref().map_or(Mode::Off, |v| v.0) == mode {
            return Ok(result);
        }
        if let Some((old, job)) = self.capture.take() {
            let mut worker = self.worker.take().context("Capture worker lost")?;
            let summary = worker.send(&json!({"tool":"set_capture","mode":"off"}), deadline)?;
            self.worker = Some(worker);
            result["saved"] = json!({"path":job.publish()?,"mode":old,"frames":summary["frames"]});
        }
        if mode != Mode::Off {
            let mut start = || -> Result<()> {
                let dir = self
                    .destination
                    .as_deref()
                    .context("Start MCP with --capture-dir DIR to enable recording")?;
                let job = Job::new(mode, dir)?;
                let mut worker = match self.worker.take() {
                    Some(w) => w,
                    None => self.replay(&self.journal, deadline)?,
                };
                worker.send(
                    &json!({"tool":"set_capture","mode":mode,"dir":job.path()}),
                    deadline,
                )?;
                self.worker = Some(worker);
                self.capture = Some((mode, job));
                Ok(())
            };
            if let Err(e) = start() {
                if let Some(p) = result["saved"]["path"].as_str() {
                    bail!("Saved {p}. Capture now off. {e:#}")
                }
                return Err(e);
            }
        }
        Ok(result)
    }
    // Draws a player's screen. Like a capture it is never part of the journal.
    fn shoot(&mut self, args: &Value, deadline: Instant) -> Result<Value> {
        let file = match args["path"].as_str() {
            Some(name) => crate::runtime::output_file(self.screenshots.as_deref(), name, "png")?,
            None => {
                self.shots += 1;
                let file = self._temp.path().join(format!("shot-{}.png", self.shots));
                file.to_string_lossy().into_owned()
            }
        };
        let mut worker = match self.worker.take() {
            Some(worker) => worker,
            None => self.replay(&self.journal, deadline)?,
        };
        let request = json!({"tool":"take_screenshot","userId":args["userId"],"scale":args["scale"],"world":args["world"],"interface":args["interface"],"file":file});
        let reply = worker.send(&request, deadline);
        self.worker = Some(worker);
        let mut result = reply?;
        result["path"] = json!(file);
        Ok(result)
    }
    // Where a recording goes, if it is to be kept or returned.
    fn sound(&mut self, args: &Value) -> Result<Option<String>> {
        if let Some(name) = args["path"].as_str() {
            return crate::runtime::output_file(self.recordings.as_deref(), name, "wav").map(Some);
        }
        if args["audio"] != true {
            return Ok(None);
        }
        self.shots += 1;
        let file = self._temp.path().join(format!("sound-{}.wav", self.shots));
        Ok(Some(file.to_string_lossy().into_owned()))
    }
    fn apply(&mut self, tool: &str, mut args: Value) -> Result<Value> {
        if tool == "get_errors" {
            return Ok(json!({"errors":self.errors}));
        }
        if tool == "snapshot_state" {
            let name = args["name"].as_str().unwrap();
            ensure!(
                !self.snapshots.contains_key(name),
                "Snapshot already exists"
            );
            ensure!(self.snapshots.len() < 16, "Snapshot limit reached (16)");
            self.snapshots.insert(name.into(), self.journal.clone());
            return Ok(json!({"snapshot":name,"steps":self.journal.len()}));
        }
        let _slot = supervisor::acquire()?;
        let deadline = Instant::now() + self.timeout;
        if tool == "set_capture" {
            return self.switch(serde_json::from_value(args["mode"].clone())?, deadline);
        }
        if tool == "take_screenshot" {
            return self.shoot(&args, deadline);
        }
        if tool == "restore_state" {
            ensure!(
                !self.recording(),
                "Set capture to off before restoring a snapshot"
            );
            let journal = self
                .snapshots
                .get(args["name"].as_str().unwrap())
                .context("Unknown snapshot")?;
            let restored = self.replay(journal, deadline)?;
            self.worker = Some(restored);
            self.journal = journal.clone();
            return Ok(json!({"restored":args["name"],"steps":self.journal.len()}));
        }
        let sound = if tool == "record_sound" {
            self.sound(&args)?
        } else {
            None
        };
        if let Some(file) = &sound {
            args["file"] = json!(file);
        }
        let (named, wanted) = (args["path"].is_string(), args["audio"] == true);
        ensure!(
            self.journal.len() < 1024,
            "Session reached 1024 actions. Start a new server."
        );
        let mut worker = match self.worker.take() {
            Some(worker) => worker,
            None => self.replay(&self.journal, deadline)?,
        };
        let request = json!({"tool":tool,"args":args});
        let mut result = match worker.send(&request, deadline) {
            Ok(v) => v,
            Err(e) => {
                drop(worker);
                if let Some((_, job)) = self.capture.take() {
                    match job.publish() {
                        Ok(p) => bail!("{e:#}\nCapture stopped and saved to {}", p.display()),
                        Err(_) => bail!("{e:#}\nCapture stopped without a complete artifact"),
                    }
                }
                return Err(e);
            }
        };
        self.worker = Some(worker);
        self.journal.push(Arc::new((request, result.clone())));
        if let Some(file) = sound {
            if wanted {
                result["sound"] = json!(file);
            }
            if named {
                result["path"] = json!(file);
            }
        }
        Ok(result)
    }
}
