//! Sound: decodes files, and mixes what a client hears block by block at 48 kHz, from a graph
//! of nodes that src/hearing.luau lists for each stretch of time.

use anyhow::Context;
use mlua::{Error, Lua, Result, Table, UserData, UserDataMethods, UserDataRef, Value};
use std::collections::HashMap;
use std::rc::Rc;
use std::sync::Arc;
use symphonia::core::{
    codecs::audio::AudioDecoderOptions,
    errors::Error as Bad,
    formats::{TrackType, probe::Hint},
    io::MediaSourceStream,
};

const RATE: f64 = 48_000.0;

/// A decoded sound: left and right, the same for one channel.
pub struct Clip {
    rate: f64,
    sides: [Arc<[f32]>; 2],
    one: bool,
}

// How many samples an Ogg file has: its last page says, and the last block may go on past it.
fn last_page(data: &[u8]) -> Option<usize> {
    if !data.starts_with(b"OggS") {
        return None;
    }
    let at = data.windows(4).rposition(|w| w == b"OggS")?;
    let count = data.get(at + 6..at + 14)?.try_into().ok()?;
    usize::try_from(i64::from_le_bytes(count))
        .ok()
        .filter(|n| *n > 0)
}

impl Clip {
    fn decode(data: Vec<u8>, kind: &str) -> anyhow::Result<Clip> {
        let end = last_page(&data);
        let stream =
            MediaSourceStream::new(Box::new(std::io::Cursor::new(data)), Default::default());
        let mut hint = Hint::new();
        hint.with_extension(kind);
        let mut format = symphonia::default::get_probe().probe(
            &hint,
            stream,
            Default::default(),
            Default::default(),
        )?;
        let track = format
            .default_track(TrackType::Audio)
            .context("It has no sound")?;
        let params = track.codec_params.as_ref().context("Unknown codec")?;
        let params = params.audio().context("Unknown codec")?;
        // Studio plays the silence that an MP3's encoder puts around it too.
        let options = AudioDecoderOptions::default().gapless(false);
        let mut decoder = symphonia::default::get_codecs().make_audio_decoder(params, &options)?;
        let id = track.id;
        let mut sides = [Vec::new(), Vec::new()];
        let (mut rate, mut one, mut block) = (0.0, false, Vec::<f32>::new());
        while let Some(packet) = format.next_packet()? {
            if packet.track_id != id {
                continue;
            }
            let heard = match decoder.decode(&packet) {
                Ok(heard) => heard,
                Err(Bad::DecodeError(_)) => continue,
                Err(e) => return Err(e.into()),
            };
            rate = f64::from(heard.spec().rate());
            let n = heard.spec().channels().count().max(1);
            one = n == 1;
            block.resize(heard.samples_interleaved(), 0.0);
            heard.copy_to_slice_interleaved(&mut block);
            for frame in block.chunks_exact(n) {
                sides[0].push(frame[0]);
                sides[1].push(frame[n.min(2) - 1]);
            }
        }
        anyhow::ensure!(rate > 0.0 && !sides[0].is_empty(), "It has no sound");
        for side in &mut sides {
            side.truncate(end.unwrap_or(usize::MAX));
        }
        let sides = sides.map(Arc::from);
        Ok(Clip { rate, sides, one })
    }

    pub fn open(path: &std::path::Path) -> anyhow::Result<Clip> {
        let kind = path.extension().and_then(|e| e.to_str()).unwrap_or("");
        Clip::decode(std::fs::read(path)?, kind)
            .with_context(|| format!("Reading the sound {}", path.display()))
    }

    fn length(&self) -> f64 {
        self.sides[0].len() as f64 / self.rate
    }

    // The sample at a time, by a straight line between its neighbors.
    fn at(&self, side: usize, seconds: f64) -> f32 {
        let at = seconds * self.rate;
        if at < 0.0 {
            return 0.0;
        }
        let i = at as usize;
        let get = |i: usize| self.sides[side].get(i).copied().unwrap_or(0.0);
        let (a, b) = (get(i), get(i + 1));
        a + (b - a) * (at - i as f64) as f32
    }
}

