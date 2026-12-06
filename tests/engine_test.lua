-- Engine tests: the secure gesture engine, publishing, binding, labels, migrations, slash commands.
-- Run: tests/run.ps1 (or luajit tests/engine_test.lua from the repo root).
local lib = debug.getinfo(1, "S").source:gsub("^@", ""):gsub("[^/\\]*$", "") .. "lib/"
local H = dofile(lib .. "harness.lua")
local world = dofile(lib .. "world.lua").new()
local W = world.W
local check = H.check

-- The engine's files: everything but the UI.
local function isEngineFile(file)
	return not file:match("^UI/")
end

-- ---- game data ---------------------------------------------------------------------------------
-- ---- game data ---------------------------------------------------------------------------------
local SPELLS = { [66842] = "Call of the Elements", [36936] = "Totemic Recall", [900001] = "Totemic Call",
	[403] = "Lightning Bolt", [529] = "Lightning Bolt", [331] = "Healing Wave", [458] = "Brown Horse" }
local KNOWN_BEST = { ["Call of the Elements"] = 66842, ["Totemic Recall"] = 36936, ["Totemic Call"] = 900001,
	["Lightning Bolt"] = 529, ["Healing Wave"] = 331 }
local ITEMS = { [5512] = "Healthstone", [54452] = "Ethereal Portal" }
local TOYS = { [54452] = true }
local MOUNTS = { [6] = { "Brown Horse", 458 } }
-- Macros: kept sorted by name like the real list, so indices shift when macros are added or renamed.
local MACROS = { { name = "Bolt", icon = 4001, body = "/cast Lightning Bolt" }, { name = "Panic", icon = 4002, body = "/say help" } }
local macroLimit = 30
local function sortMacros() table.sort(MACROS, function(a, b) return a.name < b.name end) end


C_Spell = {
	GetSpellName = function(id) return SPELLS[id] end,
	GetSpellTexture = function(id) return SPELLS[id] and 1000 + id end,
	GetSpellInfo = function(name) local id = KNOWN_BEST[name]; if id then return { spellID = id, name = name } end end,
	PickupSpell = function(id) world.cursor = { "spell", 1, "spell", id } end,
}
C_Item = {
	GetItemNameByID = function(id) return ITEMS[id] end,
	GetItemIconByID = function(id) return ITEMS[id] and 2000 + id end,
	GetItemInfoInstant = function(link) return tonumber(tostring(link):match("item:(%d+)")) end,
	PickupItem = function(id) world.cursor = { "item", id } end,
}
function PlayerHasToy(id) return TOYS[id] == true end
C_MountJournal = { GetMountInfoByID = function(id) local m = MOUNTS[id]; if m then return m[1], m[2], 3000 + id end end,
	GetNumDisplayedMounts = function() return 1 end, GetDisplayedMountID = function() return 6 end,
	Pickup = function(index) world.cursor = { "mount", 6 } end }
C_ToyBox = { PickupToyBoxItem = function(id) world.cursor = { "item", id } end }
local function macroIndex(nameOrIndex)
	if type(nameOrIndex) == "number" then return nameOrIndex end
	for i, m in ipairs(MACROS) do if m.name == nameOrIndex then return i end end
end
function GetMacroInfo(x) local m = MACROS[macroIndex(x) or 0]; if m then return m.name, m.icon, m.body end end
function GetMacroIndexByName(n) return macroIndex(n) or 0 end
function GetMacroSpell(i) local m = MACROS[i]; local spell = m and m.body:match("^/cast (.+)$"); return spell and KNOWN_BEST[spell] end
function CreateMacro() error("the addon must not create macros") end
function EditMacro() error("the addon must not edit macros") end
MAX_ACCOUNT_MACROS = 0 -- every test macro counts as a character macro
function DeleteMacro(x) assert(not world.combat); table.remove(MACROS, macroIndex(x)) end
function PickupMacro(i) world.cursor = { "macro", i } end
-- What picking up a slot's action puts on the cursor.
local function cursorFor(a)
	if not a then return nil end
	if a[1] == "spell" then return { "spell", 1, "spell", a[2] } end
	if a[1] == "item" then return { "item", a[2] } end
	if a[1] == "summonmount" then return { "mount", a[2] } end
	if a[1] == "macro" then return { "macro", macroIndex(a.name) } end
end
-- What placing the cursor's action puts in a slot.
local function actionFromCursor(c)
	if not c then return nil end
	if c[1] == "macro" then
		local spell = GetMacroSpell(c[2])
		return spell and { "macro", spell, "spell", name = MACROS[c[2]].name } or { "macro", 0, "", name = MACROS[c[2]].name }
	end
	if c[1] == "spell" then return { "spell", c[4] } end
	if c[1] == "item" then return { "item", c[2] } end
	if c[1] == "mount" then return { "summonmount", c[2] } end
end
-- PickupAction / PlaceAction, as in the game: the cursor and the slot swap - placing on a slot that holds
-- something puts that on the cursor, picking up with something on the cursor places it. The events fire
-- at once here (withLateEvents below holds them back, the other way the game could deliver them).
local function swapCursorAndSlot(slot)
	assert(not world.combat, "moving actions in combat")
	local c, displaced = world.cursor, world.actions[slot]
	if not (c or displaced) then return end
	world.actions[slot] = actionFromCursor(c)
	world.cursor = cursorFor(displaced)
	world.fire("ACTIONBAR_SLOT_CHANGED", slot)
	world.fire("CURSOR_CHANGED")
end
PickupAction, PlaceAction = swapCursorAndSlot, swapCursorAndSlot
C_ActionBar = { PutActionInSlot = function(slot)
	assert(not world.combat, "placing in combat")
	if world.cursor then swapCursorAndSlot(slot) end
end }
function C_ActionBar.GetActionTexture(slot)
	local a = world.actions[slot]
	if not a then return nil end
	if a[1] == "spell" then return 1000 + a[2] elseif a[1] == "item" then return 2000 + a[2] end
	return MACROS[macroIndex(a.name) or 0] and MACROS[macroIndex(a.name)].icon
end
function C_ActionBar.UsesActionText(slot) local a = world.actions[slot]; return a ~= nil and a[1] == "macro" end
-- Cooldowns as the game reports them: by spell (its name - casts go by name), item and action slot, each
-- { start, length } while one runs. While addon restrictions are on (world.restricted), spell and slot cooldown
-- times are secret to addon code; isActive never is. Duration objects are opaque: here, what they're of.
world.spellCooldowns, world.itemCooldowns, world.slotCooldowns = {}, {}, {}
local function spellKey(spell) return type(spell) == "number" and SPELLS[spell] or spell end
local function cooldownInfo(cd)
	local start, length = cd and cd[1] or 0, cd and cd[2] or 0
	if world.restricted then start, length = W.secret(start), W.secret(length) end
	return { startTime = start, duration = length, isEnabled = true, isActive = cd ~= nil, modRate = 1 }
end
function C_Spell.GetSpellCooldown(spell) return cooldownInfo(world.spellCooldowns[spellKey(spell)]) end
function C_Spell.GetSpellCooldownDuration(spell) return { of = "spell:" .. tostring(spell) } end -- what it was asked for
function C_Spell.GetSpellCharges() return nil end -- no spell here has charges
function C_Spell.GetSpellChargeDuration(spell) return { of = "charges:" .. tostring(spellKey(spell)) } end
function C_Item.GetItemCooldown(id) local cd = world.itemCooldowns[id]; if cd then return cd[1], cd[2], true end; return 0, 0, true end
function C_ActionBar.GetActionCooldown(slot) return cooldownInfo(world.slotCooldowns[slot]) end
function C_ActionBar.GetActionCooldownDuration(slot) return { of = "slot:" .. slot } end
function C_ActionBar.GetActionCharges() return { isActive = false, maxCharges = 0, currentCharges = 0, cooldownStartTime = 0, cooldownDuration = 0, chargeModRate = 1 } end
function C_ActionBar.GetActionChargeDuration(slot) return { of = "slotcharges:" .. slot } end
function C_ActionBar.GetActionLossOfControlCooldownInfo() return { isActive = false, shouldReplaceNormalCooldown = false, startTime = 0, duration = 0, modRate = 1 } end
function C_ActionBar.GetActionText(slot) local a = world.actions[slot]; return a and a.name end
function GetActionText(slot) local a = world.actions[slot]; return a and a.name end
function GetMacroItem() return nil end


