<p align="center">
  <video src="https://github.com/user-attachments/assets/6937f666-ba62-430c-b38c-98e399cd772b" controls width="100%"></video>
</p>

# Islands

> "Awww man, another macOS window manager? 😫"

Yessir.

Hold a key combo (default = `Ctrl+Opt`) then press an arrow key. Focused window snaps to that side. Press again and it squishes further to that side. Simple.

A few other cool things:

- key combo + `Enter` maximizes the window
- key combo + `Cmd` + arrows keeps the window centered when resizing
- got another monitor that way? the window overflows onto it
- drop two windows in the same spot and they become an island: tabs on top show what's in it, and key combo + `Tab` switches between them

**Download:** [latest release](https://github.com/JaimeOrtegaxyz/Islands/releases/latest) · macOS 14+ · Apple Silicon only (not tested on Intel, no plans to chase it)

## Keybindings

| Shortcut | What it does |
|---|---|
| `Ctrl+Opt + ←/→/↑/↓` | Cycle the focused window's size on that axis |
| `Ctrl+Opt + Return` | Maximize |
| `Ctrl+Opt + Cmd + ←/→/↑/↓` | Centered grow / shrink |
| `Ctrl+Opt + Tab` | Next window in the island |
| `Ctrl+Opt + Shift + Tab` | Previous window in the island |

## Snap sizes

Each arrow press steps through a set of fractions. Default is **sixths** (⅙ → ⅓ → ½ → ⅔ → ⅚). In Settings you can switch to:

- **Quarters**: ¼, ½, ¾
- **Sixths**: ⅙, ⅓, ½, ⅔, ⅚
- **Quarters + Sixths**: both, combined. A bit too much imo but hey, who am I to convince you otherwise.

## Settings

Menu bar icon → *Settings…*:

- re-record the base modifier combo (click the chip, press keys, release)
- pick the extra modifiers for centered mode and reverse island
- choose snap profile
- choose what the first press does to a window that isn't snapped yet: *Closest* keeps it near the size it has, *Full edge* fills the whole side (Right gives you full height, Up gives you full width)
- pick the island marker: tabs (icon + title per window) or slim (a short row of dashes)
- toggle launch at login
- restore defaults

## Install

Download the `.dmg` from [Releases](https://github.com/JaimeOrtegaxyz/Islands/releases/latest), drag `Islands.app` into Applications, grant Accessibility when asked.

## Build from source

```bash
git clone https://github.com/JaimeOrtegaxyz/Islands
cd Islands && make
open Islands.app
```

## How it works

Direct Accessibility API calls via `AXUIElement`, plus Carbon for the global hotkeys (still the cleanest way to grab keys system-wide). Windows move instantly. Just like that booty.

## License

MIT. See [LICENSE](LICENSE).

---

Always this longing, this nostalgia<br>
for tropic island we<br>
have never known and yet recall

<sub>— from *The Islands*, Robert Hayden (1978)</sub>