impl UserData for Clip {
    fn add_methods<M: UserDataMethods<Self>>(methods: &mut M) {
        methods.add_method("length", |_, c, ()| Ok(c.length()));
        // How loud the last 1024 samples up to a time are that were played at a speed.
        methods.add_method("loudness", |_, c, (to, speed): (f64, f64)| {
            let mut sum = 0f64;
            for i in 0..1024 {
                for side in 0..2 {
                    sum += f64::from(c.at(side, to - f64::from(i) * speed / RATE)).powi(2);
                }
            }
            Ok((sum / 2048.0).sqrt())
        });
        methods.add_method("channels", |_, c, ()| Ok(if c.one { 1 } else { 2 }));
        // The mean of its channels at a time.
        methods.add_method("at", |_, c, t: f64| Ok((c.at(0, t) + c.at(1, t)) / 2.0));
    }
}

// A stretch of sound: one channel, or left and right.
#[derive(Clone)]
struct Wave {
    one: bool,
    sides: [Vec<f32>; 2],
}

impl Wave {
    fn silent(n: usize) -> Wave {
        Wave {
            one: true,
            sides: [vec![0.0; n], Vec::new()],
        }
    }

    // One channel goes to both sides with the same power in all.
    fn split(&mut self) {
        if self.one {
            self.one = false;
            self.sides[0].iter_mut().for_each(|v| *v *= HALF);
            self.sides[1] = self.sides[0].clone();
        }
    }

    // Both sides become one channel.
    fn join(&mut self) {
        if !self.one {
            self.one = true;
            let right = std::mem::take(&mut self.sides[1]);
            for (l, r) in self.sides[0].iter_mut().zip(right) {
                *l = (*l + r) * HALF;
            }
        }
    }

    fn add(&mut self, other: &Wave) {
        if other.one && !self.one {
            for side in &mut self.sides {
                side.iter_mut()
                    .zip(&other.sides[0])
                    .for_each(|(o, v)| *o += v * HALF);
            }
            return;
        }
        if !other.one {
            self.split();
        }
        for (out, side) in self.sides.iter_mut().zip(&other.sides) {
            out.iter_mut().zip(side).for_each(|(o, v)| *o += v);
        }
    }

    fn channels(&mut self) -> &mut [Vec<f32>] {
        let n = if self.one { 1 } else { 2 };
        &mut self.sides[..n]
    }

    // What an AudioAnalyzer sees of each sample: its mean power and its peak.
    fn power(&self, i: usize) -> f32 {
        let l = self.sides[0][i].powi(2);
        if self.one {
            l
        } else {
            (l + self.sides[1][i].powi(2)) / 2.0
        }
    }
}

const HALF: f32 = std::f32::consts::FRAC_1_SQRT_2;

// What a node keeps from one block to the next.
#[derive(Default)]
struct Kept {
    // Where a player is in its clip, and which of its starts that belongs to.
    at: Option<(f64, i64)>,
    gain: Option<[f32; 2]>,
    // The last inputs and outputs of biquads, for each side.
    past: Vec<[[f64; 2]; 2]>,
    // What an effect remembers of the sound, for each side, as a ring.
    line: [Vec<f32>; 2],
    head: usize,
    // How far it is along its wave, or how many samples it has seen.
    turn: f64,
    // How loud a dynamics effect takes the sound to be, what it does to it, and whether a
    // gate is open.
    level: f64,
    much: f64,
    open: bool,
    begun: bool,
    // An echo's delay in samples, where it goes, and how much each sample.
    delay: [f64; 3],
    shift: Option<[Box<crate::pitch::Shifter>; 2]>,
    room: Option<Box<crate::reverb::Room>>,
}

/// What an AudioAnalyzer has heard last: each sample's power, height and mean.
#[derive(Default)]
struct Tap {
    power: std::collections::VecDeque<f32>,
    high: std::collections::VecDeque<f32>,
    sides: [std::collections::VecDeque<f32>; 2],
}

const LONGEST: usize = 4096;

// The levels of an analyzer's last samples by frequency: 2.5 |X| / N under a Hamming window,
// from 0 Hz in steps of 48000 / N.
fn spectrum(tap: &Tap, n: usize) -> Vec<f64> {
    let mut all = vec![0.0; n / 2];
    for side in &tap.sides {
        let mut x = vec![[0.0; 2]; n];
        let skip = n.saturating_sub(side.len());
        let from = side.len().saturating_sub(n);
        for (i, v) in side.iter().skip(from).enumerate() {
            let at = skip + i;
            let turn = std::f64::consts::TAU * at as f64 / n as f64;
            x[at][0] = f64::from(*v) * (0.54 - 0.46 * turn.cos());
        }
        crate::pitch::transform(&mut x, false);
        for (o, v) in all.iter_mut().zip(&x) {
            *o += (v[0] * v[0] + v[1] * v[1]) / 2.0;
        }
    }
    // The last is always 0.
    let mut out: Vec<f64> = all[..n / 2 - 1]
        .iter()
        .map(|v| 2.5 * v.sqrt() / n as f64)
        .collect();
    out.push(0.0);
    out
}

