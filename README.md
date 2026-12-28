# Poteto Prompt Translator

> An offline-first macOS floating-panel app that turns rough, colloquial prompts into
> clear, professional, actionable prompts - with first-hand methodology attribution.

## What it is

Poteto Prompt Translator is a macOS floating-panel app for turning rough prompts into
clear, actionable prompts, with first-hand methodology attribution. It runs entirely on
your Mac: a local rule engine rewrites prompts offline in milliseconds, and an optional
LLM refinement mode lets you bring your own API key (stored only in macOS Keychain,
sent over a direct HTTPS connection from your machine).

> **Attribution & Disclaimer:** This is an unofficial community learning tool inspired by
> public posts, talks, and MIT-licensed open-source repositories by Lauren Tan (@poteto),
> cross-referenced with poteto.fyi and community collections. It is not affiliated with
> or endorsed by Lauren Tan, SpaceX SI, xAI, or Cursor. All core ideas, original prompts
> and pstack principles belong to Lauren Tan (@poteto). MIT License, Copyright (c) 2026
> DeaglePC.

## Core Capabilities

| Capability | Details |
| --- | --- |
| Local rewrite engine | Offline, zero-cost, deterministic; preserves every requirement in 2-4 coherent paragraphs |
| Methodology grounding | 302 curated entries with verbatim short English quotes, editor's notes and first-hand links |
| Theme-gated attribution | Each paragraph blends one compatible real entry; citations only include entries actually used |
| Language consistency | Always outputs English, regardless of input language |
| Voice input | AVFoundation + SFSpeechRecognizer, on-device by default, audio kept in memory only |
| Privacy | No account, no telemetry, no third-party SDK, no outbound traffic in local mode |
| Optional LLM refinement | User-supplied key in Keychain, direct provider HTTPS, no relay server |
| Floating panel | Global hotkey Option+Space, non-activating NSPanel, draggable potato mascot, edge avoidance |

## Install

### Option 1: Signed / ad-hoc zip (recommended)

1. Download `PotetoTranslatorEN-macOS-arm64-adhoc.zip` from Releases and unzip.
2. Drag `PotetoTranslatorEN.app` to `/Applications`.
3. On first launch, macOS Gatekeeper may ask to confirm an ad-hoc signed app:
   right-click the app -> **Open**, or run `xattr -dr com.apple.quarantine /Applications/PotetoTranslatorEN.app`.
4. Press **Option+Space** or click the white potato menu bar icon.

### Option 2: Build from source

Requirements: macOS 13+, Swift 5.9+ (Xcode or Command Line Tools), `iconutil` (part of macOS).

```bash
git clone https://github.com/hallucinagic/poteto-prompt-translator-en.git
cd poteto-prompt-translator-en
bash MacApp/build.sh
open MacApp/dist/PotetoTranslatorEN.app
```

`build.sh` compiles with `swiftc`, bundles `MacApp/Resources/*`, writes `Info.plist`,
ad-hoc signs the app, and runs `--selftest`.

## Usage Examples

| Input | What the app does |
| --- | --- |
| `Make this page look more premium` | Rewrites into visual hierarchy, whitespace, contrast, type scale and first-glance checks |
| `The input box is too transparent, please tune it back` | Preserves the exact object and action; adds readability verification at real desktop size |
| `The page loads slowly and spins forever; fix it once and for all` | Distinguishes real latency from perceived latency and adds a recurrence check |
| `After I click Confirm, show the original and optimized prompts together, with no labels or citations` | Keeps every requirement in coherent paragraphs with no numbering or meta fields |
| `Add more features to the home page` | Applies subtract-before-add, then specifies the smallest core-path changes |

Click **Refs · N** (hover or click) to inspect the real methodology entries used in
the output, each with a short verbatim English quote and a first-hand source link.

## Repo Layout

```
.
├── README.md                         # This guide
├── INSTALL.md                        # Ad-hoc install and troubleshooting
└── MacApp/
    ├── build.sh                      # Compile, bundle, sign and selftest
    ├── Package.swift                 # Swift package manifest
    ├── Resources/
    │   ├── corpus.sqlite             # 302 curated entries + FTS5 index
    │   ├── manifest.json             # SHA-256 anchor and attribution metadata
    │   ├── rules.json                # Rules, templates and guardrails
    │   ├── AppIcon.icns              # Original mosaic potato app icon
    │   ├── ATTRIBUTION.txt           # Attribution and licenses
    │   ├── THIRD_PARTY_NOTICES.txt
    │   ├── about_attribution_snapshot.txt
    │   ├── engineer-m-exclusion-log.json
    │   └── link-check.json
    └── Sources/                      # 13 Swift source files
```

## Privacy & Attribution

- Local mode performs all work on your Mac: no account, no telemetry, no analytics,
  no third-party SDK, no network requests.
- Speech recognition defaults to on-device; microphone PCM stays in memory and is
  never written to disk or uploaded.
- Optional LLM refinement sends your prompt only to the provider you configure,
  directly over HTTPS; your API key lives in macOS Keychain.
- Methodology entries are a community distillation of public material by
  Lauren Tan (@poteto). Short quotes are used with attribution and first-hand links;
  editor's notes are explicitly not original quotes.

## Summary

macOS 13+ floating prompt optimizer. 302 real methodology entries,
offline deterministic rewriting, coherent multi-paragraph output, verifiable
citations, optional BYOK LLM refinement, zero telemetry, unofficial learning tool.

## License

MIT License. Copyright (c) 2026 DeaglePC. See `MacApp/Resources/ATTRIBUTION.txt`
for the full Attribution & Disclaimer and source-level licenses.
