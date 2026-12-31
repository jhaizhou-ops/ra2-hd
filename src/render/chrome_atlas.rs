//! Shell art decoding and the shelf packer shared by the loading-screen,
//! main-menu and skirmish shell chrome atlases.
//!
//! [`ChromeArt`] decodes SHP frames and PCX images into pieces in the order an
//! atlas lists them. Pieces keep that order on rows of a page at least 1024 px
//! wide, two pixels apart; the page height rounds up to a power of two. The map
//! atlases use a different policy (area-sorted, one-pixel padding, page
//! limits) and `atlas_growth::ShelfCursor` wraps without the trailing gap, so
//! neither shares this placement.

use std::collections::HashMap;
use std::ops::Range;

use anyhow::{Context, Result};

use crate::assets::asset_manager::AssetManager;
use crate::assets::pal_file::Palette;
use crate::assets::pcx_file::PcxFile;
use crate::assets::picture_file::{FrameStream, PictureError, find_picture};
use crate::assets::shp_file::ShpFile;
use crate::render::batch::{BatchRenderer, BatchTexture};
use crate::render::gpu::GpuContext;
use crate::render::native_surface_format::ACTIVE_RETAIL_RGB565_PRESENTATION;
use crate::render::shell_ui_style_assets::{decode_ui_pcx, decode_ui_shp, ui_art_candidates};

const ATLAS_PADDING: u32 = 2;
const MIN_ATLAS_WIDTH: u32 = 1024;

/// Magenta is transparent in owner-draw flags, list images and kind-2 image
/// statics, compared after the PCX cache (`0x006B9D00`, `0x006BA140`) packs
/// the embedded palette to the display's RGB565 (`OwnerDraw_Static_006153E0`).
pub const PACKED_TRANSPARENT_RGB: [u8; 3] = [255, 0, 255];

/// Shell palettes come from ConvertClass__BuildFromPaletteFile `0x0072ADE0`
/// (SHELL.PAL is read at `0x0072ABDC`), the shared palette conversion.
pub fn read_palette(assets: &AssetManager, name: &str) -> Result<Palette> {
    decode_ui_art(assets, name, |bytes| {
        Palette::from_bytes(bytes).with_context(|| format!("Could not parse palette {name}"))
    })
}

/// The first copy of UI art `name` that `decode` accepts: the selected mod's
/// copies first, then the game's (`ui_art_candidates`), so a mod's broken
/// copy falls through to the next. The first rejection is the error.
pub fn decode_ui_art<T>(
    assets: &AssetManager,
    name: &str,
    decode: impl Fn(&[u8]) -> Result<T>,
) -> Result<T> {
    let mut first_error = None;
    for candidate in ui_art_candidates(assets, name) {
        match decode(candidate.bytes) {
            Ok(art) => {
                log::debug!("UI art {name} from {}", candidate.source);
                return Ok(art);
            }
            Err(error) => {
                log::debug!(
                    "UI art {name} from {} was rejected: {error:#}",
                    candidate.source
                );
                first_error.get_or_insert(error);
            }
        }
    }
    Err(first_error
        .unwrap_or_else(|| anyhow::anyhow!("UI artwork {name} is missing or unreadable")))
}

/// PCX `file`, the selected mod's copy first, bounded as UI art when a mod
/// is selected.
pub fn read_ui_pcx(assets: &AssetManager, file: &str) -> Result<PcxFile> {
    decode_ui_art(assets, file, |bytes| {
        if assets.mod_selected() {
            decode_ui_pcx(bytes)
        } else {
            PcxFile::from_bytes(bytes)
        }
        .map_err(Into::into)
    })
}

/// SHP `name` handed to `read`. With a mod selected its copies are tried
/// first and a copy `read` rejects falls through to the next; otherwise the
/// game's one copy is read.
pub fn read_ui_shp<T>(
    assets: &AssetManager,
    name: &str,
    read: impl Fn(ShpFile) -> Result<T>,
) -> Result<T> {
    let decode = |bytes: &[u8]| {
        let shp = if assets.mod_selected() {
            decode_ui_shp(bytes)
        } else {
            ShpFile::from_bytes(bytes)
        }
        .with_context(|| format!("Could not parse {name}"))?;
        read(shp)
    };
    if assets.mod_selected() {
        decode_ui_art(assets, name, decode)
    } else {
        let bytes = assets.get_ref(name).with_context(|| {
            format!("Required game-menu artwork {name} is missing or unreadable")
        })?;
        decode(bytes)
    }
}

