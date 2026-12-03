# EbonCards

A helper for **Project Ebonhold's loot cards** (WoW 3.3.5a). Since the 2026-11-29 update, loot is personal: every gear cache and boss drop becomes a choice of up to three cards, and you keep one. EbonCards rates each card for your character, marks the best one, and can work through every waiting choice for you.

## Install

**Easiest:** download `EbonCards-<version>.zip` from the [latest release](../../releases/latest) and unzip it into `Interface\AddOns\`. It already contains a folder named `EbonCards`, so there's nothing to rename.

**From the green Code → Download ZIP button:** that unzips to a folder named `EbonCards-main`. **Rename it to `EbonCards`**, or WoW won't list the addon, because it only loads an addon whose folder name matches its `.toc` file. You should end up with:

```
World of Warcraft\Interface\AddOns\EbonCards\EbonCards.toc
World of Warcraft\Interface\AddOns\EbonCards\EbonCards.lua
```

Not `AddOns\EbonCards-main\...`, and not `AddOns\EbonCards\EbonCards\...`. Then restart the game or `/reload`.

It works on its own and needs no other addon. It reads everything from the ProjectEbonhold addon, which ships with the client.

If **Auctionator** happens to be loaded, EbonCards also uses its AH prices to judge whether disenchanting beats selling, and to value duplicate tomes. Without it, every feature still works (see [How the best card is chosen](#how-the-best-card-is-chosen)).

## What you see

When the cards open, EbonCards adds:

- **A label above each card.** It shows one of:
  - `+12.3%` (green) or `-8.0%` (red): this piece compared with what you wear in that slot
  - `NEW ECHO`: a Tome of Echo you haven't learned
  - `echo (have it)`: a duplicate tome, with its value
  - `SHARD`: a shard, fragment or relic for a legendary or artifact weapon
  - `Mark`: a Mark of Torment
  - `can't use`: the tooltip has red text (wrong armor type, level, and so on)
  - the sell price, for anything else

  The card to take gets a green border and **BEST** (or **BEST: DISENCHANT**), plus the reason.
- **The menu**, docked to the left of the cards. The **−** button folds it down to its title bar. You can also open it any time with `/cards` or the **minimap button** (left-click: menu, right-click: auto-pick on/off, drag to move it).

```
┌ EbonCards ─────────── [-] ┐
│ [ Pick best for all (5) ] │
│ [ Disenchant all (5)    ] │
│ Picking                   │
│ ☐ Always auto-pick        │
│ ☑ New echoes first        │
│ ☐ Duplicate echoes too    │
│ ☑ Legendary shards first  │
│ ☑ Marks of Torment first  │
│ ☑ Suggest disenchanting   │
│ Stat weights              │
│ [ Weights: auto: caster ] │
│ Server loot mode          │
│ [ Always choose         ] │
└───────────────────────────┘
```

## The menu

| Option | What it does |
|---|---|
| **Pick best for all (N)** | Takes the best card of every waiting choice in one go, with no card animations. Chat lists each pick and why. |
| **Disenchant all (N)** | Every waiting choice: keeps a new echo (or a duplicate, if ticked), a legendary shard or an upgrade; otherwise disenchants a card if one can be; otherwise takes the best card. |
| **Always auto-pick** | Every new choice is handled like "Pick best for all" as it arrives, without showing the cards. Off by default. |
| **New echoes first** | A Tome of Echo you haven't learned is always taken, even over an upgrade. Duplicates get no priority. |
| **Duplicate echoes too** | Also take a Tome of Echo you already have (to sell, trade or keep), right after new ones and before shards and upgrades. Off by default. |
| **Legendary shards first** | A shard, fragment or relic for a legendary or artifact weapon is taken right after new echoes, even over an upgrade. |
| **Marks of Torment first** | When nothing is an upgrade, take a Mark of Torment before other items. |
| **Suggest disenchanting** | When nothing is an upgrade, disenchant a green-or-better card instead of taking it to a vendor. With Auctionator loaded, only when its materials are worth more on the AH than its vendor price. |
| **Weights** | Click to cycle the stat profile: auto (from your class), caster, strength, agility. |
| **Server loot mode** | The game's own loot setting (same as the player-frame menu and `/lootmode`): Always choose, Choose in raids / auto in dungeons, Auto (best piece to bags), or Auto + disenchant non-upgrades (needs Enchanting). In the automatic modes the server handles boss loot itself, so EbonCards only sees the choices that still come as cards (gear caches are always a choice). |

