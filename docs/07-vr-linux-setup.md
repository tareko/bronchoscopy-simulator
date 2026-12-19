# Linux VR setup and performance

## Runtime for an original HTC Vive

**The project ships a pure OpenXR application; the runtime is a deployment
choice.** Two research passes disagreed about which runtime to prefer, and the
disagreement is real rather than resolvable on paper:

| Route | What one review found | What the other found |
| --- | --- | --- |
| **SteamVR for Linux** | only practical route for Lighthouse; still labelled a development release; RADV/compositor crash class, base-station power bugs | keep as a **tested fallback**, not the default |
| **Monado / Envision** | partial fallback: for Lighthouse HMDs it loads Valve's driver (`STEAMVR_LH_ENABLE=true`), so SteamVR must stay installed | **documented default**, and Vive 6DoF works if built correctly |

The Monado point matters because an earlier claim ("Monado is 3DoF on a Vive")
is a **build artefact**, not a limitation. In Monado's `CMakeLists.txt`:

- `XRT_BUILD_DRIVER_VIVE` alone → **3 DoF**
- add `XRT_BUILD_DRIVER_SURVIVE` (libsurvive, MIT) or
  `XRT_BUILD_DRIVER_STEAMVR_LIGHTHOUSE` → **6 DoF**

A silent 3DoF fallback would destroy depth judgement in a bronchoscopy trainer,
so **the app asserts 6DoF at startup** (see `src/xr/tracking_sanity.gd`) and says
so plainly instead of letting the trainee wonder why every airway feels flat.

Other Linux runtime facts worth knowing:

- **No hotplug.** Start the runtime before the app; attaching a headset later is
  not detected reliably.
- **AMD reprojection** in SteamVR benefits from `CAP_SYS_NICE`
  (`setcap cap_sys_nice+ep` on the binary) to avoid frame-pacing stalls.
- **Unity is excluded categorically**, not by taste: Unity's own OpenXR plugin
  lists Win64 / Android / UWP build targets and no Linux target.

### Checklist

1. Install Steam and SteamVR; run SteamVR once on the desktop to confirm tracking.
2. Verify the headset is on a USB 3 port; base stations on USB power, channels A/b.
3. `vulkaninfo | grep deviceName` — RADV should list the AMD 890M.
4. Launch the simulator with VR enabled:

   ```bash
   ./scripts/run.sh --vr
   ```

5. If the engine reports `OpenXR: no runtime`, SteamVR's
   `steamvr.vrsettings` may need `"activateMultipleDrivers": true`, or the
   runtime is simply not running yet.

## Why OpenXR is off by default

Godot initialises OpenXR at startup when the project setting is enabled and
would normally show a modal alert — *"OpenXR was requested but failed to start"*
— whenever no runtime answers. That would block a launch without a headset, and
CI. So:

- `xr/openxr/enabled=false` in `project.godot`;
- `xr/openxr/startup_alert=false` prevents a blocking modal if `--vr` is used
  without a runtime;
- `scripts/run.sh --vr` passes `--xr-mode on` for hardware sessions;
- `main.gd` logs `XR: no OpenXR interface (desktop mode)` and continues with the
  keyboard.

To work in the editor with the headset attached, tick *Project Settings → XR →
OpenXR → Enabled*, and untick it before committing.

## Action map: Vive controllers need an explicit binding

Godot's default OpenXR action map does **not** bind
`/interaction_profiles/htc/vive_controller`, and its failure mode is
"VR works but nothing responds". The repository now ships
`res://openxr_action_map.tres`, declared by
`xr/openxr/default_action_map` in `project.godot`. It extends the default Godot
action set with the HTC Vive wand profile.

`src/xr/vr_scope_input.gd` reads these actions:

| Action | Vive binding | Use |
| --- | --- | --- |
| `primary` | trackpad (left/right) | deflection lever (Y) |
| `grip_click` | squeeze/click | insertion clutch |
| `trigger` | trigger/value | reserved for suction/tools |
| `default_pose`, `aim_pose` | aim/pose | controller pose |
| `haptic` | output/haptic | reserved for contact rumble |

The Vive exposes squeeze as a Boolean click, not a float value, so the clutch
uses the `grip_click` action; controllers that do expose `squeeze/value` also
work through the `grip` float action.

Still missing: `/user/vive_tracker_htcx/role/handheld_object` for the printed
prop's Tracker. Godot's default map omits that path (the engine source carries
a "getting errors on this one" note), and the current input adapter does not yet
read the Tracker pose — wand-only control is the tested path. Keep the Godot
version pinned when editing the action map, because the default action set can
change between releases; regenerate `openxr_action_map.tres` from the editor's
OpenXR panel if you upgrade.

## Rendering configuration

- **Renderer:** Godot **Mobile** (Vulkan). Godot's own documentation recommends it
  for desktop VR; `gl_compatibility` is the fallback for drivers without working
  Vulkan (both are one project setting apart).
- **No eye-tracked foveation on the original Vive** — there is no eye tracking.
  However AMD's RADV on this machine exposes `VK_KHR_fragment_shading_rate` and
  `VK_EXT_direct_mode_display` (verified on Mesa 26.0.8), so *fixed* VRS is
  possible in principle; whether Godot's XR VRS survives Monado end-to-end is
  untested. Treat it as an experiment, not a plan.
