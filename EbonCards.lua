-- EbonCards: Loot Cards helper (2026-11-29)
-- Project Ebonhold's loot cards (ProjectEbonhold modules\callboard\cache_cards.lua) offer up to 3 items; you keep one.
-- This module reads the same server offer, rates every card for your class, and:
--   * puts a verdict under each card (BEST / +x% / worse / can't use / Mark / sell value)
--   * "Pick best for all" takes the best card of every waiting choice in one go, without the animations
--   * optional auto mode (/cards auto): every new choice is taken the same way as it comes in
--
-- Wire (from cache_cards.lua): server -> SEND_LOOT_CARDS_OFFER "OFFER|<entry>~<map>~<map name>~<count>~<affix>;...|<bonus>|<waiting>|<de>"
-- (<de> = one 0/1 per card, since the 2026-11-30 patch: 1 = you can disenchant it)
-- / "OK|<entry>|<bonus>" / "SKIP|<waiting>" / "FAIL|bags" / "FAIL|disenchant" / "FAIL|<reason>"
-- / "MODE|<n>" (the server loot mode) / "OPENED|<waiting>" (a Hero's Call cache was opened; the game asks again)
-- / "TAKEN|..." and "WAITING|<n>" (automatic modes). Since the 2026-12-03 patch.
-- Client -> REQUEST_LOOT_CARDS_PICK "<index 0-based>" or "<index>|de" (disenchant it) or "skip" (Pass),
-- REQUEST_LOOT_CARDS_OFFER "" (the first waiting choice again; no answer when none is left),
-- REQUEST_LOOT_CARDS_MODE "<n>" (set) or "" (ask): 0 always choose, 1 choose in raids / auto in dungeons,
-- 2 auto (server's best piece), 3 auto + disenchant what is no upgrade (needs Enchanting).
-- The game draws its own Disenchant buttons right under the cards and Pass under the middle one, so our badges sit
-- ABOVE the cards and our button row below Pass.
-- ProjectEbonhold keeps ONE handler per server event (a local table), so we never call onEventReceived: we read
-- CHAT_MSG_ADDON ourselves, next to it.

local PREFIX = "AAM0x9"
local SS_OFFER, CS_PICK, CS_OFFER = 1248, 1246, 1247   -- fallbacks; the live ids are read from ProjectEbonhold

local LC = {}
EbonCards = LC

local function say(msg) DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffEbonCards:|r " .. msg) end
local function db()
  EbonCardsDB = EbonCardsDB or {}
  local c = EbonCardsDB
  if c.preferMarks == nil then c.preferMarks = true end
  c.keys = nil   -- the 1/2/3/SPACE keys were removed in 1.6
  if c.disenchant == nil then c.disenchant = true end
  if c.echoes == nil then c.echoes = true end
  if c.shards == nil then c.shards = true end
  return c
end

local function ids()
  local PE = ProjectEbonhold
  local SS, CS = PE and PE.SS or {}, PE and PE.CS or {}
  return SS.SEND_LOOT_CARDS_OFFER or SS_OFFER, CS.REQUEST_LOOT_CARDS_PICK or CS_PICK, CS.REQUEST_LOOT_CARDS_OFFER or CS_OFFER
end

-- the server's loot mode (what a boss's hand does for this character); nil until the server answers
local CS_MODE = 1249
local lootMode
local MODE_NAMES = {
  [0] = "Always choose",
  [1] = "Choose in raids, auto in dungeons",
  [2] = "Auto: best piece to bags",
  [3] = "Auto + disenchant non-upgrades",
}
local function modeId()
  local CS = ProjectEbonhold and ProjectEbonhold.CS or {}
  return CS.REQUEST_LOOT_CARDS_MODE or CS_MODE
end

local function send(id, body)
  if ProjectEbonhold and ProjectEbonhold.sendToServer then
    ProjectEbonhold.sendToServer(id, body or "")
  else
    local p = tostring(id)
    if body and body ~= "" then p = p .. "\t" .. body end
    SendAddonMessage(PREFIX, p, "WHISPER", UnitName("player"))
  end
end

-- ------------------------------------------------------------------ stat weights
-- Rough value per point, in "spell power / attack power" units. Change them in SavedVariables (EbonCardsDB.weights)
-- if you want; these are only for ranking three pieces of one slot against what you wear.
local S = {
  STR = "ITEM_MOD_STRENGTH_SHORT", AGI = "ITEM_MOD_AGILITY_SHORT", STA = "ITEM_MOD_STAMINA_SHORT",
  INT = "ITEM_MOD_INTELLECT_SHORT", SPI = "ITEM_MOD_SPIRIT_SHORT", SP = "ITEM_MOD_SPELL_POWER_SHORT",
  AP = "ITEM_MOD_ATTACK_POWER_SHORT", CRIT = "ITEM_MOD_CRIT_RATING_SHORT", HASTE = "ITEM_MOD_HASTE_RATING_SHORT",
  HIT = "ITEM_MOD_HIT_RATING_SHORT", EXP = "ITEM_MOD_EXPERTISE_RATING_SHORT", ARP = "ITEM_MOD_ARMOR_PENETRATION_RATING_SHORT",
  DPS = "ITEM_MOD_DAMAGE_PER_SECOND_SHORT", MP5 = "ITEM_MOD_MANA_REGENERATION_SHORT",
  SPEN = "ITEM_MOD_SPELL_PENETRATION_SHORT", FAP = "ITEM_MOD_FERAL_ATTACK_POWER_SHORT",
}
local PROFILES = {
  caster = { INT = 0.45, SPI = 0.25, SP = 1.0, HASTE = 0.8, CRIT = 0.6, HIT = 0.7, STA = 0.25, MP5 = 0.1, SPEN = 0.2, VERS = 0.7 },
  -- Ret: Ebonhold procs scale with AP + SP, so spell power counts too
  strength = { STR = 2.0, AP = 1.0, AGI = 0.8, CRIT = 1.2, HASTE = 0.9, HIT = 1.4, EXP = 1.3, ARP = 1.0, SP = 0.6,
               INT = 0.1, STA = 0.25, DPS = 4.5, VERS = 1.2 },
  agility = { AGI = 2.0, AP = 1.0, STR = 0.5, CRIT = 1.2, HASTE = 0.9, HIT = 1.4, EXP = 1.2, ARP = 1.1, STA = 0.25,
              DPS = 4.5, FAP = 0.4, VERS = 1.2 },
}
local function profileName()
  local c = db()
  if c.profile and PROFILES[c.profile] then return c.profile end
  local _, class = UnitClass("player")
  if class == "PRIEST" or class == "MAGE" or class == "WARLOCK" then return "caster" end
  if class == "PALADIN" or class == "WARRIOR" or class == "DEATHKNIGHT" then return "strength" end
  if class == "ROGUE" or class == "HUNTER" then return "agility" end
  -- shaman / druid: whichever primary stat the character has most of
  local str, agi, int = UnitStat("player", 1), UnitStat("player", 2), UnitStat("player", 4)
  if int >= str and int >= agi then return "caster" end
  return agi >= str and "agility" or "strength"
end
local function weights()
  local c = db()
  local w = {}
  for k, v in pairs(PROFILES[profileName()]) do w[k] = v end
  for k, v in pairs(c.weights or {}) do w[k] = v end
  local byKey = {}
  for short, v in pairs(w) do if S[short] then byKey[S[short]] = v end end
  byKey.VERS = w.VERS
  return byKey
end

local function statValue(link, W)
  if not link then return 0 end
  local stats = GetItemStats(link)
  if not stats then return 0 end
  local v = 0
  for key, amt in pairs(stats) do
    local w = W[key]
    if not w then
      -- Ebonhold's custom stats (Versatility) come with their own key: matched by the shown name
      local label = (_G[key] or key):upper()
      if label:find("VERSATIL") then w = W.VERS end
    end
    if w then v = v + amt * w end
  end
  return v
end

-- ------------------------------------------------------------------ usability (red text in the tooltip)
local tip = CreateFrame("GameTooltip", "EbonCardsScanTip", nil, "GameTooltipTemplate")
local function cantUse(link)
  tip:SetOwner(WorldFrame, "ANCHOR_NONE")
  tip:ClearLines()
  tip:SetHyperlink(link)
  for i = 2, tip:NumLines() do
    for _, side in ipairs({ "Left", "Right" }) do
      local fs = _G["EbonCardsScanTipText" .. side .. i]
      local text = fs and fs:IsShown() and fs:GetText()
      if text and text ~= "" then
        local r, g, b = fs:GetTextColor()
        if r > 0.9 and g < 0.25 and b < 0.25 then tip:Hide(); return text end
      end
    end
  end
  tip:Hide()
  return nil
end

-- ------------------------------------------------------------------ rating the cards
local SLOTS = {
  INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_BODY = { 4 }, INVTYPE_CHEST = { 5 },
  INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 },
  INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 },
  INVTYPE_WEAPON = { 16, 17 }, INVTYPE_SHIELD = { 17 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 },
  INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_THROWN = { 18 },
  INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_RELIC = { 18 },
}

