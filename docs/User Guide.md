# Landscape Post – User Guide

As of December 22, 2026 · In the app: *Help* menu (⌘?), which also offers “Help for” the station currently open.

Landscape Post replaces the classic workflow of culling, RAW development and layer work in separate apps with **one project
per image**. A project contains the frames of a series, their development, the layers with masks and the
layers for light and color. Everything stays editable until export: if you notice at the end that one focus frame
is too dark, change it in “Develop” and the finished image is recalculated.

The app guides you through the **stations** of a **workflow**. Switch with ⌘1, ⌘2 … or with the *Station* menu;
you can jump back at any time. Every variant has its own workflow (symbol to the left of the stations, or the menu
*Station → Workflow*):

- **Landscape** – all five stations (below), for series: focus, exposure, waves, panorama.
- **Single Image** – only *1 Cull → 2 Develop → 3 Export*. **Double-clicking an image in Cull** opens it directly
  in Develop this way; if a single-image variant already exists, that one is opened. Layers & masks, color balance,
  curve and levels are available here too, crop and export without combining.
- Later: **Macro**.

```
 1 Cull     →  2 Develop       →  3 Combine       →  4 Light & Color →  5 Export
 series,       one development    layers, masks,     local filters,     crop,
 stars         for all,           focus stack,       color, D&B, glow,  sharpen,
               match              stack, panorama    repair             formats
```

---

## Contents

