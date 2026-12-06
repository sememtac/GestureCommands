-- Action kinds: everything that differs between spells, items, toys, mounts and macros, in one place.
-- An action is { kind = <kind name>, id = number, name = string } (a macro has only its name). Supporting a
-- new kind means registering it here, and adding a tab to UI/Picker.lua if it should be choosable there.
--
-- A kind has:
--   Display(action)       -> name, icon
--   CastSpec(action)      -> the SecureActionButton type, the attribute it reads, and the value; nil if it
--                            can't be cast
--   Pickup(action)        -> true, or false and a message; puts the action on the cursor
--   IsAvailable(action)   -> whether it still exists for this character (optional; default yes)
--   Shows(action)         -> the spell or item action it stands for, if any (optional)
--   Cooldowns(action)     -> its cooldowns, for a cooldown widget (see SpellCooldowns below); nil if none
--   canTap                -> it can be a gesture's Tap
--   SlotHolds(action, slot, context) -> whether an action slot (Engine.ReadSlot) holds it, for a Tap: a
--                            gesture is on the slots it was bound to while they still hold its Tap.
--                            SlotContext(action), if any, computes `context` for checking many slots.

local _, ns = ...;
local Engine = ns.Engine;

local KINDS = {};

-- Cooldowns, for showing on a button's cooldown widgets. A spell's: { active, duration, chargesActive,
-- chargeDuration } - duration objects, opaque: while addon restrictions are on (combat, encounters) the game
-- keeps cooldown times secret from addons, and only a duration object can carry them to a widget. The
-- `active` flags are never secret. An item's: { active, start, length }, in plain numbers.
local function SpellCooldowns(spell)
	local info = C_Spell.GetSpellCooldown(spell);
	local charges = C_Spell.GetSpellCharges(spell);
	return {
		active = info ~= nil and info.isActive == true,
		duration = C_Spell.GetSpellCooldownDuration(spell),
		chargesActive = charges ~= nil and charges.isActive == true,
		chargeDuration = charges and C_Spell.GetSpellChargeDuration(spell) or nil,
	};
end

local function ItemCooldowns(itemID)
	local start, length, enabled = C_Item.GetItemCooldown(itemID);
	return { active = (enabled and start and start > 0 and length and length > 0) and true or false, start = start, length = length };
end
Engine.ActionKinds = KINDS;

local function Register(name, kind)
	KINDS[name] = kind;
end

Register("spell", {
	canTap = true,
	Display = function(action)
		return C_Spell.GetSpellName(action.id) or action.name, C_Spell.GetSpellTexture(action.id);
	end,
	CastSpec = function(action)
		-- By name, so a ranked spell always casts the highest rank the character knows.
		local name = C_Spell.GetSpellName(action.id) or action.name;
		return "spell", "spell", name or action.id;
	end,
	Cooldowns = function(action)
		-- By name too: the rank the cast uses.
		return SpellCooldowns(C_Spell.GetSpellName(action.id) or action.name or action.id);
	end,
	Pickup = function(action)
		-- The highest rank the character knows.
		local name = C_Spell.GetSpellName(action.id) or action.name;
		local best = name and C_Spell.GetSpellInfo(name);
		C_Spell.PickupSpell(best and best.spellID or action.id);
		return true;
	end,
	Shows = function(action)
		return action;
	end,
	-- Any rank: ranked spells have one ID per rank, and learning a rank can change the one on the bar.
	SlotContext = function(action)
		return C_Spell.GetSpellName(action.id) or action.name;
	end,
	SlotHolds = function(action, slot, name)
		return slot.shows == "spell" and slot.id ~= nil and (slot.id == action.id or (name ~= nil and C_Spell.GetSpellName(slot.id) == name));
	end,
});

local function ItemDisplay(action)
	return C_Item.GetItemNameByID(action.id) or action.name, C_Item.GetItemIconByID(action.id);
end

Register("item", {
	canTap = true,
	Display = ItemDisplay,
	CastSpec = function(action)
		return "item", "item", "item:" .. action.id;
	end,
	Cooldowns = function(action)
		return ItemCooldowns(action.id);
	end,
	Pickup = function(action)
		C_Item.PickupItem(action.id);
		return true;
	end,
	Shows = function(action)
		return action;
	end,
	SlotHolds = function(action, slot)
		return slot.shows == "item" and slot.id == action.id;
	end,
});