/// Mixes one listener's sound.
#[derive(Default)]
pub struct Mixer {
    kept: HashMap<i64, Kept>,
    sides: [Vec<f32>; 2],
    taps: HashMap<i64, Tap>,
}

fn number(t: &Table, key: &str) -> Result<f64> {
    t.get::<f64>(key)
}

fn decibels(t: &Table, key: &str) -> Result<f64> {
    // The least there is, -80, is silence.
    let v = number(t, key)?;
    Ok(if v <= -80.0 {
        0.0
    } else {
        10f64.powf(v / 20.0)
    })
}

impl Mixer {
    // Mixes `n` more samples, and keeps what is heard when `keep` says so. Each node comes
    // after those it takes from, and the last is what is heard.
    fn run(&mut self, n: usize, nodes: Table, keep: bool) -> Result<()> {
        let mut waves: Vec<Wave> = Vec::with_capacity(nodes.raw_len());
        let mut used = std::collections::HashSet::new();
        for node in nodes.sequence_values::<Table>() {
            let node = node?;
            let id: i64 = node.get("id")?;
            used.insert(id);
            let kept = self.kept.entry(id).or_default();
            let mut wave = Wave::silent(n);
            let gather = |wave: &mut Wave, key: &str| -> Result<bool> {
                let from = node.get::<Option<Vec<usize>>>(key)?.unwrap_or_default();
                for i in &from {
                    let input = waves
                        .get(i.wrapping_sub(1))
                        .ok_or_else(|| Error::runtime("A sound node takes from a later one"))?;
                    wave.add(input);
                }
                Ok(!from.is_empty())
            };
            gather(&mut wave, "from")?;
            match node.get::<String>("kind")?.as_str() {
                "mix" => {}
                "join" => wave.join(),
                "split" => wave.split(),
                "clip" => play(&node, kept, &mut wave)?,
                "wave" => wave.sides[0] = node.get("samples")?,
                "gain" => gain(&node, kept, &mut wave)?,
                "side" => {
                    // One of the two sides alone.
                    wave.split();
                    let k: usize = node.get("side")?;
                    wave = Wave {
                        one: true,
                        sides: [std::mem::take(&mut wave.sides[k]), Vec::new()],
                    };
                }
                "place" => {
                    // One channel on one side or both.
                    wave.join();
                    let own = std::mem::take(&mut wave.sides[0]);
                    let to: Option<usize> = node.get("side")?;
                    let all = node.get::<Option<f32>>("much")?.unwrap_or(1.0);
                    wave = Wave {
                        one: false,
                        sides: [0, 1].map(|k| {
                            let much = match to {
                                Some(side) => (side == k) as u8 as f32,
                                None => HALF,
                            };
                            own.iter().map(|v| v * much * all).collect()
                        }),
                    };
                }
                "biquads" => biquads(
                    &node.get::<Vec<[f64; 5]>>("list")?,
                    &mut kept.past,
                    &mut wave,
                ),
                "bands" => bands(&node, kept, &mut wave)?,
                "distortion" => {
                    let level = number(&node, "level")?.clamp(0.0, 0.9999) as f32;
                    let k = 2.0 * level / (1.0 - level);
                    for v in wave.channels().iter_mut().flatten() {
                        *v = (1.0 + k) * *v / (1.0 + k * v.abs());
                    }
                }
                "tremolo" => tremolo(&node, kept, &mut wave)?,
                "sweep" => sweep(&node, kept, &mut wave)?,
                "echo" => echo(&node, kept, &mut wave)?,
                "compressor" => {
                    let mut side = Wave::silent(n);
                    let apart = gather(&mut side, "side")?;
                    compress(&node, kept, &mut wave, apart.then_some(&side))?;
                }
                "limiter" => limit(&node, kept, &mut wave)?,
                "gate" => gate(&node, kept, &mut wave)?,
                "pitch" => {
                    let (ratio, size) = (number(&node, "ratio")?, node.get::<usize>("size")?);
                    let shift = kept.shift.get_or_insert_with(|| {
                        [0, 1].map(|_| Box::new(crate::pitch::Shifter::new(size)))
                    });
                    for (side, shift) in wave.channels().iter_mut().zip(shift.iter_mut()) {
                        shift.run(side, ratio, size);
                    }
                }
                "reverb" => {
                    let setting = crate::reverb::Setting {
                        dry: decibels(&node, "dry")?,
                        wet: decibels(&node, "wet")?,
                        decay: number(&node, "decay")?,
                        ratio: number(&node, "ratio")?,
                        density: number(&node, "density")?,
                        diffusion: number(&node, "diffusion")?,
                        early: number(&node, "early")?,
                        late: number(&node, "late")?,
                        cut: number(&node, "cut")?,
                        low: number(&node, "low")?,
                        deep: number(&node, "deep")?,
                        reference: number(&node, "reference")?,
                    };
                    let room = kept.room.get_or_insert_with(Default::default);
                    room.run(&mut wave.sides, wave.one, &setting);
                }
                "tap" => {
                    let tap = self.taps.entry(id).or_default();
                    for i in 0..n {
                        let high = wave.channels().iter().map(|s| s[i].abs());
                        tap.high.push_back(high.fold(0.0, f32::max));
                        tap.power.push_back(wave.power(i));
                        for (k, side) in tap.sides.iter_mut().enumerate() {
                            side.push_back(wave.sides[if wave.one { 0 } else { k }][i]);
                        }
                    }
                    let extra = tap.high.len().saturating_sub(LONGEST);
                    tap.high.drain(..extra);
                    tap.power.drain(..extra);
                    tap.sides.iter_mut().for_each(|s| {
                        s.drain(..extra);
                    });
                }
                other => return Err(Error::runtime(format!("No sound node is a {other}"))),
            }
            waves.push(wave);
        }
        self.kept.retain(|id, _| used.contains(id));
        self.taps.retain(|id, _| used.contains(id));
        if keep {
            let mut last = waves.pop().unwrap_or_else(|| Wave::silent(n));
            last.split();
            for (all, new) in self.sides.iter_mut().zip(last.sides) {
                all.extend(new);
            }
        }
        Ok(())
    }

