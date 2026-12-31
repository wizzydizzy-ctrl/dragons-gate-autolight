# Dragon's Gate AutoLight

After the script name, use a unique prefix of at least three letters or a singular or plural form. For example, try `autolight aut` or `autolight stat`. Ambiguous prefixes list the available choices.

AutoLight starts when your area darkens at nightfall or when the game reports “It's too dark to see anything!” in your current room. It starts enabled for races without night vision, including Monitanians. Dragons (including Dracos and Drakes), Leuians, and Hithuals start disabled.

It checks for a lantern, lamp, or torch. It reuses a fresh inventory report from DGHUD when the left hand appears free and uses the last backpack report to choose which light to retrieve first. In darkness it takes the light directly from the backpack, since the game can refuse to show its contents. When the left hand holds gear, AutoLight confirms a light is available, removes the gear, and puts it in the backpack before readying the light. It advances on confirmed equipment replies and checks inventory again if duplicate item names or another inventory command make the selection uncertain. If a light is spent, AutoLight tries another. It respects combat delays and looks again once the light is on.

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

With Dragon’s Gate Core installed, use `dgcore status` and `dgcore update` to manage this package alongside the rest of the suite.
