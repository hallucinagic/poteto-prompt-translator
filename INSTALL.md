# Install - Poteto Prompt Translator

## Requirements

- macOS 13.0 or newer (Apple silicon arm64 build)
- About 15 MB free disk space

## Option 1: Ad-hoc signed zip

1. Download `PotetoTranslatorEN-macOS-arm64-adhoc.zip`.
2. Unzip and move `PotetoTranslatorEN.app` into `/Applications`.
3. If macOS blocks the app because it is ad-hoc signed (not notarized):
   - Right-click `PotetoTranslatorEN.app` -> **Open** -> **Open**, or
   - Run: `xattr -dr com.apple.quarantine /Applications/PotetoTranslatorEN.app`
4. Launch the app. A white potato icon appears in the menu bar.
5. Press **Option+Space** to show or hide the floating panel.

## Option 2: Build from source

```bash
bash MacApp/build.sh
./MacApp/dist/PotetoTranslatorEN.app/Contents/MacOS/PotetoTranslatorEN --selftest
codesign --verify --deep --strict MacApp/dist/PotetoTranslatorEN.app
```

## Permissions

- Microphone and Speech Recognition are used only when you click the voice button.
- On-device recognition is enabled by default; audio stays in memory and is never saved.

## Troubleshooting

- **Nothing happens on Option+Space:** check that the white potato menu bar icon is
  present, then choose **Open Panel (⌥Space)** from its menu.
- **"App is damaged" on launch:** remove the quarantine attribute as shown above.
- **Settings window:** choose **Settings** from the menu bar or right-click the potato
  mascot and choose **Settings**.

## Privacy

No account, no telemetry, no outbound traffic in local mode. API keys for optional
LLM refinement are stored only in macOS Keychain and sent directly to your provider.
