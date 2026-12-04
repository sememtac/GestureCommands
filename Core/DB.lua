-- Saved data: per character, since gestures depend on the character's spells.
--
-- GestureCommandsCharDB = {
--     version = 1,                 -- schema version (MIGRATIONS below)
--     gestures = { gesture, ... }, -- gesture = { trigger = action, hold = action, long = action, name = string, icon = fileID,
--                                  --             slots = { [action slot] = true } } (the slots it's bound to;
--                                  --             nil on gestures from before 1.1.0 until GestureSlots.lua records them)
--                                  -- action = { kind = "spell"|"item"|"toy"|"mount"|"macro", id = number, name = string }
--                                  -- previousTrigger = action: an earlier Tap still on a bound slot (the Tap was cleared,
--                                  --             or the new one couldn't be put there yet); the next Tap replaces it
--                                  -- macro = name: before 0.10, the gesture's own macro (OldMacros.lua removes it)
--     enabled = false,             -- only when turned off (on by default)
--     holdTicks, hold2Ticks,       -- only when changed from the defaults
--     unbinds = { { gesture = name, slot = n, why = text, at = date }, ... }, -- the last 5 times a gesture was
--                                  -- taken off a slot (GestureSlots.lua; /gestures test shows them)
--     debug, ownNavigation, minimapAngle, minimapHidden,
-- }

local _, ns = ...;

local DEFAULT_HOLD_TICKS, DEFAULT_HOLD2_TICKS = 3, 7;
ns.DEFAULT_HOLD_TICKS, ns.DEFAULT_HOLD2_TICKS = DEFAULT_HOLD_TICKS, DEFAULT_HOLD2_TICKS;
-- The lengths players can choose, in secure ticks (about 0.2 s): a hold of at least 2 so a quick tap stays a
-- tap, a long hold at least MIN_HOLD_GAP more and under the ~5 s (25 ticks) after which the engine drops a
-- press (SecureHeader.lua's tick snippet).
ns.MIN_HOLD_TICKS, ns.MAX_HOLD_TICKS, ns.MAX_HOLD2_TICKS = 2, 10, 20;
ns.MIN_HOLD_GAP = 2;

-- Each entry brings the saved data from the previous version to its own. Add new ones at the end; never
-- change one that has shipped.
local MIGRATIONS = {
	-- 1: the gesture list.
	function(db)
		db.gestures = db.gestures or {};
	end,
};

local function DB()
	return GestureCommandsCharDB;
end
ns.DB = DB;

ns.On("ADDON_LOADED", function(_, addonName)
	if addonName ~= ns.ADDON_NAME then
		return;
	end
	GestureCommandsCharDB = GestureCommandsCharDB or {};
	local db = GestureCommandsCharDB;
	for version = (db.version or 0) + 1, #MIGRATIONS do
		MIGRATIONS[version](db);
		db.version = version;
	end
end);

function ns.GetHoldTicks()
	return DB().holdTicks or DEFAULT_HOLD_TICKS;
end

function ns.GetHold2Ticks()
	return math.max(DB().hold2Ticks or DEFAULT_HOLD2_TICKS, ns.GetHoldTicks() + ns.MIN_HOLD_GAP);
end