1. [Quick start: from the shoot to the finished image](#1-quick-start-from-the-shoot-to-the-finished-image)
2. [Image view: zoom, pan, paint](#2-image-view-zoom-pan-paint)
3. [Sessions: storage and import](#3-sessions-storage-and-import)
4. [Station 1 – Cull](#4-station-1--cull)
5. [Station 2 – Develop](#5-station-2--develop)
6. [Station 3 – Combine](#6-station-3--combine)
7. [Station 4 – Light & Color](#7-station-4--light--color)
8. [Station 5 – Export](#8-station-5--export)
9. [Saving projects and undo](#9-saving-projects-and-undo)
10. [All keyboard shortcuts](#10-all-keyboard-shortcuts)
11. [Limits and tips](#11-limits-and-tips)

---

## 1. Quick start: from the shoot to the finished image

Example: a focus series from a tripod with a darker frame for the sky, as in *Drei Zinnen*.

1. **Cull the card** (⇧⌘K): insert the card, press Space for the single image view, rate with 1–5. The next image
   appears after each digit. 1 star means “do not import”.
   **Import** (⇧⌘I or the button at the top): choose *New Session* and enter event and location in the metadata
   template. The app creates the session, e.g. `Foto-050_2026-10-17_Drei Zinnen`, and copies the renamed RAWs
   directly to `Capture/`. The card stays unchanged.
2. If you prefer to create an empty session first: **New Session** (⌘N), then import into that session.
3. **Cull** (⌘1): the app groups related frames into series, such as “Focus Series · 6”. Go through them with the
   arrow keys, view them large with Space and assign stars with 1–5.
   At the top of the right series, click **“Create Variant”**.
4. **Develop** (⌘2): the “Default” preset is already set. Adjust exposure, highlights and shadows for the whole
   series. Then check the roles in the left sidebar (right-click › Role) and press **“Match All to Base”**.
5. **Combine** (⌘3): the station shows what will happen with the roles; click **“Build Layers”**. The app aligns the
   frames, sorts the focus series and calculates masks. Then work through **Next Steps** (e.g. paint in a wave,
   check focus masks with M) and compare the result with the base using Y.
6. **Light & Color** (⌘4): choose or create a layer under **Layers & Masks** (dragging Radial T, Gradient L or
   Brush B directly in the image creates one). The sliders below then only affect its mask.
   Special layers via **+**: *Dodge & Burn*, *Glow*, *Vignette* …
   Crop with **C** (or the crop symbol in the toolbar above the image), ↩ applies it; after that the view shows only
   the cropped area.
7. **Export** (⌘5): the preview shows the crop from Light & Color; without a crop it is set automatically to the valid
   area. Check recipes (e.g. *TIFF 16-bit* and *Web*), enter a subfolder for this run if needed and click
   **“Export”** (⌘E). The files end up in `Output/`; **Show in Finder** (⇧⌘R) opens them.
8. **Saving**: variants are saved automatically, as `Variants/NAME.landscape` in the session.

---

## 2. Image view: zoom, pan, paint

These controls apply to stations 2 to 5.

| Action | How |
|---|---|
| Zoom | Pinch with two fingers on the trackpad, or scroll wheel. The point under the pointer stays put. |
| 100% / Fit | Double-click in the image |
| Pan | Hand tool (H), or **hold Space** and drag, even while the brush is active |
| Brush | B; size with `[` and `]`, swap white/black with X |
| Rotate radial filter | Drag the handle on the stem above the ellipse, or rotate with two fingers on the trackpad (station 4) |

**Layout of all stations:** the image in the middle, **the tools on the right** (inspector), and on the left only what
navigates (folders in Cull, series in Develop). This is the same in all five stations. If you prefer the tools on the left,
turn on **View → Tools on the Left**: all stations are mirrored, including Cull.
Above the image, every station has the same **toolbar**: at the outer ends the switches for the left and right column
(⌥⌘L, ⌥⌘R), on the left the tools for the image (hand, brush …), on the right view, undo and the main action of the
station (*Build* in Combine). Right-click to customize it in every editing station.

**Turning elements on and off:** the **View** menu and the *Customize view* button on the right of the toolbar list
toolbar, left and right column, histogram, filmstrip and gallery with check marks. If the toolbar is off, bring it back
with the View menu.

**Position:** in the same places, *Toolbar Position* sets whether it sits at the **top**, **left** or **right** of the
image (at the side it shows symbols only), and *Filmstrip Position* whether the filmstrip is at the **bottom**, **left** or
**right**. Both apply to all editing stations.

**Your own tabs:** *View → Set Up Tabs and Tools …*, the same item in the *Customize view* button, or **…** on the
right of the tab bar opens the setup. Choose the column at the top, create a tab with **+**, give it a name and symbol,
move it with the arrows, close it with the trash symbol. Below, check or uncheck tools and drag to reorder them. The same
tool may appear in several tabs. Everything takes effect immediately and is remembered per station.

**Arranging tools** (the same in Develop, Combine, Light & Color and Export): right-click the header of a tool ›
*Hide*, *Move To* (other column, tab, new tab), *Move Up/Down*; or drag the header to another place. If there is no
column on one side at the moment, a drop area appears there while dragging. **View → Tools** shows and hides tools,
**View → Workspace** selects *Default*, *Laptop* (one column with tabs) or *Large Screen* (two columns) and saves your own
arrangements. When you switch, the app asks whether to save unsaved changes. The *All / Basic / Color / Detail* filter
above the tools only appears as long as the column has no tabs.

**Inspectors** are divided into sections. Clicking the header expands or collapses a section; the app remembers this. The
header contains symbol buttons for the section, such as ↺ to reset, and ⓘ with an explanation when you hover over it.

Most buttons and switches show only a **symbol**. Hold the pointer over one to see its name. The names in this guide
(e.g. “Fine Align”, “Straighten”, “Preserve Luminosity”) are these tooltips. Active switches have a blue background.

**Using the sliders:**

| Action | How |
|---|---|
| Change a value | drag the knob; clicking the track jumps there |
| Fine adjustment | hold ⌥ while dragging (ten times finer) |
| Type a value | click the number on the right, enter a value (comma or point), ↩; Esc cancels |
| Reset | double-click the name or the knob |

Sliders around zero show the zero point with a center mark and the deviation with a bright bar. Temperature, tint,
vibrance, saturation, HSL and color balance show in the track the color the slider shifts toward.

The brush settings (size, hardness, opacity) open with the button showing “… px · … %” in the toolbar. It also offers
quick choices such as *Hard (Focus)* and *Soft (Sky)*.

The preview works at a **working resolution** (up to 4096 px on the long edge, depending on the Mac). Export always uses the full
resolution.

**Language:** *Landscape Post → Settings …* (⌘,) sets the language: *Same as System*, *Deutsch* or *English*. The change
takes effect after a restart; the *Restart Now* button saves open variants and reopens the app. Names you have entered
yourself and names in existing projects stay as they are. Placeholders such as `{datum}` keep their German names in every
language; the English names work as well.

---

## 3. Sessions: storage and import

A **session** is a normal folder in the Finder for one trip or place:

```
Dolomites 2026-10/
├── Dolomites 2026-10.lpsession   control file (albums, favorites, naming)
├── Capture/                      RAWs, directly or in subfolders
├── Selects/                      the best photos (⌘J)
├── Variants/                     projects (.landscape)
├── Output/                       finished images
└── Trash/                        the session's trash
```

There is no catalog and no database. Everything can be viewed, moved and backed up in the Finder. Stars and color labels
are stored in XMP files next to the RAWs. Other photo apps read them too.

### Creating and opening a session

| Command | Key |
|---|---|
| New session | ⌘N |
| Open session (the `.lpsession` file or the folder) | ⌥⌘O |
| Cull a folder without a session, e.g. the card directly | ⇧⌘O |
| Recently opened sessions | *Session* menu or start screen |

On launch, the app reopens the last session. A session folder from another app with the same folder structure can be
opened directly: Landscape Post adopts its folders and creates its own control file next to it. The other app's data does
not change.

### Culling a card (⇧⌘K)

You cull the memory card before anything is copied. When you insert a card, a banner appears at the
top of the window: *Card “CARD 1” · 212 images · Cull*. *Cull Card* opens the inserted card (with several or none, the
app asks). The window is station 1 with all subfolders of `DCIM`, plus a bar at the top:

`Memory Card · Import: 2 ★ and up · 143 of 212 · 7.9 GB · [Import …]`

- **The card stays unchanged.** The app remembers the stars
  (`~/Library/Application Support/Landscape Post/Karten/`). If you insert the card again later, they are still there. On
  import they go into the XMP of the copies. Stars from the camera are used as the starting value.
- On the card there are only stars, no color labels.
- Rated images below the import limit are dimmed. Unrated ones stay bright but are not included with *2 ★ and up*.
- RAW and JPEG of the same image share their stars.
- A double-click shows the single image (there is nothing to edit on the card).
- **Already imported images** have a green check mark and do not count for the next import (*New Only*). The app remembers
  every copy, even if it was renamed. If you delete the copy, the image counts as new again.
- *Import …* opens the import sheet with this card as the source. If several images are selected, it offers *Only the n
  Selected* (like *From Selection*).

### Importing (⇧⌘I)

Import is available from every window, even without an open session.

| Field | Meaning |
|---|---|
| Source | Card (suggested when one with `DCIM` is inserted) or folder; subfolders are searched too |
| Stars | *All* or *n ★ and up*. From 2 ★, images with 1 star and unrated ones stay on the card. The XMP next to the RAW is read, otherwise the rating from the camera. |
| Files | All, RAW only or JPEG/TIFF/HEIF only |
| Import into | **New Session** or the open session |
| Primary destination | Folder in which new sessions are created. The app remembers it. You cannot import without a primary destination. |
| Session name | Template, e.g. `Foto-{iseq}_{datesortdash}_{event}` → `Foto-050_2026-10-03_Woodpecker`. The date is that of the first photo. If the folder already exists, `_2` is added. |
| Next import number | Value of `{iseq}`, increases by 1 after each import into a new session |
| Rename / Name | e.g. `Foto_{event}_{datesortdash}_{seqn}` → `Foto_Woodpecker_2026-10-03_0030.DNG` |
| Next number | Value of `{seqn}`, continues across all imports. Leading zeros set the number of digits (`0030`). RAW and JPEG of the same image get the same number. |
| Replace umlauts | ü → ue etc., only in folder and file names |
| Metadata template | Event, keywords, description, location, city, state, country, country code, photographer, copyright. Only checked fields are written to the XMP; ▼ shows recently used values. *Save …* / *Load …* for named templates. |
| New only | Skips whatever has been imported before (even if renamed); uses up no numbers |
| Eject card afterwards | Only with a card as the source; ejects it once everything is copied |
| Secondary destination | Creates the same session a second time, e.g. on the external SSD |
| Subfolder (open session only) | empty = directly in `Capture/` |
| Skip already imported (open session only) | Same name and same size in the destination → not copied again |

The preview shows the number of files, amount of data, session name, first and last file name, and warns about empty fields
(e.g. `{event}` without an event: the field is dropped together with its separator). The counters only advance when the
import has finished. The new session then opens in its own window.

The app writes the stars, the template fields and the original file name (`PreservedFileName`) to the XMP of every copy.
Other photo apps read these.

**Presets** save and load all settings of the sheet including the metadata template under a name, e.g. “Birds” or
“Dolomites Trip”. The counters continue independently.

On **export** (station 5), the app writes event, location, keywords, photographer, copyright and capture time to the
finished file. The values come from the XMP of the variant's first frame, missing ones from the session's last import.

**Variables …** shows all placeholders. The German and English names mean the same thing; upper and lower
case do not matter:

| German | English | Value |
|---|---|---|
| `{original}` | `{filenamebase}` | original name without extension |
| `{datum}` | `{datesortdash}` | capture date YYYY-MM-DD |
| `{datumkurz}` | `{datesort}` | YYYYMMDD |
| `{jahr}` `{monat}` `{tag}` | `{year4}` `{month0}` `{day0}` | year, month, day |
| `{zeit}` | `{timesort}` | HHMMSS |
| `{nr}` | `{seqn}` | image counter across all imports |
| `{importnr}` | `{iseq}` | import counter |
| `{bildnr}` | `{frame}` | last four digits of the camera's file name |
| `{event}` `{stadt}` `{ort}` `{region}` `{land}` | `{event}` `{city}` `{location}` `{state}` `{country}` | fields of the metadata template |
| `{zähler}` `{session}` `{variante}` `{format}` `{rezept}` | | running number in the folder, session, variant, export format, export recipe |

### Sidebar in station 1

- **Photos, Selects, Variants, Output, Trash**: the folders of the session. A click shows their images.
- **Albums**: virtual collections. Images are only linked, not moved, and one image can be in several albums. New album
  from the selection: ⇧⌘N.
- **Smart Albums**: saved searches, e.g. “≥ 4 ★”, “Green”, “Rejected” (⌥⌘N). The default template comes with *Picks 4+*,
  *Green*, *Yellow – maybe* and *Rejected*.
- **Favorites**: further folders, including ones outside the session, e.g. `~/Pictures/Camera Import`.
- **Series**: the detected series of the folder shown. A click selects all frames of the series.

### Moving files

| Command | Key / place |
|---|---|
| Move to *Selects* | ⌘J |
| Move to the session trash | ⌘⌫ |
| Restore from the trash (to the original place) | *Session* menu or right-click in the trash |
| Empty the trash (files go to the macOS Trash) | right-click *Trash* |
| To another folder, to an album | right-click the image |
| Set a folder as capture, selects or output folder, create a subfolder | right-click the folder |
| Reload after changes in the Finder | ⌘R |

XMP files move along with their images. Albums and projects find moved RAWs again. File moves can **not** be undone with
⌘Z. That is what the trash is for.

---

## 4. Station 1 – Cull

The grid shows the photos grouped by **series**. The app detects series by capture time, lens, focal length and image
comparison, and distinguishes *Focus Series*, *Exposure Series*, *Burst / Stack* and *Single Image*.

| Key | Effect |
|---|---|
| 1–5 | stars, then on to the next image |
| 0 | remove stars, next |
| X | reject, next |
| 6 / 7 / 8 / 9 | color label red / yellow / green / blue (does not advance) |
| Space or ↩ | single image on / off |
| Z | in single image view, 100% on / off (also double-click in the image, then at the clicked spot); JPEG first, then RAW |
| Esc | 100% off, then single image off |
| Double-click | open the image as a single image in Develop (on the card: show the single image) |
| ← → | previous / next photo |
| ↑ ↓ | one row (5 images) up / down, one image in single image view |
| ⇧ + arrow key | extend the selection |

**Advance After Rating** (bottom right, on) jumps to the next image after each digit.
If several images are selected, all of them get the stars and the view stays where it is. If it is off, pressing the same
digit a second time removes the stars.

**Single image:** the filmstrip with stars on the left, the embedded JPEG of the RAW in the middle, stars, name and
“6 of 66” at the bottom. The app preloads the images before and after so that switching is instant. 100% immediately shows
the embedded JPEG at full size and shortly afterwards the developed RAW (“RAW” note at the top
left). If no image is selected, the digits start with the first image.

At the top of the sidebar, **Filter** filters by stars (≥ 1 ★ … ≥ 5 ★) or shows only rejected images. On the right are a
histogram, the shooting data (camera, lens, exposure, size, program, focus mode, white balance) and clickable stars and
labels.

### Creating a variant

- **“Create Variant”** in the header of a series takes all frames of the series with suggested roles.
- **“Variant from Selection (n)”** at the bottom right takes the marked photos, also from different series.
- **Right-click › “Edit as Single Image”** creates a variant from a single photo.
- **Right-click › “Combine (n Frames)”** creates a variant from the selected photos (at least two) with the chosen merge
  method right away: panorama, focus stacking, exposure bracket, HDR, stack, moments, Milky Way, time blend or
  **“Montage – This Image as Background”**. The photo you clicked becomes the base. The app switches to *Combine* and
  builds the layers immediately.

In a session, the variant gets a name and is stored in `Variants/` without asking. The *Variants* view in the sidebar lists
all variants; a double-click opens one.

---

## 5. Station 2 – Develop

Here you create **one** development for the whole series.

### Layout

- **Left:** the series. The symbol shows the role of each frame. An orange number means that the frame was matched
  (exposure deviation in EV).
- **Middle:** the preview of the selected frame. **100%** in the toolbar switches to full resolution to judge sharpness.
- **Right:** the sliders. **Double-clicking the name of a slider** resets it. The sidebar is the same as in Light & Color
  (see chapter 7): **Layers & Masks** is at the top; as long as **Background** is selected there, the sliders apply to the
  whole series.
- **Layers on the frame:** here the layers belong to the **selected frame** (the same tool as in Light & Color, only
  earlier in the workflow). They affect this one frame before it is combined – for example, darken the sky of one exposure
  before it goes into the exposure series. For a single image without combining, you can do everything in Develop. Frames
  with layers have a layer symbol in the filmstrip. The layers in Light & Color are a separate list and affect the finished
  composite.
- **Gallery (G):** while editing (Develop, Light & Color), **G** shows the session images from the filmstrip as a grid over
  the image area (also with the grid symbol in the filmstrip). A click edits the image and
  the gallery stays open; **double-click**, **G**, **↩** or **Esc** return to the image. Arrow keys browse, **+ −** change
  the size, **8 7 6** set the status, ⌘-/⇧-click marks images for *Apply Adjustments* as in the filmstrip.

### Sliders

| Group | Sliders |
|---|---|
| Preset | *Default* (clarity 10, dehaze 5, sharpening 50/1.0/35/40, blue luminance −35, blue saturation −10) or *Neutral* |
| White Balance | Temperature, Tint (double-click = as shot) |
| Exposure | Exposure, Contrast, Highlights, Shadows, Whites, Blacks (preset menu in the header) |
| Presence | Clarity, Dehaze, Vibrance, Saturation |
| Color Mixer (HSL) | hue / saturation / luminance for eight color ranges |
| Sharpening (background or layer) | Amount, Radius, Detail, Masking. Dragging *Masking* shows the mask: white is sharpened, black is not. The sky should be black. |
| Optics and Noise | Lens Correction, Vignette, Noise Reduction |
| Color Balance, Curve, Levels | on the background: affect the whole image (after combining) |

Rules of thumb: no global contrast, never structure, clarity ≈ 10, dehaze ≈ 5, no saturation, rather warmer in the
morning.

### Roles

Right-click a frame › **Role**. The roles determine what station 3 makes of them:

| Role | Meaning |
|---|---|
| Base (Near Focus / Day) | bottom layer, fully visible; exactly one per project |
| Focus Step | further frame of the focus series |
| Exposure (Sky) | different (usually darker) exposure, blended in with a sky mask |
| Water, Wave | moments for the Moment Brush |
| Sunstar | frame at f/16–f/22 for the star |
| Stars | night frame for the sky |
| Stack | merged with the other stack frames into **one** layer (average, median, maximum, HDR) |
| Panorama Part | stitched into a panorama |
| Image Element (Montage) | not aligned but cut out and placed freely (see *Montage* in chapter 6) |
| Do Not Use | stays in the project but not in the image |

The app suggests roles. You usually have to set **waves and panorama parts** yourself.

### This Frame Only / Matching

At the bottom right are exposure, highlights and shadows **for the selected frame only**. **“Match All to Base”** sets these
three values automatically for all other frames so that they fit the base. Darker sky exposures keep their highlights.
Clarity, dehaze, sharpness and optics are deliberately linked for the whole series so that no jumps appear when blending.

### Transferring adjustments to other images (⇧⌘C / ⇧⌘V)

**⇧⌘C** (Edit → Copy Adjustments, or the button in the toolbar) remembers the settings of the open image.
Then go to the next image with → and press **⇧⌘V** – done. If several images should get the same settings, mark them in the
session filmstrip first with **⌘-click** (individually) or **⇧-click** (all up to the open image); ⇧⌘V then affects the open
image and all marked ones. In Cull, ⇧⌘V affects the selected images. Images without a variant automatically get a
single-image variant.

The small arrow next to the apply button shows what is transferred: one check mark each for white balance, exposure,
presence, color mixer, color balance, curve, levels, sharpening, optics and crop, and for every layer (with its painted mask;
layers are added on top). When you copy, everything that was changed in the image is checked automatically – except crop and
repair layers, because they depend on this exact composition. “All”, “None” and “Changed” reset the check marks. On the open
image, applying can be undone with ⌘Z.

---

## 6. Station 3 – Combine

Here the series becomes a stack of layers with masks.

### Choosing the merge method

At the top of the tool column you always see **how the frames become one image** (the *Merge Method* tool):

| Merge method | When |
|---|---|
| Stitch Panorama | different sections side by side |
| Focus Stacking | same framing, different focus planes |
| Exposure Bracket (Sky) | same framing, darker frames for the sky |
| HDR (Merge Exposure Bracket) | same framing, merged into one high-contrast image before development |
| Merge Stack | many frames into one layer (average, median, maximum, HDR) |
| Paint In Moments (Waves) | same framing, different waves |
| Milky Way (Sky + Foreground) | night sky from a tripod: several star frames, foreground averaged or light-painted |
| Time Blend & Time Slices | same framing from day to night |
| Montage (Insert Image Element) | different subjects: put a subject from another frame (e.g. a ship) into the base |
| Mixed (Individual Roles) | appears when different roles are assigned in station 2 (e.g. focus + sky + stars) |

Your choice sets the roles of all frames in use; the base stays the base. If layers have already been built, the app asks and
then rebuilds (painted masks are lost, ⌘Z restores the roles).

When you create a project, the app checks the image content to see whether the frames show different sections, and then
chooses *Panorama*. From the EXIF data alone, a panorama series looks like a focus series. If a project is set differently
anyway, a note with the button **“Choose Panorama”** appears below the merge method.

### Building layers

Before the first build, the station shows **what will happen with the chosen merge method** (e.g. “4 moments become layers
with an empty mask”).

**“Build Layers”** or **“Build”** in the toolbar does the following:

- develop and align all frames,
- sort the focus series by angle of view (widest angle = focused at the front = base),
- calculate masks for the focus stack,
- suggest a sky mask for sky exposures: of several darker frames, only the brightest one whose sky is not blown out gets the
  sky; treetops along the edge are left out. If the sky selection does not detect the sky reliably (e.g. orange glow at
  sunrise), the previous rule applies: bright areas connected to the top edge (spray and foam stay out),
- give the star frame the sky as its mask,
- merge stacks and panoramas,
- set the order: waves above the base, sky above them, sunstar and stars on top.

A second “Build” (“Rebuild”) recalculates everything, and **painted masks are lost**. That is why the app asks first. The log
of the last build is under *Next Steps*.

**Important:** waves, water and stacks get an **empty mask**. After building, the result therefore looks like the base at
first; you paint in the areas you want yourself.

### Next Steps

A list of what is left to do for this project, such as “Paint in the wave” or “Check the focus masks”. Finished items get a
green check mark; clicking a line selects the matching layer.

### Layer list

The front layer is at the top. Each row shows the frame, a **mask preview** (white = visible) and, in a third line, whether
the layer is visible in the result at all: *fully visible*, *visible on 12 % of the image* or, in orange, *not painted in yet –
invisible in the image*. What the selected layer is for is written above its settings. The eye hides a layer. Below the list
are the name, purpose and settings of the selected layer.

**Role** (in the *Layer* section of the selected layer): defines what the layer does – focus step, exposure (sky), water,
wave, sunstar, stars, image element or do not use. After a change, the layers are rebuilt immediately; painted masks of the
other layers are kept, ⌘Z restores the old role. There is no need to go back to Develop.

**Adding images:** Combine also has the session filmstrip (bottom, left or right, as in Develop). Drag an image from the
filmstrip, the gallery or the Finder onto the tool column – a blue frame shows the target – to add it as a new layer. The
layers are rebuilt and the new layer is selected. If images are marked in the filmstrip with ⌘-click and you drag one of
them, all marked ones come along. New frames get the role of the chosen merge method (so *Image Element* in a montage); with
*Mixed*, the app suggests it based on exposure. Painted masks of existing layers are kept, ⌘Z undoes the addition. A simple
click in the filmstrip, however, opens the image on its own in Develop.

Further settings of the selected layer:

| Setting | Purpose |
|---|---|
| Opacity, Blend Mode | Normal, Difference, Lighten, Darken |
| Mask: White / Black / Invert | fill or invert the mask |
| Automatic: Sky / Foreground | sky of the base as mask (like *Select › Sky*), or everything except the sky |
| Order: Move Up / Move Down | |
| Insert Sunstar | only with the role *Sunstar*, see below |
| Refine Mask | Black Point, White Point, Density, Contract/Expand, Feather. A positive value for *Contract* makes the mask smaller and helps against bright fringes. |
| Curve of This Layer | tone curve that affects only this layer (like a clipping mask), with eyedropper |
| Align Locally | warps the layer where it is visible until it fits the image below (replaces manual *Warp* for a near foreground) |
| Fine Align | measures the residual offset to the image below with subpixel precision |

### Views

Choose the view in the bar **below the image**; next to it, one sentence says what you are currently seeing.

| Key | View |
|---|---|
| | **Result**: all visible layers together |
| Y | **Before**: only the base, for comparison with the result |
| M | **Mask Red** (red = the layer has no effect here) on and off; **⌥M** shows it in black and white |
| D | **Difference** to the layer below: an offset appears as bright edges |
| Q | **Layer Alone**: the selected layer without its mask |

**Darkened, hatched border:** at least one aligned layer does not reach that far, and without darkening the base would show
through as a brighter or darker frame. This border is dropped by the automatic crop in station 5; the bar tells you how much
of the image remains.

### Checking the alignment and adjusting it by hand (A)

**A** or the *Align* button in the toolbar switches the view:

- **Filmstrip** at the top: all frames of the variant. The base is the reference; each layer shows a traffic light and the
  residual offset (“→ Base · up to 3.2 px”): green up to 1.5 px, yellow up to 4 px, red above that, gray = too little
  structure to measure. A click selects the layer.
  - The **check mark** adds a frame to the variant or takes it out. The layers are rebuilt immediately; painted masks and
    settings of the other layers are kept (focus masks are recalculated). A frame that is added again gets its former role.
  - **Add Frame …** (last card) brings further images into the variant, like dragging them into the layer list: they get the
    role of the chosen merge method; with *Mixed* it follows from the exposure (clearly darker or brighter than the base =
    *Exposure (Sky)*, otherwise *Focus Step*).
- **Compare** in the bar below the image:

  | Compare | What you see |
  |---|---|
  | *Edges* | base green, layer magenta – aligned edges turn white, an offset shows double edges |
  | *Difference* | black = aligned, bright = offset |
  | *Blend* | both on top of each other, slider next to it |
  | *Blink* | Y switches base ↔ layer, an offset jumps |
  | *Split* | base on the left, layer on the right, drag the slider |

  The exposure of the layer is matched for this; *Edges* and *Difference* do not depend on brightness.
- **Loupes** on the right: 1:1 details at the corners and in the center. Clicking in the image sets your own check point (e.g.
  on the horizon), which appears as a sixth loupe.
- **Residuals** overlays the measurement as colored fields: that is where it does not fit.

**Automatic | Manual** (bar below the image or the *Align* section) applies per layer. In *Manual* mode, a yellow outline with
corner handles lies over the image:

- drag inside = move, outside = rotate, at a corner = scale, **⌘ + corner** = only this corner (perspective);
- exact values: *Move X/Y*, *Rotation*, *Scale*; arrow keys move in 1 px steps (⇧ 10 px, ⌥ ¼ px);
- *Rebuild* leaves manually aligned layers alone as long as the base stays the same.

**Match points** (button in the bar, only with *Manual*): first click a distinctive spot in the **base** (the view shows the
base for this), then the same spot in the **layer** (the view switches to the layer; the *Base* and *Layer* loupes show both
images at that spot). The second click snaps to the exact point by image comparison, even if it is a good 100 px off. The app
calculates the position from all pairs:

| Pairs | Position |
|---|---|
| 1 | move |
| 2–3 | move, rotate, scale |
| 4 and more | plus perspective |

Esc cancels a half-finished match point. You can remove the last or all match points. In the image: base green, layer red –
after the calculation they lie on top of each other (green dot in the red ring).

**Automatic from Here**: measures the residual offset at the current manual position and compensates for it – roughly by hand,
precisely by the app.

Afterwards, have the focus masks recalculated (*Rebuild*), because they depend on the position.

### Painting masks

- **B** = brush, **H** = hand, **X** swaps *Reveal* (white) and *Hide* (black); the toolbar shows which one is active. The
  brush does not paint on the base (it has no mask).
- `[` `]` change the size.
- Paint **hard** for focus edges (*Hard (Focus)*), **soft** for sky transitions (*Soft (Sky)*).
- **Arrow keys** move the selected layer by 1 px, by 10 px with ⇧, by ¼ px with ⌥. Then check with D.

### Montage: insert an image element

For subjects from **different** photos, e.g. a ship from a second image between the palm trees.

1. In Cull, select both photos, right-click the **background** › *Combine* › **“Montage – This Image as Background”**. (Or, in
   an existing variant, choose the merge method *Montage*, drag the image into the layer list or give a layer the role *Image
   Element*.)
2. When building, the image element is **not aligned** but placed in the image whole and centered. Vision cuts out the main
   subject; for small subjects on a large area (a ship on the sea), the app first searches the most conspicuous spots. The log
   says *Subject cut out* or *No subject detected*.
3. Choose the layer › **Place** (Move tool) and drag in the image: inside = move, at a corner = scale, outside = rotate. Exact
   values are below (Move X/Y, rotation up to ±180°, scale 2–200%).
4. Whatever should be in front of the element (e.g. a palm trunk): paint it out in the mask with a **black brush**.

| Setting | Effect |
|---|---|
| Cut Out Subject | on: only the detected subject; off: the whole frame |
| Cut Out Again | searches for the subject again (e.g. after changing the development) |

The cutout is stored in the coordinates of the frame and follows when you move and scale; the layer mask stays fixed in the
image. *Rebuild* keeps the position. The app does **not** match brightness and color: use the layer curve or *This Frame Only*
in Develop. Wakes or shadows outside the detected subject are missing too; turn off *Cut Out Subject* then and paint the edge
with a soft brush.

### Recipes

**Focus series.** Build, then check each focus layer with *Mask Red* (M). Where the wrong frame is shown as sharp, correct it
with a hard brush. With a near foreground (11–14 mm) and double edges, first **Align Locally**, then check with D.

**Exposure bracket for the sky.** The darker frame gets the role *Exposure (Sky)*. After building, it is on top with a sky mask.
With several darker frames, only one has the sky mask; the others have a black mask for painting in. If a bright fringe remains
at the horizon:
1. drag *Refine Mask › Contract* into the plus range,
2. or *Curve of This Layer*: click the fringe with the eyedropper and raise or lower the point until no transition is visible,
3. or in station 4, *Repair* in the mode *Clone: Darken*.

**Waves and moments (seascape).** Frames with the role *Wave* or *Water* appear at the bottom in the **Paint In Moments** strip.
Click a moment: the layer is selected and the soft white brush is active. Then paint in the wave you want. Each card shows
whether and how much of this moment has been painted in. If the **Moment Brush** is on in the toolbar, the layers above give way
at that spot automatically so that the chosen moment becomes visible. Q shows the frame alone.

**Stack (simulated long exposure).** All frames with the role *Stack* become one layer. Choose the mode:

| Mode | Effect |
|---|---|
| Average | water turns soft |
| Median | like average, but outliers (gulls, people, single splashes) disappear |
| Maximum | brightest value per pixel: foam trails accumulate |
| HDR | exposure bracket into one image with a wide range, see below |

Each frame can be switched off and on individually in the list; the image is recalculated immediately. If the project consists
only of the stack, the stack is the base. Otherwise it lies over the base with a black mask and is painted in.

**HDR.** Build an exposure bracket (3–5 frames, 1–2 stops apart) with the role *Stack*. With different exposures, the app
suggests the *HDR* mode itself. Then, in station 2, lower the highlights and raise the shadows. Works best with RAW files.

**Sunstar.** The f/22 frame gets the role *Sunstar*. In station 3, choose the layer and **“Insert Sunstar”**: the mask turns
black, a soft circle around the sun turns white, and the layer is fine-aligned there automatically.

**Stars / a different sky.** The frame with the role *Stars* gets the sky of the base as its mask when building. For another
layer: choose the layer and **Automatic › Sky**. If, conversely, the foreground should go over the stars, use **Foreground**.
Adjust edges with *Refine Mask*. Noise reduction happens in station 4 (*Star Denoise*).

**Milky Way.** Several frames from a tripod with the same exposure (e.g. 6 × 13 s, f/1.8, ISO 3200), optionally plus one frame
with a light-painted or longer-exposed foreground. When creating the variant, the app detects night series itself (all frames
≥ 4 s): the most frequent exposure gets the role *Stars*, frames exposed longer the role *Base* (foreground). Building works as in
*Starry Landscape Stacker*:

1. The stars are located in the middle frame; where there are stars, there is sky. This gives a **sky mask** whose edge follows
   trees, summit crosses and ridges pixel by pixel (even above the light domes of towns).
2. Each frame is **aligned to the stars** (the earth keeps turning between the frames); typical residual error 0.1 px.
3. **Sky:** the frames are stacked in the mode *No Outliers*: an average that drops satellites, airplanes and meteors. Each frame
   only counts with its sky, so there is no dark fringe above the horizon.
4. **Foreground:** the frame with the role *Base*. If there is none, the app checks whether one of the frames is light-painted
   (much brighter at the bottom, same sky) and uses that one. Otherwise all frames are averaged without alignment (less noise in
   the foreground).
5. **Foreground from a different time** (e.g. blue hour, more than 2 min or more than 1 stop of difference): the app aligns it
   using the horizon line (or by image comparison if the stars do not give a reliable horizon), uses the frame's own sky mask for a
   twilight frame and contracts the mask slightly against dark fringes (*Refine Mask › Contract*, adjustable).

Then: check the horizon with *Mask Red*; deselect frames with clouds or flaws in the stack. In station 2, choose **“Milky Way”**
under *Exposure › Preset* (cool white balance against the orange stray light, brightened, protected highlights, more clarity and
dehaze) and adjust the exposure. In station 4, masks set to “Sky” automatically use the sky mask from station 3, for example for
*Star Denoise* or to develop the sky separately from the foreground. Two special layers for night images (Layers › +):

- **Light Pollution:** estimates the sky background as a smooth surface (stars and bright parts of the Milky Way do not count) and
  subtracts it, like GradientXTerminator. *Remove Gradient* (default 80%; 100% often looks unnatural at the horizon), *Remove Color
  Cast* (neutral gray), *Fineness* Plane / Curved / Free. It only darkens. Best as the first layer. Compensate strong lens
  vignetting beforehand in station 2 with *Vignette* (positive).
- **Star Reduction:** star mask + minimum filter; *Effect*, *Star Size* (px at full resolution), *Sensitivity*. The
  preview calculates proportionally at working size; the result in the export is slightly more pronounced.

**Panorama.** All partial frames get the role *Panorama Part* in station 2. When building, the app stitches them itself: it finds
the overlaps, places the seams in the middle and blends softly. Projection:

- **Spherical** (default): with a lot of sky and a near foreground,
- **Cylindrical**: verticals stay vertical, for wide panoramas.

Station 5 crops automatically; the aspect ratio is free there. Focus stacks per position work like this: first stack one project
per position and export it as TIFF, then build the panorama from the TIFFs.

---

## 7. Station 4 – Light & Color

The layer list is at the top right, below it **always the same tools in the
same place**: white balance, exposure, presence, color mixer, color balance, curve, levels, sharpening, optics. The tools affect
the **selected layer**. There is no separate area for local adjustments.

- **Background** selected: the sliders change the development of the series (as in station 2). Color balance, curve and levels
  affect the whole composite.
- **Adjustment layer** selected: the same sliders only take effect within its mask – including color mixer and sharpening. On a
  layer, *Optics and Noise* shows **Noise Reduction** and **Color Noise**; lens correction and vignette are only available on the
  background.
- **Special layer** selected (Dodge & Burn, Glow …): its own panel appears below the list, the other tools are grayed out.

### Toolbar and crop

Above the image, Develop and Light & Color have a **toolbar**: on the left the tools for the
image and the brush, then **Crop** (C) and **Straighten** (R); on the right mask view, clipping, before/after, before/after with
slider, *Full Resolution* in Develop, and undo/redo.
**Right-click** the bar or an item (or View → Toolbar Items) to show and hide items, move them left/right or reset. The bar belongs
to the workspace and is remembered per station.
The same works in **Combine** and **Export**. There are items that are off at first: in Combine *Before/After*, *Mask as Overlay*,
*Difference to Layer Below* and *Frame Alone*, in Export *Undo* and *Redo*. The *Moment Brush* only appears if the image has wave or
water frames.

The crop applies to the **finished image**: in the *Landscape* workflow in Light & Color (on the composite), in the *Single Image*
workflow in Develop. It is locked on the individual frames of a series before combining. While the tool is active, the view shows
the whole image with a frame and the bar shows its settings; **↩**, **Esc**, **Done** or another tool ends it. After that the view
shows only the rotated crop, and brush, gradient and radial continue to work inside it. The export uses it unchanged. The crop is
also available as a tool for a column (View → Tools → Crop).

Without a crop, the tool suggests the **valid area** on a composite, the largest rectangle that contains image in all layers.

| Setting | Effect |
|---|---|
| Aspect Ratio | Original, Free, 3 : 2, 4 : 5, 1 : 1, 16 : 9 |
| Crop Automatically | to the valid area in the chosen aspect ratio |
| Rotate | ±20°; the crop stays as large as possible, without empty corners |
| **Straighten** (R) | drag a line along the horizon or a vertical edge in the image; the image is rotated straight |
| Double-click the angle | reset the rotation |
| No Crop | whole image |
| Smaller / Larger | only in the crop tool of the column |

In the image: the frame is always upright, a rotated image turns beneath it. Outside, the image is darkened;
the rule-of-thirds grid appears while dragging. The pointer shows what a click does.

| In the image | Effect |
|---|---|
| **Drag a corner** | change the size (a fixed aspect ratio is kept) |
| **Drag an edge** | only with *Free*: move one side |
| **Drag inside** | move the crop; it slides along the edge of the valid area |
| **Drag outside** or **⌘ + drag** | rotate the image (the frame stays put, gets smaller if needed); with ⇧ in 0.1° steps |
| **⇧ + click and drag** | draw a new crop (without a crop, dragging is enough) |
| **⇧** while resizing | with *Free*, keep the current ratio |
| **⌥** while resizing | around the center |
| **Space + drag** | pan the view |

It cannot go beyond the valid area.

### Layers & Masks

| Element | Effect |
|---|---|
| Tool row | Hand (H), Paint Mask (B), Erase Mask (E), Gradient (L), Radial (T), Color Range (I), Select Object (W), Heal (Q). The **eraser** removes the effect of the selected layer: click the layer in the list first. There is nothing to erase on the background. **Painting** on a layer that is not empty brings back what was erased; paint freely on an empty layer or with *Mask → Painted Only*. If a tool cannot do anything on the selected layer, the reason is shown in orange above the image |
| Cloud | new layer with an automatic mask: *Sky*, *Everything Except Sky*, *Animal / Subject* or *Background (Everything Except Subject)* |
| **+** | new empty adjustment layer (paint first), new filled adjustment layer (whole image), repair layer, new group; *Adjustment and Fill Layers* (hue/saturation, black & white, gradient map, solid color); *Landscape* (Dodge & Burn, Glow, Vignette …) |
| ↑ ↓ · folder · duplicate · **−** | bring forward / send backward (within the group), into a new group (⌘G), copy (group with contents), delete (group with contents) |
| Check mark | layer on/off |
| Mask symbol | type of mask (orange = inverted) |
| Double-click the name | rename; right-click: Rename, Duplicate, Duplicate and Invert Mask, Into New Group, Ungroup or Remove from Group (⇧⌘G), Move to Group, Delete |
| Arrow in front of a group | expand and collapse; the layers of the group are indented below it |
| **Layer** menu | all layer commands: new layer/group, Into New Group ⌘G, Ungroup ⇧⌘G, Duplicate, Delete, Bring Forward ⌥⌘↑, Send Backward ⌥⌘↓, Select Background; only active in Develop and Light & Color |
| Opacity, Blend Mode | 26 blend modes in sections: Normal · Darken, Multiply, Color/Linear Burn, Darker Color · Lighten, Screen, Color/Linear Dodge, Lighter Color · Overlay, Soft/Hard/Vivid/Linear Light, Pin Light, Hard Mix · Difference, Exclusion, Subtract, Divide · Hue, Saturation, Color, Luminosity. If it differs from the default, it is shown on the right of the layer row |
| **Mask** | invert, whole image, painted only, fill/clear/remove painted mask, sky / everything except sky, animal / everything except subject, foreground only / background only (AI depth), duplicate and invert. **Invert** is always the exact opposite of the visible mask, also with sky, animal and ranges |
| **Refine …** | **Density** (at 50%, black in the mask turns gray), feather and rotation (radial), luminance range, depth mask, color range, each with *Intersect* or *Subtract* |
| Blend If symbol | Blend If: *This Layer* and *Underlying Layer*, for **gray, red, green and blue** (dot = channel adjusted; all adjusted channels act together); split sliders by dragging inward |

**Select Object (W):** clicking a mountain, tree, rock or water creates a mask exactly around this object (AI model SAM 2.1).
Further clicks add more, **⌥-click** excludes a spot, **⇧-click** starts over. If no layer is selected, a new one is created;
otherwise the selection replaces the painted mask of the selected layer (together with radial or gradient, both take effect).
**Dragging** draws a box around the object and starts a new selection; this often captures large objects such as a whole mountain
right away, and clicks refine it afterwards. The points you set (green = added, red = excluded) and the box stay visible while the
tool is active. You can then touch up the mask with brush and eraser. Every click can be undone with ⌘Z. The first time, the app
downloads the model (90 MB, once); the first click on an image takes just under a second, every further one is instant.

**Depth mask from brightness or AI depth:** under *Refine …* → *Depth Mask*, the left switch chooses the source. *From Brightness*
is the classic luminance mask (shadows/highlights). *AI Depth* estimates real distance with the model Depth Anything V2: **Near**
selects the foreground, **Far** the background and sky; the black and white points define where the transition lies. A faster way is
*Mask → Foreground Only (AI Depth)* or *Background Only (AI Depth)*. The first time, the app downloads the model (48 MB, once, to
`~/Library/Application Support/Landscape Post/Modelle`). The edge is refined on the image; paint fine details such as single branches
with the brush.

**Groups:** the layers of a group are first combined with each other; the group then blends the
result with its own **mask, opacity, blend mode and Blend If**. One single mask can control several layers this way (e.g. radial over
exposure + color balance + gradient map), or a group on *Soft Light* intensifies a whole look. With a group selected, brush, gradient
and radial edit the mask of the group; new layers from **+** go into the group at the top. Groups can be nested; the check mark turns
off the group with its contents. Inside a group, the eyedropper (color range, curve point) measures the image within the group.

**Adjustment and fill layers** (own panel below the list):

| Layer | Sliders |
|---|---|
| Hue/Saturation | hue (±180°), saturation, brightness; **Colorize** tints in one color (hue 0–360°, saturation) |
| Black & White | reds, yellows, greens, cyans, blues, magentas (−200…300%), presets (Default, High Contrast Blue, Red/Yellow Filter, Infrared, Darker) |
| Gradient Map | shadow, midtone and highlight color, position of the middle, reverse; presets Black & White, Teal & Orange, Warm, Cool, Sunset. Starts on *Soft Light* 50% |
| Solid Color | one color; starts on *Soft Light* 40% (warm light), with *Color* as a color filter, *Multiply* for darkening |

**Painting on the background automatically creates a new layer**: brush → empty layer, gradient or radial →
filled layer with this shape, heal → repair layer. On a selected layer, a new gradient or radial replaces its shape if you drag next
to the handles.

**Handles:** radial and gradient show small knobs with arrows; under the pointer they become colored and the pointer shows a hand or
double arrow. Radial: the center (four arrows) moves, the knobs on the edge change width or height (⇧ = both equally). The circular
arrow on the stem above the ellipse rotates it (⇧ = in 15° steps), or use two fingers on the trackpad. The dashed inner ellipse shows
where the transition begins: full effect inside, fading out toward the outer edge; its knob (diagonally at the top right) makes the
transition wider or narrower (= *Feather*). A newly drawn ellipse starts unrotated. Gradient: solid line = full effect, dashed =
none; their knobs move the start or end, the middle knob the whole gradient. Glow: center and one knob for the radius.

**Show Mask Automatically** (arrow next to the mask symbol at the top of the panel):

| Setting | Behavior |
|---|---|
| **While Masking** (default) | painting, erasing, gradient, radial, color range, *Mask*, *Refine …* and Blend If show the red overlay; as soon as you use a slider or button it disappears so that you can judge the image (if turned on with M, it comes back afterwards) |
| **Always** | overlay as long as a layer is selected; briefly gone while you use the sliders |
| **Never (Only with M)** | only by hand |

Here red shows **where the layer takes effect** (in Combine, the reverse display still applies: red = protected). A mere click
without dragging with gradient or radial does not change the shape.

**M** turns the mask of the selected layer **on and off**, **⌥M** shows it in black and white. Turned on this way it stays on, even when
you change layers, until M turns it off again. While you use a slider, it steps back so that you can see the change, and returns shortly
after you let go. **Y** shows before/after, **J** the clipping warning.
**⌥Y** splits the image with a **slider**: before on the left, after on the right; drag the line with the mouse; zooming, panning and
painting keep working. In Develop, “before” is the unedited frame (white balance as shot, all sliders at zero, not matched, without
layers; only the lens correction stays as set), in Light & Color the composite without layers.

### Sharpening and noise reduction per layer

For wildlife shots with high ISO: create *Background (Everything Except Subject)* in the cloud menu and set noise reduction to about 40
and color noise to about 50 under *Optics and Noise*. Then create *Animal / Subject* and set the amount to 30–50 under *Sharpening*,
*Masking* around 30. Judge both at 100%; zoomed out it is hardly visible. From about 80, plumage looks waxy. The sharpening of the layer
is added to the sharpening of the background. The wildlife looks already include both.

### Looks

The **Looks** tool (in Develop and Light & Color) puts a ready-made edit over the image as a **layer group**. Your own development
underneath is not touched. One click applies the look, another one removes it, a different look replaces it. **Strength** is the opacity
of the group; a double-click restores the default. In *Layers & Masks* you can expand the group and change every layer inside.

| Look | What for |
|---|---|
| Golden Light | low sun |
| Soft Mist | fog and haze, without removing the mood |
| Dramatic Sky | thunderstorm and clouds |
| Calm Forest | harsh green and blue cast in the shade |
| Waterfall | streams and waterfalls in the shade |
| Natural Wildlife | animal brighter and clearer, background calmer |
| Low-Key Wildlife | animal against a dark background |
| Bird Against Sky | animals against open sky |

**Custom looks:** **+** in the header saves all layers of the image including color balance, curve and levels of the background. Painted
masks, paint layers and repairs (they belong to exactly one image) and the development sliders are not included; use ⇧⌘C / ⇧⌘V to
transfer those. Right-click a custom look: *Rename*, *Delete*. They are stored in `Application Support/Landscape Post/Looks.json`.

*Dramatic Sky* uses the automatic sky mask. It can leave an edge at thin clouds: check with **M**. The wildlife looks cut out the animal
automatically. If none is detected, they have no effect, and the app tells you.

**Wildlife photos in Quick Edit:** the app detects animals itself (scene *Wildlife*) and creates the group **Wildlife (Auto)** when saving;
the preview already shows it. If the detection is wrong, the scene can be changed per image under *Before / After*. A look you have chosen
yourself stays as it is.

### Color balance, curve, levels

- **Color Balance**: cool shadows, warm highlights. Ranges shadows/midtones/highlights, sliders Cyan–Red, Magenta–Green, Yellow–Blue,
  *Preserve Luminosity*; preset *Complementary*.
- **Curve**: channels RGB/R/G/B; click = point, drag out of the field = delete. The eyedropper in the panel header sets a point at the tone
  in the image. Preset *Mystical*.
- **Levels**: black point, white point, gamma, output.

The former building blocks *Local Development*, *Color Balance*, *Curves* and *Levels* become adjustment layers when opened.

### Special layers

| Layer | What for | Notes |
|---|---|---|
| **Dodge & Burn** | guiding the light | color white / warm white / black, eraser; “Soft Brush 10%”. The classic way: soft brush at 8–11%, several passes, only where there is light and along the leading lines |
| **Glow** | light leak, glow around the sun | size, growth, circles, color; “Set to Brightest Point”; set the center with Radial (T). Replaces the classic four “Soft Light” layers |
| **Vignette** | darkening the edges | drag an ellipse with Radial (T), rotate with the trackpad; Blend If protects the shadows |
| **Sky Gradient** | darken or tint the upper sky | drag a line with Gradient (L) |
| **Depth Mask** | brighten dark rocks without sky and water | Soft Light, white; under *Refine …*, bring the black and white points together until only the rocks are white in the mask view (M) |
| **Star Denoise** | night sky | blur, noise (≈ 2.5%), stars from, brighten stars; the mask is set to *Sky*, touch up rock edges with the eraser (E) |
| **Repair** | removing people and objects, flares, branches, fringes | see below |

### Repair

Choose Heal (Q) and paint over the flaw; on another layer, Q creates a repair layer.

**Removing people, animals or objects:** *Remove (Content)* is the default. Paint over the object and its shadow in one
stroke, with a little margin. After a moment the area is filled with real pieces of the surroundings. If the result does
not fit, *Another Attempt* shows up to eight versions. If a remnant is left, simply paint over it again. With *Object*
instead of *Brush*, one click on the object is enough (AI model required). It works best on grass, water, rock and sky;
spots where several edges meet are difficult.

**In the other modes** the app automatically looks for the source nearby. **⌥-click** sets the source by hand; the
offset then also applies to further strokes. “Automatic Source” switches back.

| Mode | Effect |
|---|---|
| Remove (Content) | rebuilds the area from matching pieces of the surroundings |
| Heal | copy with matched brightness and color, seamless |
| Clone | pure copy |
| Clone: Darken | replaces only pixels that are brighter than the source: bright fringes on the sky disappear, the rock stays |
| Clone: Lighten | against dark fringes |

“Remove Last Stroke” takes back the last stroke; ⌘Z works too.

---

## 8. Station 5 – Export

The preview is in the middle, and in the tool column from top to bottom **Image(s)**,
**Recipes**, **Location & Name**, with the export button fixed at the bottom. The three tools can be moved and hidden as in the other
stations.

### Images

The open image is exported, plus everything that was selected when you switched to Export:

- in **Cull**, the selected photos (the focused one is opened),
- while editing (Develop, Light), the images marked in the **session filmstrip** with ⌘- or ⇧-click.

The header then shows e.g. *4 images*. Each row says whether there is a variant for the image (*edited*: with all adjustments, layers and
masks) or not (*unedited*: RAW with the default development). **✕** takes an image out, **Only This One** exports only the open one. Videos
are skipped.

### Crop

You crop while editing (see chapter 7, *Toolbar and crop*); the preview already shows the cropped area. The row of the open image says how
large it is; **Crop** jumps to the station where it is set. If a composite has no crop yet, the export uses the largest valid one.

### Recipes

A recipe combines format, size, color space, sharpening and its own folder. Built in are *TIFF
16-bit* (directly to the destination), *Print* (JPEG, print RGB, print sharpening, folder `Print`), *Web* (JPEG 2048 px, sRGB, folder `Web`)
and *4K Screen* (JPEG 3840 px, folder `4K`). Recipes are saved with the names they were created with; recipes created in German keep their
German names.

- **Check mark** = is written with the next export. Several check marks export everything in one pass; each image is rendered only once at full
  resolution.
- **Clicking** selects the recipe; its settings are in the box below, in two tabs:

  | Tab | Settings |
  |---|---|
  | Format | format (TIFF 16-bit, JPEG, HEIC, PNG 16-bit), quality (for JPEG and HEIC), color space (Display P3, sRGB, print RGB), size (long edge: full resolution, 3840, 2048, 1080 px), sharpening (None, Screen / Web, Print; Low / Normal / High) |
  | File | name of the recipe, **Recipe Folder** (empty = directly to destination) |

  Output sharpening affects only brightness and only after downscaling.
- The **arrow** on the right of the row opens the folder of the recipe in the Finder (`Output/{subfolder}/{recipe folder}`; if it does not
  exist yet, the next one above it).
- **+** creates a copy of the selected recipe, **−** deletes it.
- The recipes apply to all sessions (`~/Library/Application Support/Landscape Post/Export-Rezepte.json`).

### Location & Name

The default is the `Output/` folder of the session. Below it you create **one subfolder per run**, e.g.
`Calendar 2027` or `For Anna`: just type it, it is created on export. The **⌄** menu next to it offers the existing folders in `Output/`
(newest first), *Directly in Output* and suggestions with placeholders. **File Name** sets the name. Placeholders: `{variante}` (variant)
`{rezept}` (recipe) `{format}` `{session}` `{datum}` (date) `{zeit}` (time) `{jahr}` (year) `{monat}` (month). Both are remembered in the
session.

The path is made up like this: `Output/{subfolder}/{recipe folder}/{file name}.ext`, e.g. `Output/Calendar 2027/Web/Seceda.jpg`. Below it you
see size, format and the exact path for every checked recipe.

- **Folder symbol** in the header: opens the destination folder in the Finder (if it does not exist yet, the next one above it).
- After the export, **Show in Finder** appears at the bottom left; the same is in the menu *Session → Show Export in Finder* (⇧⌘R, without an
  export it opens `Output/`).

### Exporting

At the bottom right, always visible:

- **Show in Finder Afterwards**: opens a Finder window with the new files selected after every export.
- **“Export”** or **“Export 4 Images · 2 recipes”** (⌘E): in a session, without a dialog to the output folder, with all checked recipes (without
  check marks: the selected one). If a file already exists, the app appends `_2`, `_3` … and overwrites nothing; this also applies if two images
  would result in the same name.
- **Arrow button next to it – Export As …** (⇧⌘E): only the selected recipe; with a save dialog for one image, for several the app asks for a
  folder. Without a session, this also applies to ⌘E.
- With several images, the progress shows *Image 2/4 · Name*; **Cancel** ends the export, files already written stay. If one image fails, the
  others continue; the message at the end names the failed ones.

Export is always at full resolution, with all layers. Here too, the warning triangle in the toolbar shows the clipping.

---

## 9. Saving projects and undo

| Command | Key |
|---|---|
| Undo / Redo | ⌘Z / ⇧⌘Z |
| Duplicate variant | ⌘D |

- Variants are **saved automatically**, also when you switch images or quit.
- A project is a package `NAME.landscape`. It contains the references to the RAWs, the settings and the painted masks. The RAWs themselves are
  not copied.
- **Undo** applies to sliders, roles, masks and brush strokes, not to file moves in the session and not to masks lost by building again.

---

## 10. All keyboard shortcuts

### Viewing and changing the keyboard shortcuts

In the *Help* menu under *Keyboard Shortcuts*: *Show Keyboard Shortcuts* (⌘/, on German keyboards ⇧⌘7),
*Customize Shortcuts …* and *All Keyboard Shortcuts (Guide)*.

The overview is a floating window: it stays above the working window but does not take the keys away from it. It shows
the keys of the current station (switchable to *All Stations*), searches by command or key and remembers its position
and size.

To change a key, choose *Customize …* in the window or *Customize Shortcuts …* in the menu, click a key and press the
new one. ⌫ removes the key, Esc cancels. If the key already belongs to another command, the window says which one:
*Use It* gives it to the new command, and the old one loses it. Changed keys are shown in color. The arrow next to
them brings back the default, *Reset All …* brings back all defaults.

- Menu commands (e.g. *New Session …*) need ⌘, tools in the image and ratings work without ⌘ (also with ⇧ ⌥ ⌃), commands
  of the layer list can have either.
- The same key may do different things in different stations (Q in Combine and in Light & Color).
- Some keys stay fixed, among them ⌘Z / ⇧⌘Z, ⌘C, ⌘V, ⌘W, ⌘Q, Space, ↩, Esc, and the arrow keys and ⌫ without ⌘.

Tooltips, menus and hints always name the current key. Your shortcuts apply to this Mac and are not carried along with
sessions. The tables here show the defaults.

**Everywhere**

| Key | Effect |
|---|---|
| ⌘1 – ⌘5 | switch station |
| ⌘N / ⌥⌘O | new session / open session |
| ⇧⌘O | open folder (without a session) |
| ⇧⌘0 | manage sessions |
| ⌘D | duplicate variant |
| ⇧⌘K | cull card |
| ⌘Z / ⇧⌘Z | undo / redo |
| ⇧⌘C / ⇧⌘V | copy / apply adjustments |
| ⌘G / ⇧⌘G | into new group / ungroup (Develop, Light & Color) |
| ⌥⌘↑ / ⌥⌘↓ | bring layer forward / send backward (Develop, Light & Color) |
| ⇧⌘I | import |
| ⌘J | move to Selects |
| ⌘⌫ | move to the session trash |
| ⇧⌘A / ⌥⌘A | deselect all / invert selection (Cull only) |
| ⇧⌘N / ⌥⌘N | new album / new smart album |
| ⌘R | reload |
| ⌥⌘L / ⌥⌘R | expand and collapse the left / right column |
| ⇧⌘B | filmstrip on and off (Develop, Light & Color) |
| ⌘, | settings (language) |
| ⌘? | help (this guide) |
| ⌘/ | show / hide keyboard shortcuts |

**Station 1 – Cull**

| Key | Effect |
|---|---|
| 1–5 / 0 | stars / no stars, on to the next image |
| X | reject, next |
| 6 7 8 9 | red, yellow, green, blue |
| Space, ↩ / Esc | single image on / off |
| Z | 100% in single image view |
| G | grid ↔ single image |
| I | sidebar or info column on and off |
| + / − | larger / smaller thumbnails |
| Arrow keys, with ⇧ | navigate, extend the selection |

**Image view (stations 2–5)**

| Control | Effect |
|---|---|
| Pinch on the trackpad, scroll wheel | zoom |
| Double-click | 100% ↔ fit |
| Hold Space | pan |

**Station 3 – Combine**

| Key | Effect |
|---|---|
| B / E / H | brush / brush for hiding / hand |
| X | reveal (white) ↔ hide (black) |
| [ ] | brush size (German keyboard: ⌥5 / ⌥6) |
| Y | before (base only) ↔ result |
| M | mask red on and off (⌥M: black and white) |
| D | difference |
| Q | selected layer alone |
| A | check alignment |
| \ | mask as overlay (German keyboard: ⇧⌥7) |
| Arrow keys (⇧ = 10 px, ⌥ = ¼ px) | move the layer |

**Station 4 – Light & Color** (these keys also work in Develop)

| Key | Effect |
|---|---|
| H / B / E | hand / paint mask / erase mask |
| L / T or F | gradient / radial |
| I / Q | color range / heal |
| W | select object |
| X | paint ↔ erase (Dodge & Burn: swap color) |
| [ ] | brush size (German keyboard: ⌥5 / ⌥6) |
| M | mask view (⌥M: black and white) |
| 6 / 7 / 8 | status: Discarded (red) / In Progress (yellow) / Done (green) |
| Y | before/after |
| ⌥Y | before/after with slider |
| J | clipping warning |
| C / R | crop / straighten (landscape here, single image in Develop); ↩ or Esc ends it |
| G | gallery of the session images ↔ image |
| + / − | larger / smaller thumbnails in the gallery |
| ⌥-click | source for the repair |
| Rotate on the trackpad | rotate the radial filter |

**Station 5 – Export**

| Key | Effect |
|---|---|
| ⌘E | export to the output folder (in a session), otherwise Export … |
| ⇧⌘E | export as … (selected recipe) |
| ⇧⌘R | show the export in the Finder |

---

## 11. Limits and tips

**What is still missing or simplified**

- So far tested mainly with sample images from others. Own series from a tripod (focus, HDR, sunstar, panorama) are still to come.
  Please note anything unusual.
- **Focus series** are sorted by angle of view, not by focus distance (not all cameras provide it in readable form). If the order is wrong, swap the
  layers with *Move Up / Move Down*.
- The **sky mask** falls back to a method without AI. It fails with night images that have already been composited and sometimes with fog
  over distant mountains; touch it up with the brush.
- **HDR** has only been tested with JPEGs (bright halo at rock edges there); it should be better with RAWs.
- **Panorama**: no brightness matching between frames, no filling of empty corners, no HDR panorama, no further layers above a panorama.
- **Median** keeps all frames in memory (48 at most).
- **Difference** also shows exposure differences as bright; match them in station 2 first.
- Layers in station 4 always affect the whole composite, not individual layers. For an individual layer, there is *Curve of This Layer* in
  station 3.
- No PSD export, no AI noise reduction.
- Sessions: changes made in the Finder only appear after ⌘R.

**Tips**

- First match cleanly in station 2, then build. You can still change the development later; the composite is recalculated and the painted
  masks are kept.
- “Build” only once at the beginning. After that, correct masks by hand, because building again overwrites them.
- Fringes at the horizon, from gentle to strong: *Refine Mask* (Contract) → *Curve of This Layer* → *Repair / Clone: Darken* in station 4.
- Before exporting, press J (clipping) and check before/after with Y.