/// [`read_palette`], logging why the palette is unavailable.
pub fn load_palette(assets: &AssetManager, name: &str) -> Option<Palette> {
    read_palette(assets, name)
        .map_err(|err| log::warn!("{err:#}"))
        .ok()
}

/// SHP `file` parsed; `None` (logged when unparsable) when unavailable.
pub fn load_shp(assets: &AssetManager, file: &str) -> Option<ShpFile> {
    if !assets.mod_selected() {
        return ShpFile::from_bytes(assets.get_ref(file)?)
            .map_err(|err| log::warn!("Could not parse {file}: {err:#}"))
            .ok();
    }
    read_ui_shp(assets, file, Ok)
        .map_err(|err| log::debug!("Could not load {file}: {err:#}"))
        .ok()
}

/// Frame `frame` of `shp` through `palette` (index 0 transparent), placed on
/// the SHP's full canvas.
pub fn shp_piece(
    shp: &ShpFile,
    label: &str,
    palette: &Palette,
    frame: usize,
) -> Result<ChromePiece> {
    let frame_rgba = shp
        .frame_to_rgba(frame, palette)
        .with_context(|| format!("Could not render {label} frame {frame}"))?;
    let (canvas_w, canvas_h) = (shp.width as u32, shp.height as u32);
    let shp_frame = &shp.frames[frame];
    let frame_w = shp_frame.frame_width as u32;
    let frame_h = shp_frame.frame_height as u32;
    let frame_x = shp_frame.frame_x as u32;
    let frame_y = shp_frame.frame_y as u32;
    let rgba = if frame_w == canvas_w && frame_h == canvas_h && frame_x == 0 && frame_y == 0 {
        frame_rgba
    } else {
        let mut canvas = vec![0u8; (canvas_w * canvas_h * 4) as usize];
        for row in 0..frame_h {
            let src = (row * frame_w * 4) as usize;
            let dst = (((frame_y + row) * canvas_w + frame_x) * 4) as usize;
            let len = (frame_w * 4) as usize;
            if src + len <= frame_rgba.len() && dst + len <= canvas.len() {
                canvas[dst..dst + len].copy_from_slice(&frame_rgba[src..src + len]);
            }
        }
        canvas
    };
    Ok(ChromePiece {
        label: label.to_ascii_lowercase(),
        width: canvas_w,
        height: canvas_h,
        rgba,
    })
}

/// Frame `frame` of SHP `file` through `palette`, labelled `label`.
pub fn shp_file_piece(
    assets: &AssetManager,
    file: &str,
    label: &str,
    palette: &Palette,
    frame: usize,
) -> Option<ChromePiece> {
    shp_piece(&load_shp(assets, file)?, label, palette, frame).ok()
}

/// A PCX through its embedded palette, full canvas, labelled by its
/// lower-case name. `keyed` applies [`PACKED_TRANSPARENT_RGB`].
pub fn pcx_piece(assets: &AssetManager, file: &str, keyed: bool) -> Option<ChromePiece> {
    let pcx = read_ui_pcx(assets, file)
        .map_err(|err| log::debug!("Could not load {file}: {err:#}"))
        .ok()?;
    let mut rgba = pcx.to_rgba(None);
    if keyed {
        ACTIVE_RETAIL_RGB565_PRESENTATION
            .apply_packed_color_key_rgba8(&mut rgba, PACKED_TRANSPARENT_RGB);
    }
    Some(ChromePiece {
        label: file.to_ascii_lowercase(),
        width: pcx.width as u32,
        height: pcx.height as u32,
        rgba,
    })
}

