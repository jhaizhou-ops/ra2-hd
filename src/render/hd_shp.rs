//! HD pictures of SHP files: a whole SHP drawn from one picture of all its
//! frames at several pixels a game pixel.
//!
//! VERA-only presentation extension, part of HD art (`render::hd_switch`,
//! docs/en/hd-art.md "SHP pictures"). While the camera zooms in with HD art
//! on, a frame of an SHP the pack has `shps/<hash>.png` for is drawn from
//! that picture's frame in place of its palette indices (`SpriteAtlas::get`):
//! buildings, their animations, bibs and build-ups, infantry, effects and
//! SHP projectiles. The picture's own alpha is the outline. Light, depth,
//! draw state and the frame chosen stay the SHP key's; only the source and
//! its rectangle on the canvas change. Nothing reaches `sim/`.
//!
//! The picture is the format of a declared picture
//! (docs/en/picture-model-art.md "Picture"): an APNG (or animated WebP) of
//! exactly the SHP's frames, shadow frames included, the SHP's canvas times a
//! whole scale, with an optional `<hash>.mask.png` whose red marks house
//! colour, taken by the keys whose palette takes it. The hash is FNV-1a 64 of
//! the SHP file's bytes, so a picture only replaces the file it was drawn for.
//! One reader thread opens the pictures and finds each frame's drawn
//! rectangle; the frames then stream onto HD pages of the sprite atlas as
//! declared pictures' do (`render::picture_stream`), in a pool of their own.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex, PoisonError};

use super::batch::{BatchRenderer, BatchTexture};
use super::picture_atlas::{
    GamePictureFrames, HdSource, PICTURE_HOUSE, PictureBytes, PictureFile, PictureFrameId,
};
use super::picture_stream::PictureStream;
use super::sprite_atlas::{ShpSpriteEntry, ShpSpriteKey};
use crate::assets::mix_archive::SharedBytes;
use crate::assets::picture_file::PictureHeader;
use crate::assets::shp_file::ShpFile;
use crate::rules::house_colors::HouseColorIndex;

/// An HD page's mip levels: the picture's level and the one at half of it.
/// The pictures draw only above zoom 1, as voxel pictures do
/// (`hd_voxel::PAGE_LEVELS`).
const PAGE_LEVELS: u32 = 2;

/// The HD pages' byte budget, as voxel pictures'; the least recently drawn
/// page is emptied past it. Half on a phone or tablet, whose memory the
/// whole app shares (`picture_stream::DEFAULT_BUDGET_MB`).
#[cfg(not(any(
    target_os = "android",
    target_os = "ios",
    target_os = "horizon",
    target_env = "ohos"
)))]
const PAGE_BUDGET: u64 = 512 << 20;
#[cfg(any(target_os = "android", target_os = "ios"))]
const PAGE_BUDGET: u64 = 256 << 20;
/// Three pages on HarmonyOS (`picture_stream::DEFAULT_BUDGET_MB`).
#[cfg(target_env = "ohos")]
const PAGE_BUDGET: u64 = 108 << 20;
#[cfg(target_os = "horizon")]
const PAGE_BUDGET: u64 = 192 << 20;

/// What the atlas knows of a key's 1x frame: the SHP file and frame its
/// indices decode from, the file's content digest, and the house colour its
/// palette row takes (None when the row keeps indices 16–31 as they are).
#[derive(Clone)]
pub(crate) struct ShpFrameSource {
    pub shp: SharedBytes,
    pub frame: usize,
    pub digest: [u8; 32],
    pub house: Option<HouseColorIndex>,
}

/// FNV-1a 64 of `bytes`: an SHP picture's name.
fn shp_hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |hash, &byte| {
        (hash ^ u64::from(byte)).wrapping_mul(0x0000_0100_0000_01b3)
    })
}

/// An SHP's picture as the reader found it: its file, and each frame's drawn
/// rectangle (origin, size) in game pixels on the SHP's canvas, None for an
/// empty one.
struct Found {
    source: HdSource,
    frames: Vec<Option<([u32; 2], [u32; 2])>>,
}

/// One finished look: the SHP's digest, its picture's name, and what was
/// found (None without a usable picture).
struct Looked {
    digest: [u8; 32],
    name: String,
    found: Option<Found>,
}