    // The samples of a side between two times in seconds.
    fn part(&self, side: usize, from: Option<f64>, to: Option<f64>) -> &[f32] {
        let all = &self.sides[side];
        let index = |t: f64| ((t.max(0.0) * RATE).round() as usize).min(all.len());
        let (a, b) = (index(from.unwrap_or(0.0)), to.map_or(all.len(), index));
        &all[a.min(b)..b]
    }
}

// Loudness of each side, reached over the block. Heard from a place, all is one channel
// first.
fn gain(node: &Table, kept: &mut Kept, wave: &mut Wave) -> Result<()> {
    let to = [number(node, "left")? as f32, number(node, "right")? as f32];
    let was = kept.gain.replace(to).unwrap_or(to);
    if node.get::<Option<bool>>("place")?.unwrap_or(false) {
        wave.join();
        wave.split();
    }
    let n = wave.sides[0].len() as f32;
    for (k, side) in wave.channels().iter_mut().enumerate() {
        for (i, v) in side.iter_mut().enumerate() {
            *v *= was[k] + (to[k] - was[k]) * (i + 1) as f32 / n;
        }
    }
    Ok(())
}

fn biquads(list: &[[f64; 5]], kept: &mut Vec<[[f64; 2]; 2]>, wave: &mut Wave) {
    kept.resize(list.len(), Default::default());
    for (c, past) in list.iter().zip(kept) {
        for (side, z) in wave.channels().iter_mut().zip(past.iter_mut()) {
            for v in side.iter_mut() {
                let x = f64::from(*v);
                let y = c[0] * x + z[0];
                z[0] = c[1] * x - c[3] * y + z[1];
                z[1] = c[2] * x - c[4] * y;
                *v = y as f32;
            }
        }
    }
}

