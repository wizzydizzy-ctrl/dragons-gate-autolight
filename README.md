# Dragon's Gate AutoLight

AutoLight listens for the game's “It's too dark to see anything!” message. It starts enabled for races without night vision, including Monitanians. Dragons (including Dracos and Drakes), Leuians, and Hithuals start disabled.

It checks your inventory for a lantern, lamp, or torch and looks in your backpack when necessary. A usable light is confirmed before removing anything from your left hand. If that hand holds a shield or another item, AutoLight removes it, puts it in the backpack, retrieves the light if needed, and readies it. Commands wait for game replies. If a light is spent or fails to light, AutoLight tries another available source. It looks again once light is confirmed.

Carry an intact light source and one accessible backpack if you have gear to stow or need to retrieve a spare light. A two-handed weapon must be freed manually. After a failed attempt, `autolight now` retries immediately. Scripts that called AutoLight wait for illumination or a room change. AutoLight leaves the light readied until you decide to remove it.

## Install in Mudlet

```lua
lua installPackage("https://github.com/wizzydizzy-ctrl/dragons-gate-autolight/releases/latest/download/AutoLightInstaller.mpackage")
```

- `autolight status` shows the current character's setting.
- `autolight on`, `autolight off`, or `autolight auto` sets a per-character override or restores the race default.
- `autolight now` requests a light immediately.
- `autolight check` and `autolight update` check for and apply GitHub releases.

Build a package with `python3 build.py 0.1.0 --output dist/v0.1.0`.
