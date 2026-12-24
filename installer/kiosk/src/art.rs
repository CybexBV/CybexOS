//! The pictures behind the screens: Astra's X and the two base systems' logos.
//!
//! The installer draws without a GPU, so everything is a ready-made picture
//! (assets/art). One thread unpacks, scales and blends them and hands finished
//! frames to the screen, so typing never waits for a picture. A camera move
//! follows the clock: a slow computer shows fewer of its pictures, never a
//! longer move, and one that can't keep up changes pictures without moving.
//!
//! The installation's fifty rows of light come from two pictures, all rows off
//! and all rows on, and a map that names the rows between which each pixel
//! turns.

use std::collections::VecDeque;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use slint::{Rgb8Pixel, SharedPixelBuffer};

pub const ENV: &str = "CYBEXOS_INSTALLER_ART";
/// Rows of light in the X; each is two percent of an installation.
pub const ROWS: u8 = 50;
const MOVE_FRAMES: usize = 16;
const MOVE: Duration = Duration::from_millis(720);
const FADE: Duration = Duration::from_millis(320);
/// Scaled stills kept in memory.
const KEPT: usize = 5;

pub type Frame = SharedPixelBuffer<Rgb8Pixel>;

/// What the background should show next. A newer cue replaces a running one.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Cue {
    /// A still, at once.
    Cut(&'static str),
    /// A short blend from whatever is shown.
    Fade(&'static str),
    /// The camera move `name`, then a still. Backwards when `reverse`.
    Fly { name: &'static str, reverse: bool, then: &'static str },
    /// The red arm comes on like a tube light: `off`, a flicker, `on`.
    Strike { off: &'static str, on: &'static str },
    /// The X with this many of its rows lit.
    Rows(u8),
}

impl Cue {
    /// The same end without anything moving (Reduce motion, or a slow display).
    pub fn still(&self) -> Cue {
        match self {
            Cue::Cut(name) | Cue::Fade(name) | Cue::Fly { then: name, .. } | Cue::Strike { on: name, .. } => Cue::Cut(name),
            Cue::Rows(n) => Cue::Rows(*n),
        }
    }
}

/// The still a screen rests on. Apps has none: its beams are the picture.
pub fn still(screen: &str, arch: bool, online: bool) -> &'static str {
    match screen {
        "welcome" if online => "start",
        "welcome" => "offline",
        "system" if arch => "base-arch",
        "system" => "base-nixos",
        "disk" => "disk",
        "account" => "you",
        "review" => "review",
        "done" => "done",
        "stopped" => "offline",
        _ => "",
    }
}

/// How the background gets from one screen to the next.
pub fn cue(from: &str, to: &str, arch: bool, online: bool) -> Cue {
    let then = still(to, arch, online);
    let fly = |name, reverse| Cue::Fly { name, reverse, then };
    match (from, to) {
        ("", "welcome") if online => Cue::Strike { off: "offline", on: "start" },
        ("review" | "software", "done") | ("installing", "done") => Cue::Strike { off: "done-dim", on: "done" },
        ("welcome", "system") if online => fly("start-out", false),
        ("system", "welcome") if online => fly("start-out", true),
        ("system", "disk") => fly("in-disk", false),
        ("disk", "system") => fly("in-disk", true),
        ("disk", "account") => fly("disk-you", false),
        ("account", "disk") => fly("disk-you", true),
        ("account", "software") => fly("you-out", false),
        ("software", "account") => fly("you-out", true),
        ("software", "review") => fly("in-review", false),
        ("review", "software") => fly("in-review", true),
        _ => Cue::Fade(then),
    }
}

/// Darkness under the text, as (place, opacity) from the bottom up and from
/// the left: the step line and status bar everywhere, the words on Base and
/// Review, and the end of the floor the X stands on. It is part of the picture: the renderer's own gradients leave a
/// bright line at every stop.
type Stops = &'static [(f32, f32)];
const BARS: Stops = &[(0.0, 0.87), (0.095, 0.67), (0.11, 0.2), (0.17, 0.0), (0.83, 0.0), (1.0, 0.6)];

