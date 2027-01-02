# Architecture

This document describes the layering of Ink Lab. It is the design contract for
the codebase: new code should follow the dependency direction and the rules
below.

## Principles

1. **The domain is pure Dart.** Colour theory, palette maths and the data
   models must not depend on Flutter, on the platform, or on I/O. That keeps
   the interesting logic fast to test and reusable from every other layer.
2. **Everything works offline.** The default path never needs the network, an
   account or a key.
3. **The AI layer is optional and replaceable.** A model is a suggestion
   source, not a dependency of the app.
4. **Data is data.** Marker datasets are generated files, loaded from assets,
   never hand-edited in the app.
5. **No telemetry.** There is no analytics layer and no crash reporting SDK.

## Layers

```text
┌───────────────────────────────────────────────────────────┐
│  ui/          screens, widgets, theme, navigation           │
├───────────────────────────────────────────────────────────┤
│  ai/          advisors: local engine | on-device | BYOK     │
├───────────────────────────────────────────────────────────┤
│  data/        repositories, asset loading, local storage    │
├───────────────────────────────────────────────────────────┤
│  core/        pure Dart: models, colour theory, palette     │
│               maths, suggestions, ideas engine             │
└───────────────────────────────────────────────────────────┘
        dependency direction: downwards only
```

### `lib/core/` — pure Dart domain logic

Contains the parts of the app that are interesting to reason about and to
test:

- **models**: marker colour, marker set, palette, saved palette, favourite,
  idea preset, brand scope;
- **colour theory**: RGB/HSL conversion, hue relationships, tonal ramps,
  contrast helpers;
- **palette generation**: turning a base colour into a set of harmony
  candidates (analogous, complementary, split-complementary, triadic,
  tetradic, monochromatic/tonal, and combinations of these), including
  candidate selection and ordering rules;
- **ideas engine**: the creative presets (technique guidance, challenge
  palettes) and the rules that turn a preset into a concrete suggestion;
- **brand equivalents**: `brand_equivalents.dart` answers "what is the same
  colour in another brand?". It ranks the markers of every other brand by
  ΔE76, the metric the rest of the app uses, so the answer can be read with
  the app's own match wording. The catalogue is turned into Lab once, when the
  finder is built, and the user's own colours are applied the same way the
  rest of the app applies them. The finder keeps a copy of both, so it must be
  built again when the catalogue or the effective own colours change;
- **colour vision**: `color_vision.dart` simulates protanopia, deuteranopia,
  tritanopia and achromatopsia in linear sRGB (the matrices of Machado,
  Oliveira and Fernandes, 2009), and lists the pairs of a palette that
  become hard to tell apart;
- **diary numbers**: `diary_stats.dart` turns the artwork diary entries and
  the collection into plain numbers (entries per month, finished against in
  progress, the most used markers and palettes, the owned markers never used
  yet). Pure functions over lists, with no storage;
- **chart reading**: `chart_reading/` decodes printed chart manifests and reads
  colours from photographed swatches on the device;
- **set sharing**: `set_sharing/` validates and encodes sets as text, JSON and
  QR payloads; the UI handles files, images and the system share sheet;
- **validation**: whether a suggested colour exists in the active collection
  and in the markers the user owns.

Domain logic in `core/` stays independent of Flutter, file I/O and platform
channels. Two support files are exceptions. `lib/core/error_log.dart` writes a
local error log and uses Flutter foundation APIs. `lib/core/platform_info.dart`
reads the operating system and version from `dart:io`.

### `lib/data/` — sources, repositories, persistence

- **dataset loading**: parses `assets/data/*.json` into the models from
  `core/`, with a stable, normalised internal representation (a global colour
  id such as `<brandId>:<code>` so that favourites and saved palettes are
  unambiguous across brands);
- **repositories**: read-only access to markers, per brand, with an in-memory
  cache;
- **custom markers**: `CustomMarkerRepository` stores the custom catalogue and
  publishes a new revision and `changes` after a successful write.
  `CustomMarkerService` serialises operations across stores and keeps a recovery
  journal: failed or interrupted operations roll back, including at startup;
- **local persistence**: preferences and user state (active brand, owned
  markers, favourites, saved palettes, wishlist, dried-out markers, the artwork
  diary, the favourite ideas, AI settings) in the platform's private
  storage;