Register("toy", {
	canTap = true,
	Display = ItemDisplay,
	CastSpec = function(action)
		return "toy", "toy", action.id;
	end,
	Cooldowns = function(action)
		return ItemCooldowns(action.id);
	end,
	Pickup = function(action)
		C_ToyBox.PickupToyBoxItem(action.id);
		return true;
	end,
	IsAvailable = function(action)
		return not PlayerHasToy or PlayerHasToy(action.id);
	end,
	SlotHolds = function(action, slot)
		return (slot.kind == "item" or slot.kind == "toy") and slot.id == action.id;
	end,
});

Register("mount", {
	canTap = true,
	Display = function(action)
		local name, _, icon = C_MountJournal.GetMountInfoByID(action.id);
		return name or action.name, icon;
	end,
	CastSpec = function(action)
		local _, spellID = C_MountJournal.GetMountInfoByID(action.id);
		if spellID then
			return "spell", "spell", spellID;
		end
	end,
	Cooldowns = function(action)
		local _, spellID = C_MountJournal.GetMountInfoByID(action.id);
		return spellID and SpellCooldowns(spellID) or nil;
	end,
	Pickup = function(action)
		-- The mount journal picks up by list position; the mount's spell if it's filtered out of the list.
		for index = 1, C_MountJournal.GetNumDisplayedMounts and C_MountJournal.GetNumDisplayedMounts() or 0 do
			if C_MountJournal.GetDisplayedMountID(index) == action.id then
				C_MountJournal.Pickup(index);
				return true;
			end
		end
		local _, spellID = C_MountJournal.GetMountInfoByID(action.id);
		if spellID then
			C_Spell.PickupSpell(spellID);
		end
		return true;
	end,
	IsAvailable = function(action)
		return (C_MountJournal.GetMountInfoByID(action.id)) ~= nil;
	end,
	-- The mount's spell: a slot can hold the mount itself or its spell.
	SlotContext = function(action)
		return (select(2, C_MountJournal.GetMountInfoByID(action.id)));
	end,
	SlotHolds = function(action, slot, spellID)
		return (slot.kind == "summonmount" and slot.id == action.id) or (spellID ~= nil and slot.kind == "spell" and slot.id == spellID);
	end,
});

local function MacroIndex(name)
	local index = GetMacroIndexByName(name);
	return (index and index > 0) and index or nil;
end

