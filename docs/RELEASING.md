# Releasing Kiro Meter

Ported from kairyu/anyway-connect's pipeline. `.github/workflows/release.yml` does the work.

## What a release is

Bump `VERSION` (dotted integers, e.g. `1.1.0`) and merge it to `main`. That push starts **Release**:

1. **gate** reads `VERSION`. If it changed in this push, it releases `v<VERSION>`. It refuses a final release while the Sparkle keys are not set up, and when `extension/` changed since the previous release without a higher extension version (see below).
2. **release** (macos-26) runs the tests, packages the VSIX at the extension's own version, builds `Kiro Meter.app` with the Developer ID identity (hardened runtime, Sparkle, the VSIX inside), then notarizes and staples it. Only then does it create the tag and a GitHub **prerelease** with:
   - `KiroMeter-v<VERSION>.zip` and `.sha256`
   - `kiro-meter-<extension version>.vsix`
   - `kiro-meter.rb` (the cask)
3. **publish-tap** waits for your approval on the `homebrew-tap` environment. Then it signs `appcast.xml`, attaches it, makes the release **Latest**, and pushes the cask to `kairyu/homebrew-tap`.

Installed copies follow `…/releases/latest/download/appcast.xml`, so nobody is offered the version before the approval. Rejecting the approval leaves a prerelease that reached nobody.

A hand-pushed tag with a hyphen (`v0.2.0-rc.1`) is built and published as a prerelease. It never reaches publish-tap, and rc builds never check for updates.

## Versions

There are three, like anyway-connect's app and helpers:

| Version | Where | Bump when |
|---|---|---|
| App | `VERSION` | every release |
| Extension | `"version"` in `extension/package.json` | anything under `extension/` changed (tests excluded). The gate refuses a release otherwise. |
| Window JSON format | `v` in `extension/src/windowInfo.ts` and `WindowRecord.protocolVersion` in the helper, together | a change an older helper would misread (renamed or retyped field, changed meaning). Adding an optional field is not one. |

The app installs its bundled extension only when that version is newer than the installed one, and every install makes each open Kiro window show "reload needed". So an app release that leaves the extension alone keeps its version and asks for no reload. A helper that reads a newer `v` than it knows shows "app update needed" instead of misreading the file.

## Setup (done 2026-12-17, same as anyway-connect)

| Where | Name | What |
|---|---|---|
| repo secret | `APPLE_CERT_P12` | the shared Developer ID Application cert + key (`Certificates.p12`, no password, expires 2027-02-01), base64 |
| repo secret | `APPLE_API_ISSUER_ID` | your App Store Connect issuer ID (App Store Connect → Users and Access → Integrations) |
| repo secret | `APPLE_API_KEY`, `APPLE_API_KEY_ID` | the App Store Connect API key for this app only (.p8 base64) and its key ID. Also in the login keychain as the notarytool profile `kiro-meter-notary`, which `scripts/notarize.sh` uses locally. |
| repo secret | `HOMEBREW_TAP_DEPLOY_KEY` | private half of the write deploy key "kiro-meter release workflow" on `kairyu/homebrew-tap` |
| environment `homebrew-tap` | secret `SPARKLE_ED_PRIVATE_KEY` | the Sparkle signing seed |
| environment `homebrew-tap` | required reviewer | **not set yet**: GitHub's free plan allows required reviewers on public repos only, and this repo is private. Once it is public, add yourself (Settings → Environments → homebrew-tap → Required reviewers), as on anyway-connect. |
| repo variable | `HOMEBREW_TAP_APPROVAL` | **not set yet**: set to `true` right after adding the reviewer. Until then publish-tap is skipped, so nothing is published without your approval. |
| repo variable | `SPARKLE_SIGNING_CONFIGURED` | `true` |
| environment `homebrew-tap` | secret `OVSX_PAT` | an [Open VSX](https://open-vsx.org) access token for the namespace `kairyu`, "publishing only" (Open VSX → Settings → Access Tokens). Replace it with `gh secret set OVSX_PAT --env homebrew-tap` when it expires or is revoked. Without it publish-tap skips Open VSX; the VSIX is still on each release and inside the app. The namespace ownership claim is [EclipseFdn/open-vsx.org#17668](https://github.com/EclipseFdn/open-vsx.org/issues/17668). |

### Sparkle key

The private key lives in your login keychain, created with Sparkle's `generate_keys --account me.kairyu.kiro-meter` (service `https://sparkle-project.org`, account `me.kairyu.kiro-meter`). The public key is committed in `helper/config/sparkle-public-ed-key.txt`. Losing the private key means installed copies can never be updated again, so keep the keychain backed up.

To re-store the secret from the keychain without writing it to a file:

```sh
security find-generic-password -a me.kairyu.kiro-meter -s https://sparkle-project.org -w \
  | gh secret set SPARKLE_ED_PRIVATE_KEY --env homebrew-tap --repo kairyu/kiro-meter
```

To check that the keychain key matches the committed public key:

```sh
cd helper
security find-generic-password -a me.kairyu.kiro-meter -s https://sparkle-project.org -w | swift scripts/sparkle-key.swift public-key
```

## Locally

```sh
cd helper
scripts/bundle.sh                                   # <VERSION>-dev, Apple Development signed, no updates
KIRO_METER_VERSION=1.0.0 KIRO_METER_SIGN=developer-id scripts/bundle.sh
sh scripts/notarize.sh                              # needs a `kiro-meter-notary` keychain profile
sh scripts/make-cask.sh 1.0.0 <sha256>              # print the cask
```

Test every change on your own Mac before releasing: install the release's zip, or the CI build, into /Applications, then check the menu, the overlays and Check for Updates.
