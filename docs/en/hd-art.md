# HD art

A VERA-only switch for the battlefield and the sidebar. With HD art on and an
HD art pack installed, the battlefield draws buildings, infantry, effects, the
map's tiles, overlays, trees and voxel units from 2x art (the ground, voxel
units and pictures of whole SHPs from 4x or more; upscaled by AI, for
example), from 100% zoom up and sharpest at 200% (the ground at 400%), and
the sidebar
draws its cameos and frame from HD pictures. gamemd has nothing like it. A
pack can also lay the map's ground from seamless materials, zoomed out too
([Ground materials](#ground-materials)). It is on by default in this fork.
Without an active pack the game uses the original art, including the
[automatic sidebar filtering](#hd-sidebar).

It only touches the battlefield, the sidebar, text (drawn smooth
everywhere: [Smooth text](#smooth-text)), and the interface strips, the
cursor, menus and loading screens the pack has pictures for
([HD interface](#hd-interface)). Timers, messages and tooltips keep their
original pictures.
A unit's health bar stays over the unit and follows the camera scale
continuously. At 200% each original pixel doubles in size unless the pack
has its pictures. These changes
affect only presentation. Nothing reaches the simulation, a save, a replay or the
network, so players in one match can use different settings.

## Install an HD art pack

An HD art pack installs like any mod: a folder in `Mods` (docs/en/modding.md)
holding `hd_art/pack`, with an optional `mod.ini`:

```
Mods/
  My HD Pack/
    mod.ini
    hd_art/
      pack/
        reference.pal
        <hash>.png ...
        terrain/<hash>.png ...
        ground/plans_<name>.tsv ...
        objects/<hash>.png ...
        sidebar/<hash>.png ...
        voxels/<hash>.png ...
        shps/<hash>.png ...
```

Any `<name>.png` of a pack may ship as `<name>.webp` instead (a still or
animated WebP, the same size and frames), the rule every picture follows
(`picture_file::find_picture`); the PNG wins where both are.
`python3 -m tools.webp_twins <pack> <new pack>` converts a pack: each frame
takes the lowest lossy quality whose SSIMULACRA2 score against the PNG is at
least 90 at 1:1, else lossless; house-colour masks and ground plan sheets are lossless.

Pick it in the Mods menu, or import its ZIP with Add Mod. A gameplay mod can
ship its own `hd_art/pack` the same way, for its own art. The selected mod's
pack is the one drawn; `VERA20K_HD_ART_PACK=<folder>` replaces it for one
process.

HD art can be on only while the running mod brings a pack. Without one the
Options list offers Off alone and its help says an HD art pack mod is needed,
Page Up in a match says the same and changes nothing, and a saved `HdArt=yes`
is kept but draws nothing until a pack runs.

The pre-match check of a mod's files leaves `hd_art` out (`app::mod_files`):
players with and without a pack play together, and the pictures are not read
before a match. A pack only changes what one player sees.

## Options and the HD art key

Options' **HD art** list (General page; Extensions on the launcher) is Off or
On, applied to the next frame. In a match, **Page Up** (Keyboard Options,
VERA category: HD art) flips the same setting at once and saves it; the zoom
stays where it is. The mouse wheel's view distances go to 150% and 200%; a
match starts at 100%, as without HD art, and the HD art shows there too.
Zooming above 100% also sharpens voxel vehicles and their shadows without
an HD art pack.

## Settings

`[VERA] HdArt=yes|no` in `VERA.INI` (the settings folder's profile), `no` by
default.

## Captures

`VERA20K_HD_ART=0|1|debug` replaces the profile's switch for one process, so a
tactical capture (which runs with a private settings folder) can take before
and after pictures with one build. `debug` is on with the HD art tinted
green, the HD voxels cyan and the HD terrain magenta.
`VERA20K_HD_CAPTURE_ZOOM=<percent>` (25 to 400) holds the wheel zoom, since
captures have no wheel gesture.

## HD art

The battlefield draws once, at the window's resolution, through a camera
that carries the wheel zoom (docs/en/zoom-one-pass.md). While that camera
is at 100% or zoomed in (`hd_art::HD_MIN_ZOOM`) with HD art on, the
ordinary world blitters sample the HD art in place of the 1x art
(`render::hd_art::bind_hd_twins`, once a frame): the same instances, the
same light, Z, palette rows, house ramps and silhouettes, only the colour
comes from the art. Each HD copy has a 2x and a
1x level, so 100% reads the art averaged to 1x, a zoom between 100% and 200%
blends the levels and 200% or more magnifies the 2x one. Zoomed out below
100%, the 1x art draws, but for a pack's
[ground materials](#ground-materials) and [object pictures](#object-pictures).
HD art shows wherever the 1x frame draws, also under
units, effects and fog edges. Not on the WebGL2 fallback.

The art lives in a pack folder ([Install an HD art pack](#install-an-hd-art-pack)). It holds `reference.pal` and one `<hash>.png` per
frame, exactly 2x the frame's stored rectangle, alpha for coverage. The hash
is FNV-1a 64 over the frame's width and height (u16 little-endian) and its
palette indices, so a frame finds its art whatever type, theater or mod draws
it. `VERA20K_HD_DUMP=<folder>` writes `<hash>.idx` (u16 width, u16 height,
indices) for every such frame on screen the pack lacks; an offline
upscaler turns those into pack files.

Every indexed frame of the SHP sprite atlas takes part: buildings, their
animations and bibs, infantry, and the effects (explosions, fire, smoke,
debris, muzzle flashes, SHP projectiles and particles). A frame drawn while
HD art draws is asked for (`hd_art::ShpHd`); desktop reader threads
(`render::hd_loader`) open and decode its picture, and once it is back it
goes on an HD page of the sprite atlas (at most four 2048x2048 pages, each
with its 4096x4096 2x copy): the frame's 1x indices at its place, and the
art stored against the pack's reference palette at each texel's 1x index,
so the draw moves it to the frame's real palette row (theater colours by
difference, house colour by brightness along the house ramp). The frame
draws 1x until then, and from that page afterwards. Frames never move once
placed; past the four pages they stay 1x. Single-frame captures read the
pictures on screen at once. A frame of an SHP the pack has an SHP picture
for draws from that picture instead ([SHP pictures](#shp-pictures)).

## SHP pictures

A pack can also draw a whole SHP file from one picture of all its frames:
`shps/<hash>.png`, the hash being FNV-1a 64 over the SHP file's bytes, so a
picture only replaces the file it was drawn for, in any type, theater or
mod that draws that file. While the camera zooms in with HD art on, every
frame of the SHP draws from the picture's frame (`render::hd_shp`):
buildings, their animations, bibs and build-ups, infantry, effects, SHP
projectiles and particles, shadow frames included. The picture's own alpha
is the outline, at its own resolution. Off, or at 100% or below, the SHP
draws.

- The format of a declared picture (docs/en/picture-model-art.md
  "Picture"): an APNG (or animated WebP) of exactly the SHP's frames, frame N
  for SHP frame N, the SHP's canvas times a whole scale of 2 or more (4 is
  the usual), whole-canvas frames. A pixel at least half covered sets the
  frame's drawn rectangle; within it the picture's alpha is drawn as it is.
- `<hash>.mask.png` beside it, the same size and frames, marks house colour
  in red (128 or more) and unlit pixels in green, as a declared picture's
  mask. A frame takes house colour only where its SHP key's palette does
  (`ShpFrameSource::house`); other keys draw the red pixels as painted.
- The frame chosen, light, depth, draw state and placement on the canvas
  stay the SHP's; only the source and its rectangle change. The colours are
  the picture's own in every theater and palette the file is drawn with.
- A picture of another frame count or size is logged and not used. An
  empty picture frame draws the SHP's frame.
- What reads the SHP frame's own geometry (the z-shape skip table of a body
  the view's left edge cuts, a `Tiled=` animation's column height) keeps
  reading the SHP's, so depth and stacking stay those of 100%.

So a `Picture=` the art declares for an SHP (docs/en/picture-model-art.md)
can move into a pack unchanged, named by its SHP's hash, and then draws
without changing the art INI that the pre-match check compares: players with
and without the pack play together. The frames stream onto HD pages of their
own (512 MiB at most, the least recently drawn page emptied past it) the
way `Picture=` frames do (`render::picture_stream`); a frame wider or taller
than an HD page holds draws its SHP frame. A frame of an SHP with a picture
never takes a place on the twin pages above. One reader thread opens each
picture the first time its SHP is drawn zoomed in; captures read them at
once. Not in the browser build.

## Smooth lines

While the camera zooms in with HD art on, the lines and points the game
draws in code instead of from pictures (lasers, electric bolts, radiation
beams, line trails, spotlights, the dotted radius rings and their rays, and
particle and welding sparks) draw at the zoomed battlefield's resolution
instead of as whole magnified game pixels (`render::terrain_draw`,
`surface_lines`; `TerrainDrawRenderer::set_smooth_surface_lines`). Each
pixel the original's line walk stores keeps its colour operation, light
and order; only where it lands changes: a line store covers the ideal line
one game pixel thick (measured across its major axis) through the centres
of the line's end pixels, over its own pixel's column (or row), and lands
in proportion to the share of each target pixel it covers, mixed in the
5/6/5 words. Where it reaches into the game pixel above or below (beside),
that pixel's depth decides. The columns of one line meet without overlap,
so the line is as thick and as bright as the original's. The original's own
antialiased lines (the radius rings and rays) store once a step at full
strength, at the step's pixel nearer the line, instead of splitting it
between two; a spark
covers a disc of one game pixel's area. Opaque dashes, ellipses and the sonic and magnetic waves keep their
game pixels. Off, or at 100% or below, every store fills its pixel's block
as before. Not on the WebGL2 fallback.

## Smooth text

With HD art on, interface and battlefield text draws smooth at the
window's pixels instead of as whole magnified GAME.FNT pixels
(`render::text_engine`, `TextEngine::set_smooth`, switched each frame by
`BitFont::begin_frame`). Layout does not change: text measures, wraps,
squeezes and aligns by GAME.FNT as ever, and each GAME.FNT letter draws as
its character in the bundled fonts (Noto Sans, fitted to GAME.FNT's size
and width in `text_engine::fonts`; Noto Sans CJK for hanzi), centred in the
GAME.FNT letter's advance and narrowed to it where wider. Letters GAME.FNT
lacks already came from the bundled fonts and draw smooth the same way;
one no bundled font has keeps GAME.FNT's pixel squares, smoothed at the
window's pixels, as does a letter whose bundled font has not been read yet
(a browser's or an installer's build fetch theirs on first use) until it
comes. Off, or without an HD art pack, every glyph draws in whole native
pixels as before.

## Smooth shadows

While the camera zooms in with HD art on, the shadows drawn from a 1x
stencil (SHP shadow frames of buildings, infantry, animations, trees,
overlays and projectiles without an SHP picture, and the voxel units' and
aircraft's ground shadows) draw their outline at the window's pixels
instead of along whole magnified game pixels (`shadow_covers` in
`sprite_source.wgsl`, `voxel_byte` in `sprite_voxel_shader.wgsl`; the world
camera's flag 2, `BatchRenderer::update_match_camera`). The outline is the
one marching squares draws between the stencil pixels' centres: edges cross
midway between a lit and an unlit pixel and join straight, so a staircase
of whole pixels becomes its diagonal, and a solid shadow keeps about the
same area (a lone pixel draws as a diamond half its size, a checkerboard
dither closes to three quarters). Each covered window pixel darkens as the
original's shadow pixel does (halved, counted, or blended), so shadows only
change shape, never depth. A shadow from a picture (SHP pictures, `Model=`)
draws through its page's index plane the same way. A shadow drawn in pieces
(walls, a bridge's cells) is smoothed piece by piece. Off, or at 100% or
below, shadows draw as before.

## Smooth shroud

While the camera zooms in with HD art on, the shroud and fog darken the
battlefield at the window's pixels: every world blitter reads the tactical
A plane (the shroud and fog brightness each game pixel takes,
`render::shroud_buffer`) interpolated between its pixels' centres at its
own target pixel (`tactical_a_at` in `tactical_a.wgsl`, the A source's flag
2, `ShroudBuffer::set_smooth_a`), so the edge of the black and the fog fades
smoothly instead of in steps of whole game pixels; past the plane's edge a
pixel reads the edge's own A. The plane itself and what it is made of
(SHROUD.SHP, FOG.SHP, the glows) are the original's. What tests A rather
than darkening by it (surface lines and points, and the strokes gated on a
zero or nonzero A, `tactical_a_pixel`) still reads its own game pixel's A.
A scrolled ground kept from the last frame redraws its old edge's game
pixels too, which read the plane's edge then. Off, or at 100% or below,
each target pixel reads its game pixel's A as before.

## HD voxels

Above 100% zoom, voxel vehicles use a double-resolution image for both
colour and the outer edge. The renderer keeps the half-pixel positions
of the original model. Vehicle shadows use the same spacing. The hull,
turret and barrel mask the shadow at each sample so the shadow can reach
the tracks without darkening them. Native lighting, team colours and
depth still apply. At 100% and below the game uses the original image.

The unit atlas keeps the HD indices until the first close view. Both
stable and animated images use GPU textures that grow by rows. Each HD
sample takes one byte. Native-only images use separate bindings so that a
zero on an HD page always means a transparent pixel. After upload the
CPU keeps four coverage bits per native pixel, packed two pixels per
byte, to mask shadows again. Stable poses drawn before zooming in get
the same detail as later ones. A page too wide for the device uses its
native image. Zoomed in, shadows draw smooth
([Smooth shadows](#smooth-shadows)).

## Voxel pictures

A pack can also draw a voxel vehicle from pictures, one for each of the 32
headings its parts turn through: `voxels/<hash>.png`. A vehicle without a
turret has one such file; one with a turret has two, the body without its
turret, and the turret with its barrel. The hash is FNV-1a 64 over the bytes
of the body's VXL file, or of the turret's followed by the barrel's when it
has one (`GTNKTUR.VXL`, then `GTNKBARL.VXL`), so a picture never replaces
another model. At 100% or zoomed in with HD art on, the pictures draw in
place of the voxel pictures. Off, or zoomed out below 100%, the voxels draw.

- An APNG (or an animated WebP, `.webp`) of 32 whole frames, or a positive
  multiple of 32 for multi-frame HVA animations (such as spinning Gattling
  barrels or helicopter rotors). Within each 32-frame animation bank, frame 0
  points straight up the screen and each next frame is turned 11.25 degrees
  clockwise (North is frame 4). The body's picture takes the bank of the
  body's HVA frame, the turret-and-barrel picture the turret's. A 32-frame
  picture reuses its single pose for all HVA frames.
- 4 pixels per game pixel: both sides are multiples of 4, up to 1024. The
  middle of the picture is the point the voxel draws from (its model's
  origin): for a turret, its pivot, which the game places by `TurretOffset=`.
  A pixel at least half covered is drawn.
- A turret's barrel is drawn at its rest pitch, the type's `FireAngle=` (8
  unless set, one step of 11.25 degrees up). The voxel barrel starts level
  when the vehicle appears, and each heading keeps the pitch it was first
  drawn at, so a voxel can show a level barrel where the picture does not.
- `<hash>.mask.png` beside it, the same size and frames, marks in red (128 or
  more) the pixels that take the owner's colour by their brightness, and in
  green the ones light leaves alone, as a `Picture=` mask does
  (docs/en/picture-model-art.md).
- No shadow: the game still draws the voxel's.
- The draw blends the 4x picture and a 2x copy of it, so the zooms just above
  100% stay sharp.

A building's voxel gun (`TurretAnimIsVoxel=`) draws from one too: the
picture of its turret and barrel, or of its barrel alone when `TurretAnim=`
names no `TUR` (the Sentry Gun's `LASER`), centred on the gun's draw point;
a recoiling turret keeps its voxels.

It draws multi-frame HVA animations too. For a vehicle on a slope the game
makes a tilted picture itself (`render::hd_tilt`), off the render thread, so a
pack needs none: the voxel model, tilted, says which point of the vehicle each
pixel shows, and its colour comes from the level pictures, from another
heading's where this one does not show that side. There is one for each tilt
of the ground and one halfway between two, made the first time a vehicle
comes there in that heading. The nearest one ready, the level picture
included, leans the rest of the way to the ground. A tunnelling vehicle and a
pitched rocket keep their voxels, and so does every vehicle until all its
pictures are read, off the render thread: a turret picture without the body's,
or the reverse, is not drawn. An aircraft banking in a turn, or
flying pitched (`PitchAngle=`), draws its level picture for its heading. A vehicle
whose turret picks between models (an IFV) takes the picture of the one it
shows. One with both a `TurretOffset=` and a separate barrel (a Flak Track)
draws its combined turret-and-barrel picture at the offset turret pivot
(without reproducing the native pitched-barrel pivot drift). The place, depth,
light, cloaking and shadow are the voxel's, and nothing else changes: the type
stays a voxel type in the simulation.

The voxel gun on a building (`TurretAnimIsVoxel=`: a Sentry Gun, a Grand
Cannon, a deployed Slave Miner) takes one picture too, placed at its
`TurretAnimX=`/`TurretAnimY=` point. It is named by its turret's VXL followed
by its barrel's when it has one (`GTGCANTUR.VXL`, then `GTGCANBARL.VXL`), or
by the only VXL it loads (`SAM.VXL`). It moves with the turret's recoil, not
with a barrel's own. For that, give the turret and the barrel a file each,
named by its own VXL. When the pack has both, the barrel recoils independently.
For pictures with more than 32 frames, the gun's counter advances the whole
gun or the separate turret by one bank per step. A separate barrel paired
with a turret always uses bank 0. A Gattling Cannon can therefore use more
than its VXL's two animation steps in a single gun picture. The building
under it draws as before.

The frames stream onto HD pages of their own (512 MiB at most) the way
`Picture=` frames do (`render::hd_voxel`, `render::picture_stream`). When the
pack has a `voxels` folder, the log names each drawn model it has no picture
for, with the file name it looked for. Not in the browser build.

## HD terrain

`render::hd_terrain` does for the ground what the HD art does for
buildings. With a pack that has art for any of their pictures, the tile,
overlay and high-bridge atlases each make a
copy of their page at four times the resolution in the same layout, with
its 2x and 1x levels (`hd_terrain::RgbaTwin`), the first frame HD art
draws: empty at first, the pack readers compose each picture (the pack's
picture where it has one, else the 1x one scaled up) with the 1x picture's
coverage, and the page swaps to the copy once every picture is on it. While
HD art draws, the tile and overlay draws read that
copy in place of their page; cell lighting, shadows and Z stay the draw's
own. A copy past the GPU's texture limit is left out, and its page stays 1x.
A ground tile keeps its 1x outline at every zoom: the copy gives only the
colour, so tiles that meet at a corner leave no hole between them.

The pictures are in the pack's `terrain` folder: `<hash>.png`, exactly 4x
the tile's rectangle (or 2x, read 2x2 a texel), the hash being FNV-1a 64 over the tile's width and
height (u16 little-endian) and the RGBA the engine colours it with.
`VERA20K_HD_DUMP_TERRAIN=<folder>` makes a map load
write every tile of its theater the pack lacks as `<hash>.rgba` (u16 width,
u16 height, RGBA) for an offline upscaler. Loading one map per theater
collects them all. Upscale each tile padded with copies of itself on the
isometric lattice, so tiles meet without seams. The pictures are read by
reader threads as the art's are, a few hundred at a time, and take their
place on the copy as they come back.

The overlay atlas's pictures take part the same way: smudges (craters,
scorch marks), ore, gems, walls, fences, rocks and the other overlays, and
trees and the other terrain objects (their shadows keep their native
stencils, drawn smooth: [Smooth shadows](#smooth-shadows)). Their pictures
share the pack folder and the hash. Unlike a tile's, their outline is the
picture's own alpha (`hd_art::TwinShape::Art`), so it can be finer than the
1x picture's whole pixels and reach a little past them: a texel over an
empty 1x pixel takes the light of its nearest covered neighbour
(`sprite_source.wgsl`, `source_index`). Keep a picture's outline within one
game pixel of the 1x one. In the dump, every overlay frame and
every TerrainType of the theater is written as `<hash>.srgba`; pad those
with each sprite's own edge colours instead of the tile lattice. Beside them,
`manifest.tsv` names where each comes from: its hash, SHP file, frame,
palette file, category (`overlay`, `terrain`, `rubble` or `smudge`) and
theater, one line per hash, added to by every theater dumped.

High bridges take part the same way from their own atlas
(`render::bridge_atlas`): each body frame is a picture of its stored
rectangle, as an overlay frame's, with its own outline, and is dumped as
`<hash>.srgba` too. Their shadows keep their native stencils, drawn
smooth.

## HD interface

The interface strips drawn over the battlefield (the health bar pips and
their border, the passenger and ammo pips, the placement grid, the repair
wrench, insignia, digital displays and the other SHPs
`render::selection_overlay` loads, and the battlefield's beacons,
pbeacon.shp, whose house pixels take each owner's ramp only where a
`<hash>.mask.png` marks them; without one every owner's beacon is the
picture's own colours) can take the pack's pictures; a strip a mod's own picture draws keeps it. The radar's beacons
keep their pixels, as the radar keeps its objects' (`[VERA] HdRadar=` draws
them as blocks), and so does the Phobos placement preview. A strip's picture is `interface/<hash>.png` in the pack,
the hash being FNV-1a 64 over the bytes of its SHP, so it stands for that
file alone. It is read as the picture beside an interface file is
([picture-model-art.md](picture-model-art.md), "Interface art"), on the
SHP's own canvas whatever `PictureSize=` says: the SHP's frame count, each
frame its canvas times one whole scale; `<hash>.mask.png` beside it marks
its house pixels as a picture's mask does. While HD art is
on the strip draws the picture, at any zoom; off, its own frames, switched
frame by frame (`hd_switch::interface`). `VERA20K_HD_DUMP_INTERFACE=<folder>`
writes each strip's SHP the pack lacks there as `<hash>.shp`.

The battlefield's cursors take the pack's picture of mouse.sha the same
way (`interface/<hash>.png`, mouse.sha's frame count), switched with the HD
art frame by frame; the window system's cursor images follow
(`SoftwareCursor::art_id`). Cursors drawn from a mod's own mouse.png keep
it. The menus' arrow, the RA2 shell cursor and the Ares cursor list keep
their own pictures. The pack's cursors are built whenever the pack has
them, so switching needs no reload; each frame is its own texture.

The menus, dialogs and loading screens (every page `render::chrome_atlas`
packs) draw at the window's pixels, their pieces stretched 1.33x (1280x800)
to 2.7x (4K). A page whose pieces the pack's `shell` folder has pictures
for gets a twin at 2x in the same layout (`BatchTexture::hd`): each piece
the pack's `shell/<hash>.png`, 4x or 2x the piece, the hash being
FNV-1a 64 over the piece's width and height (u16 little-endian) and its
RGBA as the page holds it, as [HD terrain](#hd-terrain)'s tiles; its
outline the picture's own alpha; pieces without one are scaled up. The
picture is composed at 4x and averaged to 2x: a 4x twin of the 1024x4096
main-menu page would hold 256 MB and pass the GPU's 16384 px on the
skirmish page. While HD art is on every draw of the page binds the twin
(`BatchTexture::shown_binding`), sampled linearly between its levels as the
battlefield's twins are; VERA's smooth online menus then draw the twin
unsmoothed. A page with no picture in the pack, a twin past the GPU's
textures, and the WebGL2 fallback keep the 1x page. The twin's level is
sampled trilinearly, so a piece without a picture on a page with a twin
draws softer than the original's nearest pixels. Beside a clear texel, a
pixel the filter covers at half or more of its texels' largest alpha draws
at that alpha, else not at all; with no clear texel near, the filtered
alpha draws as it is (`sprite_source.wgsl` `chrome_hd_color`). An opaque
piece's 1-pixel lines stay whole, and a client's translucent PNG keeps its
alpha as on the 1x page. Each piece's edge texels repeat 2 texels into the
gap toward the next piece, except at the twin's own edge
(`chrome_atlas::with_edge_gutter`), so a stretched piece (a colour swatch
from one white pixel) keeps its own edge and corners as the 1x page's
nearest pixels do. A twin is
built whenever the pack has pictures for its page, whatever the switch,
so switching needs no reload: about 80 MB for the main-menu page and
160 MB for the skirmish page, which the in-match menus keep.
`VERA20K_HD_DUMP_SHELL=<folder>` writes each piece the pack lacks as
`<hash>.srgba` (u16 width, u16 height, RGBA). Text, the menus' movies and
their backgrounds drawn from other textures are not pages of this kind.

## Ground materials

A 60x30 tile repeats every cell however far its picture is upscaled. A pack
with a `ground` folder draws the map's ground from seamless materials laid
over the whole map instead (`render::hd_ground`, `hd_ground.wgsl`), and the
tiles only say which material is where. The materials are placed by world
position and sampled at the window's resolution, so they stay sharp at every
zoom; below about 40% the original tiles take over. Where two materials meet,
the one that stands higher shows (grass blades over sand). Instances, Z, the
tiles' outline, map light and fog are the ordinary ground draw's. Water moves,
30 steps a second while some is on screen, by the machine's own clock.

- `plans_<name>.tsv`: one line for each tile, tab-separated: its hash (that of
  `terrain/<hash>.png`), `x`, `y`, `width` and `height` of its plan in
  `plans_<name>.png`, and up to four material names between commas. The
  fourth takes the weight the first three leave; after a `+` it instead
  grains the tile's own picture where that shows: by its light, not its
  colours, and faintly under `shallows`. Lines
  `!deep`, `!middle` and `!shallow`, a tab and `r,g,b` (0 to 1) set the
  water's colours. Of several lists, the one that knows the most tiles of the
  map is used.
- `plans_<name>.png` or lossless `plans_<name>.webp`: RGBA. R, G and B weigh the three materials, A is the
  shade over 2 (128 leaves the light alone). Weights that sum to less than 1
  leave the rest to the tile's own picture: kerbs, road paint, rocks. Three
  names are water. `sea`: the open sea covers that much of the ground.
  `shallows`: the tile's own picture of shallow water stays, and waves of
  that strength pass over it, with a thin wash near 0.3. `water`: the weight
  is a depth, 0 the beach and 1 the open sea, in the list's three colours.
The renderer loads up to two materials at a time. For more than eight
materials it starts at 1024×1024 to keep the texture array under 171 MiB.
The world scale stays the same.

- `<material>.png`: 2048x2048, seamless, 512x512 world pixels as the camera
  sees them; alpha is the height, for the edges between materials.
- `waves.png`: 1024x1024, seamless. R and G are the slopes of the sea along x
  and y, B its height (each over 6 deviations, around 0.5), A slow noise that
  varies the land.

A map loads only the materials its tiles name, on threads of their own, at
about 22 MB of video memory each; the tiles' pictures draw until they are in.
`VERA20K_HD_GROUND_TIME=<seconds>` holds the water still there; a capture holds
it at 0 unless this is `run`. Not in the browser build.

## Object pictures

A pack's `objects/<hash>.png`, named and sized as in `terrain`, goes before
the picture there. On overlays, trees and other terrain objects, craters and
high bridges it brings its own outline: its alpha cuts it out, with soft
edges, where a `terrain` picture is cut out as the 1x one is. A new tree
need not have the old one's steps, only its rectangle. What stores its depth
(trees, rocks, signs, bridge spans) is cut at half cover instead, with no
soft edge: the depth of a faint pixel would keep out what is drawn there
next, its own shadow, the tree behind or the next span, and leave a line of
bare ground. With an `objects` folder these pictures and the tiles' also draw
zoomed out, as far as the ground materials do, from up to four smaller levels
averaged as light, like the original pages' own.

High bridges have pictures only this way; `VERA20K_HD_DUMP_TERRAIN` writes
theirs too (`bridge` and `bridge_shadow` in `manifest.tsv`).

## HD sidebar

The sidebar and bottom command bar use the original artwork automatically.
Sidebar size and game zoom together determine the displayed size. At 100%
the game adds a little local contrast. At 150% it draws the original
art directly, without filtering. At 200% and above the frame, buttons and
build icons blend 60% of the original pixel colour with 40% of the xBR
result. The original lettering stays intact. HD Radar has its own setting
and keeps its 3x terrain grid at 150% without filtering the bars.

Other fractional sizes use the next whole scale, up to 4x or the GPU's
texture limit. The game caches the filtered art until its scale or the active
pack changes. Zooming the battlefield with the mouse wheel leaves the bars alone.

With HD art on, a matching picture in the pack's `sidebar` folder replaces
the filtered piece. Each `<hash>.png` is 4x the original size. The game
resamples it to the draw scale. The hash comes from `hd_art::frame_hash` of
the original size and RGBA. Missing pictures keep the pack's 40% xBR fallback.
At 100% game zoom, the pack draws Normal at 2x and Large at 3x, then halves
them. Extra Large draws at 2x and shows the pixels directly.
`VERA20K_HD_DUMP_SIDEBAR=<folder>` writes each piece the pack lacks as
`<hash>.rgba` for an offline upscaler.
