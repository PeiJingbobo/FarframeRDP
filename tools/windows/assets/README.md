# Farframe Tools application icon

`farframe-tools.ico` is generated directly from the current macOS application
icon source at `Sources/FarframeRDP/AppIcon.icon/Assets/Icon.png`. It contains
16, 20, 24, 32, 40, 48, 64, 128, and 256 pixel PNG-backed icon entries.

Regenerate it on macOS after changing the shared application icon:

```sh
node tools/windows/scripts/generate-app-icon.mjs
```

The same ICO is embedded in the Tools Agent, the touchpad child executable, and
the MSI Installed Apps metadata.