// A Butterworth filter of 12 dB an octave.
fn half(low: bool, hertz: f64) -> [f64; 5] {
    let w = hertz / RATE * std::f64::consts::TAU;
    let (s, c) = w.sin_cos();
    let alpha = s * std::f64::consts::FRAC_1_SQRT_2;
    let a = 1.0 + alpha;
    let (b0, b1) = if low {
        ((1.0 - c) / 2.0, 1.0 - c)
    } else {
        ((1.0 + c) / 2.0, -1.0 - c)
    };
    [b0 / a, b1 / a, b0 / a, -2.0 * c / a, (1.0 - alpha) / a]
}

// Three bands of an equalizer, each two such filters steep at both its ends.
fn bands(node: &Table, kept: &mut Kept, wave: &mut Wave) -> Result<()> {
    let (from, to) = (number(node, "above")?, number(node, "below")?);
    let gains = [
        decibels(node, "low")?,
        decibels(node, "mid")?,
        decibels(node, "high")?,
    ];
    let (low, high) = (|f| half(true, f), |f| half(false, f));
    let lists = [
        vec![low(from); 2],
        vec![high(from), high(from), low(to), low(to)],
        vec![high(to); 2],
    ];
    kept.past.resize(8, Default::default());
    let mut out = wave.clone();
    out.channels().iter_mut().flatten().for_each(|v| *v = 0.0);
    let mut at = 0;
    for (list, much) in lists.iter().zip(gains) {
        let mut own = wave.clone();
        let mut past = kept.past[at..at + list.len()].to_vec();
        biquads(list, &mut past, &mut own);
        kept.past[at..at + list.len()].copy_from_slice(&past);
        at += list.len();
        for (o, v) in out
            .channels()
            .iter_mut()
            .flatten()
            .zip(own.channels().iter().flatten())
        {
            *o += v * much as f32;
        }
    }
    *wave = out;
    Ok(())
}

// Volume that goes up and down, from 0 at first.
fn tremolo(node: &Table, kept: &mut Kept, wave: &mut Wave) -> Result<()> {
    let get = |key| number(node, key);
    let (rate, depth, duty) = (get("rate")?, get("depth")?, get("duty")?);
    let (shape, skew, square) = (get("shape")?, get("skew")?, get("square")?);
    let rise = (1.0 + skew) / 2.0;
    let n = wave.sides[0].len();
    let mut much = Vec::with_capacity(n);
    for _ in 0..n {
        let at = kept.turn;
        kept.turn = (at + rate / RATE).fract();
        let mut u = if at < rise {
            at / rise
        } else {
            (1.0 - at) / (1.0 - rise)
        };
        u += shape * ((1.0 - (u * std::f64::consts::PI).cos()) / 2.0 - u);
        u = if duty < 0.5 {
            ((u - 1.0 + 2.0 * duty) / (2.0 * duty).max(1e-9)).max(0.0)
        } else {
            (u / (2.0 - 2.0 * duty).max(1e-9)).min(1.0)
        };
        u = ((u - 0.5) / (1.0 - square).max(1e-9) + 0.5).clamp(0.0, 1.0);
        much.push((1.0 - depth * (1.0 - u)) as f32);
    }
    for side in wave.channels() {
        side.iter_mut().zip(&much).for_each(|(v, m)| *v *= m);
    }
    Ok(())
}

// Remembers a sample, and gives one from so many before it.
fn remember(line: &mut Vec<f32>, head: usize, size: usize, v: f32) {
    if line.len() != size {
        line.resize(size, 0.0);
    }
    line[head % size] = v;
}

fn recall(line: &[f32], head: usize, before: f64) -> f32 {
    let size = line.len();
    let low = before.floor();
    let get = |k: usize| line[(head + size - k.min(size - 1)) % size];
    let (a, b) = (get(low as usize), get(low as usize + 1));
    a + (b - a) * (before - low) as f32
}