/// The first frame of a PNG, APNG or WebP, in full colour with its alpha.
/// A missing or unreadable picture leaves the caller free to use fallback art.
pub fn picture_piece(assets: &AssetManager, file: &str, label: &str) -> Option<ChromePiece> {
    let Some((found, bytes)) = find_picture(file, |name| assets.get_ref(name)) else {
        log::warn!("Could not load picture {file}: missing");
        return None;
    };
    embedded_picture_piece(bytes, label)
        .map_err(|error| log::warn!("Could not decode picture {found}: {error}"))
        .ok()
}

/// [`picture_piece`] for a picture compiled into the program.
pub fn embedded_picture_piece(bytes: &[u8], label: &str) -> Result<ChromePiece, PictureError> {
    let mut stream = FrameStream::new(bytes)?;
    let [width, height] = stream.size();
    let rgba = stream.next_frame().ok_or(PictureError::NoFrames)??.to_vec();
    Ok(ChromePiece {
        label: label.to_ascii_lowercase(),
        width,
        height,
        rgba,
    })
}

/// A `width` x `height` piece of one colour.
pub fn solid_piece(label: &str, width: u32, height: u32, color: [u8; 4]) -> ChromePiece {
    ChromePiece {
        label: label.into(),
        width,
        height,
        rgba: color.repeat((width * height) as usize),
    }
}

/// What a missing piece means: the atlas cannot load, a logged gap, or an
/// expected absence.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Need {
    Required,
    Optional,
    Silent,
}

/// One chrome atlas's pieces in packing order, decoded from the shell art.
pub struct ChromeArt<'a> {
    assets: &'a AssetManager,
    /// Names the atlas in missing-art warnings.
    owner: &'static str,
    pub pieces: Vec<ChromePiece>,
}

impl<'a> ChromeArt<'a> {
    pub fn new(assets: &'a AssetManager, owner: &'static str) -> Self {
        Self {
            assets,
            owner,
            pieces: Vec::new(),
        }
    }

    fn missing(&self, need: Need, what: std::fmt::Arguments) {
        match need {
            Need::Required => log::warn!("Missing mandatory {} asset {what}", self.owner),
            Need::Optional => log::warn!("Missing optional {} asset {what}", self.owner),
            Need::Silent => {}
        }
    }

    pub fn push(&mut self, piece: ChromePiece) {
        self.pieces.push(piece);
    }

    /// [`Self::push`] when present, else a missing `name` of `need`.
    pub fn push_or(&mut self, piece: Option<ChromePiece>, name: &str, need: Need) {
        match piece {
            Some(piece) => self.pieces.push(piece),
            None => self.missing(need, format_args!("{name}")),
        }
    }

    /// `frames` of SHP `file` through `palette`, each labelled `label#frame`
    /// and loaded on its own; `None` when any is missing.
    pub fn shp(
        &mut self,
        file: &str,
        palette: &Palette,
        frames: Range<usize>,
        label: &str,
        need: Need,
    ) -> Option<()> {
        let shp = load_shp(self.assets, file);
        let mut complete = true;
        for frame in frames {
            match shp
                .as_ref()
                .map(|shp| shp_piece(shp, &format!("{label}#{frame}"), palette, frame))
            {
                Some(Ok(piece)) => self.pieces.push(piece),
                _ => {
                    complete = false;
                    self.missing(need, format_args!("{file} frame {frame}"));
                }
            }
        }
        complete.then_some(())
    }

    /// SHP `file`'s frames from 0 up to the first that does not decode (at
    /// most `limit`), labelled `label#frame`; how many loaded.
    pub fn shp_run(&mut self, file: &str, palette: &Palette, label: &str, limit: usize) -> usize {
        let Some(shp) = load_shp(self.assets, file) else {
            return 0;
        };
        let start = self.pieces.len();
        self.pieces.extend(
            (0..limit.min(shp.frames.len())).map_while(|frame| {
                shp_piece(&shp, &format!("{label}#{frame}"), palette, frame).ok()
            }),
        );
        self.pieces.len() - start
    }

