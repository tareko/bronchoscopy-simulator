# Bronchoscopy Simulator

Open-source virtual-reality bronchoscopy training for Linux and OpenXR headsets
(HTC Vive first). Eight clinical cases, a CT-derived anatomy pipeline, and a
metrics/debrief system designed around published bronchoscopy assessment tools.

**Status: v0.1 — research + engine core.** The airway data model, scope
kinematics, metrics log, procedural airway renderer, headless test suite and VR
input adapter work today. A Visible Human Project-derived head/oral/laryngeal
anatomy pack (Route A) is integrated; see the section below for provenance and
current presentation limits. The cases and debrief UI are the current build target
(see [docs/09-roadmap.md](docs/09-roadmap.md)).

[![tests](https://img.shields.io/badge/tests-288%20passing-brightgreen)](tests/run_tests.gd)
[![licence](https://img.shields.io/badge/licence-MIT-blue)](LICENSE)

---

## Demo

[![demo](media/poster.png)](media/bronchoscopy-simulator-demo.mp4)

34 s, 1080p30, rendered frame-by-frame from the simulator itself
(`./tools/render_demo.sh`) — not a screen recording. The still is a poster
frame; click for the MP4.

### Desktop gameplay capture

[![desktop gameplay](media/desktop-gameplay-poster.png)](media/desktop-gameplay.mp4)

10 s, 1080p30, captured from the shipping desktop scene (`main.tscn`) by
`./tools/render_gameplay.sh`: external preview → endoscopic navigation down the
trachea to RB6 → external preview of the travelled scope path, with the live
segment/depth/clearance HUD. It runs the real `Endoscope`, airway collision and
`ProcedureLog`; no headset is involved. The still is a poster frame; click for
the MP4.

## Why

Flexible bronchoscopy is a psychomotor skill: you steer a 60 cm bending tube with
one thumb lever and torque, find a 6 mm ostium at 30 cm depth, and keep the tip
off the wall while you work. Trainees get few supervised repetitions, and
assessment is subjective. VR gives unlimited repetitions with objective,
replayable measurement — if the simulator models the *instrument-airway
interaction* honestly and measures what educators already score.

This project is not affiliated with any vendor and is not a credentialing
device. It is a training adjunct, built so that the anatomy, the scope model and
the scoring rules are inspectable and improvable.

## Quick start (Linux)

```bash
# Godot 4.7+ required; install the editor or a headless build and put it on PATH
git clone https://github.com/tareko/bronchoscopy-simulator
cd bronchoscopy-simulator

./scripts/run.sh                # desktop mode: keyboard-driven, no headset
./scripts/run.sh --vr           # OpenXR on (HTC Vive via SteamVR or Monado)
./scripts/run.sh --editor       # open in the Godot editor
```

Two Vive wands are enough to train — the printed scope prop is an optional
upgrade, not a requirement. Wand mapping: grip + push to insert, trackpad Y for
deflection, wrist roll for torque (details in
[docs/04](docs/04-scope-model.md#wand-only-mode-the-default)).

Desktop controls: `W`/`S` push and pull the scope, `A`/`D` deflect the tip
left/right, `Q`/`E` torque the shaft (rolling the view with the bend plane),
`R` reset (finishes and exports the previous session
to `user://sessions/` as JSON + CSV), `Tab` toggles between the external preview
camera and the endoscopic view. Quitting also saves the session.

OpenXR is deliberately **off** in `project.godot` so the project opens and runs
on a desktop with no headset. Enable it per run with `--vr` (which passes
`--xr-mode on`), or tick *Project Settings → XR → OpenXR → Enabled* while the
headset is connected. The startup alert is disabled, so if no runtime answers the
app logs a warning and falls back to desktop mode instead of blocking on a modal.

### Headless tests

```bash
godot --headless --path . --script tests/run_tests.gd
```

288 checks covering anatomy loading and validation, VHP Route A head/oral/laryngeal assets, laterality, lumen clamping,
passability and reachability of every scored segment, CSG union wall mesh with
analytic normals (no internal junction walls or holes), tracheal ring metadata and
ring-strength gradient, scope-only lighting (no key/ambient, preview light hidden),
mesh/collision agreement,
insertion/withdrawal, blocking, DC/SP metrics and rubric scoring, session
round-trip export, VR input defaults, the committed OpenXR action map, and a
scripted autopilot that navigates to the right lower lobe's superior segment
(RB6).

## Current capabilities

| Area | State |
| --- | --- |
| Bronchial tree model (85 segments, Boyden nomenclature, depths from incisors) | working |
| Lumen-aware scope kinematics (lever + torque + insertion, wall contact) | working |
| Runtime CSG-union airway wall matching the capsule collision model, tracheal cartilage rings, vascular/wet mucosa shading, scope-tip-only illumination (no key/ambient inside) (no binary assets) | working |
| Session event log, metrics, rubric scoring, JSON/CSV export, autosave on quit/reset, re-loadable session | working |
| Desktop preview mode + keyboard control (with visible scope path/tip) | working |
| 3D-printable scope prop: spring lever, AS5600, Tracker shoe | designed (STLs committed) |
| Lever mapping (deadzone/invert/expo) with tests | working |
| Wand-only VR input: ratcheted insertion, trackpad lever, wrist torque; OpenXR action map committed | implemented (needs hardware test) |
| Optional printed prop: joystick lever auto-detected (Tracker pose not yet wired) | partially implemented |
| Eight cases, guidance/minimap, debrief UI | next |
| CT → airway pipeline (3D Slicer + TotalSegmentator) | designed, not implemented |
| Instructor/observer view, AppImage/Flatpak packaging | planned |

## Visible Human head and oral/laryngeal anatomy (Route A)

The external head/neck, tongue, epiglottis and vocal-fold pack in
`assets/anatomy/vhp/` is derived from the **NLM Visible Human Project —
Additional Head Images** (72-year-old male donor; 0.147 mm cryosections,
0.5 mm CAT and 1 mm MRI), with per-mesh SHA-256 hashes, bboxes, roles and
source/rights metadata in `assets/anatomy/vhp/manifest.json`. The NLM VHP is
a public-domain library; no licence is required (NLM terms apply).

What is used where:

- **External preview / XR:** the VHP-derived head skin (neck included) is shown;
  the hair cap is included in the pack but hidden because its cap mesh is not
  presentation quality.
- **Endoscopic view:** the VHP-derived closed oral/pharyngeal/laryngeal/tracheal
  cavity carries the mucosa wall from the mouth through the glottis; the CSG
  trachea hand-off occurs at depth 130 mm, so the ringed CSG tube never shows
  through the VHP tissue. The external head and the independently segmented
  epiglottis/vocal-fold ribbons are hidden in scope: the ribbons are retained in
  the pack for external inspection/cutaway use, while the continuous VHP cavity
  wall carries the laryngeal surface. The camera follows an intraluminal route
  computed by a distance transform of the CT air mask, mapped into the scene.
- **Tongue / epiglottis / vocal folds:** derived from the cryosections and stored
  as `Tongue` (duplicate dorsal-surface patch), `Epiglottis`, `VocalFoldLeft`
  and `VocalFoldRight`; node names and roles are listed in the manifest.

Limitations: one elderly male donor, cryosection/CT segmentation and vertex
colours with procedural mucosa detail; not a patient scan and not photoreal
tissue. Scope is substituted for the true curved collision route during the
oral phase; the collision capsule keeps its straight 42° ENTRY segment ending
at the depth-130 vocal-cord point. See
[docs/06-anatomy-pipeline.md](docs/06-anatomy-pipeline.md) for the pipeline,
source URLs and data policy.

## Repository layout

```
assets/anatomy/        generic_adult.json (synthetic tree), vhp/ (VHP-derived head/oral/laryngeal pack)
docs/                  design, evidence review, roadmap, VR setup
src/anatomy/           airway_tree.gd, airway_mesh_builder.gd, vhp_anatomy.gd + VHP shaders
src/scope/             endoscope.gd (lever/torque/insertion kinematics)
src/metrics/           procedure_log.gd (event sourcing, rubric, export)
src/main.gd            desktop entry point and VR bootstrap
hardware/prop/         printable scope prop: OpenSCAD source, STLs, firmware, BOM
tests/run_tests.gd     dependency-free headless suite
tools/gen_anatomy/     procedural airway generator
tools/ct_pipeline/     DICOM → airway graph (planned, not yet in the repo; see docs/06)
```

## Design documents

- [Vision and non-goals](docs/00-vision.md)
- [Clinical evidence review](docs/01-clinical-evidence.md)
- [Architecture](docs/02-architecture.md)
- [Case catalogue](docs/03-case-catalog.md)
- [Scope model and VR input mapping](docs/04-scope-model.md)
- [Metrics, rubric and debrief](docs/05-metrics.md)
- [Anatomy assets and the CT pipeline](docs/06-anatomy-pipeline.md)
- [Linux VR setup and performance](docs/07-vr-linux-setup.md)
- [Prior art: commercial, academic and open-source](docs/08-prior-art.md)
- [Roadmap](docs/09-roadmap.md)

## Hardware

**Optional**: a printable bronchoscope prop (spring-centred lever + Vive Tracker
shoe, ~€30 of parts plus a Tracker) lives in [`hardware/prop/`](hardware/prop/README.md) with a
parametric OpenSCAD source, committed STLs, an RP2040/AS5600 firmware sketch and
a printability validator. The evidence for why a physical handle matters more
than force feedback is in [docs/08](docs/08-prior-art.md).

## Contributing

Pull requests are welcome — especially airway dimensions with citations,
clinical case scripts, GDScript tests, and anyone who owns a Vive and can test
on hardware. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Licence

MIT. The bundled airway tree is synthetic (generated by
`tools/gen_anatomy/generate_generic_tree.py`) and contains no patient data.
Patient-derived cases are never committed; see the data policy in
[docs/06-anatomy-pipeline.md](docs/06-anatomy-pipeline.md).