// A chorus or flanger: the sound with one that comes later, by more and less.
fn sweep(node: &Table, kept: &mut Kept, wave: &mut Wave) -> Result<()> {
    let (mix, rate) = (number(node, "mix")?, number(node, "rate")?);
    let longest = number(node, "longest")? * RATE;
    let chorus: bool = node.get("chorus")?;
    let size = (RATE / 10.0) as usize + 2;
    // How much of the sound and of the later one, for each side.
    let much = if chorus {
        // The right side's comes in once the left side's is in full.
        let all = 1.0 + mix / 2.0;
        [(2.0 * mix).min(1.0), (2.0 * mix - 1.0).max(0.0)].map(|wet| [1.0 / all, wet / all])
    } else {
        [[1.0 - mix, mix]; 2]
    };
    // One channel is as the left side.
    let n = wave.sides[0].len();
    for i in 0..n {
        let turn = kept.turn * std::f64::consts::TAU;
        kept.turn = (kept.turn + rate / RATE).fract();
        let delays = [turn.cos(), if chorus { -turn.sin() } else { turn.cos() }]
            .map(|v| longest / 2.0 * (1.0 - v));
        for (k, side) in wave.channels().iter_mut().enumerate() {
            let own = side[i];
            remember(&mut kept.line[k], kept.head, size, own);
            let later = recall(&kept.line[k], kept.head, delays[k]);
            side[i] = own * much[k][0] as f32 + later * much[k][1] as f32;
        }
        kept.head = (kept.head + 1) % size;
    }
    Ok(())
}

fn echo(node: &Table, kept: &mut Kept, wave: &mut Wave) -> Result<()> {
    let (dry, wet) = (decibels(node, "dry")?, decibels(node, "wet")?);
    let back = number(node, "feedback")? as f32;
    let to = number(node, "delay")? * RATE;
    let ramp = number(node, "ramp")? * RATE;
    let size = (5.0 * RATE) as usize + 2;
    wave.split();
    if !kept.begun {
        kept.begun = true;
        kept.delay = [to, to, 0.0];
    }
    if kept.delay[1] != to {
        let each = (to - kept.delay[0]) / ramp.max(1.0);
        kept.delay = [kept.delay[0], to, each];
    }
    for i in 0..wave.sides[0].len() {
        let [now, to, each] = kept.delay;
        if now != to {
            let next = now + each;
            let past = (next - to) * each >= 0.0;
            kept.delay[0] = if past { to } else { next };
        }
        for (k, side) in wave.channels().iter_mut().enumerate() {
            let own = side[i];
            remember(&mut kept.line[k], kept.head, size, 0.0);
            let later = recall(&kept.line[k], kept.head, kept.delay[0]);
            kept.line[k][kept.head] = own + later * back;
            side[i] = own * dry as f32 + later * wet as f32;
        }
        kept.head = (kept.head + 1) % size;
    }
    Ok(())
}

// How much of the way to where it goes a thing makes in one sample.
fn step(seconds: f64) -> f64 {
    1.0 - (-1.0 / (seconds * RATE).max(1e-9)).exp()
}

fn compress(node: &Table, kept: &mut Kept, wave: &mut Wave, side: Option<&Wave>) -> Result<()> {
    let (limit, ratio) = (number(node, "threshold")?, number(node, "ratio")?);
    // Its times come out shorter than they say, both by as much.
    let times = |key| number(node, key).map(|v| step(0.6 * v));
    let (up, down) = (times("attack")?, times("release")?);
    let more = number(node, "makeup")?;
    wave.split();
    for i in 0..wave.sides[0].len() {
        let power = match side {
            Some(side) => f64::from(side.power(i)) * if side.one { 1.0 } else { 2.0 },
            None => f64::from(wave.power(i)) * 2.0,
        };
        let go = if power > kept.level { up } else { down };
        kept.level += (power - kept.level) * go;
        let over = 10.0 * kept.level.max(1e-12).log10() - limit;
        let much = more - over.max(0.0) * (1.0 - 1.0 / ratio);
        let much = 10f64.powf(much / 20.0) as f32;
        wave.sides.iter_mut().for_each(|s| s[i] *= much);
    }
    Ok(())
}

fn limit(node: &Table, kept: &mut Kept, wave: &mut Wave) -> Result<()> {
    let most = 10f64.powf(number(node, "most")? / 20.0);
    let back = step(number(node, "release")?);
    if !kept.begun {
        kept.begun = true;
        kept.much = 1.0;
    }
    for i in 0..wave.sides[0].len() {
        let high = wave.channels().iter().map(|s| s[i].abs());
        let high = f64::from(high.fold(0.0, f32::max));
        kept.much += (1.0 - kept.much) * back;
        if high * kept.much > most {
            kept.much = most / high;
        }
        let much = kept.much as f32;
        wave.channels().iter_mut().for_each(|s| s[i] *= much);
    }
    Ok(())
}