-- ---- load ---------------------------------------------------------------------------------------
local bars = world.buildCrossbar()
local ns = {}
H.loadAddon(ns, isEngineFile)
local missing = {}
for _, name in ipairs(dofile(lib .. "engine_api.lua")) do if ns[name] == nil then missing[#missing + 1] = name end end
check(#missing == 0, "the engine provides its whole API (" .. table.concat(missing, ", ") .. ")")
check(#ns.snippetErrors == 0 and #ns.snippets == 3, "the engine's secure snippets pass the load-time check")
local header = GestureCommandsHeader
local fire, runTimers, poll, press, last = world.fire, world.runTimers, world.poll, world.press, world.lastCast
local function tick() world.tick() end
local function click(btn, button, down) world.click(btn, button, down) end
local function call(fn, ...) return fn(...) end
local function slash(m) SlashCmdList.GESTURECOMMANDS(m) end
local printed, messages = world.printed, world.messages
local rumbles = 0
C_GamePad.SetVibration = function() rumbles = rumbles + 1 end

local B = bars.leftBar.buttons
world.actions[B[1].id] = { "spell", 66842 }               -- Call of the Elements
world.actions[B[2].id] = { "spell", 529 }                 -- Lightning Bolt rank 2
world.actions[B[3].id] = { "macro", 529, "spell" }        -- macro showing Lightning Bolt
world.actions[B[4].id] = { "item", 5512 }                 -- Healthstone
world.actions[B[5].id] = { "spell", 331 }                 -- Healing Wave (no gesture)
world.actions[60] = { "spell", 403 }                      -- Lightning Bolt rank 1 on a keyboard bar

-- Binds a gesture to a crossbar button as a controller does: Bind, then press the button.
local function bind(index, button)
	assert(call(ns.StartPlacing, index), "bind: Bind refused")
	click(button, "LeftButton", true); poll(); click(button, "LeftButton", false); poll()
end
-- Drops what's on the cursor on a slot, as the game does: the slot changes, then the cursor.
local function dropOn(button)
	C_ActionBar.PutActionInSlot(button.id)
	runTimers()
end
-- Puts an action on a slot the way a player does outside this addon (the spellbook, bags, the game's bind
-- screen): through the cursor.
local function placeOwn(button, action)
	world.cursor = { "spell", 0, "spell", 0 } -- what's being placed; only that the cursor is busy matters
	world.actions[button.id] = action
	fire("ACTIONBAR_SLOT_CHANGED", button.id)
	world.cursor = nil; fire("CURSOR_CHANGED"); runTimers()
end
-- A slot changing by itself, a frame later (another talent spec's bars): no cursor involved.
local function barsChange(button, action)
	world.time = world.time + 1
	world.actions[button.id] = action
	fire("ACTIONBAR_SLOT_CHANGED", button.id); runTimers()
	world.time = world.time - 1
end
-- After a test only looked at what PickupGesture put on the cursor: the cursor is emptied.
local function emptyCursor() world.cursor = nil; fire("CURSOR_CHANGED"); runTimers() end

fire("ADDON_LOADED", "GestureCommands"); fire("PLAYER_LOGIN"); fire("PLAYER_ENTERING_WORLD"); runTimers()
check(header.attrs.enabled == true and next(world.R.wraps) == nil, "fresh install: on by default, but nothing hooked until a gesture exists")
TotemCommandsHeader = { GetAttribute = function(_, k) if k == "enabled" then return true end end }
call(ns.Publish)
check(header.attrs.enabled == false, "default-on still stays off while Totem Commands is on")
TotemCommandsHeader = nil
call(ns.Publish)

-- Gestures: totems preset, Lightning Bolt (rank 1 dragged) -> hold macro, long mount; Healthstone -> hold toy.
local totems = call(ns.AddGesture, { trigger = { kind = "spell", id = 66842, name = "Call of the Elements" },
	hold = { kind = "spell", id = 36936 }, long = { kind = "spell", id = 900001 } })
local bolt = call(ns.AddGesture, { trigger = { kind = "spell", id = 403, name = "Lightning Bolt" },
	hold = { kind = "macro", name = "Panic" }, long = { kind = "mount", id = 6 } })
local stone = call(ns.AddGesture, { trigger = { kind = "item", id = 5512 }, hold = { kind = "toy", id = 54452 } })
check(totems == 1 and bolt == 2 and stone == 3, "three gestures added")
check(call(ns.SetEnabled, true) and header.attrs.enabled == true, "enabled")
local hooked = 0; for _ in pairs(world.R.wraps) do hooked = hooked + 1 end
check(hooked == 36, "36 crossbar/stance buttons hooked")
check(header.attrs["g:slot:" .. B[1].id] == nil, "a gesture isn't on the crossbar until it's bound (B[1] already holds its Tap)")
bind(totems, B[1]); bind(bolt, B[2]); bind(stone, B[4])
check(header.attrs["g:slot:" .. B[1].id] == totems and header.attrs["g:slot:" .. B[2].id] == bolt and header.attrs["g:slot:" .. B[4].id] == stone,
	"Bind: each gesture is published on the slot it was bound to")
-- Bars changing by themselves (another talent spec's): the gesture waits on its slot.
barsChange(B[4], { "spell", 331 })
check(header.attrs["g:slot:" .. B[4].id] == nil and GestureCommandsCharDB.gestures[stone].slots[B[4].id],
	"the bound slot shows something else without the player (other spec's bars): inactive, still bound")
barsChange(B[4], { "item", 5512 })
check(header.attrs["g:slot:" .. B[4].id] == stone, "...and with its Tap back: the gesture again")

world.casts = {}
press(B[1], 1); press(B[1], 4); press(B[1], 8)
check(world.casts[1] == "slot:spell:66842" and world.casts[2] == "spell:Totemic Recall" and world.casts[3] == "spell:Totemic Call",
	"totems: tap = slot, hold = Totemic Recall, long = Totemic Call (spells cast by name)")
check(B[1].attrs.useOnKeyDown == true, "useOnKeyDown restored to Blizzard's value")
-- Held, the button shows the Hold action's icon, also with no gesture icons chosen (more under "icon" below).
B[1].icon:SetTexture(67842); B[5].icon:SetTexture(1331)
click(B[1], "LeftButton", true)
for _ = 1, 4 do tick(); poll() end
B[1].icon:SetTexture(67842); B[5].icon:SetTexture(1331) -- Blizzard updating the buttons mid-hold
check(B[1].icon.texture == 37936 and B[5].icon.texture == 1331, "no gesture icons: the held button shows the Hold action's icon, others untouched")
click(B[1], "LeftButton", false); poll()
check(B[1].icon.texture == 67842, "...and its own icon after the release")

world.casts = {}
press(B[2], 1); press(B[2], 3); press(B[2], 7)
check(world.casts[1] == "slot:spell:529" and world.casts[2] == "macro:Panic" and world.casts[3] == "spell:458",
	"bound rank-1 Tap: the highest rank goes on the bar; hold = macro by name, long = mount spell")
-- Another rank of the Tap replacing the bound one (learning a rank): still the gesture.
placeOwn(B[2], { "spell", 403 })
check(header.attrs["g:slot:" .. B[2].id] == bolt, "another rank of the Tap on the bound slot: still the gesture")
placeOwn(B[2], { "spell", 529 })

-- The Tap put on other slots some other way is just that: cast on press, no hold, its own icon (below).
world.casts = {}
press(B[3], 1); press(B[3], 3)
check(#world.casts == 2 and world.casts[1] == "slot:macro:529" and world.casts[2] == "slot:macro:529",
	"a macro showing the Tap spell, on its own: casts on press, no hold")
local ownCopy = bars.topBar.buttons[2]
placeOwn(ownCopy, { "spell", 66842 })
world.casts = {}
press(ownCopy, 4)
check(#world.casts == 1 and last() == "slot:spell:66842" and header.attrs["g:slot:" .. ownCopy.id] == nil,
	"the Tap spell placed on its own: casts on press, no hold")

world.casts = {}
press(B[4], 1); press(B[4], 3); press(B[4], 9)
check(world.casts[1] == "slot:item:5512" and world.casts[2] == "toy:54452" and world.casts[3] == "toy:54452",
	"item trigger; hold = toy; no long action -> a long hold stays at hold")

world.casts = {}
press(B[5], 4)
check(#world.casts == 1 and last() == "slot:spell:331", "slot without a gesture: normal cast on press")

-- Another crossbar button pressed and released during a hold: it does its own action, and the hold goes on.
world.casts = {}
click(B[1], "LeftButton", true)
for _ = 1, 2 do tick(); poll() end
click(B[5], "LeftButton", true); click(B[5], "LeftButton", false)
for _ = 1, 2 do tick(); poll() end
click(B[1], "LeftButton", false); poll()
check(world.casts[1] == "slot:spell:331" and world.casts[2] == "spell:Totemic Recall", "another button mid-hold: it casts, and the hold still casts")
-- Switching bars mid-hold (L1 / R1): the release arrives at the other bar's button in the same place.
local samePlace = bars.rightBar.buttons[1]
check(header.attrs["pos:" .. B[1].name] == 1 and header.attrs["pos:" .. samePlace.name] == 1, "crossbar positions published")
world.casts = {}
click(B[1], "LeftButton", true)
for _ = 1, 4 do tick(); poll() end
click(samePlace, "LeftButton", false); poll()
check(#world.casts == 0 and header.attrs.armed == 0, "bar switched mid-hold: the press is dropped")
press(B[1], 1)
check(last() == "slot:spell:66842", "...and the next tap works")
-- Changing page mid-hold: the same button frames get the other page's slots (SetID), so the release comes
-- from the pressed frame with a slot never seen before.
local pagedFrom = B[1].id
world.casts = {}
click(B[1], "LeftButton", true)
for _ = 1, 4 do tick(); poll() end
B[1].id = 999
click(B[1], "LeftButton", false); poll()
B[1].id = pagedFrom
check(#world.casts == 0 and header.attrs.armed == 0, "page changed mid-hold: the press is dropped")
for _ = 1, 8 do tick(); poll() end
check(header.attrs.armed == 0, "...and nothing arms after the release")

-- Only a long hold: short holds stay taps.
call(ns.SetGestureAction, stone, "hold", nil)
call(ns.SetGestureAction, stone, "long", { kind = "spell", id = 331 })
world.casts = {}; rumbles = 0; wipe(messages)
press(B[4], 4); press(B[4], 7)
check(world.casts[1] == "slot:item:5512" and world.casts[2] == "spell:Healing Wave", "long-only gesture: 4 ticks = tap, 7 = long")
check(rumbles == 1 and messages[1] == "Release for Healing Wave |T1331:0|t", "feedback names the action that will cast, with its icon")

-- Delete a gesture: its slots are unpublished.
call(ns.RemoveGesture, bolt)
check(header.attrs["g:slot:" .. B[2].id] == nil, "deleting a gesture removes its slots")
check(header.attrs["g:slot:" .. B[4].id] == 2, "remaining gestures renumbered")
world.casts = {}
press(B[2], 4)
check(#world.casts == 1 and last() == "slot:spell:529", "deleted gesture's trigger behaves normally again")

-- Two gestures with the same Tap, bound to different buttons: each is its own.
local twin = call(ns.AddGesture, { trigger = { kind = "spell", id = 66842 }, hold = { kind = "spell", id = 331 } })
local twinButton = bars.topBar.buttons[3]
bind(twin, twinButton)
world.casts = {}
press(B[1], 4); press(twinButton, 4)
check(world.casts[1] == "spell:Totemic Recall" and world.casts[2] == "spell:Healing Wave" and next(ns.conflicts) == nil,
	"two gestures with the same Tap on different buttons: each casts its own hold")
bind(twin, B[1])
check(header.attrs["g:slot:" .. B[1].id] == twin and not GestureCommandsCharDB.gestures[1].slots[B[1].id], "binding a gesture over another's slot takes it over")
local lastUnbind = GestureCommandsCharDB.unbinds and GestureCommandsCharDB.unbinds[#GestureCommandsCharDB.unbinds]
check(lastUnbind and lastUnbind.slot == B[1].id and lastUnbind.why == "another gesture was bound there", "...noted as another gesture bound there")
bind(1, B[1])
call(ns.RemoveGesture, twin); world.actions[twinButton.id] = nil

-- Combat: config changes deferred/refused, gestures keep working.
world.combat = true
check(not call(ns.SetEnabled, false), "can't turn off in combat")
call(ns.SetGestureAction, 1, "hold", { kind = "spell", id = 331 })
check(header.attrs["g1-hold-value"] == "Totemic Recall", "edits in combat wait for combat to end")
world.casts = {}
press(B[1], 4)
check(last() == "spell:Totemic Recall", "in combat: hold still casts")
world.combat = false
fire("PLAYER_REGEN_ENABLED"); runTimers()
check(header.attrs["g1-hold-value"] == "Healing Wave", "after combat: the edit is published")

-- Totem Commands running on the same buttons.
call(ns.SetEnabled, false)
TotemCommandsHeader = { GetAttribute = function(_, k) if k == "enabled" then return true end end }
check(not call(ns.SetEnabled, true) and header.attrs.enabled == false, "refuses to turn on while Totem Commands is on")
TotemCommandsHeader = nil
check(call(ns.SetEnabled, true), "turns on once Totem Commands is off")

-- Dragging a gesture out of the window picks up its trigger (highest rank for spells).
local rankIndex = call(ns.AddGesture, { trigger = { kind = "spell", id = 403, name = "Lightning Bolt" } }); world.cursor = nil
check(call(ns.PickupGesture, rankIndex) and world.cursor[1] == "spell" and world.cursor[4] == 529, "drag gesture: rank-1 trigger is picked up at the highest rank (529)")
emptyCursor()
call(ns.RemoveGesture, rankIndex)
world.cursor = nil
local stoneIndex; for i, g in ipairs(GestureCommandsCharDB.gestures) do if g.trigger and g.trigger.kind == "item" then stoneIndex = i end end
check(call(ns.PickupGesture, stoneIndex) and world.cursor[1] == "item" and world.cursor[2] == 5512, "drag gesture: item trigger picks up the item")
emptyCursor()
local emptyIndex = call(ns.AddGesture, {}); world.cursor = nil
check(not call(ns.PickupGesture, emptyIndex) and world.cursor == nil and printed[#printed]:find("Tap first"), "drag gesture without a Tap explains why")
call(ns.RemoveGesture, emptyIndex)
world.combat = true; world.cursor = nil
check(not call(ns.PickupGesture, 1) and world.cursor == nil, "no placing in combat")
world.combat = false

-- Cursor reading for the setup window.
world.cursor = { "spell", 12, "spell", 529, 403 }
local a = call(ns.ReadCursor); check(a.kind == "spell" and a.id == 529, "cursor: spell")
world.cursor = { "item", 54452 }; a = call(ns.ReadCursor); check(a.kind == "toy" and a.id == 54452, "cursor: toy item -> toy")
world.cursor = { "item", 5512 }; a = call(ns.ReadCursor); check(a.kind == "item", "cursor: item")
world.cursor = { "mount", 6 }; a = call(ns.ReadCursor); check(a.kind == "mount" and a.name == "Brown Horse", "cursor: mount")
world.cursor = { "macro", 1 }; a = call(ns.ReadCursor); check(a.kind == "macro" and a.name == "Bolt", "cursor: macro by name")
local t = call(ns.MakeTrigger, a); check(t and t.kind == "macro" and t.name == "Bolt", "a macro that shows a spell can be the Tap, and stays a macro")
check(call(ns.MakeTrigger, { kind = "macro", name = "Panic" }) ~= nil, "any macro can be the Tap (even one that shows nothing)")
check(call(ns.MakeTrigger, { kind = "mount", id = 6 }) ~= nil and call(ns.MakeTrigger, { kind = "toy", id = 54452 }) ~= nil, "mounts and toys can be the Tap")
check(call(ns.MakeTrigger, { kind = "battlepet", id = 9 }) == nil, "other kinds can't")
world.cursor = { "battlepet", 9 }; local _, ct = call(ns.ReadCursor); check(ct == "battlepet", "unsupported cursor types are reported")

-- ---- no macros of our own; name & icon only label the gesture -------------------------------------
local function findMacro(name) for _, m in ipairs(MACROS) do if m.name == name then return m end end end
local macroCount = #MACROS
local g = GestureCommandsCharDB.gestures[1]
call(ns.SetGestureNameIcon, 1, "Totems", 136097)
check(g.name == "Totems" and g.icon == 136097 and ns.GetGestureName(g) == "Totems" and ns.GetGestureIcon(g) == 136097, "name and icon label the gesture")
call(ns.SetGestureNameIcon, 1, "", 134400)
check(g.name == nil and g.icon == nil and ns.GetGestureName(g) == "Call of the Elem" and ns.GetGestureIcon(g) == 67842, "empty name / '?' icon: the Tap action's (name cut to 16)")
call(ns.SetGestureNameIcon, 1, "Totems", nil)
local temp = call(ns.AddGesture, { trigger = { kind = "spell", id = 331, name = "Healing Wave" } })
call(ns.RemoveGesture, temp)
check(#MACROS == macroCount and g.macro == nil, "adding, renaming and deleting gestures never touches your macros")
world.cursor = nil
check(call(ns.PickupGesture, 1) and world.cursor[1] == "spell" and world.cursor[4] == 66842, "dragging a gesture picks up its Tap spell")
emptyCursor()

-- ---- the gesture's icon on the crossbar ---------------------------------------------------------------
local function blizzardUpdate(btn)
	btn.icon:SetTexture(C_ActionBar.GetActionTexture(btn.id))
	btn.Name:SetText(C_ActionBar.UsesActionText(btn.id) and C_ActionBar.GetActionText(btn.id) or "")
end
blizzardUpdate(B[1]); blizzardUpdate(B[5])
check(B[1].icon.texture == 67842, "no icon chosen: the crossbar shows the Tap's own icon")
call(ns.SetGestureNameIcon, 1, "Totems", 136097)
check(B[1].icon.texture == 136097, "chosen icon shown on the crossbar button holding the Tap")
check(B[1].Name.text == "Totems", "the gesture's name shown as the button's text")
check(B[5].icon.texture == 1331, "other buttons untouched")
blizzardUpdate(B[1])
check(B[1].icon.texture == 136097 and B[1].Name.text == "Totems", "Blizzard re-setting icon and text (update, shapeshift): ours go back on")
world.combat = true; blizzardUpdate(B[1]); world.combat = false
check(B[1].icon.texture == 136097, "...in combat too")
local held = world.actions[B[1].id]
world.actions[B[1].id] = { "spell", 331 }; blizzardUpdate(B[1])
check(B[1].icon.texture == 1331 and B[1].Name.text == "", "slot now holds something else (page / new action): Blizzard's icon and text stay")
world.actions[B[1].id] = held; blizzardUpdate(B[1])
check(B[1].icon.texture == 136097, "...and the Tap back: the gesture icon again")
call(ns.SetGestureNameIcon, 1, "Totems", nil)
check(B[1].icon.texture == 67842 and B[1].Name.text == "Totems", "icon cleared: the Tap's own icon is back (name kept)")
call(ns.SetGestureNameIcon, 1, "", nil)
check(B[1].Name.text == "", "name cleared: no text, as for any spell")
call(ns.SetGestureNameIcon, 1, "Totems", 136097)
blizzardUpdate(ownCopy)
check(ownCopy.icon.texture == 67842 and ownCopy.Name.text == "", "the Tap spell placed on its own shows its own icon and no name, not the gesture's")

-- Holding: the button shows the icon of the action that will cast on release, then its own again.
-- Totems (B[1], icon 136097): hold = Healing Wave, long = Totemic Call. Healthstone (B[4], no icon): long only.
check(GestureCommandsCharDB.gestures[1].hold.id == 331 and GestureCommandsCharDB.gestures[1].long.id == 900001
	and GestureCommandsCharDB.gestures[header.attrs["g:slot:" .. B[4].id]].trigger.id == 5512
	and not GestureCommandsCharDB.gestures[header.attrs["g:slot:" .. B[4].id]].icon, "setup for the held icon")
click(B[1], "LeftButton", true)
for _ = 1, 4 do tick(); poll() end
check(B[1].icon.texture == 1331, "hold armed: the button shows the Hold action's icon")
blizzardUpdate(B[1])
check(B[1].icon.texture == 1331, "...even when Blizzard re-sets the icon mid-hold")
call(ns.Publish)
check(B[1].icon.texture == 1331, "...or the gestures are republished mid-hold (a slot or macro changed)")
for _ = 1, 4 do tick(); poll() end
check(B[1].icon.texture == 901001, "long hold armed: the Long hold action's icon")
click(B[1], "LeftButton", false); poll()
check(B[1].icon.texture == 136097, "released: the gesture's icon again")
blizzardUpdate(B[1])
check(B[1].icon.texture == 136097, "...and it stays")
blizzardUpdate(B[4])
click(B[4], "LeftButton", true)
for _ = 1, 4 do tick(); poll() end
check(B[4].icon.texture == 7512, "not armed yet (no Hold action): the slot's icon")
for _ = 1, 4 do tick(); poll() end
check(B[4].icon.texture == 1331, "a gesture without an icon of its own: the Long hold action's icon while held")
click(B[4], "LeftButton", false); poll()
check(B[4].icon.texture == 7512, "...and the slot's own icon after the release")
world.combat = true
click(B[1], "LeftButton", true)
for _ = 1, 4 do tick(); poll() end
check(B[1].icon.texture == 1331, "...in combat too")
click(bars.rightBar.buttons[1], "LeftButton", false); poll()
world.combat = false
check(B[1].icon.texture == 136097, "a press dropped mid-hold (bar switched): the gesture's icon again")
local totemsSlot = B[1].id
click(B[1], "LeftButton", true)
for _ = 1, 4 do tick(); poll() end
B[1].id = 60; blizzardUpdate(B[1])
check(B[1].icon.texture == 1403, "page changed mid-hold: the button shows the new slot's icon")
click(B[1], "LeftButton", false); poll()
check(B[1].icon.texture == 1403, "...and keeps it after the release")
B[1].id = totemsSlot; blizzardUpdate(B[1])
check(B[1].icon.texture == 136097, "...and paging back: the gesture's icon")

-- Held, the button also shows the cooldown of the action that will cast - on its own cooldown widget, so the
-- sweep and countdown look like Blizzard's - then its own again. A spell's comes as a duration object: while
-- addon restrictions are on (combat) its times are secret, which the widget only takes from Blizzard's code.
local cd = B[1].cooldown
local function shows(widget)
	local s = widget.shows
	if not s then return nil end
	if s.kind == "duration" then return s.duration.of end
	if s.kind == "numbers" then return ("numbers:%s/%s"):format(tostring(s.start), tostring(s.length)) end
	return s.kind
end
world.spellCooldowns["Healing Wave"] = { 100, 8 }           -- the Hold action, on cooldown
world.slotCooldowns[B[1].id] = { 90, 30 }                   -- the Tap's own
click(B[1], "LeftButton", true)
for _ = 1, 4 do tick(); poll() end
check(shows(cd) == "spell:Healing Wave" and shows(B[1].chargeCooldown) == "clear",
	"hold armed: the button shows the Hold action's cooldown, by the name it's cast by (" .. tostring(shows(cd)) .. ")")
cd:SetCooldown(90, 30)                                       -- Blizzard refreshing it (ACTIONBAR_UPDATE_COOLDOWN)
check(shows(cd) == "spell:Healing Wave", "...even when Blizzard refreshes the button's cooldown mid-hold")
for _ = 1, 4 do tick(); poll() end
check(shows(cd) == "clear", "long hold armed: the Long hold action is ready - no cooldown on the button")
click(B[1], "LeftButton", false); poll()
check(shows(cd) == "slot:" .. B[1].id and shows(B[1].chargeCooldown) == "clear", "released: the Tap's own cooldown again")
world.slotCooldowns[B[1].id] = nil
click(B[1], "LeftButton", true); for _ = 1, 4 do tick(); poll() end
click(B[1], "LeftButton", false); poll()
check(shows(cd) == "clear", "...or none, when the Tap's is ready")
world.restricted, world.combat = true, true
click(B[1], "LeftButton", true); for _ = 1, 4 do tick(); poll() end
check(shows(cd) == "spell:Healing Wave", "in combat, cooldown times secret to addons: the Hold action's cooldown still shows")
click(B[1], "LeftButton", false); poll()
world.restricted, world.combat = false, false
call(ns.SetGestureAction, 1, "hold", { kind = "item", id = 5512 })
world.itemCooldowns[5512] = { 50, 120 }
click(B[1], "LeftButton", true); for _ = 1, 4 do tick(); poll() end
check(shows(cd) == "numbers:50/120", "an item Hold: its cooldown")
click(B[1], "LeftButton", false); poll()
call(ns.SetGestureAction, 1, "hold", { kind = "macro", name = "Bolt" })
world.spellCooldowns["Lightning Bolt"] = { 120, 3 }
click(B[1], "LeftButton", true); for _ = 1, 4 do tick(); poll() end
check(shows(cd) == "spell:Lightning Bolt", "a macro Hold: the cooldown of the spell it shows")
click(B[1], "LeftButton", false); poll()
call(ns.SetGestureAction, 1, "hold", { kind = "spell", id = 403, name = "Lightning Bolt" })
click(B[1], "LeftButton", true); for _ = 1, 4 do tick(); poll() end
check(shows(cd) == "spell:Lightning Bolt", "a ranked Hold spell: its cooldown by name - the rank the cast uses")
click(B[1], "LeftButton", false); poll()
call(ns.SetGestureAction, 1, "hold", { kind = "spell", id = 331 })
world.spellCooldowns, world.itemCooldowns = {}, {}

-- One of your macros as the Tap: on the crossbar it is the gesture, a tap runs the macro.
MACROS[#MACROS + 1] = { name = "Heal", icon = 4003, body = "/cast Healing Wave" }; sortMacros()
local heal = call(ns.AddGesture, { trigger = { kind = "macro", name = "Heal" }, hold = { kind = "spell", id = 36936 } })
bind(heal, B[6])
check(header.attrs["g:slot:" .. B[6].id] == heal and world.actions[B[6].id][1] == "macro" and world.actions[B[6].id].name == "Heal",
	"macro Tap: Bind puts your macro on the button, and that slot is the gesture")
check(ns.GetGestureName(GestureCommandsCharDB.gestures[heal]) == "Heal" and ns.GetGestureIcon(GestureCommandsCharDB.gestures[heal]) == 4003, "macro Tap: the macro's name and icon")
world.actions[B[6].id] = { "macro", 331, "spell", name = "Heal" }
call(ns.Publish); world.casts = {}
press(B[6], 1); press(B[6], 4)
check(world.casts[1] == "slot:macro:331" and world.casts[2] == "spell:Totemic Recall", "macro Tap on the crossbar: tap runs the macro, hold casts")
world.cursor = nil
check(call(ns.PickupGesture, heal) and world.cursor[1] == "macro" and MACROS[world.cursor[2]].name == "Heal", "dragging it picks up your macro")
emptyCursor()
-- Your macro deleted: explained, nothing bound.
table.remove(MACROS, macroIndex("Heal")); world.cursor = nil
check(not call(ns.PickupGesture, heal) and world.cursor == nil and printed[#printed]:find("doesn't exist any more"), "deleted macro Tap: explained")
check(not call(ns.StartPlacing, heal) and printed[#printed]:find("isn't available any more"), "deleted macro Tap: Bind refuses")
call(ns.Publish)
check(header.attrs["g:slot:" .. B[6].id] == nil, "deleted macro Tap: no longer published")
call(ns.RemoveGesture, heal); world.actions[B[6].id] = nil
world.combat = true; world.cursor = nil
check(not call(ns.PickupGesture, 1) and world.cursor == nil, "no placing in combat")
world.combat = false

-- ---- any action as the Tap: mounts, toys, macros that show nothing --------------------------------------
-- The secure code can't see their IDs, so the slots holding them are published by number.
local horse = call(ns.AddGesture, { trigger = { kind = "mount", id = 6, name = "Brown Horse" }, hold = { kind = "spell", id = 36936 } })
local panic = call(ns.AddGesture, { trigger = { kind = "macro", name = "Panic" }, long = { kind = "spell", id = 331 } })
call(ns.PickupGesture, horse); dropOn(B[7]) -- dragged out of the window onto the slot (mouse)
bind(panic, B[8])
check(world.actions[B[7].id][1] == "summonmount" and world.actions[B[8].id][2] == 0
	and header.attrs["g:slot:" .. B[7].id] == horse and header.attrs["g:slot:" .. B[8].id] == panic,
	"mount and plain-macro Taps: dropped or bound on a slot, that slot is the gesture")
world.casts = {}
press(B[7], 1); press(B[7], 4)
check(world.casts[1] == "slot:summonmount:6" and world.casts[2] == "spell:Totemic Recall", "mount Tap: tap summons the mount, hold casts")
world.casts = {}
press(B[8], 1); press(B[8], 8)
check(world.casts[1] == "slot:macro:0" and world.casts[2] == "spell:Healing Wave", "macro that shows nothing: tap runs it, long hold casts")
world.cursor = nil
check(call(ns.PickupGesture, horse) and world.cursor[1] == "mount" and world.cursor[2] == 6, "dragging a mount gesture picks up the mount")
emptyCursor()
-- Bind a mount gesture with a crossbar press.
local mountTarget = bars.bottomBar.buttons[5]
world.actions[mountTarget.id] = nil
call(ns.StartPlacing, horse)
click(mountTarget, "LeftButton", true); poll(); click(mountTarget, "LeftButton", false); poll()
check(world.actions[mountTarget.id] and world.actions[mountTarget.id][1] == "summonmount", "Bind: the mount goes on the pressed button")
call(ns.Publish)
check(header.attrs["g:slot:" .. mountTarget.id] == horse, "...and that slot is now the gesture")
-- A toy as the Tap.
local toy = call(ns.AddGesture, { trigger = { kind = "toy", id = 54452, name = "Ethereal Portal" } })
world.cursor = nil
check(call(ns.PickupGesture, toy) and world.cursor[1] == "item" and world.cursor[2] == 54452, "dragging a toy gesture picks up the toy (from the toy box)")
local toyTarget = bars.bottomBar.buttons[6]
dropOn(toyTarget)
check(header.attrs["g:slot:" .. toyTarget.id] == toy, "toy Tap: dropped on a slot, that slot is the gesture")
-- Something else put on a bound slot: it isn't the gesture's any more, even with the Tap put back.
placeOwn(B[7], { "spell", 331 })
check(header.attrs["g:slot:" .. B[7].id] == nil and not GestureCommandsCharDB.gestures[horse].slots[B[7].id],
	"something else put on a bound slot: no longer the gesture's")
placeOwn(B[7], { "summonmount", 6 })
check(header.attrs["g:slot:" .. B[7].id] == nil, "...and putting the Tap back there yourself doesn't make it the gesture again")

-- Moving a bound action with the cursor (the crossbar's edit mode does): the gesture goes with it.
local moveFrom, moveTo = bars.topBar.buttons[3], bars.topBar.buttons[4]
local mover = call(ns.AddGesture, { trigger = { kind = "spell", id = 331, name = "Healing Wave" }, hold = { kind = "spell", id = 36936 } })
bind(mover, moveFrom)
world.cursor = { "spell", 1, "spell", 331 }; world.actions[moveFrom.id] = nil
fire("ACTIONBAR_SLOT_CHANGED", moveFrom.id)
dropOn(moveTo)
check(header.attrs["g:slot:" .. moveTo.id] == mover and header.attrs["g:slot:" .. moveFrom.id] == nil, "a bound action moved with the cursor: the gesture moves with it")
-- A drag out of the window that was dropped on nothing: placing the Tap yourself later doesn't bind it.
call(ns.PickupGesture, mover); emptyCursor()
placeOwn(moveFrom, { "spell", 331 })
check(header.attrs["g:slot:" .. moveFrom.id] == nil, "a cancelled drag: the Tap placed later is just the spell")
-- A drag left on the cursor for minutes isn't taken for one either.
call(ns.PickupGesture, mover); world.time = world.time + 120
placeOwn(moveFrom, { "spell", 331 }); world.cursor = nil
world.time = world.time - 120
check(header.attrs["g:slot:" .. moveFrom.id] == nil, "a drag older than a minute: not a gesture drop")
-- A gesture deleted while it's being dragged: dropping it doesn't take a button from another gesture.
bind(mover, moveTo)
local doomed = call(ns.AddGesture, { trigger = { kind = "spell", id = 331, name = "Healing Wave" } })
call(ns.PickupGesture, doomed)
call(ns.RemoveGesture, doomed)
dropOn(moveTo)
emptyCursor() -- what the drop swapped off the button (the player would put it somewhere)
check(header.attrs["g:slot:" .. moveTo.id] == mover, "a gesture deleted mid-drag: dropping it doesn't unbind another gesture's button")
call(ns.RemoveGesture, mover); world.actions[moveFrom.id], world.actions[moveTo.id] = nil, nil
for _, index in ipairs({ toy, panic, horse }) do call(ns.RemoveGesture, index) end
world.actions[B[7].id], world.actions[B[8].id], world.actions[mountTarget.id], world.actions[toyTarget.id] = nil, nil, nil, nil
call(ns.Publish)

-- ---- place mode (controllers) ---------------------------------------------------------------------
local target = bars.rightBar.buttons[3]
world.actions[target.id] = { "spell", 331 }
wipe(messages)
local notified = {}
ns.OnPlacingChanged = function(gesture, endsAt) notified[#notified + 1] = { gesture and gesture.name or false, endsAt } end
check(call(ns.StartPlacing, 1) and header.attrs.placing == true, "place mode: armed")
check(notified[1] and notified[1][1] == "Totems" and notified[1][2] == 1060, "place mode: the banner is told what and until when (60 s)")
check(messages[#messages]:find("Press the crossbar button for Totems"), "place mode: tells you to press a crossbar button")
world.casts = {}
click(target, "LeftButton", true); poll(); click(target, "LeftButton", false); poll()
check(#world.casts == 0, "place mode: the press doesn't cast anything")
check(world.actions[target.id][1] == "spell" and world.actions[target.id][2] == 66842, "place mode: the gesture's Tap is now in that slot")
check(header.attrs.placing == false and not ns.IsPlacing() and messages[#messages] == "Totems placed", "place mode: done, with confirmation")
check(notified[#notified][1] == false, "place mode: banner hidden once placed")
world.casts = {}
press(target, 4)
check(last() == "spell:Healing Wave", "the placed gesture works immediately")

-- A gesture press whose release never arrived (window took focus) must not survive place mode.
click(B[1], "LeftButton", true)                      -- down only on the gesture button
local target4 = bars.rightBar.buttons[4]
call(ns.StartPlacing, 1)
click(target4, "LeftButton", true); poll()
for _ = 1, 10 do tick(); poll() end                  -- still holding the placing press
check(header.attrs.armed == 0, "stale press: no hold stage arms while the placing press is held")
click(target4, "LeftButton", false); poll()
check(world.actions[target4.id] and world.actions[target4.id][1] == "spell", "stale press: the placing press still picks the target slot")
world.casts = {}
press(B[1], 1)
check(last() == "slot:spell:66842", "stale press: the gesture button works normally again")

-- Works even when gestures are switched off.
call(ns.SetEnabled, false)
local target2 = bars.bottomBar.buttons[2]
world.actions[target2.id] = nil
call(ns.StartPlacing, 1)
click(target2, "LeftButton", true); poll(); click(target2, "LeftButton", false); poll()
check(world.actions[target2.id] and world.actions[target2.id][1] == "spell", "place mode works while gestures are off")
call(ns.SetEnabled, true)

-- In combat: presses do their action (nothing swallowed); the bind waits for a press after the fight.
local target3 = bars.bottomBar.buttons[3]
world.actions[target3.id] = { "spell", 331 }
call(ns.StartPlacing, 1)
world.combat = true; world.casts = {}
click(target3, "LeftButton", true); poll(); click(target3, "LeftButton", false); poll()
check(#world.casts == 1 and world.actions[target3.id][1] == "spell" and ns.IsPlacing(), "in combat: the press casts as usual and binds nothing")
world.combat = false; world.casts = {}
click(target3, "LeftButton", true); poll(); click(target3, "LeftButton", false); poll()
check(#world.casts == 0 and world.actions[target3.id][1] == "spell" and not ns.IsPlacing(), "after combat: the next press binds")

-- Running out in combat: cancelled once the fight ends (the secure state can't change in combat).
world.timers = {}
call(ns.StartPlacing, 1)
world.combat = true
runTimers()
check(ns.IsPlacing() and header.attrs.placing == true, "ran out in combat: still armed (can't change it in combat)")
world.combat = false
fire("PLAYER_REGEN_ENABLED"); runTimers()
check(not ns.IsPlacing() and header.attrs.placing == false and notified[#notified][1] == false, "...cancelled when combat ends")

-- Timeout.
world.timers = {}
call(ns.StartPlacing, 1)
runTimers()
check(not ns.IsPlacing() and header.attrs.placing == false and printed[#printed]:find("cancelled"), "place mode times out")

-- Cancelled in combat (the banner says to open the window to cancel): cancelled once combat ends.
call(ns.StartPlacing, 1)
world.timers = {} -- not the timeout
world.combat = true
call(ns.CancelPlacing)
check(notified[#notified][1] == false, "cancelled in combat: the banner goes at once")
world.combat = false
fire("PLAYER_REGEN_ENABLED"); runTimers()
check(not ns.IsPlacing() and header.attrs.placing == false, "cancelled in combat: cancelled once combat ends")

-- A placement that doesn't take (the Tap couldn't go on the cursor, e.g. an item not in the bags).
local target5 = bars.bottomBar.buttons[4]
world.actions[target5.id] = { "spell", 331 }
local putActionInSlot = C_ActionBar.PutActionInSlot
C_ActionBar.PutActionInSlot = function() world.cursor = nil end
wipe(messages)
call(ns.StartPlacing, 1)
click(target5, "LeftButton", true); poll(); click(target5, "LeftButton", false); poll()
C_ActionBar.PutActionInSlot = putActionInSlot
check(messages[#messages] ~= "Totems placed" and printed[#printed]:find("couldn't place"), "a placement that didn't take: not reported as placed")

-- With the mouse: a click acts on release, which must not cast either.
local target6 = bars.bottomBar.buttons[7]
world.actions[target6.id] = { "spell", 331 }
call(ns.StartPlacing, 1)
world.casts = {}
world.mouseClick(target6)
check(#world.casts == 0 and world.actions[target6.id][2] == 66842, "mouse click in place mode: binds, and casts nothing")
world.casts = {}
press(target6, 1)
check(last() == "slot:spell:66842", "...and the slot's next press works")

-- A button held from before Bind, let go between the bind's press and its release: the bind's release is
-- still taken (with the mouse it acts on release - it would cast the action just put there).
local target7 = bars.rightBar.buttons[2]
world.actions[target7.id] = nil
click(B[5], "LeftButton", true)
call(ns.StartPlacing, 1)
world.casts = {}
world.click(target7, "LeftButton", true, true); poll()
click(B[5], "LeftButton", false); poll()
world.click(target7, "LeftButton", false, true); poll()
check(#world.casts == 0 and world.actions[target7.id] and world.actions[target7.id][2] == 66842,
	"a button let go between the bind's press and release: the bind's release still casts nothing")
world.actions[target7.id] = nil; GestureCommandsCharDB.gestures[1].slots[target7.id] = nil; call(ns.Publish)
-- Something on the cursor when the bind's press comes: not swapped onto the crossbar, not dropped.
local target8 = bars.rightBar.buttons[2]
world.actions[target8.id] = { "spell", 331 }
call(ns.StartPlacing, 1)
world.cursor = { "item", 5512 }
wipe(printed)
click(target8, "LeftButton", true); poll(); click(target8, "LeftButton", false); poll()
check(world.actions[target8.id][2] == 331 and world.cursor and world.cursor[2] == 5512 and printed[#printed]:find("cursor"),
	"bind's press with something on the cursor: the slot and the cursor are left as they are, and that's said")
world.cursor = nil; world.actions[target8.id] = nil

-- ---- Blizzard's Press and Hold Casting (CVar ActionButtonUseKeyHeldSpell) -------------------------------
-- With it on, a press of an action button holds its slot (the game casts it again and again) until the
-- release. Buttons without a gesture keep that; a gesture's button never holds: a tap casts once, a hold
-- casts the Hold action.
world.pressAndHoldCVar = true
world.casts = {}
click(B[5], "LeftButton", true); poll()
check(world.held[B[5].id] and last() == "slot:spell:331", "press and hold casting: a button without a gesture holds its spell while pressed")
click(B[5], "LeftButton", false); poll()
check(not world.held[B[5].id], "...and its release stops it")
world.casts = {}
press(B[1], 1)
check(#world.casts == 1 and last() == "slot:spell:66842" and next(world.held) == nil, "a gesture's tap: cast once, on release, nothing held")
world.casts = {}
press(B[1], 4)
check(#world.casts == 1 and last() == "spell:Healing Wave" and next(world.held) == nil, "a gesture's hold: the Hold action once, nothing held")
-- Another button pressed and released while a gesture is held: held and released as usual.
click(B[1], "LeftButton", true)
for _ = 1, 2 do tick(); poll() end
click(B[5], "LeftButton", true); poll()
check(world.held[B[5].id], "another button pressed mid-gesture: held as usual")
click(B[5], "LeftButton", false); poll()
click(B[1], "LeftButton", false); poll()
check(next(world.held) == nil, "...and released as usual")
-- A button still held when Bind starts: its release isn't the bind's press, so it still reaches Blizzard.
click(B[5], "LeftButton", true); poll()
call(ns.StartPlacing, 1)
click(B[5], "LeftButton", false); poll()
check(not world.held[B[5].id] and ns.IsPlacing(), "a button held when Bind starts: its release still stops the held spell; Bind waits on")
call(ns.CancelPlacing)
-- Likewise a gesture's button held when Bind starts: its release is still the gesture's (a tap here).
world.casts = {}
click(B[1], "LeftButton", true); poll()
call(ns.StartPlacing, 1)
click(B[1], "LeftButton", false); poll()
check(#world.casts == 1 and last() == "slot:spell:66842" and ns.IsPlacing(), "a gesture's button held when Bind starts: its release is its tap; Bind waits on")
call(ns.CancelPlacing)
world.pressAndHoldCVar = false

-- ---- changing a bound gesture's Tap ---------------------------------------------------------------------
-- The new Tap goes on the buttons the gesture is bound to, in place of the old one (the way Bind puts it
-- there), so the gesture stays on them: no Bind again.
local swapButton, spareButton, otherSpecButton = bars.rightBar.buttons[6], bars.rightBar.buttons[7], bars.rightBar.buttons[8]
local secondButton = bars.rightBar.buttons[5]
local swap = call(ns.AddGesture, { trigger = { kind = "spell", id = 403, name = "Lightning Bolt" }, hold = { kind = "spell", id = 36936 } })
local swapGesture = GestureCommandsCharDB.gestures[swap]
bind(swap, swapButton)
bind(swap, secondButton)                                  -- on two buttons
placeOwn(spareButton, { "spell", 529 })                  -- the old Tap on a button it isn't bound to
swapGesture.slots[otherSpecButton.id] = true              -- bound, showing something else (another spec's bars)
world.actions[otherSpecButton.id] = { "item", 5512 }
call(ns.Publish)
check(header.attrs["g:slot:" .. swapButton.id] == swap and world.actions[swapButton.id][2] == 529, "Tap change: bound to its button to start with")
local puts, putActionInSlotOnce = 0, C_ActionBar.PutActionInSlot
C_ActionBar.PutActionInSlot = function(slot) puts = puts + 1; putActionInSlotOnce(slot) end
wipe(messages)
call(ns.SetGestureAction, swap, "trigger", { kind = "spell", id = 331, name = "Healing Wave" })
check(world.actions[swapButton.id][1] == "spell" and world.actions[swapButton.id][2] == 331 and swapGesture.slots[swapButton.id]
	and header.attrs["g:slot:" .. swapButton.id] == swap, "a new Tap goes on the gesture's button, which stays the gesture's")
check(world.actions[secondButton.id][2] == 331 and header.attrs["g:slot:" .. secondButton.id] == swap, "...on each of its buttons")
check(puts == 2 and world.cursor == nil, "...through the cursor, left empty (the old Tap each swap picks up is dropped)")
check(messages[#messages] and messages[#messages]:find("2 crossbar buttons"), "...and says so")
check(world.actions[spareButton.id][2] == 529 and header.attrs["g:slot:" .. spareButton.id] == nil, "the old Tap on a button the gesture isn't bound to stays")
check(world.actions[otherSpecButton.id][1] == "item" and swapGesture.slots[otherSpecButton.id], "a bound button showing something else is left as it is, still bound")
world.casts = {}
press(swapButton, 1); press(swapButton, 4)
check(world.casts[1] == "slot:spell:331" and world.casts[2] == "spell:Totemic Recall", "...and it works at once: tap = the new Tap, hold as before")
-- Another rank of the spell on the button: nothing to move.
call(ns.SetGestureAction, swap, "trigger", { kind = "spell", id = 403, name = "Lightning Bolt" })
puts = 0
call(ns.SetGestureAction, swap, "trigger", { kind = "spell", id = 529, name = "Lightning Bolt" })
check(puts == 0 and header.attrs["g:slot:" .. swapButton.id] == swap, "another rank of the spell on its button: nothing to move")
-- Cleared, then chosen again: the button still had the old Tap, so the new one goes there.
call(ns.SetGestureAction, swap, "trigger", nil)
check(header.attrs["g:slot:" .. swapButton.id] == nil and world.actions[swapButton.id][2] == 529, "Tap cleared: its button keeps the spell, not a gesture meanwhile")
call(ns.SetGestureAction, swap, "trigger", { kind = "toy", id = 54452 })
check(world.actions[swapButton.id][1] == "item" and world.actions[swapButton.id][2] == 54452 and header.attrs["g:slot:" .. swapButton.id] == swap
	and swapGesture.previousTrigger == nil, "cleared, then chosen again: the new Tap still goes on its button")
-- A Tap that can't go on the cursor: the button keeps the old one, and the next Tap still replaces it.
wipe(printed)
call(ns.SetGestureAction, swap, "trigger", { kind = "macro", name = "Gone" })
check(world.actions[swapButton.id][2] == 54452 and header.attrs["g:slot:" .. swapButton.id] == nil and printed[#printed]:find("Bind it again"),
	"a Tap that can't be put on its button: the old one stays there, and Bind again is asked for")
call(ns.SetGestureAction, swap, "trigger", { kind = "spell", id = 331, name = "Healing Wave" })
check(world.actions[swapButton.id][2] == 331 and header.attrs["g:slot:" .. swapButton.id] == swap, "...and the next Tap chosen still replaces it")
-- Something on the cursor: not dropped for this; the player is asked to Bind again.
world.cursor = { "item", 5512 }
wipe(printed)
call(ns.SetGestureAction, swap, "trigger", { kind = "spell", id = 403, name = "Lightning Bolt" })
check(world.cursor and world.cursor[2] == 5512 and world.actions[swapButton.id][2] == 331 and printed[#printed]:find("Bind it again"),
	"something on the cursor: left there, the button keeps its Tap, Bind again asked for")
world.cursor = nil
call(ns.SetGestureAction, swap, "trigger", { kind = "spell", id = 331, name = "Healing Wave" })
-- A bound button holding your own macro that shows the old Tap: the macro is yours - it stays, and Bind again
-- is asked for.
local macroButton = bars.bottomBar.buttons[8]
local macroG = call(ns.AddGesture, { trigger = { kind = "spell", id = 403, name = "Lightning Bolt" } })
world.cursor = { "macro", macroIndex("Bolt") }; PlaceAction(macroButton.id); ClearCursor()
GestureCommandsCharDB.gestures[macroG].slots = { [macroButton.id] = true }; call(ns.Publish)
check(header.attrs["g:slot:" .. macroButton.id] == macroG, "setup: a spell gesture on a button holding your macro that shows the spell")
wipe(printed)
call(ns.SetGestureAction, macroG, "trigger", { kind = "spell", id = 331, name = "Healing Wave" })
check(world.actions[macroButton.id][1] == "macro" and world.actions[macroButton.id].name == "Bolt" and (printed[#printed] or ""):find("Bind it again"),
	"changing the Tap of a gesture on your macro's button: the macro stays there, and Bind again is asked for")
call(ns.RemoveGesture, macroG); world.actions[macroButton.id] = nil; call(ns.Publish)
-- In combat (the window doesn't allow it, but): nothing placed until the fight ends.
world.combat = true
call(ns.SetGestureAction, swap, "trigger", { kind = "spell", id = 403, name = "Lightning Bolt" })
check(world.actions[swapButton.id][2] == 331, "Tap changed in combat: nothing placed in combat")
world.combat = false
fire("PLAYER_REGEN_ENABLED"); runTimers()
check(world.actions[swapButton.id][2] == 529 and header.attrs["g:slot:" .. swapButton.id] == swap, "...it goes on the button when the fight ends")
C_ActionBar.PutActionInSlot = putActionInSlotOnce
call(ns.RemoveGesture, swap)
world.actions[swapButton.id], world.actions[spareButton.id], world.actions[otherSpecButton.id], world.actions[secondButton.id] = nil, nil, nil, nil
call(ns.Publish)

-- ---- moving bound buttons: the crossbar's edit mode, and the mouse -----------------------------------------
-- The game might deliver the slot and cursor events after the call that caused them returns: run fn with
-- them held back, then delivered in order.
local function withLateEvents(fn)
	local queue, fireNow = {}, W.fireEvent
	W.fireEvent = function(...) queue[#queue + 1] = { ... } end
	world.fire = W.fireEvent
	fn()
	W.fireEvent, world.fire = fireNow, fireNow
	for _, event in ipairs(queue) do fireNow(unpack(event)) end
end
-- The crossbar's edit mode (Blizzard's ActionBarEditFrame.lua), shown while moving: it picks an action up and
-- clears the cursor, keeping how to pick it up again (held); placing picks it up again and PlaceAction's it,
-- after picking up and clearing whatever the target holds - which it then holds in turn (returned).
GamepadActionBarEditFrame = W.CreateFrame("Frame", "GamepadActionBarEditFrame")
GamepadActionBarEditFrame:Hide()
local function editPickup(slot)
	ClearCursor(); PickupAction(slot)
	local held = { GetCursorInfo() }
	ClearCursor()
	return held[1] and held or nil
end
local function editPlace(held, slot)
	local displaced = world.actions[slot] and editPickup(slot)
	ClearCursor(); world.cursor = held; W.fireEvent("CURSOR_CHANGED")
	PlaceAction(slot); ClearCursor()
	return displaced
end
local function closeEditMode() GamepadActionBarEditFrame:Hide(); poll(); world.time = world.time + 2; poll(); runTimers() end
-- The gesture published for a button (publishing first: an earlier test dropped the queued publish's timer).
local function slotGesture(button) call(ns.Publish); return header.attrs["g:slot:" .. button.id] end
local editA, editB, editC, editD = bars.bottomBar.buttons[5], bars.bottomBar.buttons[6], bars.bottomBar.buttons[8], bars.rightBar.buttons[2]
local healG = call(ns.AddGesture, { trigger = { kind = "spell", id = 331, name = "Healing Wave" }, hold = { kind = "spell", id = 36936 } })
local stoneG = call(ns.AddGesture, { trigger = { kind = "item", id = 5512 }, hold = { kind = "spell", id = 900001 } })
bind(healG, editA); bind(stoneG, editB)
check(slotGesture(editA) == healG and slotGesture(editB) == stoneG, "edit mode: two gestures on their buttons to start with")
GamepadActionBarEditFrame:Show()
local held = editPickup(editA.id)
for _ = 1, 30 do poll(); runTimers() end                   -- frames pass while choosing where to put it
editPlace(held, editC.id); runTimers()
check(slotGesture(editC) == healG and slotGesture(editA) == nil, "edit mode: a gesture's button moved to an empty slot - the gesture goes with it")
held = editPickup(editC.id)
local displaced = editPlace(held, editB.id); runTimers()
check(slotGesture(editB) == healG, "edit mode: moved onto another gesture's button - it goes with it")
editPlace(displaced, editD.id); runTimers()
check(slotGesture(editD) == stoneG, "...and the gesture whose action that displaced goes where that action is put (a swap keeps both)")
held = editPickup(editD.id)
editPlace(held, editD.id); runTimers()
check(slotGesture(editD) == stoneG, "edit mode: picked up and put back (undo) - still the gesture's")
editPickup(editD.id)                                        -- held, then cleared off the bars (Unbind)
closeEditMode()
placeOwn(editD, { "item", 5512 }); runTimers()
check(slotGesture(editD) == nil and not GestureCommandsCharDB.gestures[stoneG].slots[editD.id],
	"edit mode: an action cleared off the bars takes its gesture off; the item put back later is just the item")
check(GestureCommandsCharDB.unbinds and #GestureCommandsCharDB.unbinds > 0 and GestureCommandsCharDB.unbinds[#GestureCommandsCharDB.unbinds].slot == editD.id,
	"...and that's noted for /gestures test")
-- Events delivered late: the same moves.
bind(stoneG, editD)
GamepadActionBarEditFrame:Show()
withLateEvents(function() held = editPickup(editB.id) end)
withLateEvents(function() editPlace(held, editA.id) end); runTimers()
check(slotGesture(editA) == healG, "edit mode, events delivered late: a gesture's button moved - the gesture goes with it")
withLateEvents(function() held = editPickup(editA.id) end)
withLateEvents(function() displaced = editPlace(held, editD.id) end)
withLateEvents(function() editPlace(displaced, editB.id) end); runTimers()
check(slotGesture(editD) == healG and slotGesture(editB) == stoneG, "edit mode, events delivered late: a swap keeps both")
closeEditMode()
-- With the mouse: dragging one gesture's button onto another's, then the displaced action back - a swap.
PickupAction(editD.id); PlaceAction(editB.id); PlaceAction(editD.id); runTimers()
check(slotGesture(editB) == healG and slotGesture(editD) == stoneG, "mouse: swapping two gestures' buttons keeps both")
-- Bind over another gesture's button (a different Tap), the events delivered late: that gesture comes off.
withLateEvents(function() bind(stoneG, editB) end); runTimers()
local lastNoted = GestureCommandsCharDB.unbinds[#GestureCommandsCharDB.unbinds]
check(slotGesture(editB) == stoneG and not GestureCommandsCharDB.gestures[healG].slots[editB.id] and lastNoted.slot == editB.id
	and lastNoted.why == "another gesture was bound there", "Bind over another gesture's button, events delivered late: that gesture comes off it")
-- Two of a gesture's buttons picked up in edit mode, the first cleared off the bars: the second lands where it's
-- put, and the first is noted as taken off.
GamepadActionBarEditFrame:Show()
editPickup(editB.id)                                         -- held, then cleared (Unbind): the bars don't change
held = editPickup(editD.id)
editPlace(held, editC.id); runTimers()
closeEditMode()
local clearedNoted = false
for _, u in ipairs(GestureCommandsCharDB.unbinds) do if u.slot == editB.id and u.why:find("cleared off the bars", 1, true) then clearedNoted = true end end
check(slotGesture(editC) == stoneG and clearedNoted, "two of a gesture's buttons moved in edit mode: the one put down lands, the one cleared off is noted")
-- A spell gesture on a button holding a macro that shows the spell: moving it with the mouse keeps it too.
local boltG = call(ns.AddGesture, { trigger = { kind = "spell", id = 403, name = "Lightning Bolt" } })
check(macroIndex("Bolt") and GetMacroSpell(macroIndex("Bolt")) == 529, "setup: the Bolt macro shows Lightning Bolt")
world.cursor = { "macro", macroIndex("Bolt") }; PlaceAction(editC.id); ClearCursor()
GestureCommandsCharDB.gestures[boltG].slots = { [editC.id] = true }; call(ns.Publish)
check(slotGesture(editC) == boltG, "a spell gesture on a button holding a macro that shows the spell")
PickupAction(editC.id); PlaceAction(editA.id); runTimers()
check(slotGesture(editA) == boltG, "mouse: moving that macro button takes the gesture with it")
for _, index in ipairs({ boltG, stoneG, healG }) do call(ns.RemoveGesture, index) end
for _, button in ipairs({ editA, editB, editC, editD }) do world.actions[button.id] = nil end
call(ns.Publish)

-- ---- dual spec: each talent spec has its own bars, on the same slots ----------------------------------------
-- Switching specs changes those slots by themselves (no cursor), a frame after anything the player did.
local function switchSpec(actions)
	world.time = world.time + 1
	for slot, action in pairs(actions) do
		world.actions[slot] = action or nil
		fire("ACTIONBAR_SLOT_CHANGED", slot)
	end
	fire("ACTIVE_TALENT_GROUP_CHANGED", 2, 1)
	runTimers()
end
local specButton, specOther = editA, editB
local spec1G = call(ns.AddGesture, { trigger = { kind = "spell", id = 331, name = "Healing Wave" }, hold = { kind = "spell", id = 36936 } })
bind(spec1G, specButton)
switchSpec({ [specButton.id] = { "spell", 529 } })
check(slotGesture(specButton) == nil and GestureCommandsCharDB.gestures[spec1G].slots[specButton.id], "dual spec: on the other spec's bars the gesture's button is a plain button, still bound")
placeOwn(specButton, { "item", 5512 }); runTimers()
check(GestureCommandsCharDB.gestures[spec1G].slots[specButton.id], "dual spec: putting something else on that button in the other spec keeps the first spec's gesture")
local spec2G = call(ns.AddGesture, { trigger = { kind = "item", id = 5512 }, hold = { kind = "spell", id = 900001 } })
bind(spec2G, specButton)
check(slotGesture(specButton) == spec2G and GestureCommandsCharDB.gestures[spec1G].slots[specButton.id],
	"dual spec: binding a gesture to that button in the other spec keeps the first spec's one too")
GamepadActionBarEditFrame:Show()
held = editPickup(specButton.id)
editPlace(held, specOther.id); runTimers()
closeEditMode()
check(slotGesture(specOther) == spec2G and GestureCommandsCharDB.gestures[spec1G].slots[specButton.id],
	"dual spec: moving the other spec's buttons in edit mode keeps the first spec's gesture")
switchSpec({ [specButton.id] = { "spell", 331 }, [specOther.id] = false })
check(slotGesture(specButton) == spec1G and slotGesture(specOther) == nil, "dual spec: back on the first spec, its gesture is on its button again")
world.casts = {}
press(specButton, 1); press(specButton, 4)
check(world.casts[1] == "slot:spell:331" and world.casts[2] == "spell:Totemic Recall", "...and works")
placeOwn(specButton, { "spell", 403 }); runTimers()
check(not GestureCommandsCharDB.gestures[spec1G].slots[specButton.id], "...where putting something else on that button still takes it off")
for _, index in ipairs({ spec2G, spec1G }) do call(ns.RemoveGesture, index) end
for _, button in ipairs({ specButton, specOther }) do world.actions[button.id] = nil end
call(ns.Publish)

-- Slash commands.
slash("hold 11"); check(printed[#printed]:find("must be 2 to 10"), "hold out of range rejected (2 to 10 ticks)")
slash("hold2 21"); check(printed[#printed]:find("must be %d+ to 20"), "long hold out of range rejected (up to 20 ticks)")
slash("hold 10"); check(header.attrs.holdTicks == 10 and header.attrs.hold2Ticks == 12, "hold 10 accepted; the long hold moves to 2 more")
slash("hold 4"); check(header.attrs.holdTicks == 4, "hold setting published")
-- The longest long hold arms before the engine drops a press it never saw released (the tick snippet's limit).
local dropTicks
for _, snippet in ipairs(ns.snippets) do dropTicks = dropTicks or tonumber(snippet.body:match("ticks > (%d+)")) end
check(dropTicks and ns.MAX_HOLD2_TICKS < dropTicks, ("the longest long hold (%d ticks) arms before a held press is dropped (%s)"):format(ns.MAX_HOLD2_TICKS, tostring(dropTicks)))
local unboundG = call(ns.AddGesture, { trigger = { kind = "spell", id = 331, name = "Healing Wave" } })
local elsewhereG = call(ns.AddGesture, { trigger = { kind = "spell", id = 36936, name = "Totemic Recall" } })
local elsewhereButton = bars.bottomBar.buttons[6]
world.actions[elsewhereButton.id] = { "spell", 529 }
GestureCommandsCharDB.gestures[elsewhereG].slots = { [elsewhereButton.id] = true }
local goneMountG = call(ns.AddGesture, { trigger = { kind = "mount", id = 77, name = "Old Mount" } })
local mountButton = bars.topBar.buttons[1]
world.actions[mountButton.id] = { "summonmount", 77 }
GestureCommandsCharDB.gestures[goneMountG].slots = { [mountButton.id] = true }
call(ns.Publish)
wipe(printed)
slash("test"); for _ = 1, 12 do tick() end; runTimers()
local function testLine(index) for _, l in ipairs(printed) do if l:find(" " .. index .. "%. Tap: ") then return l end end return "" end
check(testLine(unboundG):find("not on the crossbar %- Bind it"), "test: a gesture on no button says to Bind it (" .. testLine(unboundG) .. ")")
check(testLine(elsewhereG):find("on 1 button %- 1 showing something else now"), "test: a bound button showing something else is pointed out (" .. testLine(elsewhereG) .. ")")
check(testLine(1):find("on %d+ buttons?") ~= nil and not testLine(1):find("this page", 1, true), "test: every page's buttons are counted, not just the one shown (" .. testLine(1) .. ")")
check(testLine(goneMountG):find("its Tap isn't available", 1, true) and not testLine(goneMountG):find("something else", 1, true),
	"test: a gesture whose Tap this character doesn't have says so, not 'Bind it again' (" .. testLine(goneMountG) .. ")")
call(ns.RemoveGesture, goneMountG); call(ns.RemoveGesture, elsewhereG); call(ns.RemoveGesture, unboundG)
world.actions[elsewhereButton.id], world.actions[mountButton.id] = nil, nil; call(ns.Publish)
local sawTicks = false; for _, l in ipairs(printed) do if l:find("secure ticks: %d+ in 2 s %(working%)") then sawTicks = true end end
check(sawTicks, "test reports the secure tick working")
local unbindLines = 0; for _, l in ipairs(printed) do if l:find("taken off a button: .* %(slot %d+%) %- ") then unbindLines = unbindLines + 1 end end
check(unbindLines == #GestureCommandsCharDB.unbinds and unbindLines > 0 and #GestureCommandsCharDB.unbinds <= 5,
	"test lists the last times a gesture was taken off a button, and why - all that's kept (5)")

fire("ADDON_ACTION_FORBIDDEN", "GestureCommands", "EnableGamePadStick()")
check(printed[#printed]:find("Blizzard blocked EnableGamePadStick%(%) %(forbidden%)"), "reports which function Blizzard blocked")
local n = #printed
fire("ADDON_ACTION_FORBIDDEN", "SomeOtherAddon", "CastSpellByName()")
check(#printed == n, "ignores other addons' blocked actions")

check(#W.violations == 0, "addon code never set attributes on Blizzard's buttons" .. (#W.violations > 0 and (": " .. table.concat(W.violations, ", ")) or ""))
-- ---- switching from Totem Commands -------------------------------------------------------------------
local totemOn = true
TotemCommandsHeader = { GetAttribute = function(_, k) if k == "enabled" then return totemOn end end }
TotemCommandsDB = { enabled = true, holdTicks = 4, hold2Ticks = 9 }
SlashCmdList.TOTEMCOMMANDS = function(msg) if msg == "off" then totemOn = false; TotemCommandsDB.enabled = false end end
call(ns.Publish)
check(header.attrs.enabled == false, "Totem Commands on: Gesture Commands stays off")
local keptGestures = GestureCommandsCharDB.gestures
GestureCommandsCharDB.gestures = {}
local savedHold, savedHold2 = GestureCommandsCharDB.holdTicks, GestureCommandsCharDB.hold2Ticks
GestureCommandsCharDB.holdTicks, GestureCommandsCharDB.hold2Ticks = nil, nil
local switched = call(ns.SwitchFromTotemCommands)
local tg = GestureCommandsCharDB.gestures[1]
check(switched == 1 and tg and tg.trigger.id == 66842 and tg.hold.id == 36936 and tg.long.id == 900001,
	"switch: the totem gesture (Call of the Elements / Totemic Recall / Totemic Call, ranks by name)")
check(tg.slots[B[1].id] and tg.slots[ownCopy.id] and header.attrs["g:slot:" .. B[1].id] == 1 and header.attrs["g:slot:" .. ownCopy.id] == 1,
	"switch: the gesture is on every slot holding Call of the Elements, as Totem Commands was")
check(GestureCommandsCharDB.holdTicks == 4 and GestureCommandsCharDB.hold2Ticks == 9, "switch: Totem Commands' hold lengths kept")
check(not totemOn and TotemCommandsDB.enabled == false and header.attrs.enabled == true, "switch: Totem Commands off (its own command), Gesture Commands on")
check(printed[#printed]:find("switched"), "switch: confirmed")
totemOn = true
check(call(ns.SwitchFromTotemCommands) == 1 and #GestureCommandsCharDB.gestures == 1, "switching again: no duplicate gesture")
world.combat = true; totemOn = true
check(call(ns.SwitchFromTotemCommands) == false and totemOn, "no switching in combat")
world.combat = false
GestureCommandsCharDB.gestures = keptGestures
GestureCommandsCharDB.holdTicks, GestureCommandsCharDB.hold2Ticks = savedHold, savedHold2
TotemCommandsHeader, TotemCommandsDB, SlashCmdList.TOTEMCOMMANDS = nil, nil, nil
call(ns.Publish)

-- ---- upgrading: the macros earlier versions made for gestures are removed ---------------------------
GestureCommandsCharDB = { gestures = {
	{ trigger = { kind = "spell", id = 66842, name = "Call of the Elements" }, macro = "Call of the Elem" },
	{ trigger = { kind = "spell", id = 331, name = "Healing Wave" }, macro = "Healing Wave" },
	{ trigger = { kind = "item", id = 5512 }, macro = "Gone" },
	{ trigger = { kind = "item", id = 5512 }, macro = "Healthstone" },
} }
local userMacros = #MACROS
MACROS[#MACROS + 1] = { name = "Call of the Elem", icon = 134400, body = "/cast Call of the Elements" }
MACROS[#MACROS + 1] = { name = "Healing Wave", icon = 134400, body = "/cast Healing Wave\n/say Healing!" } -- edited by the player
MACROS[#MACROS + 1] = { name = "Healthstone", icon = 134400, body = "/use item:5512" }
sortMacros()
world.actions[61] = { "macro", 66842, "spell", name = "Call of the Elem" }
world.actions[62] = { "macro", 331, "spell", name = "Healing Wave" }
world.actions[63] = { "macro", 5512, "item", name = "Healthstone" }
local pickupItem = C_Item.PickupItem
C_Item.PickupItem = function() end -- no Healthstone in the bags
-- A fresh session: the first one's frames stop receiving events, a new copy of the addon loads.
for _, f in ipairs(W.frames) do f.events = {} end
H.loadAddon({}, isEngineFile)
local fireUpgrade = world.fire
fireUpgrade("ADDON_LOADED", "GestureCommands"); fireUpgrade("PLAYER_LOGIN")
world.combat = true
fireUpgrade("PLAYER_ENTERING_WORLD")
check(findMacro("Call of the Elem") ~= nil, "upgrade in combat: waits")
world.combat = false
fireUpgrade("PLAYER_REGEN_ENABLED"); runTimers()
check(findMacro("Call of the Elem") == nil, "upgrade: the addon's old gesture macro is deleted")
check(world.actions[61][1] == "spell" and world.actions[61][2] == 66842, "upgrade: the slot that held it now holds the Tap spell")
check(findMacro("Healing Wave") and world.actions[62][1] == "macro", "upgrade: a macro the player edited is left alone (and stays on its slot)")
check(findMacro("Healthstone") and world.actions[63][1] == "macro", "upgrade: a macro whose Tap can't go on its slot is kept (and stays on it)")
C_Item.PickupItem = pickupItem
check(#MACROS == userMacros + 2, "upgrade: no other macros touched")
local forgot = true; for _, gesture in ipairs(GestureCommandsCharDB.gestures) do if gesture.macro then forgot = false end end
check(forgot, "upgrade: gestures no longer point at macros")
local upgraded = GestureCommandsCharDB.gestures
check(upgraded[1].slots and upgraded[1].slots[61] and upgraded[1].slots[B[1].id] and upgraded[2].slots[62],
	"upgrade: gestures from before 1.1.0 stay on every slot that held their Tap (the macro's slot included)")
check(printed[#printed]:find("removed 1 macro "), "upgrade: tells the player")
local printedBefore = #printed
fireUpgrade("PLAYER_ENTERING_WORLD")
check(#printed == printedBefore, "upgrade: runs once")

-- A reload in combat: the secure tick can't be set up until combat ends.
for _, f in ipairs(W.frames) do f.events = {} end
H.loadAddon({}, isEngineFile)
world.combat = true
local loggedInOk = pcall(world.fire, "ADDON_LOADED", "GestureCommands") and pcall(world.fire, "PLAYER_LOGIN")
check(loggedInOk, "reload in combat: nothing protected at login")
-- A slot change before the world is entered (the bars may still read empty) unbinds nothing.
local early = GestureCommandsCharDB.gestures[1]
local earlyAction = world.actions[61]
world.actions[61] = nil; world.fire("ACTIONBAR_SLOT_CHANGED", 61)
check(early.slots[61] == true, "a slot change before entering the world unbinds nothing")
world.actions[61] = earlyAction
world.combat = false
world.fire("PLAYER_REGEN_ENABLED"); runTimers()
check(world.R.drivers[GestureCommandsHeader] ~= nil, "...and the secure tick starts once combat ends")

H.finish()