    /// Each of `files` as a PCX ([`pcx_piece`]).
    pub fn pcx<'n>(&mut self, files: impl IntoIterator<Item = &'n str>, keyed: bool, need: Need) {
        for file in files {
            match pcx_piece(self.assets, file, keyed) {
                Some(piece) => self.pieces.push(piece),
                None => self.missing(need, format_args!("{file}")),
            }
        }
    }

    /// Pack the pieces; their entries by label.
    pub fn pack(
        &self,
        gpu: &GpuContext,
        batch: &BatchRenderer,
        atlas_name: &str,
    ) -> Option<(BatchTexture, ChromeLabels)> {
        let (texture, entries) = pack_chrome_atlas(gpu, batch, atlas_name, &self.pieces)?;
        let labels = self
            .pieces
            .iter()
            .map(|piece| piece.label.clone())
            .zip(entries)
            .collect();
        Some((texture, ChromeLabels(labels)))
    }
}

/// A packed atlas's entries by piece label (a later duplicate wins).
pub struct ChromeLabels(HashMap<String, ChromeAtlasEntry>);

impl ChromeLabels {
    pub fn get(&self, label: &str) -> Option<ChromeAtlasEntry> {
        self.0.get(label).copied()
    }

    /// Frame `frame` of the SHP piece labelled `label`.
    pub fn frame(&self, label: &str, frame: usize) -> Option<ChromeAtlasEntry> {
        self.get(&format!("{label}#{frame}"))
    }

    /// Frames `0..N` of `label`, `None` where missing.
    pub fn frames<const N: usize>(&self, label: &str) -> [Option<ChromeAtlasEntry>; N] {
        std::array::from_fn(|frame| self.frame(label, frame))
    }

    /// The frames of `label` from 0 up to the first missing one.
    pub fn run(&self, label: &str) -> Vec<ChromeAtlasEntry> {
        (0..).map_while(|frame| self.frame(label, frame)).collect()
    }
}

/// One CPU-rendered RGBA chrome piece awaiting placement.
pub struct ChromePiece {
    pub label: String,
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

/// A packed piece's normalized rectangle and native pixel size.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ChromeAtlasEntry {
    pub uv_origin: [f32; 2],
    pub uv_size: [f32; 2],
    pub pixel_size: [f32; 2],
}

impl ChromeAtlasEntry {
    /// The image's native width and height in pixels.
    pub fn native_size(self) -> (i32, i32) {
        (
            self.pixel_size[0].round() as i32,
            self.pixel_size[1].round() as i32,
        )
    }
}

#[derive(Debug, PartialEq, Eq)]
struct ChromeAtlasLayout {
    width: u32,
    height: u32,
    origins: Vec<[u32; 2]>,
}

fn layout(sizes: &[(u32, u32)]) -> ChromeAtlasLayout {
    let width = sizes
        .iter()
        .map(|&(width, _)| width)
        .max()
        .unwrap_or(1)
        .max(MIN_ATLAS_WIDTH);
    let (mut x, mut y, mut row_height) = (0u32, 0u32, 0u32);
    let mut origins = Vec::with_capacity(sizes.len());
    for &(piece_width, piece_height) in sizes {
        // A row's first piece stays even when it is wider than the page
        // minus the trailing gap.
        if x > 0 && x + piece_width + ATLAS_PADDING > width {
            x = 0;
            y += row_height + ATLAS_PADDING;
            row_height = 0;
        }
        origins.push([x, y]);
        x += piece_width + ATLAS_PADDING;
        row_height = row_height.max(piece_height);
    }
    ChromeAtlasLayout {
        width,
        height: (y + row_height).next_power_of_two().max(1),
        origins,
    }
}