- **The 890M constraint is bandwidth, not VRAM** (~128 GB/s shared, 61 GB
  unified): texture *memory* is nearly free, fill rate is not. Reducing overdraw
  and render scale buys more than compressing textures.
- **No scene-wide lights, no shadows, no post-processing** in the airway scene:
  the lungs are lit only by the scope tip `SpotLight3D` at the lens. There is no
  directional/key light and the environment ambient energy is zero, so the
  lumen falls off into darkness toward the carina exactly as in real scope
  video. Tip-light intensity is scaled with the square of lens-to-wall distance
  (clearance + 2.45 mm tip radius) so close walls stay readable without white
  blowout while distant anatomy darkens; the external teaching preview has its
  own `OmniLight3D`, enabled only outside endoscopic/VR view.
  The wall is the CSG union of the capsule solids, flipped so the interior
  camera sees front faces; its analytic inward normals come from the same
  capsules, keeping tubes and spheres smooth while carinal creases stay sharp.
  The mucosa shader uses per-vertex axial/anterior angle/axis-tangent metadata
  from `AirwayMeshBuilder` to lay C-shaped cartilage rings every ~5.5 mm in the
  trachea (weaker in main bronchi, absent distally), fading them over the
  posterior membranous wall; it layers smooth organic mottling and fine
  branching-vessel colour. Wetness comes from roughness/specular response to the
  tip light — the shader has no emission/self-illumination. Close-range specular
  is suppressed within ~10 mm of the lens to avoid blown-out ovals. The oral
  teaching nodes (teeth, tongue, palate, epiglottis, vocal folds) use a separate
  `oral_tissue.gdshader` with micro-bump, papilla colour, vessel networks and a
  close-lens albedo/roughness/specular rolloff so they stay readable under the
  same tip light instead of clipping to white; teeth use `enamel.gdshader`
  (ivory/stain/striations, wet gloss, close-lens rolloff). The shared airway
  mucosa adds warped fine vessels, glandular pores, mucus streaks and micro-
  bump while keeping the cartilage rings dominant, plus close-lens albedo/
  roughness/specular rolloff so a tight laryngeal bend does not blow out.
  The external head/neck uses `head_skin.gdshader` (warm mottling, pores,
  stubble) and `head_hair.gdshader` (anisotropic strand streaks); its open
  mouth (subtracted CSG cavity) meets the sculpted oral lining and the neck
  channel surrounds the trachea. The head is hidden in endoscopic view; the
  laryngeal folds/arytenoids are hidden there once the tip passes depth 130.
  No emission anywhere.

## Performance budget (AMD Radeon 890M, 90 Hz)

| Quantity | Budget |
| --- | --- |
| Frame time | 11.11 ms (90 Hz) |
| Vive default resolution | 1.4× → 1512 × 1680 per eye ≈ **457 Mpx/s** |
| Render scale | 0.7–0.9 (start at 0.8 and measure) |
| Memory bandwidth | ~128 GB/s shared → ~1.4 GB/frame at 90 Hz; **bandwidth is the limit, not VRAM** |
| Draw calls | ≤ 300 |
| Triangles | 500–800k |
| Materials | 1–3 per scene |
| Textures | one atlas, ≤ 2k², no dynamic lights per lesion |

The airway wall is a single `ArrayMesh`: a CSG union of the capsule solids
(≈35k triangles, ≈105k unindexed vertices on the generic tree), baked once at
load in ~3.4 s on the 890M with analytic normals. Draw calls stay near one.
The 3-octave mucosa noise/vessel/ring + micro-bump shader, sculpted oral meshes
and the CSG external head measured ~284 fps at 1080p on the
890M in the desktop scene, still well above 90 Hz; stereo VR doubles pixels, so
profile before adding more layers. Everything expensive (fluid, blood, mucus)
must be a shader or a small fixed pool of particles.

Measure with Godot's profiler (`debug → visible shader time`), and verify with
`vkcube` under SteamVR that the compositor itself is not the bottleneck.

## Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| "OpenXR was requested but failed to start" | no runtime / headset off | run with `--vr` only when SteamVR is running |
| VR mirror is blurry, headset fine | mirror window at 1× scale | expected; not a rendering bug |
| Tracking drifts | reflective surfaces, base station vibration | mount rigidly, cover mirrors |
| 45 fps with reprojection | over budget | lower render scale first, then materials |
| Controllers present but silent | action map missing Vive bindings | add `/interaction_profiles/htc/vive_controller` |
| Crash in `vrcompositor` | known RADV issue | try `RADV_DEBUG=nocompute`, or Monado/Envision as a diagnostic |

## Desktop mode (the everyday path)

Most development and all CI runs happen without a headset:

```bash
./scripts/run.sh                      # keyboard control, preview + endoscopic camera
godot --headless --path . --script tests/run_tests.gd
```

If desktop mode fails, the bug is in the engine core, not in VR — which is why
the architecture keeps VR input as a thin adapter.