- **artwork diary**. `artwork_diary_repository.dart` stores entries in
  `artwork_diary.json` in the app's private documents folder, with a `.bak`
  recovery copy. Damaged files can be preserved as separate copies. The
  repository still reads the old preference during migration. Photos live in
  `artworks/` and are referenced by file name through `ArtworkPhotoStore`.
- **idea favourites**: `idea_favorites_repository.dart` keeps the ideas the
  user marked as favourite and the ones they opened last (the last 20, newest
  first, without duplicates), as two JSON arrays in the key-value store. The
  ids are the stable ones of the ideas catalogue, so a favourite survives a
  change of title; an id the catalogue does not know is dropped. The backup
  carries both lists under `ideaFavorites` and `recentIdeas`, and a backup
  without them still imports;
- **clipboard backup**. Export and import use versioned JSON text with user
  data and photo references. The API key and other secrets stay in the
  separate secret store (Android Keystore / iOS Keychain). The whole
  document is read and checked before anything is written, so a document that
  is refused leaves the data the user has exactly as it was. Backup document v2
  carries custom sets and markers; v1 remains readable, and a legacy backup
  without custom data preserves the device’s custom catalogue. Older builds
  cannot read v2. Sideloading an older build over 1.8.0 data is unsupported: it
  can interpret the `custom` brand as Ohuhu.
- **ZIP backup**. `backup_archive.dart` saves the same JSON document in
  `backup.json` alongside `manifest.json`, photo files in `photos/`, and
  editable pages in `pages/`. The ZIP is written and read with the `archive`
  package, which is pure Dart and needs no platform channel. An archive that
  comes from outside is hostile until it is checked: the central directory is
  read and checked before any entry is unpacked, and the entry names, the
  sizes (the ones the archive declares and the ones it really holds, up to
  100 MB in all), the kind of file (no links) and the
  bytes are checked before anything is written, and the photos are written
  before the document and undone when one of them or the document fails, so
  an archive that
  is refused leaves the data the user has exactly as it was. An export reads
  the document and the files as one state (it starts again when their owners
  change meanwhile) and reports missing photos, unreadable photos and lost
  editable pages; an incomplete copy is only shared after asking, and then
  counts as the last backup (what it lacks is not on the device). Every entry
  is checked against its CRC-32. Before a restore the inspection reports what the
  archive lacks and how many editable pages on the device would be lost, and
  keeps what it unpacked for the restore. The ZIP bytes are packed and
  unpacked in another isolate.

At startup, `lib/data/user_data_recovery.dart` defers recovery copies and
migrations until the stores have read their data. The app opens with the data
it can read, shows which sections were damaged, and protects originals if a
recovery copy fails. On Android a preferences file without bytes is also
announced, but only when the user's own documents or photos show that the app
was used: a clean install can have one too. `lib/data/restore_state.dart`
records a pending clipboard or ZIP restore. If the mark survives a restart,
the app offers to restore again and suspends automatic cleanup.
`lib/data/recovery_protection.dart` holds that suspension and ends it in the
same session when the user continues with the data on the device or a ZIP
restore replaces everything in doubt. A text backup brings no photos, so it
never ends it; sections that are still damaged stay protected. The notice
counts as read when it is closed or a restore finishes, not when the user
goes to restore. A restore never rolls a custom marker journal back, and one
that replaces the custom markers makes the journal void.

### `lib/ui/` — screens, widgets, theme

- Screens for the swatch browser, the palette builder, the Ideas tab and
  settings.
- Reusable widgets for a swatch tile, a palette row, a colour chip, an
  owned-marker picker, and so on.
- Theme: colours, typography, spacing and radius tokens shared by every
  screen.

The UI layer reads state and calls intents; it does not compute colours or
call the network. State management (provider/bloc/whatever the project
settles on) lives here, above `core` and `data`.

### `lib/ai/` — advisors

An **advisor** answers one question: "given this context, suggest palettes".
All advisors implement the same interface and return the same domain type, so
the UI can offer the action without caring which one is active.

```text
AiPaletteAdvisor
├── LocalPaletteAdvisor      # default; wraps core/ palette generation
├── OnDeviceAiAdvisor        # uses a local model exposed by the OS
└── OpenRouterAdvisor        # BYOK; user-supplied key and model
```

- **`LocalPaletteAdvisor`** is the default and the fallback. It is pure Dart
  and always available, with no configuration. If a remote advisor fails, is
  disabled, or has no key, the app falls back to it.