/// Pack `pieces` in order into one uploaded texture; `None` when empty.
/// Entries come back in the same order as `pieces`.
pub fn pack_chrome_atlas(
    gpu: &GpuContext,
    batch: &BatchRenderer,
    atlas_name: &str,
    pieces: &[ChromePiece],
) -> Option<(BatchTexture, Vec<ChromeAtlasEntry>)> {
    if pieces.is_empty() {
        return None;
    }
    let sizes: Vec<_> = pieces
        .iter()
        .map(|piece| (piece.width, piece.height))
        .collect();
    // Mod art replaces every piece; a page taller than the device allows
    // fails validation instead of drawing, and the callers already turn a
    // missing atlas into the startup message naming the art.
    let layout = layout(&sizes);
    if !crate::render::gpu::texture_fits(gpu.device(), [layout.width, layout.height]) {
        log::error!(
            "{atlas_name} atlas: {}x{} px does not fit this GPU's {} px textures",
            layout.width,
            layout.height,
            gpu.device().limits().max_texture_dimension_2d
        );
        return None;
    }
    let ChromeAtlasLayout {
        width,
        height,
        origins,
    } = layout;

    let mut rgba = vec![0u8; (width * height * 4) as usize];
    for (piece, &[px, py]) in pieces.iter().zip(&origins) {
        let len = (piece.width * 4) as usize;
        for row in 0..piece.height {
            let src = (row * piece.width * 4) as usize;
            let dst = (((py + row) * width + px) * 4) as usize;
            rgba[dst..dst + len].copy_from_slice(&piece.rgba[src..src + len]);
        }
    }

    log::info!(
        "{atlas_name} atlas: {width}x{height} px, {} pieces",
        pieces.len()
    );
    for piece in pieces {
        log::debug!("  {}: {}x{}", piece.label, piece.width, piece.height);
    }

    let mut texture = batch.create_texture(gpu, &rgba, width, height);
    texture.hd = hd_twin(gpu, batch, atlas_name, pieces, [width, height], &origins, &texture);
    let entries = pieces
        .iter()
        .zip(origins)
        .map(|(piece, [px, py])| ChromeAtlasEntry {
            uv_origin: [px as f32 / width as f32, py as f32 / height as f32],
            uv_size: [
                piece.width as f32 / width as f32,
                piece.height as f32 / height as f32,
            ],
            pixel_size: [piece.width as f32, piece.height as f32],
        })
        .collect();
    Some((texture, entries))
}

/// Twin texels per page pixel each way. The menus stretch their pages 1.33x
/// (1280x800) to 2.7x (4K); a 4x twin of a 1024x4096 page would hold 256 MB
/// and pass the GPU's 16384 px on the taller pages.
const TWIN_SCALE: u32 = 2;

