-- Action slots: what each one holds.

local _, ns = ...;
local Engine = ns.Engine;

local MAX_ACTION_SLOT = 400; -- Covers the keyboard bars and the gamepad action storage (181+).
Engine.MAX_ACTION_SLOT = MAX_ACTION_SLOT;

function Engine.GetSlotActionText(slot)
	return C_ActionBar.GetActionText(slot);
end

-- Puts an action on a slot the way the player would, through the cursor (out of combat). Whatever the slot
-- held is swapped onto the cursor and dropped. Not while the player has something on the cursor, and only if
-- the pickup put the action there - it can leave the cursor empty (an item no longer in the bags, a spell no
-- longer known). Returns whether the slot holds the action now, and why not.
function Engine.PlaceOnSlot(action, slot)
	if GetCursorInfo() then
		return false, "something is on your cursor";
	end
	local picked, message = Engine.PickupAction(action);
	if not (picked and Engine.CursorHoldsTrigger(action)) then
		ClearCursor();
		return false, message;
	end
	C_ActionBar.PutActionInSlot(slot);
	ClearCursor();
	return Engine.SlotHoldsTrigger(slot, action), nil;
end

-- What a slot holds: { kind, id, subType (GetActionInfo), shows, text }, or nil if it's empty. `shows` is
-- what the slot shows: a macro counts as the spell or item it shows (its subType). `text` is the macro's
-- name, for macros only.
function Engine.ReadSlot(slot)
	local kind, id, subType = GetActionInfo(slot);
	if not kind then
		return nil;
	end
	return {
		kind = kind, id = id, subType = subType,
		shows = (kind == "macro") and subType or kind,
		text = (kind == "macro") and Engine.GetSlotActionText(slot) or nil,
	};
end

-- Every slot that holds something: slot -> ReadSlot(slot).
function Engine.ScanActionSlots()
	local slots = {};
	for slot = 1, MAX_ACTION_SLOT do
		slots[slot] = Engine.ReadSlot(slot);
	end
	return slots;
end