fn shade(still: &str) -> (Stops, Stops) {
    match still {
        "base-nixos" | "base-arch" => (&[(0.0, 1.0), (0.11, 1.0), (0.26, 0.67), (0.44, 0.33), (0.5, 0.0)], &[(0.0, 0.0)]),
        "review" => (&[(0.0, 0.92), (0.38, 0.78), (0.5, 0.0), (0.83, 0.0), (1.0, 0.78)],
                     &[(0.0, 0.95), (0.45, 0.9), (0.64, 0.66), (0.8, 0.0)]),
        "" => (BARS, &[(0.0, 0.0)]),
        _ => (BARS, &[(0.0, 1.0), (0.1, 1.0), (0.3, 0.0)]),
    }
}

/// The stills a move leaves and reaches.
fn ends(name: &str) -> (&'static str, &'static str) {
    match name {
        "start-out" => ("start", "base-nixos"),
        "in-disk" => ("base-nixos", "disk"),
        "in-review" => ("", "review"),
        "review-install" => ("review", "offline"),
        _ => ("", ""),
    }
}

fn opacity(stops: Stops, at: f32) -> f32 {
    let next = stops.iter().position(|stop| stop.0 >= at).unwrap_or(stops.len() - 1).max(1).min(stops.len() - 1);
    let (from, to) = (stops[next.saturating_sub(1)], stops[next]);
    if to.0 <= from.0 { return to.1 }
    from.1 + (to.1 - from.1) * ((at - from.0) / (to.0 - from.0)).clamp(0.0, 1.0)
}

/// Rows lit for a share of the installation: all fifty only when it is done.
pub fn rows(share: f32) -> u8 {
    ((share.clamp(0.0, 1.0) * ROWS as f32) as u8).min(ROWS - 1)
}

#[derive(Clone)]
struct Picture {
    width: usize,
    height: usize,
    data: Arc<Vec<u8>>,
}

fn load(path: &Path, map: bool) -> Option<Picture> {
    let image = image::ImageReader::open(path).ok()?.with_guessed_format().ok()?.decode().ok()?;
    let (width, height) = (image.width() as usize, image.height() as usize);
    let data = if map { image.into_luma_alpha8().into_raw() } else { image.into_rgb8().into_raw() };
    Some(Picture { width, height, data: Arc::new(data) })
}

fn threads() -> usize {
    std::thread::available_parallelism().map_or(1, |n| n.get()).clamp(1, 4)
}

/// Split `out` into bands of whole rows and fill them side by side.
fn banded(out: &mut [u8], stride: usize, fill: impl Fn(usize, &mut [u8]) + Sync) {
    let rows = (out.len() / stride).div_ceil(threads()).max(1);
    std::thread::scope(|scope| {
        for (band, part) in out.chunks_mut(rows * stride).enumerate() {
            let fill = &fill;
            scope.spawn(move || {
                for (row, line) in part.chunks_mut(stride).enumerate() {
                    fill(band * rows + row, line);
                }
            });
        }
    });
}

/// Bilinear in fixed point: the art is blurred or already near the panel's size.
fn scale(picture: &Picture, width: usize, height: usize) -> Picture {
    if (picture.width, picture.height) == (width, height) || picture.width < 2 || picture.height < 2 {
        return picture.clone();
    }
    let at = |i: usize, from: usize, to: usize| {
        let f = ((i as f32 + 0.5) * from as f32 / to as f32 - 0.5).clamp(0.0, from as f32 - 1.001);
        (f as usize, (f.fract() * 256.0) as u32)
    };
    let columns: Vec<(usize, u32)> = (0..width).map(|x| at(x, picture.width, width)).map(|(x, f)| (x * 3, f)).collect();
    let (stride, source) = (picture.width * 3, &picture.data);
    let mut out = vec![0; width * height * 3];
    banded(&mut out, width * 3, |y, line| {
        let (row, fy) = at(y, picture.height, height);
        let (upper, lower) = (&source[row * stride..(row + 1) * stride], &source[(row + 1) * stride..(row + 2) * stride]);
        for (pixel, &(x, fx)) in line.chunks_exact_mut(3).zip(&columns) {
            for (channel, value) in pixel.iter_mut().enumerate() {
                let i = x + channel;
                let top = u32::from(upper[i]) * (256 - fx) + u32::from(upper[i + 3]) * fx;
                let bottom = u32::from(lower[i]) * (256 - fx) + u32::from(lower[i + 3]) * fx;
                *value = ((top * (256 - fy) + bottom * fy + 32768) >> 16) as u8;
            }
        }
    });
    Picture { width, height, data: Arc::new(out) }
}