## How the best card is chosen

For one choice, in this order:

1. **New echo.** If "New echoes first" is on, take a Tome of Echo whose echo you haven't learned. A tome counts as a duplicate if you've learned it, or if a copy is already in your bags or bank. With several new ones, take the highest echo quality.
2. **Duplicate echo**, if "Duplicate echoes too" is on: a tome you already have (highest echo quality first).
3. **Legendary shard.** If "Legendary shards first" is on, take a shard, fragment or relic for a legendary or artifact weapon (the highest quality, then the biggest stack). The game keeps no list of these, so EbonCards counts any non-gear item of legendary or artifact quality, or one whose name contains Fragment, Shard, Relic, Sliver or Splinter (Soul Shard excluded).
4. **Upgrade.** Take the gear piece with the biggest gain over what you wear.
5. **Mark of Torment**, if "Marks of Torment first" is on.
6. **Another non-gear item**, such as a component.
7. **Disenchant or sell.** If nothing else applies:
   - **Without Auctionator:** if "Suggest disenchanting" is on, disenchant the best green-or-better card that can be disenchanted. Otherwise take the card with the highest vendor price.
   - **With Auctionator:** take whichever card is worth most: its vendor price, its AH price (duplicate tomes), or its disenchanting materials (if "Suggest disenchanting" is on).

**Disenchant all** uses the same order with one difference. After steps 1 to 4 (new echo, duplicate echo if ticked, shard, upgrade), it disenchants whenever any card can be disenchanted, before Marks and everything else. With several, it picks the one whose materials are worth most if Auctionator is loaded, otherwise the highest quality and item level. If the server refuses a disenchant (for example, your skill is too low), the choice stays open and EbonCards takes the best card instead.

**Unlearned affixes are never disenchanted**, in any mode. EbonCards looks the piece's affix up in the game's own affix data (`ProjectEbonhold.AffixDatabase`) and checks it against your learned affixes (`ExtractionService.learnedAffixes`). If that list hasn't loaded yet, it plays safe and doesn't disenchant pieces that carry an affix.

### Where the upgrade % comes from

The % is a simple stat-weight score, not a damage simulation:

1. EbonCards picks a weight profile from your class: **caster** (Priest, Mage, Warlock), **strength** (Paladin, Warrior, Death Knight) or **agility** (Rogue, Hunter). Shaman and Druid use whichever of Strength, Agility or Intellect the character has most of.
2. It multiplies each stat on the card by its weight and adds them up. For example, strength: Strength ×2.0, Hit ×1.4, Crit ×1.2, Attack Power ×1.0, weapon DPS ×4.5, Stamina ×0.25.
3. It scores the piece you wear the same way. Rings and trinkets compare with the weaker one, and a two-hander compares with both hands together.
4. % = (card − worn) / worn. **+20% means a 20% better score for that slot. It does not mean +20% DPS.** An empty slot shows +100%.

What it doesn't know about: tanks and healers (they get DPS weights), hit cap, set bonuses, special equip or proc effects, sockets, enchants, and how your echoes and affixes change what a stat is worth. To change a weight, edit `EbonCardsDB.weights` in the character's SavedVariables, for example `weights = { HIT = 0.3 }`.

## Chat commands