/// VERA's HD art (`docs/en/hd-art.md`, "HD interface"): the binding of
/// `page`'s twin, [`TWIN_SCALE`] times its size in the same layout, each
/// piece the pack's picture (`shell/<hash>.png`, 4x or 2x the piece,
/// [`hd_terrain::tile_hash`] of the piece) where it has one and the piece
/// scaled up where not. `None` without
/// the pack's `shell` folder, when it has a picture for none of `pieces`, on
/// the WebGL2 fallback (as every HD twin), or when the twin is past the
/// device's textures: the page then stays 1x.
/// `VERA20K_HD_DUMP_SHELL=<folder>` writes each piece the pack lacks as
/// `<hash>.srgba` (u16 width, u16 height, RGBA).
///
/// [`hd_terrain::tile_hash`]: crate::render::hd_terrain::tile_hash
fn hd_twin(
    gpu: &GpuContext,
    batch: &BatchRenderer,
    atlas_name: &str,
    pieces: &[ChromePiece],
    page: [u32; 2],
    origins: &[[u32; 2]],
    texture: &BatchTexture,
) -> Option<wgpu::BindGroup> {
    use crate::render::{hd_art, hd_terrain};
    if crate::render::gpu::webgl_fallback(gpu.device()) {
        return None;
    }
    let pack = hd_art::pack_subdir("shell");
    hd_terrain::dump_rgba_to(
        "VERA20K_HD_DUMP_SHELL",
        pack.clone(),
        pieces
            .iter()
            .map(|piece| (piece.width, piece.height, piece.rgba.as_slice())),
        "srgba",
    );
    let pack = pack.filter(|dir| dir.is_dir())?;
    let arts: Vec<Option<Vec<u8>>> = pieces
        .iter()
        .map(|piece| {
            let size = [piece.width, piece.height];
            let hash = hd_terrain::tile_hash(piece.width, piece.height, &piece.rgba);
            let path = pack.join(format!("{hash:016x}.png"));
            crate::render::hd_loader::read_picture(&path, &hd_terrain::art_sizes(size))
        })
        .collect();
    let found = arts.iter().flatten().count();
    if found == 0 {
        return None;
    }
    let size = page.map(|side| side * TWIN_SCALE);
    if !crate::render::gpu::texture_fits(gpu.device(), size) {
        log::warn!(
            "HD art: the {atlas_name} twin ({}x{}) is past this GPU's textures; it stays 1x",
            size[0],
            size[1]
        );
        return None;
    }
    let twin = hd_art::create_twin_texture(gpu.device(), atlas_name, size, hd_art::TWIN_LEVELS);
    for ((piece, art), &origin) in pieces.iter().zip(&arts).zip(origins) {
        let piece_size = [piece.width, piece.height];
        let art = art
            .as_deref()
            .map(|art| (art, hd_terrain::art_scale(piece_size, art)));
        // 4x art is composed at 4x and averaged (premultiplied) to 2x; a
        // piece without art, or with 2x art, is composed at 2x directly.
        let compose = |scale| {
            hd_art::compose_rgba_twin(
                &piece.rgba,
                piece_size,
                scale,
                art,
                hd_art::TwinShape::Art,
                [0, 255, 255],
            )
        };
        let texels = match art {
            Some((_, scale)) if scale > TWIN_SCALE => hd_art::half_level(
                &compose(scale),
                piece_size.map(|v| v * scale),
            ),
            _ => compose(TWIN_SCALE),
        };
        let (origin, size, texels) = with_edge_gutter(
            origin.map(|v| v * TWIN_SCALE),
            piece_size.map(|v| v * TWIN_SCALE),
            &texels,
            size,
        );
        hd_art::write_twin(gpu.queue(), &twin, origin, size, &texels);
    }
    // The twin's staging copy, as large as the twin, goes at once.
    #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
    crate::render::picture_zoom::retire_page_upload(gpu.device(), gpu.queue());
    log::info!(
        "HD art: {atlas_name} twin {}x{}, the pack's picture for {found} of {} pieces",
        size[0],
        size[1],
        pieces.len()
    );
    let view = twin.create_view(&Default::default());
    Some(batch.create_chrome_hd_binding(gpu.device(), &view, &texture.source_indices))
}

/// Twin texels `texels` (`size`, at `origin` of a `twin`-sized twin) with
/// their edge texels repeated [`TWIN_GUTTER`] texels outward on each side
/// the twin has room for: the new origin, size and texels. A piece's 1x
/// pixels are read nearest, so a stretched piece shows its own edge; the
/// twin is read linearly, and without this a piece drawn larger than its
/// twin (a one-pixel solid stretched to a colour swatch, a face stretched to
/// its control) blends its edges with the transparent gap toward the next
/// piece and loses its corners. The atlas leaves `ATLAS_PADDING` 1x pixels
/// between pieces, twice [`TWIN_GUTTER`] at the twin's scale, so neighbours'
/// gutters meet but never overlap; [`TWIN_GUTTER`] is even, so the twin's
/// second level keeps one gutter texel.
fn with_edge_gutter(
    origin: [u32; 2],
    size: [u32; 2],
    texels: &[u8],
    twin: [u32; 2],
) -> ([u32; 2], [u32; 2], Vec<u8>) {
    let room = |before: u32| {
        if before >= TWIN_GUTTER {
            TWIN_GUTTER
        } else {
            0
        }
    };
    let [left, top] = [room(origin[0]), room(origin[1])];
    let [right, bottom] = [
        room(twin[0].saturating_sub(origin[0] + size[0])),
        room(twin[1].saturating_sub(origin[1] + size[1])),
    ];
    let [width, height] = [size[0] + left + right, size[1] + top + bottom];
    if size[0] == 0 || size[1] == 0 || texels.len() != (size[0] * size[1] * 4) as usize {
        return (origin, size, texels.to_vec());
    }
    let mut out = Vec::with_capacity((width * height * 4) as usize);
    for y in 0..height {
        let from_y = y.saturating_sub(top).min(size[1] - 1);
        for x in 0..width {
            let from_x = x.saturating_sub(left).min(size[0] - 1);
            let at = ((from_y * size[0] + from_x) * 4) as usize;
            out.extend_from_slice(&texels[at..at + 4]);
        }
    }
    ([origin[0] - left, origin[1] - top], [width, height], out)
}