/// Lay `share` of the way from one still's shade to another's over a picture.
fn darken(picture: &mut Picture, from: &str, to: &str, share: f32) {
    let (a, b) = (shade(from), shade(to));
    let keep = |a: Stops, b: Stops, at: f32| (256.0 * (1.0 - opacity(a, at) * (1.0 - share) - opacity(b, at) * share)) as u32;
    let (width, height) = (picture.width, picture.height);
    let columns: Vec<u32> = (0..width).map(|x| keep(a.1, b.1, x as f32 / width as f32)).collect();
    let clear = columns.iter().all(|c| *c == 256);
    let data = Arc::make_mut(&mut picture.data);
    banded(data, width * 3, |y, line| {
        let row = keep(a.0, b.0, 1.0 - y as f32 / height as f32);
        if clear && row == 256 {
            return;
        }
        for (pixel, column) in line.chunks_exact_mut(3).zip(&columns) {
            for value in pixel {
                *value = ((u32::from(*value) * row * column + 32768) >> 16) as u8;
            }
        }
    });
}

fn blend(from: &Picture, to: &Picture, share: f32) -> Picture {
    let share = (share.clamp(0.0, 1.0) * 256.0) as u32;
    let mut out = vec![0; to.data.len()];
    banded(&mut out, to.width * 3, |y, line| {
        let row = y * to.width * 3;
        for ((value, a), b) in line.iter_mut().zip(&from.data[row..]).zip(&to.data[row..]) {
            *value = ((u32::from(*a) * (256 - share) + u32::from(*b) * share) >> 8) as u8;
        }
    });
    Picture { data: Arc::new(out), ..*to }
}

/// The pictures on disk, and the stills already scaled to the panel.
struct Library {
    dir: PathBuf,
    size: (usize, usize),
    stills: VecDeque<(&'static str, Picture)>,
    rows: Option<Vec<[u8; 2]>>,
}

impl Library {
    fn resize(&mut self, size: (usize, usize)) {
        if self.size != size {
            self.size = size;
            self.stills.clear();
            self.rows = None;
        }
    }

    fn black(&self) -> Picture {
        let (width, height) = self.size;
        Picture { width, height, data: Arc::new(vec![0; width * height * 3]) }
    }

    /// A missing picture is black: the screens read without any art.
    fn still(&mut self, name: &'static str) -> Picture {
        if let Some(position) = self.stills.iter().position(|(kept, _)| *kept == name) {
            let entry = self.stills.remove(position).expect("kept still");
            self.stills.push_front(entry);
            return self.stills[0].1.clone();
        }
        let loaded = if name.is_empty() { None } else { load(&self.dir.join(format!("{name}.webp")), false) };
        let picture = loaded.map_or_else(|| self.black(), |p| {
            let mut picture = scale(&p, self.size.0, self.size.1);
            darken(&mut picture, name, name, 1.0);
            picture
        });
        self.stills.push_front((name, picture.clone()));
        self.stills.truncate(KEPT);
        picture
    }

    fn frame(&self, name: &str, index: usize) -> Option<Picture> {
        let mut picture = load(&self.dir.join(format!("{name}/{:02}.webp", index + 1)), false).map(|p| scale(&p, self.size.0, self.size.1))?;
        let (from, to) = ends(name);
        darken(&mut picture, from, to, (index + 1) as f32 / MOVE_FRAMES as f32);
        Some(picture)
    }

