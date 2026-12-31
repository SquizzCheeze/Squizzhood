# CLAUDE.md

SquizzHood: neighbourhood endeavours (player housing) for World of Warcraft
retail. Split out of Squizzumables on 2026-12-31, before it ever shipped
there. Repo: github.com/SquizzCheeze/Squizzhood.

Blizzard's UI source is at C:\dev\wow-ui-source (live branch); pull it before
checking an API.

## Files (TOC order)

- `Core.lua`: client flag (`ns.BH.IS_FOREVER`, `ns.FOREVER_HAS_HOUSING`),
  the restriction gate (`ns.BH.Gate`), `SquizzHoodDB` setup plus the one-time
  move from `SquizzumablesDB.hood`, the datatext bridge (`ns.DataTexts`:
  Squizzumables' public `SquizzumablesDataTexts`, and/or a LibDataBroker feed
  when another addon carries the library), and the addon compartment.
- `Neighbourhoods.lua`: the engine. Scans (people → houses → endeavours),
  storage (`Hood.DB()` returns `SquizzHoodDB`, nil before ADDON_LOADED),
  visits (secure `visithouse`), public tours, `/sqhood`.
- `Decor.lua`: decor sources: vendors learned on open, the full housing
  catalog, `KNOWN_VENDORS` (endeavour vendors from housing.wowdb.com), the
  wishlist, currency names for costs.
- `EndeavourTheme.lua`: colours, fonts, textures (from the user's mockup build
  pack). Fonts are `CreateFontFamily`s with the game's fonts behind them for
  CJK and Cyrillic.
- `NeighbourhoodsWindow.lua`: the two-pane window at 1000x664, scaled.
- `MinimapButton.lua`: the LibDBIcon minimap button (Libs/ holds LibStub,
  CallbackHandler, LibDataBroker, LibDBIcon).
- `Welcome.lua`: first-run greeting and update notes (`RELEASE_NOTES`, keyed
  by the TOC version; `SquizzHoodDB.lastSeenVersion`). Shares
  `_G.SquizzNotesQueue` with the other Squizz addons: keep that block identical
  to Squizzumables' Core/Welcome.lua.
- `NeighbourhoodsExtras.lua`: favourites and alerts, chat links, the friend
  tooltip panel, background scans, the datatext.

The engine files still use `ns.BH` and `ns.DataTexts`, their names from
Squizzumables; Core.lua provides small stand-ins.

## Rules that matter

- The Visit button is SECURE: attributes only out of combat; the window hides
  at PLAYER_REGEN_DISABLED and comes back after; the action fires on mouse UP.
- `C_NeighborhoodInitiative`'s viewing context is shared with anything else
  that reads it, so background scans stand aside while Vamoose's addons are
  loaded. Vamoose's addons are All Rights Reserved: ideas and API knowledge
  only, never code.
- Replies to `GetOthersOwnedHouses` do not say whose houses they are: ask one
  person at a time.
- Retail only (`## Interface: 120107`). For Forever: add its interface number,
  verify the housing APIs in C:\dev\wow-ui-source-forever, then set
  `ns.FOREVER_HAS_HOUSING = true`.
- New media files need a full game restart, not a `/reload`.

## Checks

No Lua interpreter. Run Squizzumables' scripts against these files (quote paths;
`check-balance.awk` one file per run):

```sh
S="../Squizzumables/.claude"
perl $S/check-strings.pl "<f>"; perl $S/check-backslashes.pl "<f>"; awk -f $S/check-balance.awk "<f>"
exe=$(ls -d "$HOME"/.vscode/extensions/tradeskillmaster.wowlua-ls-*/server/win32-x64/wowlua_ls.exe | tail -1); "$exe" check .
```

Never write Lua containing backslashes through sed/perl; use Edit/Write.

## Releasing

Same toolchain as Squizzumables (BigWigsMods packager, `.github/workflows/release.yml`):
add a `RELEASE_NOTES` entry in Welcome.lua (a few player-facing lines), date
the top CHANGELOG.txt section,
bump `## Version`, then an ANNOTATED tag (`git tag -a v1.0 -m "V1.0"`). Never
tag without asking the user.