/// Look for the picture of SHP file `shp` in `dir`.
fn look(dir: &Path, digest: [u8; 32], shp: &[u8]) -> Looked {
    let name = format!("{:016x}", shp_hash(shp));
    let found = match read(dir, &name, shp) {
        Ok(found) => found,
        Err(problem) => {
            log::warn!("HD art: shps/{name}.png is not used: {problem}");
            None
        }
    };
    Looked {
        digest,
        name,
        found,
    }
}

/// Picture `name` in `dir` for SHP file `shp`; None when there is none.
fn read(dir: &Path, name: &str, shp: &[u8]) -> Result<Option<Found>, String> {
    let file = |stem: &str| -> Option<SharedBytes> {
        ["png", "webp"].iter().find_map(|extension| {
            let bytes = std::fs::read(dir.join(format!("{stem}.{extension}"))).ok()?;
            Some(Arc::<[u8]>::from(bytes).into())
        })
    };
    let Some(picture) = file(name) else {
        return Ok(None);
    };
    let canvas = ShpFile::canvas_size_from_bytes(shp)
        .map_err(|error| error.to_string())?
        .map(u32::from);
    let frame_count = ShpFile::frame_count_from_bytes(shp).map_err(|error| error.to_string())?;
    let header = PictureHeader::read(&picture).map_err(|error| error.to_string())?;
    let size = [header.width, header.height];
    let scale = size[0] / canvas[0].max(1);
    if header.frames != u32::from(frame_count)
        || scale < 2
        || size != canvas.map(|side| side * scale)
    {
        return Err(format!(
            "{}x{} with {} frames; the SHP's {} frames of {}x{} need that many, at a whole \
             scale of 2 or more",
            size[0], size[1], header.frames, frame_count, canvas[0], canvas[1]
        ));
    }
    let bytes = PictureBytes {
        picture,
        mask: file(&format!("{name}.mask")),
    };
    let frames = GamePictureFrames::stream(bytes, Some(canvas)).map_err(|e| e.to_string())?;
    let Some(source) = frames.hd_source() else {
        return Ok(None);
    };
    let frames = (0..usize::from(frame_count)).map(|frame| frames.drawn_rect(frame));
    Ok(Some(Found {
        source,
        frames: frames.collect(),
    }))
}

/// A thread that looks for pictures. Dropping it ends the thread once its
/// current picture is read.
struct Reader {
    jobs: Sender<([u8; 32], SharedBytes)>,
    finished: Receiver<Looked>,
}

impl Reader {
    /// None where no thread runs (a browser build, or a failed spawn).
    fn spawn(dir: &Path) -> Option<Self> {
        let (jobs, queue) = channel::<([u8; 32], SharedBytes)>();
        let (sender, finished) = channel();
        let dir = dir.to_owned();
        std::thread::Builder::new()
            .name("HD SHP reader".to_owned())
            .spawn(move || {
                while let Ok((digest, shp)) = queue.recv() {
                    if sender.send(look(&dir, digest, &shp)).is_err() {
                        return;
                    }
                }
            })
            .ok()?;
        Some(Self { jobs, finished })
    }
}

/// An SHP's picture in the stream: its file, and its frames' drawn
/// rectangles.
struct Picture {
    file: PictureFile,
    frames: Vec<Option<([u32; 2], [u32; 2])>>,
}

/// What the draws asked for since the last [`HdShps::frame`].
#[derive(Default)]
struct Demand {
    /// SHP files not looked for yet, by digest.
    files: HashMap<[u8; 32], SharedBytes>,
    /// Keys of SHPs with a picture, not yet in the stream.
    keys: HashSet<ShpSpriteKey>,
}

/// The pack's SHP pictures a match has drawn. Owned by the sprite atlas,
/// whose pages they stream onto.
pub(crate) struct HdShps {
    dir: PathBuf,
    /// Each SHP looked for, by digest: its picture, None while it is being
    /// looked for and when it has none.
    pictures: HashMap<[u8; 32], Option<Picture>>,
    demand: Mutex<Demand>,
    reader: Option<Mutex<Reader>>,
    /// Keys taken: in the stream, or with no frame of their picture to draw.
    taken: HashSet<ShpSpriteKey>,
    /// Each streamed key's placement; only its HD entry in `stream` is ever
    /// drawn.
    entries: HashMap<ShpSpriteKey, ShpSpriteEntry>,
    stream: PictureStream,
    active: bool,
}