    fn lit(&mut self, rows: u8) -> Picture {
        let (off, on) = (self.still("offline"), self.still("done-dim"));
        let (width, height) = self.size;
        if self.rows.is_none() {
            // Nearest sample: rows have hard edges.
            self.rows = load(&self.dir.join("rows.png"), true).map(|map| {
                (0..height).flat_map(|y| {
                    let line = &map.data[(y * map.height / height) * map.width * 2..];
                    (0..width).map(move |x| x * map.width / width * 2).map(|i| [line[i], line[i + 1]])
                }).collect()
            });
        }
        let Some(map) = &self.rows else { return if rows == 0 { off } else { on } };
        let mut out = vec![0; width * height * 3];
        banded(&mut out, width * 3, |y, line| {
            let (map, row) = (&map[y * width..], y * width * 3);
            for (x, pixel) in line.chunks_exact_mut(3).enumerate() {
                let (at, share) = (row + x * 3, lit(rows, map[x]));
                for (channel, value) in pixel.iter_mut().enumerate() {
                    let (dark, bright) = (u32::from(off.data[at + channel]), u32::from(on.data[at + channel]));
                    *value = ((dark * (256 - share) + bright * share) >> 8) as u8;
                }
            }
        });
        Picture { width, height, data: Arc::new(out) }
    }
}

/// How far a pixel is lit, of 256, that turns between two rows: at once on the
/// X itself, row by row in the glow beside it.
fn lit(rows: u8, [first, last]: [u8; 2]) -> u32 {
    if rows < first {
        return 0;
    }
    (u32::from(rows - first) + 1).min(u32::from(last - first.min(last)) + 1) * 256 / (u32::from(last - first.min(last)) + 1)
}

fn library(dir: PathBuf, size: (usize, usize)) -> Library {
    Library { dir, size, stills: VecDeque::new(), rows: None }
}

fn to_frame(picture: &Picture) -> Frame {
    SharedPixelBuffer::clone_from_slice(&picture.data, picture.width as u32, picture.height as u32)
}

pub fn directory() -> PathBuf {
    std::env::var_os(ENV).map_or_else(|| PathBuf::from("assets/art"), PathBuf::from)
}

/// The end of a cue as one picture, for previews and tests.
pub fn finished(cue: &Cue, width: usize, height: usize) -> Frame {
    let mut library = library(directory(), (width, height));
    to_frame(&match cue.still() {
        Cue::Rows(rows) => library.lit(rows),
        Cue::Cut(name) => library.still(name),
        _ => library.black(),
    })
}

/// Plays cues on its own thread. `show` gets each finished frame there.
pub struct Director {
    sender: Sender<(u64, Cue)>,
    latest: Arc<AtomicU64>,
    size: Arc<Mutex<(usize, usize)>>,
    /// The screen took the last frame: the next one may be made.
    taken: Arc<AtomicBool>,
    /// Pictures a second the last camera move reached, for the log and tests.
    pub speed: Arc<AtomicU32>,
}

impl Director {
    pub fn start(dir: PathBuf, size: (usize, usize), show: impl Fn(Frame, Arc<AtomicBool>) + Send + 'static) -> Director {
        let (sender, receiver) = channel();
        let director = Director {
            sender, latest: Arc::default(), size: Arc::new(Mutex::new(size)), taken: Arc::new(AtomicBool::new(true)), speed: Arc::default(),
        };
        let player = Player {
            library: library(dir, size), shown: None, slow: false, show: Box::new(show),
            latest: director.latest.clone(), size: director.size.clone(), taken: director.taken.clone(), speed: director.speed.clone(),
        };
        std::thread::Builder::new().name("art".into()).spawn(move || player.run(receiver)).expect("art thread");
        director
    }

    pub fn play(&self, cue: Cue) {
        let number = self.latest.fetch_add(1, Ordering::SeqCst) + 1;
        let _ = self.sender.send((number, cue));
    }

    pub fn resize(&self, size: (usize, usize)) {
        *self.size.lock().expect("art size") = size;
    }
}

type Show = Box<dyn Fn(Frame, Arc<AtomicBool>) + Send>;

struct Player {
    library: Library,
    shown: Option<Picture>,
    slow: bool,
    show: Show,
    latest: Arc<AtomicU64>,
    size: Arc<Mutex<(usize, usize)>>,
    taken: Arc<AtomicBool>,
    speed: Arc<AtomicU32>,
}

impl Player {
    fn run(mut self, receiver: Receiver<(u64, Cue)>) {
        while let Ok(mut next) = receiver.recv() {
            // Only the newest cue counts.
            while let Ok(newer) = receiver.try_recv() {
                next = newer;
            }
            let size = *self.size.lock().expect("art size");
            if self.library.size != size {
                self.library.resize(size);
                self.shown = None;
            }
            let (number, cue) = next;
            self.play(number, if self.slow { cue.still() } else { cue });
        }
    }