-- value of what you wear where this piece goes (the weakest of two rings / trinkets; a two-hander replaces both hands)
local function wornValue(equipLoc, W)
  if equipLoc == "INVTYPE_2HWEAPON" then
    return statValue(GetInventoryItemLink("player", 16), W) + statValue(GetInventoryItemLink("player", 17), W)
  end
  local best
  for _, slot in ipairs(SLOTS[equipLoc] or {}) do
    local v = statValue(GetInventoryItemLink("player", slot), W)
    if not best or v < best then best = v end
  end
  return best or 0
end

local function isMark(name) return name and name:find("^Mark of Torment") ~= nil end

-- Legendary / artifact weapon shards. The game keeps no list of them (its cards only say a legendary fragment reads
-- "Miscellaneous - Junk"), so: a non-gear item of legendary or artifact quality, or one named like a shard.
local SHARD_WORDS = { "Fragment", "Shard", "Relic", "Sliver", "Splinter" }
local NOT_SHARD = { [6265] = true }   -- Soul Shard (warlock reagent)
local function isShard(entry, name, quality)
  if NOT_SHARD[entry] then return false end
  if (quality or 0) >= 5 then return true end
  if not name then return false end
  for _, w in ipairs(SHARD_WORDS) do if name:find(w) then return true end end
  return false
end

-- ------------------------------------------------------------------ echo tomes
-- A Tome of Echo item id is the requiredSpell of its echo(es) in ProjectEbonhold.PerkDatabase (isTome = true).
-- Learned = PerkService.GetDiscoveredEchoes()[echoId] (what the Echo Journal uses).
local tomeMap   -- item id -> { echo ids }, built once
local function tomeEchoes(itemId)
  if not tomeMap then
    local PE = ProjectEbonhold
    local data = PE and PE.PerkDatabase
    if not data then return nil end
    tomeMap = {}
    for id, p in pairs(data) do
      if type(p) == "table" and p.isTome and (p.requiredSpell or 0) > 0 then
        tomeMap[p.requiredSpell] = tomeMap[p.requiredSpell] or {}
        table.insert(tomeMap[p.requiredSpell], id)
      end
    end
  end
  return tomeMap[itemId]
end

-- "new" = an echo you haven't learned and hold no copy of; "dupe" = learned already, or a copy waits in your bags/bank;
-- nil = not a tome
local function tomeStatus(itemId)
  local echoes = tomeEchoes(itemId)
  if not echoes then return nil end
  if (GetItemCount(itemId, true) or 0) > 0 then return "dupe" end
  local svc = ProjectEbonhold.PerkService
  local disc
  if svc and svc.GetDiscoveredEchoes then
    local ok, d = pcall(svc.GetDiscoveredEchoes)
    if ok and type(d) == "table" then disc = d end
  end
  if not disc then return IsSpellKnown and IsSpellKnown(itemId) and "dupe" or "new" end
  for _, id in ipairs(echoes) do if not disc[id] then return "new" end end
  return "dupe"
end

local function tomeQuality(itemId)
  local q = 0
  for _, id in ipairs(tomeEchoes(itemId) or {}) do
    local p = ProjectEbonhold.PerkDatabase[id]
    if p and (p.quality or 0) > q then q = p.quality end
  end
  return q
end