impl HdShps {
    /// The pack's pictures, or None for a pack without a `shps` folder.
    pub(crate) fn open() -> Option<Self> {
        let dir = super::hd_art::pack_subdir("shps").filter(|dir| dir.is_dir())?;
        Some(Self::new(dir))
    }

    fn new(dir: PathBuf) -> Self {
        Self {
            dir,
            pictures: HashMap::new(),
            demand: Mutex::default(),
            reader: None,
            taken: HashSet::new(),
            entries: HashMap::new(),
            stream: PictureStream::with_limits(PAGE_BUDGET, PAGE_LEVELS),
            active: false,
        }
    }

    /// Whether the camera zooms in with HD art on: [`Self::entry`] hands out
    /// entries.
    pub(crate) fn active(&self) -> bool {
        self.active
    }

    /// For a key whose 1x frame is `source`, while [`Self::active`]: None
    /// when its SHP has no picture (or was not looked for yet), else its HD
    /// entry once its picture frame is on an HD page, None inside until then
    /// and for an empty picture frame (the 1x frame draws). A key not
    /// streamed yet is remembered for the next [`Self::frame`], with its SHP
    /// when that was not looked for yet.
    pub(crate) fn entry(
        &self,
        key: &ShpSpriteKey,
        source: &ShpFrameSource,
    ) -> Option<Option<&ShpSpriteEntry>> {
        if !self.active {
            return None;
        }
        match self.pictures.get(&source.digest) {
            Some(None) => None,
            Some(Some(_)) if self.taken.contains(key) => Some(self.stream.entry(key)),
            Some(Some(_)) => {
                let mut demand = self.demand.lock().unwrap_or_else(PoisonError::into_inner);
                demand.keys.insert(key.clone());
                Some(None)
            }
            None => {
                let mut demand = self.demand.lock().unwrap_or_else(PoisonError::into_inner);
                demand
                    .files
                    .entry(source.digest)
                    .or_insert_with(|| source.shp.clone());
                None
            }
        }
    }

    /// The frame's hook, before the world's instances are built: while `on`,
    /// look for the pictures of the SHPs drawn since the last call, take the
    /// finished looks, put the keys drawn from a picture in the stream (from
    /// the atlas's 1x `entries` and `sources`) and stream their frames onto
    /// HD pages (`pages` and `picture_pages` are the atlas's). Returns
    /// whether a picture was added.
    #[allow(clippy::too_many_arguments)]
    pub(crate) fn frame(
        &mut self,
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        batch: &BatchRenderer,
        pages: &mut Vec<BatchTexture>,
        picture_pages: &mut HashSet<usize>,
        entries: &HashMap<ShpSpriteKey, ShpSpriteEntry>,
        sources: &HashMap<ShpSpriteKey, ShpFrameSource>,
        camera_zoom: f32,
        on: bool,
    ) -> bool {
        self.active = on;
        let mut added = false;
        if on {
            let max_side = device.limits().max_texture_dimension_2d;
            let Demand { files, keys } =
                std::mem::take(&mut *self.demand.lock().unwrap_or_else(PoisonError::into_inner));
            for looked in self.look_for(files) {
                added |= self.add(looked, max_side);
            }
            for key in keys {
                if let (Some(entry), Some(source)) = (entries.get(&key), sources.get(&key)) {
                    self.take_key(key, entry, source);
                }
            }
        }
        self.stream.frame(
            device,
            queue,
            batch,
            pages,
            picture_pages,
            &self.entries,
            on,
        );
        added
    }

    /// Hand the SHPs drawn since the last call to the reader; the looks
    /// finished since then. A capture looks at once (`hd_art::read_at_once`).
    fn look_for(&mut self, files: HashMap<[u8; 32], SharedBytes>) -> Vec<Looked> {
        let mut finished = Vec::new();
        for (digest, shp) in files {
            if self.pictures.contains_key(&digest) {
                continue;
            }
            self.pictures.insert(digest, None);
            if super::hd_art::read_at_once() {
                finished.push(look(&self.dir, digest, &shp));
                continue;
            }
            if self.reader.is_none() {
                self.reader = Reader::spawn(&self.dir).map(Mutex::new);
            }
            if let Some(reader) = &mut self.reader {
                let reader = reader.get_mut().unwrap_or_else(PoisonError::into_inner);
                let _ = reader.jobs.send((digest, shp));
            }
        }
        if let Some(reader) = &mut self.reader {
            let reader = reader.get_mut().unwrap_or_else(PoisonError::into_inner);
            finished.extend(reader.finished.try_iter());
        }
        finished
    }

