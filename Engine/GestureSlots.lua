-- Where gestures are on the crossbar: a gesture is on the action slots it was bound to (gesture.slots),
-- while they still hold its Tap. The same spell put on another slot some other way (the spellbook, the
-- game's bind screen) is just that spell: its own icon, cast on press.
--
-- A slot is recorded when Bind's crossbar press puts the Tap there (Binding.lua), when the gesture dragged
-- out of the window is dropped there, when a bound action is moved there (with the cursor, or the crossbar's
-- edit mode), when Totem Commands is switched over, and once for gestures from before 1.1.0. It stops being
-- the gesture's when the player puts something else there, or binds another gesture there. Changing the
-- gesture's Tap puts the new one on its slots in place of the old (ReplaceTapOnBoundSlots).
-- Players change slots through the cursor (dragging, the spellbook, bags and the game's bind screen pick up
-- and place) or the crossbar's edit mode; bars that change by themselves (another talent spec's bars) leave
-- the gesture on its slot, inactive until its Tap is back. Each time a gesture is taken off a slot, why is
-- noted (db.unbinds, shown by /gestures test).

local _, ns = ...;
local Engine = ns.Engine;

local CARRY_TIMEOUT = 60; -- seconds a gesture moved with the cursor may wait to be put on a slot
local EDIT_CLOSE_GRACE = 1; -- seconds the edit mode's last move may take to land after it closes
local UNBIND_LOG_SIZE = 5;
local worldEntered = false; -- before that, the action slots may read empty
-- Gestures being moved: the slot their Tap lands on becomes theirs. { gesture, fromSlot (nil for a drag out
-- of the window), editing (moved in the crossbar's edit mode), untilTime = GetTime() deadline otherwise }.
local carried = {};
local cursorChangedAt = nil; -- GetTime() of the last cursor change (the same in one frame)

local function IsGesture(gesture)
	for _, other in ipairs(ns.DB().gestures) do
		if other == gesture then
			return true;
		end
	end
	return false;
end

-- Notes a gesture taken off a slot, and why (/gestures test shows them).
local function NoteUnbind(gesture, slot, why)
	local db = ns.DB();
	db.unbinds = db.unbinds or {};
	table.insert(db.unbinds, { gesture = ns.GetGestureName(gesture), slot = slot, why = why, at = date and date("%Y-%m-%d %H:%M") });
	while #db.unbinds > UNBIND_LOG_SIZE do
		table.remove(db.unbinds, 1);
	end
end

-- Talent specs (dual spec) each have their own bars on the same slots, so a slot can be one gesture's on one
-- spec's bars and another's on the other's: a gesture is on a slot while it shows the gesture's Tap. The
-- player's change to a slot only takes off the gesture it was showing, and binding a gesture to a slot only
-- takes it from a gesture that would show there too (the same Tap).
local showing = {}; -- slot -> the gesture whose Tap it showed when last seen (bound slots)

-- The gesture bound to a slot whose Tap it holds now, if any.
local function GestureShowingOn(slot)
	for _, gesture in ipairs(ns.DB().gestures) do
		if gesture.slots and gesture.slots[slot] and gesture.trigger and Engine.SlotHoldsTrigger(slot, gesture.trigger) then
			return gesture;
		end
	end
	return nil;
end

-- What every bound slot shows now (after a publish; slot changes keep it up to date in between).
function Engine.NoteShownGestures()
	wipe(showing);
	for _, gesture in ipairs(ns.DB().gestures) do
		for slot in pairs(gesture.slots or {}) do
			showing[slot] = showing[slot] or GestureShowingOn(slot);
		end
	end
end

-- Binds a gesture to a slot that now holds its Tap. The gesture the slot was showing before (its Tap was
-- replaced - the slot change may not have been seen yet) comes off it, and so does one that would show there
-- too (the same Tap).
function Engine.BindGestureSlot(gesture, slot)
	local was = showing[slot];
	for _, other in ipairs(ns.DB().gestures) do
		if other ~= gesture and other.slots and other.slots[slot]
			and (other == was or (other.trigger and Engine.SlotHoldsTrigger(slot, other.trigger))) then
			other.slots[slot] = nil;
			NoteUnbind(other, slot, "another gesture was bound there");
		end
	end
	gesture.slots = gesture.slots or {};
	gesture.slots[slot] = true;
	showing[slot] = GestureShowingOn(slot);
end

-- Binds the gesture to every slot that holds its Tap now. `scan` is Engine.ScanActionSlots(), if read.
function Engine.BindAllSlotsHolding(gesture, scan)
	gesture.slots = gesture.slots or {};
	local trigger = gesture.trigger;
	local kind = trigger and Engine.ActionKinds[trigger.kind];
	if not kind then
		return;
	end
	local context = kind.SlotContext and kind.SlotContext(trigger);
	for slot, info in pairs(scan or Engine.ScanActionSlots()) do
		if Engine.SlotHolds(trigger, info, context) then
			Engine.BindGestureSlot(gesture, slot);
		end
	end
end

-- The earlier Tap (one of `olds`) a bound slot holds instead of the gesture's own, or nil.
local function OldTapOnSlot(gesture, slot, olds)
	if gesture.trigger and Engine.SlotHoldsTrigger(slot, gesture.trigger) then
		return nil;
	end
	for _, old in ipairs(olds) do
		if Engine.SlotHoldsTrigger(slot, old) then
			return old;
		end
	end
	return nil;
end

-- The gesture's Tap changed: the new one goes on the slots it's bound to that hold an earlier one (`olds`:
-- the Tap it replaced, and gesture.previousTrigger), the way Bind puts it there, so the gesture stays on
-- them. A slot already holding the new Tap (another rank) has nothing to do; one showing something else
-- (another spec's bars) is left as it is, and so is one holding the player's own macro that shows the old
-- Tap - it's theirs. Through the cursor: out of combat (after the fight, if changed in one) and not while
-- the player has something on it. gesture.trigger must already be the new Tap - placing swaps the old one
-- onto the cursor, which would otherwise read as the player replacing the gesture's action. An earlier Tap
-- still on a bound slot afterwards (the Tap was cleared, or couldn't be put there) is kept as
-- gesture.previousTrigger for the next change.
function Engine.ReplaceTapOnBoundSlots(gesture, olds)
	local trigger = gesture.trigger;
	local toReplace, macroButtons = {}, 0;
	for slot in pairs(gesture.slots or {}) do
		local old = OldTapOnSlot(gesture, slot, olds);
		if old then
			local held = Engine.ReadSlot(slot);
			if held and held.kind == "macro" and old.kind ~= "macro" then
				macroButtons = macroButtons + 1;
			else
				table.insert(toReplace, slot);
			end
		end
	end
	if trigger and macroButtons > 0 then
		ns.Print(("%s: %d of its crossbar buttons hold your macro showing the old Tap - left as they are; Bind it again to put the new Tap there."):format(
			ns.GetGestureName(gesture), macroButtons));
	end
	if trigger and #toReplace > 0 then
		if InCombatLockdown() then
			ns.AfterCombat(function()
				if IsGesture(gesture) and gesture.trigger == trigger then
					Engine.ReplaceTapOnBoundSlots(gesture, olds);
					ns.Publish();
				end
			end);
		else
			local replaced, cursorBusy = 0, false;
			for _, slot in ipairs(toReplace) do
				if GetCursorInfo() then
					cursorBusy = true;
					break;
				end
				if Engine.PlaceOnSlot(trigger, slot) then
					replaced = replaced + 1;
				end
			end
			if replaced > 0 then
				UIErrorsFrame:AddMessage(("%s: new Tap on %d crossbar button%s"):format(ns.GetGestureName(gesture), replaced,
					replaced == 1 and "" or "s"), 0.2, 1, 0.6);
			end
			if replaced < #toReplace then
				ns.Print(("couldn't put %s's new Tap on %d of its crossbar buttons%s - Bind it again."):format(ns.GetGestureName(gesture),
					#toReplace - replaced, cursorBusy and " (something is on your cursor)" or ""));
			end
		end
	end
	gesture.previousTrigger = nil;
	for slot in pairs(gesture.slots or {}) do
		gesture.previousTrigger = gesture.previousTrigger or OldTapOnSlot(gesture, slot, olds);
	end
end

-------------------------------------------------------------------------------
-- Moving
-------------------------------------------------------------------------------

-- Blizzard's crossbar edit mode (GamepadActionBarEditFrame: moving actions with a controller, and binding
-- from the spellbook) is open. It moves an action in two steps with an empty cursor in between: it picks the
-- action up and clears the cursor while the player chooses a slot, then picks it up again and places it. An
-- action it displaces there is held the same way, until it's put on a slot or cleared off the bars.
local function IsEditingCrossbar()
	return GamepadActionBarEditFrame ~= nil and GamepadActionBarEditFrame:IsShown() and true or false;
end

-- Stops carrying the gestures `drop` picks: they weren't put on a slot, so the slots they came off are noted.
local function DropCarried(drop, why)
	for index = #carried, 1, -1 do
		local entry = carried[index];
		if drop(entry) then
			table.remove(carried, index);
			if entry.fromSlot and IsGesture(entry.gesture) then
				NoteUnbind(entry.gesture, entry.fromSlot, why);
			end
		end
	end
end

-- The edit mode's moves land while it's open, and just after it closes (its last placement's events may come
-- after it hides); whatever it still held then was cleared off the bars.
local editWatcher = CreateFrame("Frame");
editWatcher:Hide();
editWatcher:SetScript("OnUpdate", function(self)
	if IsEditingCrossbar() then
		self.closedAt = nil;
		return;
	end
	self.closedAt = self.closedAt or GetTime();
	if GetTime() - self.closedAt > EDIT_CLOSE_GRACE then
		DropCarried(function(entry) return entry.editing; end, "cleared off the bars in the crossbar's edit mode");
		self.closedAt = nil;
		self:Hide();
	end
end);

-- A gesture can be carried off more than one of its slots (one moved, another cleared off): each is kept.
local function Carry(gesture, fromSlot, editing)
	for index = #carried, 1, -1 do
		if carried[index].gesture == gesture and carried[index].fromSlot == fromSlot then
			table.remove(carried, index);
		end
	end
	table.insert(carried, { gesture = gesture, fromSlot = fromSlot, editing = editing, untilTime = GetTime() + CARRY_TIMEOUT });
	if editing then
		editWatcher:Show();
	end
end

-- The gesture's Tap is on the cursor (ns.PickupGesture): the slot it's dropped on becomes the gesture's.
function Engine.ExpectDrop(gesture)
	Carry(gesture, nil, false);
end

-- The gesture being moved whose Tap a slot now holds, if any - the latest picked up first: the cursor and the
-- edit mode hold the last one picked up. It's no longer carried.
local function LandCarried(slot)
	DropCarried(function(entry)
		return not IsGesture(entry.gesture) or (not entry.editing and GetTime() > entry.untilTime);
	end, "moved with the cursor and not put down within a minute");
	for index = #carried, 1, -1 do
		local gesture = carried[index].gesture;
		if gesture.trigger and Engine.SlotHoldsTrigger(slot, gesture.trigger) then
			table.remove(carried, index);
			return gesture;
		end
	end
	return nil;
end

-- Before 1.1.0 a gesture was on every slot holding its Tap (a macro showing it too). Those gestures have
-- no slots yet: record them once, when the action slots can be read. Returns false to be retried.
function Engine.MigrateGestureSlots()
	local legacy = {};
	for _, gesture in ipairs(ns.DB().gestures) do
		if gesture.slots == nil then
			table.insert(legacy, gesture);
		end
	end
	if #legacy == 0 then
		return true;
	end
	local scan = Engine.ScanActionSlots();
	if next(scan) == nil then
		return false; -- the bars haven't loaded
	end
	for _, gesture in ipairs(legacy) do
		Engine.BindAllSlotsHolding(gesture, scan);
	end
	return true;
end

local migrated = false;
local function Migrate()
	if not migrated then
		migrated = Engine.MigrateGestureSlots();
	end
end

ns.On("PLAYER_ENTERING_WORLD", function()
	worldEntered = true;
	Migrate();
end);
ns.On("PLAYER_REGEN_ENABLED", Migrate);

ns.On("ACTIONBAR_SLOT_CHANGED", function(_, slot)
	if not worldEntered or not slot or slot == 0 then
		return;
	end
	Migrate();
	-- First what the slot lost: a bound slot that was showing its gesture, which the player put something else
	-- on (or took the Tap off), isn't the gesture's. The gesture is being moved if the crossbar's edit mode is
	-- open (it may have cleared the cursor already) or its Tap is on the cursor: where that lands is its slot.
	-- The player changes a slot with the cursor busy, or just changed, or in the edit mode; a change without
	-- them (another spec's bars coming in) leaves the record.
	local editing = IsEditingCrossbar();
	local was = showing[slot];
	if was and was.slots and was.slots[slot] and not (was.trigger and Engine.SlotHoldsTrigger(slot, was.trigger))
		and (editing or GetCursorInfo() ~= nil or cursorChangedAt == GetTime()) then
		was.slots[slot] = nil;
		if was.trigger and (editing or Engine.CursorHoldsTrigger(was.trigger)) then
			Carry(was, slot, editing);
		else
			NoteUnbind(was, slot, "something else was put there");
		end
	end
	-- Then what it gained: a gesture being moved lands here. After the losses, so in a swap the gesture whose
	-- action was displaced is carried on.
	local landed = LandCarried(slot);
	if landed then
		Engine.BindGestureSlot(landed, slot);
	end
	showing[slot] = GestureShowingOn(slot);
end);

-- A drag that ended elsewhere (dropped on nothing, or something else picked up) took its gesture off the
-- crossbar. A frame later, so a drop's slot change is seen first. Not the edit mode's moves: it clears the
-- cursor as it goes (the watcher above ends those).
ns.On("CURSOR_CHANGED", function()
	cursorChangedAt = GetTime();
	if next(carried) then
		C_Timer.After(0, function()
			DropCarried(function(entry)
				return not entry.editing and not (entry.gesture.trigger and Engine.CursorHoldsTrigger(entry.gesture.trigger));
			end, "dragged off the crossbar");
		end);
	end
end);
