# DCS World Embraer KC-390 Millennium

![Embraer KC-390 Millennium em voo](Encyclopedia/Plane/KC-390.png)

> Free, open-source **AI-only KC-390 Millennium** independent module for DCS World.
>
> **Development note:** Project under development for playable SFM and, in the future, EFM.

---

## Overview

This is a free, open-source **AI-only KC-390 Millennium** module for DCS World. "AI-only" means the aircraft is not player-flyable — it is added via `add_aircraft` for use as a mission asset (transport / aerial refueling tanker), driven by an SFM (Lua) flight model with no external DLL required.

The 3D model and animations were converted from the freeware MSFS "VS Mod" KC-390 (FABv / Vynicius) using ModelConverterX + 3ds Max, with permission from the original author.

### Licensing

- **Lua systems** — freely usable in other **non-paid** DCS World modules
- The original 3D model/textures are freeware from FABv / Vynicius "VS Mod" (MSFS); used here with the author's permission. Redistribution should preserve original credit.
- ⚠️ **This is a closed/restricted license**: any modification, redistribution, or derivative work (model, textures, code or assets) **requires prior written permission from the group of contributors** listed below. Do not fork, repackage, or alter this mod without asking first.

---

## Features

- AI-only transport aircraft (`add_aircraft`), no DLL required (SFM in Lua)
- AI tasks: `Transport` and `Refueling` (2 tanker points)
- Damage configuration: 20 base HP and 40 distinct native component damage cells
- Dedicated animated collision geometry for the fuselage, engines, wings, tail, controls and landing gear
- Forty damage arguments (140-179) in every visual LOD, with component visibility removed at complete damage
- KC-390 nose, left wing, right wing and cargo-ramp fragments, plus the native DCS C-130 final wreck
- RWR, an editable load of 60 chaff / 60 flares, four dispenser positions and component fire positions
- Landing gear, control surfaces, ramp/doors, mirrors and animated refueling hoses/baskets (28 animation args). The ramp, side doors and air deflectors are permanently locked in their closed pose (every key on arguments 900-904). DCS itself writes into low arguments (18 swings between -1 and 1 while taxiing, 31 stays at 0.1), which opened the doors on the ground and in flight; see `ARGUMENTOS_KC-390.txt`. The EDM argument count must also cover 900-904 (at least 905, not the original 409), otherwise a remapped animation can retain its exported base pose instead of closing. The physical TAIL_BOTTOM damage cell and KC-390_CargoDoor fragment are retained. Do not use 18-20, 30 or 31 for these parts
- Continuous engine fan rotation driven by native DCS arguments 407/408 in all four visual LODs
- Network replication configured for all 28 animation arguments, including both refueling hoses
- Custom liveries (FAB Standard) and in-game theme (loading screen, ME icon, logo)
- 4 LODs (0/8/20/50 km) with dedicated collision shell

HP, component thresholds, countermeasure capacity and dispenser/fire positions are simulator approximations, not certified real-world specifications. Aircraft tasks and defensive reactions use the native DCS AI and Mission Editor options. There is no custom cockpit, offensive targeting sensor or external flight-model DLL. Existing missions retain the countermeasure quantities saved in their payloads; set a nonzero load in the Mission Editor to equip them.

Damage geometry and fragments come from the KC-390 itself. The visual builder preserves all original triangles, vertex positions, normals, UVs, materials, flight animations and refueling connectors, changing only damage grouping and adding visibility controls. Each fragment uses the aircraft's original coordinates and a frozen neutral pose. There are no newly painted scorch textures or modeled fracture interiors. The final wreck references the installed DCS asset `C-130-oblomok`, not a custom KC-390 wreck.

Left/right component thresholds remain symmetric, all 40 cells have explicit finite thresholds, and the KC-390 retains two engines and its existing SFM.

---

## Compatibility

| DCS Version              | KC-390 Millennium |
|--------------------------|-------------------|
| Recent DCS World (2.9.x) | Supported         |

---

## Installation

1. Copy this mod folder into your `Saved Games\DCS\Mods\aircraft\KC-390` (or use a junction pointing to wherever you keep the mod files — DCS only scans `Mods\aircraft` and `Mods\tech`).
2. Start DCS World; the KC-390 Millennium will appear in the Encyclopedia / Mission Editor as an AI-only unit.
3. Use it as `Transport` or `Refueling` (tanker) in the Mission Editor.

Download the current `master` branch for the complete package, including [Textures/KC-390.zip](Textures/KC-390.zip) and the livery ZIPs in [Liveries/KC-390](Liveries/KC-390). Leave these archives compressed and in their folders; DCS loads them directly. The earlier `KC-390_alpha_0.5` tag does not include these archives.

To update an existing local installation with this damage package, close DCS, its updater and ModelViewer2, then run:

```powershell
.\tools\Install-Damage.ps1 -WhatIf
.\tools\Install-Damage.ps1
```