    /// Take a finished look; whether it found a picture.
    fn add(&mut self, looked: Looked, max_side: u32) -> bool {
        let Some(found) = looked.found else {
            return false;
        };
        let canvas = found.source.canvas;
        let file: PictureFile = (
            format!("shps/{}", looked.name),
            Some(canvas.map(|side| side as i32)),
        );
        self.stream.add_file(file.clone(), found.source, max_side);
        self.pictures.insert(
            looked.digest,
            Some(Picture {
                file,
                frames: found.frames,
            }),
        );
        true
    }

    /// Put `key`, whose 1x frame is `source` drawn with `entry`, in the
    /// stream: its picture frame placed on the SHP's canvas where the 1x
    /// frame's canvas is, in its house colour when its palette takes one.
    fn take_key(&mut self, key: ShpSpriteKey, entry: &ShpSpriteEntry, source: &ShpFrameSource) {
        if !self.taken.insert(key.clone()) {
            return;
        }
        let Some(Some(picture)) = self.pictures.get(&source.digest) else {
            return;
        };
        let Some(Some((origin, size))) = picture.frames.get(source.frame).copied() else {
            return;
        };
        let Ok([frame_x, frame_y, _, _]) =
            ShpFile::frame_bounds_from_bytes(&source.shp, source.frame)
        else {
            return;
        };
        let id = PictureFrameId {
            file: picture.file.0.clone(),
            size: picture.file.1,
            frame: source.frame,
            deferred: source.house.is_some(),
        };
        // The 1x entry is offset from the draw point to its stored frame,
        // which lies at (frame_x, frame_y) on the canvas.
        let canvas = [
            entry.offset_x - frame_x as f32,
            entry.offset_y - frame_y as f32,
        ];
        let hd = ShpSpriteEntry {
            uv_origin: [0.0; 2],
            uv_size: [0.0; 2],
            pixel_size: size.map(|side| side as f32),
            offset_x: canvas[0] + origin[0] as f32,
            offset_y: canvas[1] + origin[1] as f32,
            page: 0,
            source_palette: source
                .house
                .map_or(0, |house| PICTURE_HOUSE | u32::from(house.0)),
            ..*entry
        };
        self.stream.add_frame(&id, origin, size);
        self.stream.add_key(&key, &id, &hd);
        self.entries.insert(key, hd);
    }
}

#[cfg(all(test, tests_render_a_r))]
mod tests {
    use super::*;
    use crate::render::sprite_atlas::ShpPaletteContext;

    fn bytes(bytes: &[u8]) -> SharedBytes {
        Arc::<[u8]>::from(bytes).into()
    }

    /// An uncompressed SHP(TS) of a 6x4 canvas with two 2x1 frames, frame n
    /// stored at (n + 1, 2).
    fn shp() -> Vec<u8> {
        let mut file = Vec::new();
        for word in [0u16, 6, 4, 2] {
            file.extend(word.to_le_bytes());
        }
        let data = 8 + 2 * 24;
        for frame in 0..2u16 {
            for word in [frame + 1, 2, 2, 1] {
                file.extend(word.to_le_bytes());
            }
            file.extend([1, 0, 0, 0]); // format 1: raw rows
            file.extend([0; 8]); // radar colour and padding
            file.extend((data + u32::from(frame) * 2).to_le_bytes());
        }
        file.extend([5, 5, 7, 7]);
        file
    }

    /// The 4x picture of [`shp`]: frame n draws game pixels (n + 1, 2) and
    /// (n + 2, 2) half covered, so frame 1's drawn rectangle is (2, 2) 2x1.
    fn write_picture(dir: &Path, shp: &[u8], frames: usize) {
        std::fs::create_dir_all(dir).unwrap();
        let frames: Vec<Vec<u8>> = (0..frames)
            .map(|frame| {
                let mut rgba = vec![0; 24 * 16 * 4];
                for y in 8..12 {
                    for x in (frame + 1) * 4..(frame + 3) * 4 {
                        rgba[(y * 24 + x) * 4..(y * 24 + x) * 4 + 4]
                            .copy_from_slice(&[200, 100, 50, 255]);
                    }
                }
                rgba
            })
            .collect();
        let png = crate::assets::picture_file::encode_frames(24, 16, &frames).unwrap();
        std::fs::write(dir.join(format!("{:016x}.png", shp_hash(shp))), png).unwrap();
    }