    fn stale(&self, number: u64) -> bool {
        self.latest.load(Ordering::SeqCst) != number
    }

    /// Hand a picture over and wait until the screen has taken it, so frames
    /// never queue up behind a slow display.
    fn put(&mut self, number: u64, picture: Picture) -> bool {
        while !self.taken.load(Ordering::SeqCst) {
            if self.stale(number) {
                return false;
            }
            std::thread::sleep(Duration::from_millis(1));
        }
        if self.stale(number) {
            return false;
        }
        self.taken.store(false, Ordering::SeqCst);
        (self.show)(to_frame(&picture), self.taken.clone());
        self.shown = Some(picture);
        true
    }

    fn play(&mut self, number: u64, cue: Cue) {
        match cue {
            Cue::Cut(name) => {
                let picture = self.library.still(name);
                self.put(number, picture);
            }
            Cue::Rows(rows) => {
                let picture = self.library.lit(rows);
                self.put(number, picture);
            }
            Cue::Fade(name) => {
                let to = self.library.still(name);
                self.fade(number, to, FADE);
            }
            Cue::Strike { off, on } => {
                let (off, on) = (self.library.still(off), self.library.still(on));
                for (share, hold) in [(0.0, 420), (0.75, 50), (0.1, 70), (0.9, 40), (0.25, 120), (1.0, 0)] {
                    if !self.put(number, blend(&off, &on, share)) {
                        return;
                    }
                    std::thread::sleep(Duration::from_millis(hold));
                }
            }
            Cue::Fly { name, reverse, then } => self.fly(number, name, reverse, then),
        }
    }

    fn fade(&mut self, number: u64, to: Picture, length: Duration) {
        let Some(from) = self.shown.clone().filter(|p| p.data.len() == to.data.len()) else {
            self.put(number, to);
            return;
        };
        let start = Instant::now();
        loop {
            let share = start.elapsed().as_secs_f32() / length.as_secs_f32();
            if share >= 1.0 {
                self.put(number, to);
                return;
            }
            if !self.put(number, blend(&from, &to, share)) {
                return;
            }
        }
    }