The installer changes only `entry.lua`, the aircraft definition, the damage-related and cockpit-glass models, the zipped texture archive (`Textures\KC-390.zip`), the zipped liveries (`Liveries\KC-390\*.zip`) and the two documentation files. It checks hashes, saves a backup under `TestEvidence\Backups`, and never changes SFM or normal DCS settings. Use `-Destination` for a different existing installation. To restore the backup path printed by the installer, run `.\tools\Install-Damage.ps1 -RestoreBackup '<backup path>'`; restoration refuses to overwrite later modifications.

For an isolated native landing test at Batumi, run `.\tools\validate_ai.ps1 -Scenario Landing -Render -TimeoutSeconds 600` with DCS closed. The test checks runway touchdown, all three extended gear legs, descent no greater than 4 m/s, full aircraft health and deceleration below 12 m/s for taxi after at least 15 seconds of rollout. It preserves the normal DCS profile and removes temporary authentication files after exit.

---

## 🤝 Contributors
[](https://github.com/alexandrelip/KC-390/tree/main#-contributors)

**Core development & DCS conversion / Desenvolvimento principal e conversão para DCS**: alexandrelip

**Original 3D model (MSFS "VS Mod", freeware) / Modelo 3D original (MSFS "VS Mod", gratuito)**: vynicius (FABv)

**Support, textures, testing & feedback / Suporte, texturas, testes e feedback**: suak007, denis, Filipe

And everyone in the community who reported bugs, provided feedback, and helped shape this project. ❤️

---

## 📜 License
[](https://github.com/alexandrelip/KC-390/tree/main#-license)

This project is shared with the DCS World modding community under the following terms:

- **Lua-based aircraft systems** — freely usable in other **non-paid** DCS World modules
- The original 3D model and textures are based on the freeware MSFS **KC-390 "VS Mod"** by FABv / Vynicius, converted and adapted with the author's permission. Livery and texture contributions belong to their respective authors.
- 🔒 **Permission required for changes**: this is a restricted license. **Any change, modification, or redistribution of this mod requires explicit prior permission from the contributor group** (see [Contributors](https://github.com/alexandrelip/KC-390/tree/main#-contributors)). Unauthorized forks/reuploads/edits are not permitted.

---

**Português (resumo)**: Mod de IA (não pilotável) gratuito e open-source do Embraer KC-390 Millennium para DCS World. Modelo 3D convertido do mod freeware de MSFS "VS Mod" (FABv/Vynicius), com permissão do autor original. Flight Model em SFM (Lua), sem necessidade de DLL. Tarefas de IA: `Transport` e `Refueling` (reabastecedor com 2 pontos).

⚠️ **Licença restrita**: qualquer alteração, modificação ou redistribuição deste mod (modelo, texturas, código ou demais assets) **exige permissão prévia do grupo de colaboradores** listado abaixo. Não é permitido fork, republicação ou edição sem autorização.

### 🤝 Colaboradores
[](https://github.com/alexandrelip/KC-390/tree/main#-colaboradores)

**Desenvolvimento principal & conversão para DCS**: alexandrelip

**Modelo 3D / texturas originais (MSFS "VS Mod", freeware)**: vynicius (FABv)

**Suporte, testes e feedback**: suak007, denis, Filipe, Giovanny

E todos na comunidade que reportaram bugs, deram feedback e ajudaram a moldar este projeto. ❤️

### Closed cargo doors: model maintenance

After regenerating the five EDMs, apply `tools\remap_door_args.py` and then `tools\lock_cargo_doors.py`, both with `--importer` pointing to the EDM parser and `--apply`. The latter only freezes door/ramp/deflector key values and ensures an argument count of 905 or greater; damage visibility and fragments are not changed. In-game REVO verification can use `tools\validate_ai.ps1 -Scenario Revo -Receiver F-5EM -OriginalMission -ObserveSeconds 330 -CaptureTanker -Render -TimeoutSeconds 450`. Evidence stays under `TestEvidence`; the private Saved Games profile and its authentication copies are removed after the run. Installation still requires `tools\Install-Damage.ps1`, which keeps a hash-verified backup under `TestEvidence\Backups` and refuses linked destinations.

### Drogue contact geometry

The connector axes and uniform scale match the native KC-130. Each hose has its own two-track native rotation node (43/44 left, 47/48 right), with transform references remapped in parent-before-child order. The visible baskets retain their original size. During contact, arguments 42/71 follow the native linear compression stroke from 0.70 to 1.00; every folding-position breakpoint is included, and folding rotations stay fixed in that interval. The Lua contact points now lie on the visible coupling throats at x=-31.000 m, approximately 0.64 m inside the aft rims; both transverse centres are taken from the basket geometry. The connector remains approximately 0.24 m forward of that point, retaining the native insertion offset. The aft opening faces the receiver; the visible rim is approximately 0.69 m in diameter and the whole funnel approximately 0.76 m wide.

After model regeneration, apply the door repair, then `orient_drogue_connector.py`, `add_hose_swing.py`, `unit_drogue_scale.py`, `native_hose_basis.py`, `rigid_hose_contact.py`, `linear_hose_contact.py` and `calibrate_drogue_offset.py` from `tools`, using `--importer` and `--apply`. Re-run linear calibration after offset calibration. Native reference model/entry options are read-only. Verify visibility and sustained native fuel transfer before deployment. Before the deeper coupling-point adjustment, AI F/A-18 comparison gave KC-390 contact 135.9 s / fuel gain 0.592 versus KC-130 control 136.4 s / 0.592. Repeat verification after geometry changes. These AI results do not replace the separate cockpit-player tests.

### Isolated player verification

`tools\Revo\Start-Revo.ps1 -Receiver <aircraft type> -Label <label>` flies the selected receiver from its cockpit against the AI KC-390. Installed receiver mods are only copied and hash-checked, never edited. The F-5EM test payload equips its IFR probe on station 9 (`{F5EM_PROBEFUEL}`); the AI test generator does the same. Each player run captures the visible probe before returning to the cockpit. Native contact events and measured fuel increase, not merely pilot completion, establish transfer.

Only the explicitly authorized AMX receiver uses `DCS.AMX-KC390Revo-*`, satisfying its existing cockpit guard without altering that guard or creating a permission file. Every other receiver uses `DCS.KC390-RefSuite-*`. Receiver-bound scope and cleanup checks enforce this separation; authentication copies and private profiles are deleted afterwards. `-A4Reference` uses a private copy of the A-4's native refuelling mission. `tools\validate_ai.ps1 -Scenario Revo -Receiver F-5EM -CaptureReceiver -CaptureTanker -ObserveSeconds 330 -Render -TimeoutSeconds 450` also records the F-5EM probe and periodic rear-ramp views.

Player contact acceptance additionally requires radial error <=0.20 m and probe insertion between the visible aft rim and the connector at every native REFUELING event. `tools\Revo\contact_alignment.py` evaluates the exact flown geometry retained with each run and writes `contact-alignment.log/json`. A fuel increase alone is not an aligned-contact PASS. Final approach capture is tightened to 0.12 m with slower closure.

### Ready-to-fly player missions

`Missions\QuickStart\KC-390 REVO Player F-5EM.miz`, `KC-390 REVO Player A-4E-C.miz`, `KC-390 REVO Player FA-18C.miz` and `KC-390 REVO Player UH-60L.miz` start the player airborne, low on fuel, behind the left KC-390 basket. Texaco11 uses 251 MHz AM. Fixed-wing missions use 150 m/s at 2,000 m; the UH-60L mission uses 70 m/s at 1,000 m and a lighter tanker fuel load. Extend the probe where applicable, request rejoin, then ready pre-contact. F-5EM station 9 already carries its IFR probe. The UH-60L 2.1.5 descriptor is Refuelable with a native probe/drogue receptacle; verify the helicopter/tanker speed overlap in game rather than assuming compatibility or impossibility.

The installer includes these four missions in the KC-390 installation only, with the same backup/hash verification as its models. No receiver mod or shared Export/Hook file is changed.

### Final verification state (2026-12-06)

The user confirmed all receivers working in their own flights at 12:03. Independently collected native Player evidence for this geometry: F-5EM (station-9 probe) 18.42 s longest contact / fuel gain 0.2877 / radial error 0.046 m / insertion 0.647 m; A-4E-C 20.50 s / 0.1863 / 0.013 m / insertion 0.591 m; AMX_M 31.98 s / 0.2574 with aligned insertion verified in `contact-alignment.json`. Tanker life remained 20 and arguments 900-904 stayed zero. Damage-fragment and ground closed-door tests also passed.

The automated Hornet pilot did not complete capture in its recorded runs; those logs must not be presented as a transfer PASS. User confirmation is separate evidence. UH-60L probe visibility is the native `AddPropAircraft.FuelProbeEnabled=true` option, not a store; its mission enables it and the cockpit's own probe command is used. Its final automated run was interrupted during wrap-up, so there is no independent recorded fuel-transfer PASS. The final private-pilot Hornet gains and helicopter control adaptations have syntax/regression checks, not a completed final flight certificate.

Model maintenance tools include door remapping/locking, connector orientation and scale compensation, native hose swing/basis, rigid and linear contact calibration, and insertion-offset calibration. `tools\Revo` provides protected player profiles, mission generation, probe visibility capture, native-event summaries and exact-model contact-alignment checks. Generated ready-flight missions and models are installed only into KC-390 with a hash-verified backup; AMX/F-5EM and shared scripts stay unchanged. Test profiles and temporary authentication are removed after flights.