| Command | What it does |
|---|---|
| `/cards` | Open the options menu as its own window (drag it anywhere; Esc or the × closes it) |
| `/cards minimap` | Show or hide the minimap button |
| `/cards help` | List the commands and current settings |
| `/cards all` | Pick best for all |
| `/cards deall` | Disenchant all |
| `/cards auto` | Toggle auto-pick |
| `/cards echoes` | Toggle new echoes first |
| `/cards dupes` | Toggle duplicate echoes too |
| `/cards shards` | Toggle legendary shards first |
| `/cards marks` | Toggle Marks of Torment first |
| `/cards de` | Toggle suggest disenchanting |
| `/cards profile caster\|strength\|agility\|auto` | Set the stat profile |
| `/cards mode [0-3]` | Show or set the server loot mode (3 = auto + disenchant non-upgrades) |
| `/cards stop` | Stop a running Pick best / Disenchant all |

The game's own commands still work: `/cache` reopens the waiting cards, and `/lootmode` (or right-clicking your portrait → Card Loot Setting) sets the server's mode (Always choose, Auto in dungeons, Auto).

## Good to know

- The labels show only while the game's card window is open. If your choices are waiting in the glowing bag on your player frame, click the bag or type `/cache` to open them.
- **Auto-pick keeps the cards closed**, so the menu doesn't appear by itself any more. Type `/cards` to open it anywhere, for example to untick "Always auto-pick". The chat line after each auto-pick reminds you of this.
- Not seeing EbonCards at all? Check the folder name (see [Install](#install)), and that it's ticked in the AddOns list on the character screen. Typing `/cards` in chat should answer.
- After "Pick best for all", "Disenchant all" or auto-pick, new boss loot goes to the glowing bag on your player frame instead of opening the cards. Click the bag or type `/cache` to bring the cards back.
- If your bags fill up, the run stops and says so. The choice stays open.
- Settings are saved per character (`EbonCardsDB`).

## How it works (for developers)

EbonCards reads the same server messages as the game's card window (`ProjectEbonhold\modules\callboard\cache_cards.lua`). ProjectEbonhold allows only one handler per server event, so EbonCards listens to `CHAT_MSG_ADDON` itself (prefix `AAM0x9`) instead of replacing the game's handler.

| Direction | Id | Message |
|---|---|---|
| Server → client | 1248 | `OFFER\|<entry>~<map>~<map name>~<count>~<affix>;...\|<bonus>\|<waiting>\|<de flags>`, `OK\|<entry>\|<bonus>`, `SKIP\|<waiting>`, `FAIL\|bags`, `FAIL\|disenchant`, `FAIL\|<reason>` |
| Client → server | 1246 | pick: `<index 0-based>`, `<index>\|de` (disenchant) or `skip` |
| Client → server | 1247 | send the first waiting choice again (no answer when none is left) |
| Client → server | 1249 | loot mode |

- **Clicking a card yourself** goes through the game's own window untouched. EbonCards only draws its labels and menu on top.
- **Bulk runs** hide the game's card window, then loop over the messages: ask → rate → pick → wait for `OK` → ask again, until the server stops answering.
- **Echo tomes:** a tome's item id is the `requiredSpell` of its echo in `ProjectEbonhold.PerkDatabase` (`isTome = true`). "Learned" comes from `PerkService.GetDiscoveredEchoes()`.

Everything is in `EbonCards.lua`.

## Releasing a new version (for maintainers)

A GitHub Action (`.github/workflows/release.yml`) builds the download zip for you. It runs `build.sh`, which packs the `.toc`, every file the `.toc` lists, and this README into `EbonCards-<version>.zip` under a top-level `EbonCards` folder.

1. Raise `## Version:` in `EbonCards.toc` (for example to `1.8`), commit, and push.
2. Create the tag `v1.8` (it must match the `.toc` version, with a `v` in front). Either:
   - **In GitHub Desktop:** History → right-click the commit → Create Tag… → `v1.8`, then Push origin. Or:
   - **On GitHub:** Releases → Draft a new release → choose a tag → type `v1.8` → Publish release.
3. After a minute or so, the release has `EbonCards-1.8.zip` attached. If the tag and the `.toc` version don't match, the Action fails and says so in the Actions tab.

To build the zip locally: `sh build.sh` (needs `zip`), which writes `dist/EbonCards-<version>.zip`.


NOTE: This addon has been made with AI. There might be bugs I'm not aware of.