fn gate(node: &Table, kept: &mut Kept, wave: &mut Wave) -> Result<()> {
    let level = |key| number(node, key).map(|v| 10f64.powf(v / 20.0));
    let (low, high) = (level("low")?, level("high")?);
    let (up, down) = (
        step(number(node, "attack")?),
        step(number(node, "release")?),
    );
    wave.split();
    for i in 0..wave.sides[0].len() {
        let now = f64::from(wave.sides[0][i].abs().max(wave.sides[1][i].abs()));
        if now > high {
            kept.open = true;
        } else if now < low {
            kept.open = false;
        }
        kept.much += if kept.open {
            (1.0 - kept.much) * up
        } else {
            -kept.much * down
        };
        let much = kept.much as f32;
        wave.sides.iter_mut().for_each(|s| s[i] *= much);
    }
    Ok(())
}

// Plays on from where a clip was, unless its script moved it.
fn play(node: &Table, kept: &mut Kept, wave: &mut Wave) -> Result<()> {
    let clip: UserDataRef<Clip> = node.get("clip")?;
    let (at, speed) = (number(node, "at")?, number(node, "speed")?);
    let (stop, from, to) = (
        number(node, "stop")?,
        number(node, "loopFrom")?,
        number(node, "loopTo")?,
    );
    let loops: bool = node.get("loops")?;
    let take: i64 = node.get("take")?;
    let mut now = at;
    if let Some((was, last)) = kept.at
        && last == take
    {
        // A script reads the position as of the last frame, up to one before this.
        let slack = (speed.abs() / 30.0).max(0.001) + 0.005;
        let mut off = (was - at).abs();
        if loops {
            off = off.min((off - (to - from)).abs());
        }
        if off <= slack {
            now = was;
        }
    }
    let n = wave.sides[0].len();
    if !clip.one {
        wave.split();
    }
    for i in 0..n {
        if loops && to > from && now >= to {
            now = from + (now - to) % (to - from);
        }
        if now >= stop || now < 0.0 {
            break;
        }
        for (k, side) in wave.channels().iter_mut().enumerate() {
            side[i] = clip.at(k, now);
        }
        now += speed / RATE;
    }
    kept.at = Some((now, take));
    Ok(())
}

impl UserData for Mixer {
    fn add_methods<M: UserDataMethods<Self>>(methods: &mut M) {
        methods.add_method_mut("run", |_, m, (n, nodes, keep): (usize, Table, bool)| {
            m.run(n, nodes, keep)
        });
        // What an analyzer reads from its last samples.
        methods.add_method("heard", |_, m, (id, n): (i64, usize)| {
            let Some(tap) = m.taps.get(&id) else {
                return Ok((0.0, 0.0));
            };
            let skip = tap.high.len().saturating_sub(n);
            let high = tap.high.iter().skip(skip).fold(0f32, |a, b| a.max(*b));
            let power: f64 = tap.power.iter().skip(skip).map(|v| f64::from(*v)).sum();
            Ok((f64::from(high), (power / n as f64).sqrt()))
        });
        methods.add_method("spectrum", |_, m, (id, n): (i64, usize)| {
            Ok(m.taps.get(&id).map(|tap| spectrum(tap, n)))
        });
        methods.add_method("length", |_, m, ()| Ok(m.sides[0].len() as f64 / RATE));
        // How many samples it has kept, those from one on by themselves, and none.
        methods.add_method("count", |_, m, ()| Ok(m.sides[0].len()));
        methods.add_method("cut", |_, m, from: usize| {
            Ok(Mixer {
                sides: [0, 1].map(|k| m.sides[k][from.min(m.sides[k].len())..].to_vec()),
                ..Mixer::default()
            })
        });
        methods.add_method_mut("clear", |_, m, ()| {
            m.sides = Default::default();
            Ok(())
        });
        methods.add_method("samples", |lua, m, ()| {
            let mut out = Vec::with_capacity(m.sides[0].len() * 8);
            for (l, r) in m.sides[0].iter().zip(&m.sides[1]) {
                out.extend(l.to_le_bytes());
                out.extend(r.to_le_bytes());
            }
            lua.create_buffer(out)
        });
        methods.add_method("level", |_, m, (from, to): (Option<f64>, Option<f64>)| {
            let root = |side| {
                let part = m.part(side, from, to);
                let sum: f64 = part.iter().map(|v| f64::from(*v).powi(2)).sum();
                (sum / part.len().max(1) as f64).sqrt()
            };
            Ok((root(0), root(1)))
        });
        // How strong one frequency is, as the height of a sine.
        methods.add_method(
            "tone",
            |_, m, (hertz, from, to): (f64, Option<f64>, Option<f64>)| {
                let height = |side| {
                    let part = m.part(side, from, to);
                    let turn = hertz / RATE * std::f64::consts::TAU;
                    let (mut x, mut y) = (0.0, 0.0);
                    for (i, v) in part.iter().enumerate() {
                        let (s, c) = (turn * i as f64).sin_cos();
                        x += f64::from(*v) * c;
                        y += f64::from(*v) * s;
                    }
                    2.0 * f64::hypot(x, y) / part.len().max(1) as f64
                };
                Ok((height(0), height(1)))
            },
        );
        methods.add_method("save", |_, m, path: String| {
            std::fs::write(path, m.wav()).map_err(Error::external)
        });
    }
}