/// The twin texels each piece's edge repeats outward ([`with_edge_gutter`]).
const TWIN_GUTTER: u32 = ATLAS_PADDING * TWIN_SCALE / 2;

#[cfg(all(test, tests_render_a_r))]
mod tests {
    use super::*;

    use crate::assets::picture_file::encode_frames;

    /// A scratch folder under the system temp dir, removed on drop (this
    /// crate's tests use `std::env::temp_dir`, not `tempfile`).
    struct TestDir(std::path::PathBuf);

    impl TestDir {
        fn new(name: &str) -> Self {
            static NEXT: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
            let n = NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            let dir = std::env::temp_dir().join(format!("{name}-{}-{n}", std::process::id()));
            std::fs::create_dir_all(&dir).unwrap();
            Self(dir)
        }

        fn path(&self) -> &std::path::Path {
            &self.0
        }
    }

    impl Drop for TestDir {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn a_twin_piece_repeats_its_edge_into_the_gap_it_has_room_for() {
        // A 2x2 piece (one 1x pixel) of a 16x16 twin: 2 texels each way
        // from the middle, none past the twin's top-left corner.
        let red = [255, 0, 0, 255];
        let texels = red.repeat(4);
        let (origin, size, out) = with_edge_gutter([4, 4], [2, 2], &texels, [16, 16]);
        assert_eq!((origin, size), ([2, 2], [6, 6]));
        assert_eq!(out, red.repeat(36));
        let (origin, size, _) = with_edge_gutter([0, 0], [2, 2], &texels, [16, 16]);
        assert_eq!((origin, size), ([0, 0], [4, 4]));
        let (origin, size, _) = with_edge_gutter([14, 14], [2, 2], &texels, [16, 16]);
        assert_eq!((origin, size), ([12, 12], [4, 4]));
    }

    #[test]
    fn picture_piece_keeps_native_size_full_colour_and_alpha() {
        let root = TestDir::new("vera20k-picture-piece");
        let pixels = vec![255, 16, 32, 255, 12, 210, 44, 128];
        let png = encode_frames(2, 1, &[pixels.clone()]).unwrap();
        std::fs::write(root.path().join("DROP2.PNG"), png).unwrap();
        let assets = AssetManager::from_loose_root_for_test(root.path());

        // WebP goes through the same `FrameStream` (its decoding is tested
        // in `assets::picture_file`).
        let piece = picture_piece(&assets, "DROP2.PNG", "background").unwrap();
        assert_eq!(piece.label, "background");
        assert_eq!((piece.width, piece.height), (2, 1));
        assert_eq!(piece.rgba, pixels);
    }

    #[test]
    fn unreadable_picture_piece_leaves_the_background_fallback_available() {
        let root = TestDir::new("vera20k-picture-piece");
        std::fs::write(root.path().join("BROKEN.PNG"), b"not a picture").unwrap();
        let assets = AssetManager::from_loose_root_for_test(root.path());

        assert!(picture_piece(&assets, "BROKEN.PNG", "background").is_none());
        assert!(picture_piece(&assets, "MISSING.WEBP", "background").is_none());
    }

    /// Expected rectangles come from running the three former per-screen
    /// loops on this input: an over-wide first piece, an exact-width fit and
    /// two wraps.
    #[test]
    fn chrome_layout_keeps_former_shelf_rectangles() {
        let sizes = [
            (1030, 20),
            (800, 600),
            (226, 30),
            (2, 1),
            (640, 480),
            (300, 16),
        ];
        assert_eq!(
            layout(&sizes),
            ChromeAtlasLayout {
                width: 1030,
                height: 2048,
                origins: vec![[0, 0], [0, 22], [802, 22], [0, 624], [4, 624], [646, 624]],
            }
        );
    }
}