Register("macro", {
	canTap = true,
	Display = function(action)
		local name, icon = GetMacroInfo(action.name);
		return name or action.name, icon;
	end,
	CastSpec = function(action)
		return "macro", "macro", action.name;
	end,
	-- What it shows: the spell's (by name) or the item's.
	Cooldowns = function(action)
		local shown = Engine.ResolveShown(action);
		if shown and shown.kind == "spell" then
			return SpellCooldowns(shown.name or shown.id);
		elseif shown and shown.kind == "item" then
			return ItemCooldowns(shown.id);
		end
		return nil;
	end,
	Pickup = function(action)
		local index = MacroIndex(action.name);
		if not index then
			return false, ("the macro %s doesn't exist any more - choose this gesture's Tap again."):format(tostring(action.name));
		end
		PickupMacro(index);
		return true;
	end,
	IsAvailable = function(action)
		return MacroIndex(action.name) ~= nil;
	end,
	-- What the macro shows right now (#showtooltip / its first /cast), or nil.
	Shows = function(action)
		local index = MacroIndex(action.name);
		if not index then
			return nil;
		end
		local spellID = GetMacroSpell(index);
		if spellID then
			return { kind = "spell", id = spellID, name = C_Spell.GetSpellName(spellID) };
		end
		local _, itemLink = GetMacroItem(index);
		local itemID = itemLink and C_Item.GetItemInfoInstant(itemLink);
		if itemID then
			return { kind = "item", id = itemID, name = C_Item.GetItemNameByID(itemID) };
		end
		return nil;
	end,
	SlotHolds = function(action, slot)
		return slot.kind == "macro" and slot.text == action.name;
	end,
});

-------------------------------------------------------------------------------
-- By kind
-------------------------------------------------------------------------------

function ns.GetActionDisplay(action)
	if not action then
		return nil, nil;
	end
	local kind = KINDS[action.kind];
	if kind then
		return kind.Display(action);
	end
	return action.name, nil;
end

function Engine.GetCastSpec(action)
	local kind = KINDS[action.kind];
	if kind and kind.CastSpec then
		return kind.CastSpec(action);
	end
	return nil;
end

function Engine.GetActionCooldowns(action)
	local kind = action and KINDS[action.kind];
	return kind and kind.Cooldowns and kind.Cooldowns(action) or nil;
end

function Engine.IsAvailable(action)
	local kind = KINDS[action.kind];
	return not (kind and kind.IsAvailable) or kind.IsAvailable(action);
end

-- Returns true, or false and a message.
function Engine.PickupAction(action)
	local kind = KINDS[action.kind];
	if not kind then
		return false;
	end
	return kind.Pickup(action);
end

-- The spell or item an action stands for (a macro: what it shows right now), or nil.
function Engine.ResolveShown(action)
	local kind = action and KINDS[action.kind];
	return kind and kind.Shows and kind.Shows(action) or nil;
end

-- A dropped action as a Tap, or nil if it can't be one. Binding the gesture puts that action itself on the
-- crossbar, and a tap does what it does.
function ns.MakeTrigger(action)
	local kind = action and KINDS[action.kind];
	return kind and kind.canTap and action or nil;
end

-- Whether a slot (Engine.ReadSlot, nil if empty) holds this Tap. `context` is the kind's SlotContext, if
-- already computed (for checking many slots).
function Engine.SlotHolds(trigger, slot, context)
	local kind = KINDS[trigger.kind];
	if not (slot and kind and kind.SlotHolds) then
		return false;
	end
	if context == nil and kind.SlotContext then
		context = kind.SlotContext(trigger);
	end
	return kind.SlotHolds(trigger, slot, context) and true or false;
end

-- Whether an action slot holds this Tap now.
function Engine.SlotHoldsTrigger(slot, trigger)
	return Engine.SlotHolds(trigger, Engine.ReadSlot(slot));
end

-- Whether the cursor holds this Tap (picked up from a slot or a window). As on a slot, a macro counts as the
-- spell or item it shows, and a mount's spell as the mount.
function Engine.CursorHoldsTrigger(trigger)
	local action = ns.ReadCursor();
	if not action or not trigger then
		return false;
	end
	if action.kind == "macro" and trigger.kind ~= "macro" then
		action = Engine.ResolveShown(action) or action;
	end
	if trigger.kind == "mount" and action.kind == "spell" then
		return action.id ~= nil and action.id == (select(2, C_MountJournal.GetMountInfoByID(trigger.id)));
	end
	if trigger.kind == "spell" and action.kind == "spell" then
		return action.id == trigger.id or (action.name ~= nil and action.name == (C_Spell.GetSpellName(trigger.id) or trigger.name));
	elseif (trigger.kind == "item" or trigger.kind == "toy") and (action.kind == "item" or action.kind == "toy") then
		return action.id == trigger.id;
	elseif trigger.kind == "macro" then
		return action.kind == "macro" and action.name == trigger.name;
	end
	return action.kind == trigger.kind and action.id == trigger.id;
end

-- Reads the cursor into an action (nil and the cursor type if it holds something else).
function ns.ReadCursor()
	local cursorType, info1, _, info3 = GetCursorInfo();
	if cursorType == "spell" and info3 then
		return { kind = "spell", id = info3, name = C_Spell.GetSpellName(info3) };
	elseif cursorType == "item" and info1 then
		local isToy = (PlayerHasToy and PlayerHasToy(info1)) or false;
		return { kind = isToy and "toy" or "item", id = info1, name = C_Item.GetItemNameByID(info1) };
	elseif cursorType == "mount" and info1 then
		return { kind = "mount", id = info1, name = (C_MountJournal.GetMountInfoByID(info1)) };
	elseif cursorType == "macro" and info1 then
		return { kind = "macro", name = (GetMacroInfo(info1)) };
	end
	return nil, cursorType;
end