impl Mixer {
    // A WAV file of 16 bits a sample.
    fn wav(&self) -> Vec<u8> {
        let size = self.sides[0].len() as u32 * 4;
        let mut out = Vec::with_capacity(size as usize + 44);
        out.extend(b"RIFF");
        out.extend((size + 36).to_le_bytes());
        out.extend(b"WAVEfmt ");
        out.extend(16u32.to_le_bytes());
        for v in [1u16, 2] {
            out.extend(v.to_le_bytes());
        }
        for v in [RATE as u32, RATE as u32 * 4] {
            out.extend(v.to_le_bytes());
        }
        for v in [4u16, 16] {
            out.extend(v.to_le_bytes());
        }
        out.extend(b"data");
        out.extend(size.to_le_bytes());
        for (l, r) in self.sides[0].iter().zip(&self.sides[1]) {
            for v in [l, r] {
                let v = (v * 32768.0).round().clamp(-32768.0, 32767.0) as i16;
                out.extend(v.to_le_bytes());
            }
        }
        out
    }
}

pub const KINDS: [&str; 4] = ["mp3", "ogg", "wav", "flac"];

/// Adds what src/hearing.luau needs.
pub fn install(
    lua: &Lua,
    host: &Table,
    files: std::collections::BTreeMap<u64, std::path::PathBuf>,
) -> Result<()> {
    host.set("mixer", lua.create_function(|_, ()| Ok(Mixer::default()))?)?;
    // Each file is decoded once.
    let known: Rc<std::cell::RefCell<HashMap<std::path::PathBuf, Value>>> = Rc::default();
    let open = move |lua: &Lua, path: &std::path::Path| -> Result<Value> {
        if let Some(clip) = known.borrow().get(path) {
            return Ok(clip.clone());
        }
        let clip = lua.create_userdata(Clip::open(path).map_err(Error::external)?)?;
        let clip = Value::UserData(clip);
        known.borrow_mut().insert(path.into(), clip.clone());
        Ok(clip)
    };
    let own = open.clone();
    host.set(
        "localSound",
        lua.create_function(move |lua, id: u64| match files.get(&id) {
            Some(path) => own(lua, path),
            None => Ok(Value::Nil),
        })?,
    )?;
    // One that Studio brings, by its path under rbxasset://.
    host.set(
        "studioSound",
        lua.create_function(move |lua, name: String| {
            let plain = std::path::Path::new(&name)
                .components()
                .all(|c| matches!(c, std::path::Component::Normal(_)));
            let path = crate::native::content().map(|root| root.join(&name));
            match path {
                Some(path) if plain && path.is_file() => open(lua, &path),
                _ => Ok(Value::Nil),
            }
        })?,
    )?;
    // Samples a test gives, from -1 to 1, one channel after the other for two.
    host.set(
        "ownSound",
        lua.create_function(|_, (list, rate, two): (Vec<f32>, f64, bool)| {
            if !(1.0..=1e6).contains(&rate) || list.is_empty() {
                return Err(Error::runtime("A sound needs Samples and a Rate"));
            }
            let sides = if two {
                [0, 1].map(|k| {
                    list.iter()
                        .skip(k)
                        .step_by(2)
                        .copied()
                        .collect::<Arc<[f32]>>()
                })
            } else {
                let all: Arc<[f32]> = list.into();
                [all.clone(), all]
            };
            Ok(Clip {
                rate,
                sides,
                one: !two,
            })
        })?,
    )?;
    Ok(())
}
