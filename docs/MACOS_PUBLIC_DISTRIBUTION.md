# macOS Public Distribution

This project produces Public macOS builds from clean committed `main` source and uses the already-qualified centralized signing, notarization, verification, retention, and Homegrown Apps publication services. The central service policies remain authoritative; this file records only the app-specific inputs and integration.

## Version and build allocation

Root `VERSION` and `BUILD_NUMBER` are the only marketing-version and build-number inputs. The existing released version is 4.6.6 (26); the previously delivered Homegrown Apps build 27 and hosted build artifacts consumed build 27. No later build number was found. This migration allocates build 28.

Tests and packaging steps do not increment build numbers. Commit a higher `BUILD_NUMBER` deliberately before a later build. Once the Public builder reserves an output folder, that build number is consumed even if qualification fails; do not reuse it. Preserve the current marketing version unless separately approved.

The Public builder requires a clean `main` checkout, snapshots the exact commit with `git archive`, builds from that extracted snapshot, and records its commit, tree, archive SHA-256, toolchain, and output in `Evidence/build-record.json`. It writes to a unique folder under `~/Development/Validation/PhotosCaptionAssistant-Public-v<version>-build<number>` and refuses to reuse an existing candidate. `Contents/Resources/SidelarkBuildEvidence.json` records the Public category and disabled developer features.

Run from Cernan after implementation and build metadata have been committed:

```sh
/usr/bin/python3 scripts/build_public.py
```

The universal builder uses the existing `scripts/build_app.sh` packaging path, with `BUILD_CATEGORY=Public` and signing deferred to the centralized signing service. Its Public compile flag removes the scan benchmark, legacy Photos identity write/restore probe, and their developer-only controls from the app UI. The local malformed-model response troubleshooting path, regular run errors, run timing, Photos integrations, and existing entitlements remain.

## Qualification and publication

The candidate contains the app and DMG verification manifests, signing plan, and unchanged Photos entitlements. Follow the current central signing and notarization instructions in `~/Development/Tools/sidelark-signing/README.md`, the verifier policy in `~/Development/Tools/sidelark-signing/VERIFICATION.md`, and publisher instructions in `~/Development/Tools/sidelark-publishing/README.md`: sign and verify the app, notarize and staple it, package a DMG containing that app, sign and verify the DMG, then notarize and staple it. Retain and publish only after both final artifacts pass the Public verifier.

The owner-approved publisher registration is:

- ID: `photos-caption`
- Stable Homegrown Apps filename: `Photos Caption Assistant.app`
- Bundle ID: `com.jkfisher.PhotosCaptionAssistant`
- Retention prefix: `PhotosCaptionAssistant`
- Category: Public

Submit the qualified artifacts with both manifests and the build record using `sidelark-publish submit`. Keep the existing version-numbered Homegrown Apps copy until owner runtime acceptance. Do not modify the narrow Homegrown Apps outer-bundle FinderInfo exception.

## GitHub release behavior

The Release workflow remains available through its existing versioned release path and `workflow_dispatch`. Automatic release evaluation runs only when root `VERSION` changes. It compares the new marketing version with the previous effective version, reading the previous root file or, during the initial migration, the previous Info.plist value. Adding `VERSION=4.6.6` therefore does not create or update the already-existing `v4.6.6` release. A `BUILD_NUMBER` change alone does not start a release. Existing tag safety remains in effect. Do not dispatch the Release workflow for a Public Homegrown Apps build.

The separate Build workflow may compile, test, and package on pushes to `main`; it does not increment build numbers or create GitHub releases.

## Photos test safety

Automated tests use test doubles and temporary fixtures. They must not modify a real Photos library asset. CI sets `PDC_RUN_PHOTOS_SCAN_BENCHMARK=0`; only an explicit local opt-in runs the read-only library parity benchmark. Owner runtime acceptance can confirm launch, About version/build, Settings, and the local Diagnostics folder without running a metadata write operation.

## Stage 6F.3 qualification — 4.6.6 (28)

- Source commit: `e2860a032f54224306177e9051d295802858b33d`; committed tree `2ee02fbec28ab041f04176056c7fdff5c32538cd`; `git archive` SHA-256 `de2041a760d32898af23553cd5755a58a25bcf86072ef0e74cd315080e0dca6c`. The builder recorded identical source state before and after the build.
- `env -u PDC_RUN_PHOTOS_SCAN_BENCHMARK swift test` passed. Public-configuration release compilation passed. GitHub Build workflow passed build, tests, package and artifact upload. The GitHub Release gate passed and skipped the release job; no GitHub release was created.
- Public build evidence is in `~/Development/Validation/PhotosCaptionAssistant-Public-v4.6.6-build28/Evidence/build-record.json`. The final app and DMG both passed the Public verifier, including identity, version/build, universal architecture, existing entitlements, Developer ID signature, hardened runtime, timestamp, stapled notarization, and Gatekeeper assessment. The build contains no SwiftPM resource bundles or nested code bundles.
- Signing requests: app `15c149ed-831f-4e53-a2eb-5a5ca241a578`; DMG `3fe30371-2f4b-4d16-9de3-01a0494329da`. Apple accepted and the notarization service stapled and verified the app request `0eca2fa9-cf93-4e40-87ae-7cf474daec49` and DMG request `638d381e-5dc8-4cea-aa91-dadccab787de`.
- Final artifacts: `~/Development/Validation/PhotosCaptionAssistant-Public-v4.6.6-build28/Final/Photos Caption Assistant.app` and `~/Development/Validation/PhotosCaptionAssistant-Public-v4.6.6-build28/Final/Photos-Caption-Assistant-v4.6.6-build-28-macOS-universal.dmg`.

### Publication

- Publisher request: `f87238d0-4690-4437-ad6d-f4ad1e76d8a0`.
- Retained build: `/Volumes/5TB External/Development/Builds/PhotosCaptionAssistant-Public-v4.6.6-build28`.
- Cernan publication state: `installed_verified`; the stable `Photos Caption Assistant.app` is build 28. The published copy passed the existing private-delivery verification with only the qualified outer-bundle FinderInfo warning. Jemison cross-Mac verification and owner runtime acceptance passed on 2026-12-05.
- Owner acceptance: Photos Caption Assistant 4.6.6 (28) passed runtime acceptance on Cernan and Jemison on 2026-12-05. The old `Photos Caption Assistant 4.6.6 (27).app` was moved to Trash after acceptance; the stable build 28 remains in Homegrown Apps. Permanent retained build archives were preserved.
- The publisher's strict retained-DMG verifier reported `dmg.format` and `dmg.mount` unverified in its App Sandbox (`hdiutil attach` returned `Device not configured`). The original candidate DMG passed full verification before submission. Publisher evidence records the byte-identical preflight result and successful in-sandbox signature, stapler, and Gatekeeper checks; retention and publication completed. No manual delivery or central-service change was needed.

### Owner acceptance

From Jemison, confirm iCloud delivery and record the result on Cernan:

```sh
ssh cernan '$HOME/Development/Tools/sidelark-publishing/bin/sidelark-publish remote-script' | /bin/sh -s -- f87238d0-4690-4437-ad6d-f4ad1e76d8a0
```

Then launch the stable app from Homegrown Apps on Cernan and Jemison. Confirm About shows 4.6.6 (28), Settings opens with existing preferences intact, and Diagnostics reveals the local malformed-response folder. This smoke test does not require writing metadata to a Photos library asset. Owner runtime acceptance and Jemison cross-Mac verification are recorded above.