-- The Ebonhold affix a card carries, and whether you know it at that rank. All from the game itself:
-- ProjectEbonhold.AffixDatabase.byEnchant[<suffix id from the offer>] -> family + rank, and the extraction
-- service's learnedAffixes. learned = nil when that list hasn't loaded yet (unknown: treated as not learned).
local function affixStatus(card)
  local adb = ProjectEbonhold and ProjectEbonhold.AffixDatabase
  local ref = adb and adb.byEnchant and card.affix and card.affix > 0 and adb.byEnchant[card.affix]
  if not ref then return nil end
  local svc = _G.ExtractionService
  if not (svc and svc.learnedAffixes and #svc.learnedAffixes > 0) then return true, nil end
  for _, a in ipairs(svc.learnedAffixes) do
    if a.familyId == ref.familyId and (a.rank or 0) >= (ref.rank or 0) and a.learned then return true, true end
  end
  return true, false
end

-- can this card be disenchanted safely: the server allows it and it carries no affix you still have to learn
-- (disenchanting would lose the chance to learn it)
local function canDE(card)
  if not card.de then return false end
  local aff, learned = affixStatus(card)
  if aff and learned ~= true then return false end
  return true
end

-- AH value of its materials, only when Auctionator happens to be loaded (never required), or nil
local function matValue(itype, quality, ilvl)
  if not Atr_CalcDisenchantPrice then return nil end
  local v = Atr_CalcDisenchantPrice(itype, quality, ilvl)
  return v and v > 0 and v or nil
end

local function deValue(card, itype, quality, ilvl)
  if not db().disenchant or not canDE(card) then return nil end
  return matValue(itype, quality, ilvl)
end

local function rateCard(card, W)
  local name, link, quality, ilvl, _, itype, _, _, equipLoc, _, sell = GetItemInfo(card.item)
  card.name, card.link, card.sell = name, link or card.item, (sell or 0) * (card.count or 1)
  card.quality, card.ilvl = quality or 0, ilvl or 0
  card.matV = canDE(card) and matValue(itype, quality, ilvl) or nil
  card.deV = deValue(card, itype, quality, ilvl)
  if equipLoc and equipLoc ~= "" and SLOTS[equipLoc] then
    local red = link and cantUse(link)
    if red then
      card.kind, card.gain, card.why = "unusable", -1e9, "can't use (" .. red .. ")"
      return
    end
    local mine, worn = statValue(link, W), wornValue(equipLoc, W)
    card.kind, card.gain = "gear", mine - worn
    card.pct = worn > 0 and (mine - worn) / worn * 100 or (mine > 0 and 100 or 0)
    return
  end
  local tome = tomeStatus(card.entry)
  if tome == "new" then card.kind, card.why = "echo", "new echo: " .. (name or "tome") return end
  if tome == "dupe" then
    -- a duplicate is only worth what it sells for: a vendor, or the AH when Auctionator is loaded
    local ah = Atr_GetAuctionBuyout and name and Atr_GetAuctionBuyout(name)
    card.kind, card.why = "dupe", "echo you already have"
    if ah and ah > card.sell then card.sell = ah end
    return
  end
  if isMark(name) then card.kind, card.why = "mark", "Mark of Torment" return end
  if isShard(card.entry, name, quality) then card.kind, card.why = "shard", "legendary shard: " .. (name or "item") return end
  card.kind, card.why = "other", name or "item"
end

local function money(c)
  if not c or c <= 0 then return "no value" end
  local g = math.floor(c / 10000)
  if g > 0 then return g .. "g" end
  return math.floor(c / 100) .. "s"
end

-- rates all cards and returns the index (1-based) of the one to take, a short reason, and true when that card
-- should be disenchanted instead of taken
local function chooseBest(offer)
  local W = weights()
  for _, card in ipairs(offer.cards) do rateCard(card, W) end
  -- an echo you don't have beats everything (the best quality one when there are several)
  if db().echoes then
    local ebest, eq
    for i, card in ipairs(offer.cards) do
      if card.kind == "echo" then
        local q = tomeQuality(card.entry)
        if not eq or q > eq then ebest, eq = i, q end
      end
    end
    if ebest then return ebest, offer.cards[ebest].why end
  end
  -- "Duplicate echoes too": a tome you already have comes right after a new one (to sell, trade or keep)
  if db().dupes then
    local dbest, dq
    for i, card in ipairs(offer.cards) do
      if card.kind == "dupe" then
        local q = tomeQuality(card.entry)
        if not dq or q > dq then dbest, dq = i, q end
      end
    end
    if dbest then return dbest, "duplicate echo: " .. (offer.cards[dbest].name or "tome") end
  end
  -- then a legendary / artifact shard, also over an upgrade (the highest quality, then the biggest stack)
  if db().shards then
    local sbest, sv
    for i, card in ipairs(offer.cards) do
      if card.kind == "shard" then
        local v = card.quality * 100000 + (card.count or 1)
        if not sv or v > sv then sbest, sv = i, v end
      end
    end
    if sbest then return sbest, offer.cards[sbest].why end
  end
  local best, bestGain
  for i, card in ipairs(offer.cards) do
    if card.kind == "gear" and card.gain > 0.5 and (not bestGain or card.gain > bestGain) then best, bestGain = i, card.gain end
  end
  if best then return best, string.format("upgrade +%.1f%%", offer.cards[best].pct or 0) end
  local c = db()
  if c.preferMarks then
    for i, card in ipairs(offer.cards) do if card.kind == "mark" then return i, "no upgrade: Mark of Torment" end end
  end
  for i, card in ipairs(offer.cards) do
    if card.kind == "other" or card.kind == "echo" or card.kind == "shard" then return i, "no upgrade: " .. card.why end
  end
  -- nothing useful: the one worth most, sold to a vendor or disenchanted (AH value of the materials)
  local sellBest, sellV, sellDE = 1, -1, false
  for i, card in ipairs(offer.cards) do
    if card.kind ~= "mark" then
      if card.sell > sellV then sellBest, sellV, sellDE = i, card.sell, false end
      if card.deV and card.deV > sellV then sellBest, sellV, sellDE = i, card.deV, true end
    end
  end
  if sellDE then return sellBest, "no upgrade: disenchant (~" .. money(sellV) .. " on the AH)", true end
  -- no AH prices (Auctionator not loaded): disenchant an uncommon-or-better piece rather than vendor it, the
  -- highest quality / item level one (materials from green+ gear are worth more than its vendor price)
  if c.disenchant and not Atr_CalcDisenchantPrice then
    local deBest, dv
    for i, card in ipairs(offer.cards) do
      if card.kind ~= "mark" and card.quality >= 2 and canDE(card) then
        local v = card.quality * 1000 + card.ilvl
        if not dv or v > dv then deBest, dv = i, v end
      end
    end
    if deBest then return deBest, "no upgrade: disenchant", true end
  end
  return sellBest, "no upgrade: sells for " .. money(sellV)
end

-- "Disenchant all": a choice with an upgrade keeps it; otherwise disenchant a card whenever one can be (the one whose
-- materials are worth most, else the highest quality / item level); a choice with none gets the normal best pick
local function chooseDisenchant(offer)
  local i0, why0, de0 = chooseBest(offer)   -- rates the cards too
  -- a real upgrade is always kept
  local up = offer.cards[i0]
  if up and up.kind == "gear" and up.gain > 0.5 then return i0, "kept: " .. why0, false end
  -- so is an echo you don't have
  if up and up.kind == "echo" and db().echoes then return i0, "kept: " .. why0, false end
  if up and up.kind == "dupe" and db().dupes then return i0, "kept: " .. why0, false end
  -- and a legendary shard
  if up and up.kind == "shard" and db().shards then return i0, "kept: " .. why0, false end
  local best, bv
  for i, card in ipairs(offer.cards) do
    if canDE(card) then
      local v = card.matV or (card.quality * 1000 + card.ilvl) * 1e-6
      if not bv or v > bv then best, bv = i, v end
    end
  end
  if best then
    local card = offer.cards[best]
    return best, card.matV and ("disenchant all (~" .. money(card.matV) .. " on the AH)") or "disenchant all", true
  end
  return i0, "can't disenchant: " .. why0, de0
end

-- ------------------------------------------------------------------ reading the server
local function parseOffer(body)
  local list, bonus, waiting = body:match("^OFFER|([^|]*)|(%d)|?(%d*)")
  if not list then return nil end
  local deFlags = body:match("^OFFER|[^|]*|%d|%d*|([01]*)") or ""   -- an older server sends none
  local offer = { cards = {}, waiting = tonumber(waiting) or 0, body = body }
  for part in list:gmatch("[^;]+") do
    local entry, map, mapName, count, affix = part:match("^(%d+)~(%d+)~([^~]*)~?(%d*)~?(%-?%d*)$")
    if entry and #offer.cards < 3 then
      affix = tonumber(affix) or 0
      local item = affix ~= 0 and ("item:" .. entry .. ":0:0:0:0:0:" .. affix) or ("item:" .. entry)
      local n = #offer.cards + 1
      table.insert(offer.cards, { entry = tonumber(entry), item = item, count = tonumber(count) or 1, affix = affix,
        de = deFlags:sub(n, n) == "1" })
    end
  end
  if #offer.cards == 0 then return nil end
  return offer
end

local function askItems(offer)
  local ready = true
  for _, card in ipairs(offer.cards) do
    if not GetItemInfo(card.item) then
      ready = false
      tip:SetOwner(WorldFrame, "ANCHOR_NONE"); tip:SetHyperlink(card.item); tip:Hide()
    end
  end
  return ready
end

local driver = CreateFrame("Frame")
local inflight = {}
local bulk = nil          -- { step, deadline, taken, offer }
local current = nil       -- the last offer the server sent
local overlay             -- forward
local menuStandalone = false   -- the menu is open as a window of its own (/cards), not beside the cards
local menuWaiting               -- choices waiting, as last shown on the menu's buttons

local function onServer(body)
  local kind = body:match("^(%u+)|")
  if kind == "OFFER" then
    current = parseOffer(body)
    if current then
      current.at = GetTime()
      askItems(current)
      if bulk and bulk.step == "request" then
        bulk.step, bulk.offer, bulk.deadline = "loading", current, GetTime() + 3
      elseif not bulk and db().auto then
        LC:StartBulk(true)
      end
    end
  elseif kind == "OK" then
    if bulk and bulk.step == "picked" then
      bulk.taken = bulk.taken + 1
      bulk.step, bulk.deadline = "request", GetTime() + 4
      local _, _, CS_O = ids()
      send(CS_O, "")
    end
  elseif kind == "FAIL" then
    if bulk then
      if body:match("^FAIL|disenchant") and bulk.step == "picked" and bulk.lastIndex and bulk.offer then
        -- the server refused the disenchant (skill too low?): the cards stay, so choose again without disenchanting
        for _, card in ipairs(bulk.offer.cards) do card.de = false end
        bulk.step, bulk.deadline, bulk.lastIndex = "loading", GetTime() + 3, nil
      elseif body:match("^FAIL|bags") then LC:StopBulk("your bags are full") else LC:StopBulk("the server said " .. body) end
    end
  elseif kind == "MODE" then
    local m = tonumber(body:match("^MODE|(%d+)"))
    if m and MODE_NAMES[m] then
      local changed = lootMode ~= nil and lootMode ~= m
      lootMode = m
      if changed then say("server loot mode: " .. MODE_NAMES[m] .. ".") end
      if LC.RefreshMenu then LC:RefreshMenu() end
    end
  end
  -- OPENED / TAKEN / WAITING / SKIP need nothing here: the game handles them, and an OPENED is followed by an OFFER
end

function LC:SetLootMode(m)
  if not MODE_NAMES[m] then return end
  send(modeId(), tostring(m))
end

driver:RegisterEvent("CHAT_MSG_ADDON")
driver:SetScript("OnEvent", function(_, event, prefix, payload)
  if prefix ~= PREFIX or not payload then return end
  local evtStr, rest = payload:match("^(%d+)\t(.*)$")
  if not evtStr or tonumber(evtStr) ~= (ids()) then return end
  local mid, idx, tot, slice = rest:match("^@(%x%x%x%x)\t(%x%x%x)/(%x%x%x)\t(.*)$")
  if mid then
    local rec = inflight[mid] or { total = tonumber(tot, 16), got = 0, parts = {} }
    inflight[mid] = rec
    local i = tonumber(idx, 16)
    if not rec.parts[i] then rec.parts[i], rec.got = slice, rec.got + 1 end
    if rec.got < rec.total then return end
    inflight[mid] = nil
    rest = table.concat(rec.parts, "", 1, rec.total)
  end
  onServer(rest)
end)

-- ------------------------------------------------------------------ the game's card window
local function cardFrame() return _G.EbonholdCacheCards end

-- the three click areas of the game's cards: Buttons of the card size, children of the card window, in card order
local function hitButtons()
  local f = cardFrame()
  local out = {}
  if not f then return out end
  for _, child in ipairs({ f:GetChildren() }) do
    if child:GetObjectType() == "Button" and math.abs((child:GetWidth() or 0) - 216) < 1 then table.insert(out, child) end
  end
  return out
end

-- hides the game's cards without its "your loot cards are waiting" line
local function hideGameCards()
  local f = cardFrame()
  if not (f and f:IsShown()) then return end
  local cf = DEFAULT_CHAT_FRAME
  local orig = cf.AddMessage
  cf.AddMessage = function() end
  local ok = pcall(f.Hide, f)
  cf.AddMessage = orig
  if not ok then f:Hide() end
end

local function hideBag()
  local bag = _G.EbonholdLootCardsBag
  if bag then if bag.spin then bag.spin:Stop() end bag:Hide() end
end

-- ------------------------------------------------------------------ pick best for all
-- mode "de" = Disenchant all (disenchant whenever a card can be, else the best pick)
function LC:StartBulk(quiet, mode)
  if bulk then return end
  bulk = { step = "request", deadline = GetTime() + 4, taken = 0, quiet = quiet, mode = mode, log = {} }
  hideGameCards()
  if overlay then overlay:Hide() end
  local _, _, CS_O = ids()
  send(CS_O, "")
  if not quiet then
    say(mode == "de" and "disenchanting every waiting choice that can be; the others get their best card..."
      or "taking the best card of every waiting choice...")
  end
end

function LC:StopBulk(reason)
  if not bulk then return end
  local b = bulk
  bulk = nil
  if reason == "done" then
    hideBag()
    if b.taken > 0 or not b.quiet then
      say(string.format("done: %d choice(s) taken.", b.taken)
        .. (db().auto and "  (auto-pick is on: type /cards for the options)" or ""))
    end
  else
    say(string.format("stopped after %d choice(s): %s.", b.taken, reason or "?"))
  end
end

local function bulkTick(now)
  local b = bulk
  -- the game opens its cards on the same offer we answer: keep them closed while we pick
  hideGameCards()
  if b.step == "loading" then
    if askItems(b.offer) or now > b.deadline then
      local i, why, de
      if b.mode == "de" then i, why, de = chooseDisenchant(b.offer) else i, why, de = chooseBest(b.offer) end
      local card = b.offer.cards[i]
      local _, CS_P = ids()
      b.step, b.deadline, b.lastIndex = "picked", now + 5, de and i or nil
      send(CS_P, de and ((i - 1) .. "|de") or tostring(i - 1))
      say(string.format("%s %s%s - %s", de and "disenchanted" or "took", card.link or card.item,
        (card.count or 1) > 1 and (" x" .. card.count) or "", why))
    end
  elseif now > b.deadline then
    if b.step == "request" then LC:StopBulk("done") else LC:StopBulk("no answer from the server") end
  end
end

-- ------------------------------------------------------------------ overlay on the game's cards
local function makeOverlay()
  local o = CreateFrame("Frame", "EbonCardsOverlay", UIParent)
  o:SetAllPoints(UIParent)
  o:SetFrameStrata("DIALOG")
  o:SetFrameLevel(200)
  o:EnableMouse(false)
  o:Hide()
  o.badges = {}
  for i = 1, 3 do
    local b = CreateFrame("Frame", nil, o)
    b:SetSize(210, 34)
    b:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 10,
                    insets = { left = 2, right = 2, top = 2, bottom = 2 } })
    b:SetBackdropColor(0, 0, 0, 0.85)
    b.top = b:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    b.top:SetPoint("TOP", 0, -4)
    b.bot = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.bot:SetPoint("BOTTOM", 0, 4)
    b.bot:SetWidth(200)
    o.badges[i] = b
  end
  -- ---- the menu: docked left of the cards while they're up (paintOverlay), or a window of its own (/cards,
  -- LC:OpenMenu) - with auto-pick on the cards never open, so the menu must be reachable without them.
  -- Parented to UIParent, not the overlay, so it can show on its own.
  local PANEL_W = 214
  local m = CreateFrame("Frame", "EbonCardsMenu", UIParent)
  m:Hide()
  m:SetClampedToScreen(true)
  m:SetMovable(true)
  m:RegisterForDrag("LeftButton")
  m:SetScript("OnDragStart", function(self) if menuStandalone then self:StartMoving() end end)
  m:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local x, y = self:GetCenter()
    db().menuPos = { x, y }
  end)
  m:SetScript("OnHide", function() menuStandalone = false end)
  tinsert(UISpecialFrames, "EbonCardsMenu")   -- Esc closes it
  m:SetWidth(PANEL_W)
  m:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                  tile = true, tileSize = 16, edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  m:SetBackdropColor(0, 0, 0, 0.9)
  m:SetBackdropBorderColor(0.6, 0.45, 0.9, 1)
  m:EnableMouse(true)
  -- above other HUD panels on the right of the screen (Ebonhold's instance tracker covered it at DIALOG)
  m:SetFrameStrata("FULLSCREEN_DIALOG")
  m:SetFrameLevel(10)
  o.menu = m
  local title = m:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 10, -9)
  title:SetText("EbonCards")
  -- collapse / expand
  local fold = CreateFrame("Button", "EbonCardsMenuFold", m, "UIPanelButtonTemplate")
  fold:SetSize(22, 18)
  fold:SetPoint("TOPRIGHT", -6, -6)
  fold:SetScript("OnClick", function() db().menuCollapsed = not db().menuCollapsed; LC:LayoutMenu() end)
  o.fold = fold
  -- close cross, only on the standalone window (beside the cards, the game's own close does it)
  local close = CreateFrame("Button", "EbonCardsMenuClose", m, "UIPanelCloseButton")
  close:SetSize(26, 26)
  close:SetPoint("RIGHT", fold, "LEFT", 2, 0)
  close:SetScript("OnClick", function() m:Hide() end)
  o.close = close
  o:SetScript("OnShow", function() o.close:Hide(); m:Show() end)
  o:SetScript("OnHide", function() if not menuStandalone then m:Hide() end end)
  m.body = CreateFrame("Frame", nil, m)
  -- a full rect (top AND bottom): a frame with no height draws none of its children on this client
  m.body:SetPoint("TOPLEFT", 0, -28)
  m.body:SetPoint("BOTTOMRIGHT", 0, 0)
  local body, y = m.body, 0

  local function button(name, text, onClick)
    local b = CreateFrame("Button", name, body, "UIPanelButtonTemplate")
    b:SetSize(PANEL_W - 20, 22)
    b:SetPoint("TOP", body, "TOP", 0, y)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    y = y - 26
    return b
  end
  local function header(text)
    y = y - 4
    local h = body:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    h:SetPoint("TOPLEFT", 10, y)
    h:SetText(text)
    y = y - 16
  end
  local checks = {}
  local function check(name, key, text, tipText, onChange)
    local c = CreateFrame("CheckButton", name, body, "UICheckButtonTemplate")
    c:SetSize(22, 22)
    c:SetPoint("TOPLEFT", 8, y)
    local label = _G[name .. "Text"]
    label:SetText(text)
    label:SetFontObject("GameFontHighlightSmall")
    c:SetScript("OnClick", function(self)
      db()[key] = self:GetChecked() and true or false
      if onChange then onChange(db()[key]) end
      o.paintedFor = nil   -- the verdicts may change: repaint
    end)
    c:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(text)
      GameTooltip:AddLine(tipText, 1, 1, 1, true)
      GameTooltip:Show()
    end)
    c:SetScript("OnLeave", function() GameTooltip:Hide() end)
    c.key = key
    table.insert(checks, c)
    y = y - 22
    return c
  end
  o.checks = checks

  local all = button("EbonCardsPickAll", "Pick best for all", function() LC:StartBulk(false) end)
  o.all = all
  local deall = button("EbonCardsDisenchantAll", "Disenchant all", function() LC:StartBulk(false, "de") end)
  deall:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Disenchant all")
    GameTooltip:AddLine("Every waiting choice: disenchant a card when one can be (the one whose materials are worth most).", 1, 1, 1, true)
    GameTooltip:AddLine("A choice with nothing to disenchant gets its best card instead.", 1, 1, 1, true)
    GameTooltip:AddLine("A choice with a new echo or an upgrade keeps it. Pieces with an affix you haven't learned are never disenchanted.", 0.5, 1, 0.5, true)
    GameTooltip:Show()
  end)
  deall:SetScript("OnLeave", function() GameTooltip:Hide() end)
  o.deall = deall

  header("Picking")
  o.auto = check("EbonCardsAuto", "auto", "Always auto-pick",
    "Every new choice takes its best card as it comes in, without showing the cards.",
    function(on)
      say(on and "auto-pick ON: every new choice takes its best card." or "auto-pick off.")
      if on then LC:StartBulk(true) end
    end)
  check("EbonCardsEchoes", "echoes", "New echoes first",
    "A Tome of Echo you haven't learned is always taken, even over an upgrade. For tomes you already have, see \"Duplicate echoes too\".")
  check("EbonCardsDupes", "dupes", "Duplicate echoes too",
    "Also take a Tome of Echo you already have (to sell, trade or keep), right after new ones and before shards and upgrades.")
  check("EbonCardsShards", "shards", "Legendary shards first",
    "A shard, fragment or relic for a legendary / artifact weapon is taken right after new echoes, even over an upgrade. Recognized by legendary quality or a name with Fragment, Shard, Relic, Sliver or Splinter.")
  check("EbonCardsMarks", "preferMarks", "Marks of Torment first",
    "When nothing is an upgrade, take a Mark of Torment before other items.")
  check("EbonCardsDE", "disenchant", "Suggest disenchanting",
    "When nothing is an upgrade, disenchant a green-or-better card instead of taking it to a vendor. (With Auctionator loaded: only when its materials are worth more on the AH than its vendor price.)")

  header("Stat weights")
  local prof = button("EbonCardsProfile", "", function()
    local order = { "auto", "caster", "strength", "agility" }
    local cur = db().profile or "auto"
    local nxt = "auto"
    for i, v in ipairs(order) do if v == cur then nxt = order[i % #order + 1] end end
    db().profile = (nxt ~= "auto") and nxt or nil
    o.paintedFor = nil
    LC:RefreshMenu()
  end)
  prof:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Stat weights")
    GameTooltip:AddLine("Click to cycle: auto (from your class) / caster / strength / agility.", 1, 1, 1, true)
    GameTooltip:AddLine("The % on each card compares its weighted stats with the piece you wear.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  prof:SetScript("OnLeave", function() GameTooltip:Hide() end)
  o.prof = prof

  header("Server loot mode")
  local modeBtn = button("EbonCardsLootMode", "", function(self)
    local list = { { text = "Server loot mode", isTitle = true, notCheckable = true } }
    for i = 0, 3 do
      table.insert(list, { text = MODE_NAMES[i], checked = lootMode == i, func = function() LC:SetLootMode(i) end })
    end
    o.modeMenu = o.modeMenu or CreateFrame("Frame", "EbonCardsLootModeMenu", UIParent, "UIDropDownMenuTemplate")
    EasyMenu(list, o.modeMenu, self, 0, 0, "MENU")
  end)
  modeBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Server loot mode")
    GameTooltip:AddLine("What the server does with a boss's cards for this character (same setting as the game's player-frame menu and /lootmode).", 1, 1, 1, true)
    GameTooltip:AddLine("Auto + disenchant = the server's own \"Disenchant all\" in dungeons and raids (needs Enchanting). Gear caches are always a choice.", 0.5, 1, 0.5, true)
    GameTooltip:AddLine("EbonCards' picking rules apply only to choices that reach you as cards.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  modeBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  o.modeBtn = modeBtn

  y = y - 6
  o.bodyH = -y
  return o
end

-- collapsed = the title bar only
function LC:LayoutMenu()
  local o = overlay
  if not o then return end
  local folded = db().menuCollapsed
  if folded then o.menu.body:Hide() else o.menu.body:Show() end
  o.menu:SetHeight(folded and 30 or (30 + o.bodyH))
  o.fold:SetText(folded and "+" or "-")
end

local function paintOverlay()
  local o = overlay
  local hits = hitButtons()
  local i0, why, de0 = chooseBest(current)
  for i, b in ipairs(o.badges) do
    local card, h = current.cards[i], hits[i]
    if card and h and h:IsShown() then
      b:ClearAllPoints()
      b:SetPoint("BOTTOM", h, "TOP", 0, 6)   -- above the card: the game's Disenchant button is under it
      local r, g, bl, top, bot = 0.8, 0.8, 0.8, "", ""
      if card.kind == "gear" then
        if card.gain > 0.5 then r, g, bl = 0.2, 1, 0.2; top = string.format("+%.1f%%", card.pct or 0)
        else r, g, bl = 1, 0.35, 0.35; top = string.format("%.1f%%", card.pct or 0) end
        bot = "vs what you wear"
      elseif card.kind == "unusable" then r, g, bl = 1, 0.2, 0.2; top = "can't use"; bot = card.why
      elseif card.kind == "mark" then r, g, bl = 1, 0.82, 0; top = "Mark"; bot = "upgrades Torment gear"
      elseif card.kind == "echo" then r, g, bl = 0.75, 0.5, 1; top = "NEW ECHO"; bot = "you don't have this echo yet"
      elseif card.kind == "shard" then r, g, bl = 1, 0.5, 0; top = "SHARD"; bot = "for a legendary / artifact weapon"
      elseif card.kind == "dupe" then r, g, bl = 0.6, 0.6, 0.6; top = "echo (have it)"; bot = "worth " .. money(card.sell)
      else top = card.name or "item"; bot = "sells for " .. money(card.sell) end
      if i == i0 then
        top = de0 and "BEST: DISENCHANT" or ("BEST  " .. top)
        bot = why
        b:SetBackdropBorderColor(0.2, 1, 0.2, 1)
      else
        b:SetBackdropBorderColor(0.4, 0.4, 0.4, 0.8)
      end
      b.top:SetText(top); b.top:SetTextColor(r, g, bl)
      b.bot:SetText(bot)
      b:Show()
    else
      b:Hide()
    end
  end
  menuStandalone = false   -- the cards are up: the menu docks to them
  LC:RefreshMenu(current.waiting + 1)
  -- dock to the left of the first card shown (its top): the right side has the close cross and HUD panels
  local first
  for i = 3, 1, -1 do if current.cards[i] and hits[i] and hits[i]:IsShown() then first = hits[i] end end
  o.menu:ClearAllPoints()
  if first then o.menu:SetPoint("TOPRIGHT", first, "TOPLEFT", -22, 0) else o.menu:SetPoint("RIGHT", UIParent, "CENTER", -380, 0) end
  o.close:Hide()
  LC:LayoutMenu()
end

-- the menu's texts and ticks; n = choices waiting (nil when unknown: the standalone window)
function LC:RefreshMenu(n)
  local o = overlay
  if not o then return end
  if n then menuWaiting = n end
  n = n or menuWaiting
  o.all:SetText((n and n > 1) and ("Pick best for all (" .. n .. ")") or "Pick best for all")
  o.deall:SetText((n and n > 1) and ("Disenchant all (" .. n .. ")") or "Disenchant all")
  for _, c in ipairs(o.checks) do c:SetChecked(db()[c.key] and true or false) end
  local pn = db().profile and db().profile or ("auto: " .. profileName())
  o.prof:SetText("Weights: " .. pn)
  o.modeBtn:SetText(lootMode and MODE_NAMES[lootMode] or "Loot mode: ?")
end

-- the menu as a window of its own, with no cards up (/cards): where you left it, else the middle of the screen
function LC:OpenMenu()
  overlay = overlay or makeOverlay()
  local o = overlay
  if o:IsShown() then return end   -- the cards are up: the menu is already beside them
  menuWaiting = nil
  menuStandalone = true
  LC:RefreshMenu()
  o.menu:ClearAllPoints()
  local pos = db().menuPos
  if pos then o.menu:SetPoint("CENTER", UIParent, "BOTTOMLEFT", pos[1], pos[2])
  else o.menu:SetPoint("CENTER", UIParent, "CENTER", 0, 60) end
  o.close:Show()
  LC:LayoutMenu()
  o.menu:Show()
end

-- ------------------------------------------------------------------ main loop
driver:SetScript("OnUpdate", function()
  local now = GetTime()
  if bulk then bulkTick(now) end
  local f = cardFrame()
  local want = f and f:IsShown() and current and not bulk and (now - (current.at or 0)) > 0.9
  if want and current and askItems(current) == false and now - current.at < 3 then want = false end
  if want then
    overlay = overlay or makeOverlay()
    if not overlay:IsShown() or overlay.paintedFor ~= current then
      paintOverlay()
      overlay.paintedFor = current
      overlay:Show()
    end
  elseif overlay and overlay:IsShown() then
    overlay:Hide()
  end
end)

-- open the standalone menu, or close it when it's open
function LC:ToggleMenu()
  local m = _G.EbonCardsMenu
  if m and m:IsShown() and menuStandalone then m:Hide() else LC:OpenMenu() end
end

-- ------------------------------------------------------------------ minimap button
-- A plain named Button on the Minimap with an OnClick, so DragonUI's button collector picks it up like any launcher.
-- Left-click: the menu. Right-click: auto-pick on/off. Drag: move it around the minimap.
local CARD_ICONS = { "Interface\\Icons\\INV_Misc_Ticket_Tarot_Madness", "Interface\\Icons\\INV_Misc_Note_02" }
local minimapBtn
local function makeMinimapButton()
  local b = CreateFrame("Button", "EbonCardsMinimapButton", Minimap)
  b:SetWidth(31); b:SetHeight(31)
  b:SetFrameStrata("MEDIUM"); b:SetFrameLevel(8)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local bg = b:CreateTexture(nil, "BACKGROUND")
  bg:SetWidth(20); bg:SetHeight(20); bg:SetPoint("TOPLEFT", 7, -5)
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  local ic = b:CreateTexture(nil, "ARTWORK")
  ic:SetWidth(17); ic:SetHeight(17); ic:SetPoint("TOPLEFT", 7, -6)
  if not ic:SetTexture(CARD_ICONS[1]) then ic:SetTexture(CARD_ICONS[2]) end
  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetWidth(53); border:SetHeight(53); border:SetPoint("TOPLEFT")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  local function place()
    local a = math.rad(db().minimapAngle or 210)
    b:ClearAllPoints()
    b:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * 80, math.sin(a) * 80)
  end
  b:SetScript("OnDragStart", function(self)
    if self.DragonUI_CollectorManaged then return end
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local cx, cy = GetCursorPosition()
      local s = Minimap:GetEffectiveScale()
      db().minimapAngle = math.deg(math.atan2(cy / s - my, cx / s - mx))
      place()
    end)
  end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnClick", function(_, button)
    if button == "RightButton" then LC:Slash("auto") else LC:ToggleMenu() end
  end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("EbonCards", 1, 1, 1)
    GameTooltip:AddLine("Left-click: options menu", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("Right-click: auto-pick " .. (db().auto and "|cff20ff20ON|r" or "off"), 0.9, 0.9, 0.9)
    GameTooltip:AddLine("Drag: move this button", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  place()
  return b
end

local function showMinimapButton()
  if db().hideMinimap then
    if minimapBtn then minimapBtn:Hide() end
    return
  end
  minimapBtn = minimapBtn or makeMinimapButton()
  minimapBtn:Show()
end

local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function()
  if Minimap then showMinimapButton() end
  -- ask the server for the loot mode a few seconds in (the game's own login traffic first)
  local t = 0
  login:SetScript("OnUpdate", function(self, elapsed)
    t = t + elapsed
    if t < 5 then return end
    self:SetScript("OnUpdate", nil)
    if lootMode == nil then send(modeId(), "") end
  end)
end)

-- ------------------------------------------------------------------ /cards
function LC:Slash(arg)
  self:SlashInner(arg)
  -- the menu shows the options: repaint it
  if overlay then overlay.paintedFor = nil; LC:RefreshMenu() end
end

function LC:SlashInner(arg)
  arg = (arg or ""):lower()
  local c = db()
  if arg == "all" or arg == "pick" then
    LC:StartBulk(false)
  elseif arg == "deall" or arg == "de all" or arg == "disenchant all" then
    LC:StartBulk(false, "de")
  elseif arg == "auto" then
    c.auto = not c.auto
    say(c.auto and "auto-pick ON: every new choice takes its best card." or "auto-pick off.")
    if c.auto then LC:StartBulk(true) end
  elseif arg == "de" or arg == "disenchant" then
    c.disenchant = not c.disenchant
    say(c.disenchant and "with no upgrade, a card is disenchanted when its materials are worth more than selling it."
      or "never suggests disenchanting.")
  elseif arg == "echoes" or arg == "echo" then
    c.echoes = not c.echoes
    say(c.echoes and "a Tome of Echo you don't have yet is always taken first (duplicates are not)."
      or "echo tomes get no priority.")
  elseif arg == "minimap" then
    c.hideMinimap = not c.hideMinimap
    showMinimapButton()
    say(c.hideMinimap and "minimap button hidden (/cards minimap to bring it back)." or "minimap button shown.")
  elseif arg == "dupes" or arg == "duplicates" then
    c.dupes = not c.dupes
    say(c.dupes and "Tomes of Echo you already have are taken too, right after new ones." or "duplicate echo tomes get no priority.")
  elseif arg == "shards" or arg == "shard" then
    c.shards = not c.shards
    say(c.shards and "legendary shards are taken right after new echoes, even over an upgrade." or "legendary shards get no priority.")
  elseif arg == "marks" then
    c.preferMarks = not c.preferMarks
    say(c.preferMarks and "with no upgrade, a Mark of Torment is taken first." or "Marks of Torment get no priority.")
  elseif arg:match("^profile") then
    local p = arg:match("^profile%s+(%a+)")
    if p == "auto" then c.profile = nil elseif p and PROFILES[p] then c.profile = p end
    say("stat profile: " .. profileName() .. "  (/cards profile caster|strength|agility|auto)")
  elseif arg:match("^mode") then
    local m = tonumber(arg:match("^mode%s+(%d)"))
    if m and MODE_NAMES[m] then
      LC:SetLootMode(m)
    else
      say("server loot mode: " .. (lootMode and MODE_NAMES[lootMode] or "unknown") .. ".  /cards mode 0-3:")
      for i = 0, 3 do say("  " .. i .. " = " .. MODE_NAMES[i]) end
      send(modeId(), "")
    end
  elseif arg == "stop" then
    LC:StopBulk("stopped by you")
  elseif arg == "" or arg == "menu" or arg == "options" then
    LC:OpenMenu()
  else
    say("/cards - open the options menu (also when auto-pick keeps the cards closed)")
    say("/cards all - take the best card of every waiting choice")
    say("/cards deall - disenchant every choice that can be; the others get their best card")
    say("/cards auto - toggle auto-pick of every new choice (now " .. (c.auto and "ON" or "off") .. ")")
    say("/cards de - toggle disenchanting a card that is worth more as materials (now " .. (c.disenchant and "on" or "off") .. ")")
    say("/cards echoes - toggle taking new echo tomes first, never duplicates (now " .. (c.echoes and "on" or "off") .. ")")
    say("/cards minimap - show / hide the minimap button")
    say("/cards dupes - toggle taking duplicate echo tomes too (now " .. (c.dupes and "on" or "off") .. ")")
    say("/cards shards - toggle taking legendary shards first (now " .. (c.shards and "on" or "off") .. ")")
    say("/cards marks - toggle Marks of Torment first when nothing is an upgrade (now " .. (c.preferMarks and "on" or "off") .. ")")
    say("/cards profile caster|strength|agility|auto - stat weights (now " .. profileName() .. ")")
    say("/cards mode [0-3] - the server loot mode (3 = auto + disenchant non-upgrades)")
  end
end

SLASH_EBONCARDS1 = "/cards"
SlashCmdList["EBONCARDS"] = function(msg) LC:Slash(msg) end