- **`OnDeviceAiAdvisor`** uses a model provided by the operating system, where
  one exists. The request stays on the device.
- **`OpenRouterAdvisor`** implements bring-your-own-key cloud AI. It is only
  reachable when the user has explicitly enabled it and supplied their own key.
  The key is read from local storage, sent to the provider the user selected,
  and is never proxied through or logged by the app. Responses are validated
  before they are used, and any colour code that is not part of the active
  collection is discarded.

Advisors must degrade gracefully: a timeout, a malformed response, an
unreachable provider or a rate limit falls back to the local advisor and
surfaces a plain-language message to the user.

### Request flow, end to end

```text
user picks a base colour
        │
        ▼
  ui/  (palette screen)
        │  intent: buildPalette(base, size, scope)
        ▼
  data/  (repository: markers of the active brand, owned markers)
        │  candidate colours for the active scope
        ▼
  ai/  (advisor chain: remote/on-device if enabled, else local)
        │  list of suggested palettes
        ▼
  core/ (validation: keep only codes that exist in the active scope)
        │
        ▼
  ui/  (render suggestions; user can save or export)
```

## Data flow and the datasets

- Datasets live in `assets/data/` and are **generated** by the scripts in
  `tool/data/`: `generate_ohuhu.py`, `generate_copic.py` and `generate_finecolour.py`. The DecoTime
  extraction generator has not yet been ported from the private codebase.
- The Ohuhu dataset stores the current and the legacy code/name for each
  colour plus the sets it belongs to; the DecoTime dataset stores the code,
  name, hex and set membership. Copic stores 358 codes, names and official
  hex values imported from a pinned meodai/copic-colors revision, with empty
  set lists. Only Ohuhu supports retail set selection (`hasRetailSets`);
  DecoTime, Copic and Finecolour ownership is tracked marker by marker.
  Finecolour stores 480 English-named alcohol markers with approximate chart hex
  values and EF100/EF101/EF102/EF103 availability ids in `MarkerColor.lines`;
  these ids are metadata, not selectable Ohuhu `MarkerLine` values.
  Fifteen brands in all (`MarkerBrand.values`; the ids are stored in backups,
  favourites and palettes and never change). Besides the four above: Touch Twin,
  Promarker, Promarker Brush, Prismacolor Premier, Spectrum Noir, Arrtx, ZIG
  Kurecolor, Graph'it, Marvy Le Plume, Blick Studio Brush and Artist's Loft, all
  collected marker by marker. A brand's product lines are listed in
  `MarkerBrand.productLines` (Copic `sketch`/`ciao`/`classic`, Spectrum Noir
  `classic`/`illustrator`/`triblend`, Arrtx `OROS`/`ALP`) and stored in
  `MarkerColor.lines`; they never change a colour id. A catalogue whose colour has
  no published name uses its code as the name.
- The `custom` brand holds user-created sets and markers, with stable
  `custom:<code>` ids, alongside the fifteen bundled brands. Custom colours
  never enter online AI requests.
- Manual calibration of extracted colours lives with the generator, so a
  regeneration never silently reverts a correction.
- A stable, brand-scoped colour id (`<brandId>:<code>`) is used for
  favourites and saved palettes, so the brands never collide.

## Testing strategy

- `lib/core/` is unit tested exhaustively: colour conversions, palette
  generation, validation and the ideas engine are pure functions and cheap to
  test.
- `lib/data/` is tested against fixture JSON, including malformed input.
- `lib/ai/` is tested with a fake HTTP client and a fake local model; the
  contract is the same for all three advisors.
- `lib/ui/` has widget tests for the main flows.

CI runs on pushes and pull requests that target `main` in the public
repository. Manual runs also work in forks and mirrors. Ubuntu jobs run the
legal checks, `flutter analyze`, the test suite in five file shards and four
text-fit shards, and a debug APK build. [Workflow](../.github/workflows/ci.yml)

## Adding a new brand or marker set

1. Add or extend the dataset in `assets/data/` through the generator script.
2. Map it to the shared internal model in `lib/data/` — no brand-specific
   branches in `core/`.
3. Scope user state (favourites, saved palettes) by the brand id.
4. Only codes, names, hex values and set membership are added. No brand
   artwork, per [NOTICE.md](../NOTICE.md).