    fn fly(&mut self, number: u64, name: &'static str, reverse: bool, then: &'static str) {
        let last = self.library.still(then);
        let order = |i: usize| if reverse { MOVE_FRAMES - 1 - i } else { i };
        // One picture ahead before the clock starts.
        let Some(mut ready) = self.library.frame(name, order(0)) else {
            self.fade(number, last, FADE);
            return;
        };
        let (start, mut index, mut shown) = (Instant::now(), 0, 0u32);
        loop {
            if !self.put(number, ready) {
                return;
            }
            shown += 1;
            // The picture due when this one has been drawn: skip the late ones.
            let due = (start.elapsed().as_secs_f32() / MOVE.as_secs_f32() * MOVE_FRAMES as f32) as usize + 1;
            index = due.max(index + 1);
            if index >= MOVE_FRAMES {
                break;
            }
            let Some(next) = self.library.frame(name, order(index)) else { break };
            ready = next;
            let at = MOVE.mul_f32(index as f32 / MOVE_FRAMES as f32);
            if let Some(early) = at.checked_sub(start.elapsed()) {
                std::thread::sleep(early);
            }
        }
        let speed = shown as f32 / start.elapsed().as_secs_f32().max(MOVE.as_secs_f32() / 2.0);
        self.speed.store(speed as u32, Ordering::SeqCst);
        // Under eight pictures a second a move is a stutter: change without one.
        if speed < 8.0 && !self.slow {
            eprintln!("cybexos-installer: {speed:.0} pictures a second; changing screens without the camera from here on");
            self.slow = true;
        }
        self.fade(number, last, FADE / 2);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn picture(width: usize, height: usize, value: u8) -> Picture {
        Picture { width, height, data: Arc::new(vec![value; width * height * 3]) }
    }

    #[test]
    fn every_step_and_its_way_back_share_one_move() {
        let steps = ["welcome", "system", "disk", "account", "software", "review"];
        for pair in steps.windows(2) {
            let (there, back) = (cue(pair[0], pair[1], false, true), cue(pair[1], pair[0], false, true));
            let (Cue::Fly { name, reverse: false, then }, Cue::Fly { name: same, reverse: true, then: home }) = (there, back) else {
                panic!("{pair:?} has no move");
            };
            assert_eq!(name, same);
            assert_eq!(then, still(pair[1], false, true));
            assert_eq!(home, still(pair[0], false, true));
        }
        assert_eq!(cue("disk", "review", false, true), Cue::Fade("review"), "a jump has no move");
        assert_eq!(cue("", "welcome", false, false), Cue::Fade("offline"), "no light without a network");
        assert_eq!(cue("installing", "done", true, true), Cue::Strike { off: "done-dim", on: "done" });
        assert_eq!(still("system", true, true), "base-arch");
        assert_eq!(cue("system", "disk", true, true).still(), Cue::Cut("disk"));
    }

    #[test]
    fn the_x_is_full_only_when_the_installation_is_done() {
        assert_eq!(rows(0.0), 0);
        assert_eq!(rows(0.64), 32);
        assert_eq!(rows(0.999), 49);
        assert_eq!(rows(1.0), 49, "the last row belongs to Done");
        // A row lights at once, the glow beside it bit by bit.
        assert_eq!([31, 32, 33].map(|n| lit(n, [32, 32])), [0, 256, 256]);
        assert_eq!([9, 10, 11, 13, 40].map(|n| lit(n, [10, 13])), [0, 64, 128, 256, 256]);
    }

    #[test]
    fn scaling_and_blending_keep_flat_colours_and_sizes() {
        let scaled = scale(&picture(8, 5, 200), 13, 9);
        assert_eq!((scaled.width, scaled.height, scaled.data.len()), (13, 9, 13 * 9 * 3));
        assert!(scaled.data.iter().all(|v| *v == 200));
        assert!(blend(&picture(4, 4, 0), &picture(4, 4, 200), 0.5).data.iter().all(|v| *v == 100));
        assert!(blend(&picture(4, 4, 7), &picture(4, 4, 200), 1.0).data.iter().all(|v| *v == 200));
    }

    #[test]
    fn the_shade_is_dark_under_the_words_and_clear_elsewhere() {
        let mut shaded = picture(100, 100, 200);
        darken(&mut shaded, "review", "review", 1.0);
        let at = |p: &Picture, x: usize, y: usize| p.data[(y * 100 + x) * 3];
        assert!(at(&shaded, 5, 50) < 40 && at(&shaded, 34, 50) < 60, "under the sentence");
        assert_eq!(at(&shaded, 80, 50), 200);
        // No bright line where one part of the shade meets the next.
        for y in [20, 50, 95] {
            assert!((1..64).all(|x| at(&shaded, x, y) >= at(&shaded, x - 1, y)));
        }
        let mut bars = picture(100, 100, 200);
        darken(&mut bars, "start", "start", 1.0);
        assert!(at(&bars, 50, 97) < 60 && at(&bars, 50, 2) < 100);
        assert_eq!((at(&bars, 50, 50), at(&bars, 5, 50)), (200, 0));
    }

    #[test]
    fn a_newer_cue_wins_and_missing_art_is_black() {
        let (sender, receiver) = channel();
        let director = Director::start(PathBuf::from("/nonexistent"), (6, 4), move |frame, taken| {
            sender.send(frame).unwrap();
            taken.store(true, Ordering::SeqCst);
        });
        director.play(Cue::Strike { off: "a", on: "b" });
        director.play(Cue::Fly { name: "none", reverse: false, then: "c" });
        director.play(Cue::Cut("d"));
        let mut last = receiver.recv_timeout(Duration::from_secs(5)).unwrap();
        while let Ok(frame) = receiver.recv_timeout(Duration::from_millis(300)) {
            last = frame;
        }
        assert_eq!((last.width(), last.height()), (6, 4));
        assert!(last.as_slice().iter().all(|p| (p.r, p.g, p.b) == (0, 0, 0)));
    }
}