    fn key() -> ShpSpriteKey {
        ShpSpriteKey {
            palette_context: ShpPaletteContext::Legacy,
            type_id: "GAPOWR".into(),
            facing: 0,
            frame: 1,
            house_color: HouseColorIndex(3),
        }
    }

    /// An SHP's picture is the one named by its file's hash, with exactly
    /// its frames on its canvas at a whole scale; a key's HD entry is its
    /// picture frame's drawn rectangle placed where the 1x frame's canvas
    /// is, in the key's house colour when its palette takes one, and
    /// everything else the 1x entry's.
    #[test]
    fn a_picture_belongs_to_one_shp_and_is_placed_on_its_canvas() {
        let dir = std::env::temp_dir().join(format!("vera-hd-shp-{}", std::process::id()));
        let shp = shp();
        write_picture(&dir, &shp, 2);
        let digest = [7; 32];
        assert!(look(&dir, digest, b"another file").found.is_none());

        let mut shps = HdShps::new(dir.clone());
        assert!(shps.add(look(&dir, digest, &shp), 2048));
        let source = ShpFrameSource {
            shp: bytes(&shp),
            frame: 1,
            digest,
            house: Some(HouseColorIndex(3)),
        };
        // The 1x frame 1 is stored at (2, 2) of a canvas centred on the draw
        // point: offset (-3 + 2, -2 + 2).
        let entry = ShpSpriteEntry {
            uv_origin: [0.5; 2],
            uv_size: [0.1; 2],
            pixel_size: [2.0, 1.0],
            offset_x: -1.0,
            offset_y: 0.0,
            canvas_rect: [-3.0, -2.0, 6.0, 4.0],
            extended: true,
            page: 4,
            source_palette: 9,
            custom_palette: false,
        };
        shps.take_key(key(), &entry, &source);
        let hd = shps.entries[&key()];
        assert_eq!([hd.offset_x, hd.offset_y], [-1.0, 0.0]);
        assert_eq!(hd.pixel_size, [2.0, 1.0]);
        assert_eq!(hd.canvas_rect, entry.canvas_rect);
        assert!(hd.extended);
        assert_eq!(hd.source_palette, PICTURE_HOUSE | 3);
        // Not on a page yet: the 1x frame draws, not a twin.
        shps.active = true;
        assert!(matches!(shps.entry(&key(), &source), Some(None)));
        // An SHP without a picture leaves the key to the other HD art.
        let other = ShpFrameSource {
            digest: [8; 32],
            ..source.clone()
        };
        assert!(shps.entry(&key(), &other).is_none());

        // A key whose palette keeps indices 16-31 takes no house colour.
        let plain = ShpSpriteKey {
            house_color: HouseColorIndex(5),
            ..key()
        };
        let source = ShpFrameSource {
            house: None,
            ..source
        };
        shps.take_key(plain.clone(), &entry, &source);
        assert_eq!(shps.entries[&plain].source_palette, 0);
        let _ = std::fs::remove_dir_all(dir);
    }

    /// A picture with another frame count, or not a whole scale of 2 or
    /// more of the SHP's canvas, is refused.
    #[test]
    fn a_picture_of_other_frames_or_size_is_refused() {
        let dir = std::env::temp_dir().join(format!("vera-hd-shp-bad-{}", std::process::id()));
        let shp = shp();
        write_picture(&dir, &shp, 3);
        assert!(look(&dir, [0; 32], &shp).found.is_none());
        let png = crate::assets::picture_file::encode_frames(6, 4, &[vec![0; 96], vec![0; 96]])
            .unwrap();
        std::fs::write(dir.join(format!("{:016x}.png", shp_hash(&shp))), png).unwrap();
        assert!(look(&dir, [0; 32], &shp).found.is_none());
        let _ = std::fs::remove_dir_all(dir);
    }
}
