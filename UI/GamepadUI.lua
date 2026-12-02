-- Blizzard's gamepad UI (the default in controller mode): our windows join it like its own panels. This only
-- goes through the functions Blizzard wraps for outside callers (FrameShown, FrameHidden,
-- HandlePopupShown/Hide, RefreshButtonGroups, SetScrollFrameForFrame), only out of combat, and our frames
-- never set the fields its focus manager reads directly (returnToPlayerControl and the like): any of that
-- taints Blizzard's gamepad state, after which it blocks its own crossbar code. The windows close when
-- combat starts, while Blizzard still takes the change, so its focus list never keeps a hidden window. See
-- Navigation.lua.

local _, ns = ...;
local Nav = ns.Nav;

local registered = {}; -- panel -> true (frame) or "popup", while Blizzard's focus manager has it
local blizzardPanels = {}; -- open panel -> isPopup

local function GetFrameControlsManager()
	return GamepadMode and GamepadMode.FrameControlsManager;
end

-- Whether the focus manager lists the panel (nil if we can't tell). Needed because its wrapped functions
-- don't raise an error when they refuse a call (in combat): they return nothing, and the popup ones return
-- nothing even when they do take it.
local function IsListed(manager, panel)
	local shownFrames = manager.shownFrames;
	if type(shownFrames) ~= "table" then
		return nil;
	end
	for _, frame in ipairs(shownFrames) do
		if frame == panel then
			return true;
		end
	end
	return false;
end

-- A panel with a scrolling list (panel:GetNavScrollFrame(), a ScrollFrame from ScrollFrameTemplate) scrolls
-- like Blizzard's own lists: SmartNavigation keeps its cursor on rows in view and scrolls to the row it moves
-- to, and the right stick scrolls it while the panel has focus. For the right stick, Blizzard's panels call
-- SmartNavigation:SetScrollFrameForFrame (wrapped for outside callers) when they get focus; SmartNavigation
-- calls a panel's OnSmartNavFocus through a taint barrier. Its native ScrollFrame methods are all that
-- SmartNavigation calls on the list.
local scrollHints = {}; -- scroll frame -> right-stick glyph on its scroll bar

-- Parts of a panel SmartNavigation's cursor must not stop on, from panel:GetNavIgnored(): a scroll bar, a
-- slider's thumb (A would only press it; its < > arrows step it). Marked with Blizzard's setter, which
-- writes the field securely - SmartNavigation reads it without a barrier, and the scroll bar's template had
-- set it while our code ran. Out of combat; skipped once the field holds a secure value.
local function MarkIgnored(panel)
	if not (panel.GetNavIgnored and SmartNavigation_MarkFrameIgnored) then
		return;
	end
	for _, part in ipairs(panel:GetNavIgnored()) do
		if not issecurevariable(part, "smartNavigationIgnored") then
			pcall(SmartNavigation_MarkFrameIgnored, part);
		end
	end
end

local function PrepareScrolling(panel)
	local scrollFrame = panel.GetNavScrollFrame and panel:GetNavScrollFrame();
	if not scrollFrame then
		return;
	end
	if not panel.OnSmartNavFocus then
		function panel:OnSmartNavFocus()
			if SmartNavigation and SmartNavigation.SetScrollFrameForFrame and not InCombatLockdown() then
				pcall(SmartNavigation.SetScrollFrameForFrame, SmartNavigation, self, self:GetNavScrollFrame());
			end
		end
	end
end

-- Blizzard's lists show a right-stick glyph on the scroll bar's thumb; it hides with the bar when everything
-- fits. Our own glyph widget, as in the prompt footers (Blizzard's GamepadScrollBarHint is shared by its panels).
local function ShowScrollHint(panel, shown)
	local scrollFrame = panel.GetNavScrollFrame and panel:GetNavScrollFrame();
	local thumb = scrollFrame and scrollFrame.ScrollBar and scrollFrame.ScrollBar.Track and scrollFrame.ScrollBar.Track.Thumb;
	if not thumb then
		return;
	end
	local hint = scrollHints[scrollFrame];
	if not hint and shown then
		hint = CreateFrame("Frame", nil, thumb, "InputIconTextureFrameTemplate");
		hint:SetSize(32, 32);
		hint:SetPoint("CENTER");
		hint:SetInputKey(GAMEPAD_STICK_RIGHT_VERTICAL);
		scrollHints[scrollFrame] = hint;
	end
	if hint then
		hint:SetShown(shown);
	end
end

local function Register(panel)
	local manager = GetFrameControlsManager();
	if registered[panel] or not manager or InCombatLockdown() then
		return;
	end
	MarkIgnored(panel);
	PrepareScrolling(panel);
	local isPopup = blizzardPanels[panel];
	local ok, result;
	if isPopup then
		ok, result = pcall(manager.HandlePopupShown, manager, panel);
		result = ok or nil;
	else
		-- true if added, false if it already was; nothing if refused.
		ok, result = pcall(manager.FrameShown, manager, panel, false, true);
	end
	local listed = IsListed(manager, panel);
	if listed or (listed == nil and ok and result ~= nil) then
		registered[panel] = isPopup and "popup" or true;
	end
end

-- A refused call leaves the panel registered, so it's retried after combat.
local function Unregister(panel)
	local manager = GetFrameControlsManager();
	if not registered[panel] or not manager or InCombatLockdown() then
		return;
	end
	local ok, result;
	if registered[panel] == "popup" then
		ok, result = pcall(manager.HandlePopupHide, manager, panel);
		result = ok or nil;
	else
		ok, result = pcall(manager.FrameHidden, manager, panel);
	end
	local listed = IsListed(manager, panel);
	if listed == false or (listed == nil and ok and result ~= nil) then
		registered[panel] = nil;
	end
end

-- A panel with rows (see Navigation.lua): every control gets SmartNavigation jump overrides for the four
-- directions, from the rows, so its cursor never leaves a row for a nearer control in the next one. True
-- (stay) where the rows have nowhere to go. Set through SmartNavigation_AddJumpNavigationOverride, which
-- Blizzard offers for this: its values are set by secure code, out of combat. Recomputed whenever the panel
-- shows, hides or disables controls (Nav.Refresh); only changes are sent.
local appliedOverrides = setmetatable({}, { __mode = "k" }); -- control -> direction -> target

local function ApplyRowOverrides(panel)
	if not (panel.GetNavRows and SmartNavigation_AddJumpNavigationOverride and SMART_NAV_INPUT_DIRECTION) or InCombatLockdown() then
		return;
	end
	local rows = panel:GetNavRows();
	for _, row in ipairs(rows) do
		for _, control in ipairs(row) do
			if control:IsVisible() then
				local applied = appliedOverrides[control] or {};
				appliedOverrides[control] = applied;
				for _, direction in ipairs(Nav.DIRECTIONS) do
					local target = Nav.FindInRows(rows, control, direction) or true;
					if applied[direction] ~= target then
						local ok = pcall(SmartNavigation_AddJumpNavigationOverride, control, SMART_NAV_INPUT_DIRECTION[direction], target);
						applied[direction] = ok and target or nil;
					end
				end
			end
		end
	end
end

Nav.modes.blizzard = {
	Open = function(panel, isPopup)
		blizzardPanels[panel] = isPopup and true or false;
		Register(panel);
		ApplyRowOverrides(panel);
		ShowScrollHint(panel, true);
	end,

	Close = function(panel)
		blizzardPanels[panel] = nil;
		ShowScrollHint(panel, false);
		Unregister(panel);
		wipe(appliedOverrides); -- the next open sends them all again
	end,

	-- SmartNavigation collects a panel's buttons when it opens; rescan after showing or hiding some.
	Refresh = function(panel)
		if registered[panel] and not InCombatLockdown() and SmartNavigation and SmartNavigation.RefreshButtonGroups then
			pcall(SmartNavigation.RefreshButtonGroups, SmartNavigation, panel);
		end
		ApplyRowOverrides(panel);
	end,
};

-- Windows close when combat starts, while Blizzard still takes the change.
ns.On("PLAYER_REGEN_DISABLED", function()
	local open = {};
	for panel in pairs(blizzardPanels) do
		table.insert(open, panel);
	end
	for _, panel in ipairs(open) do
		panel:Hide();
	end
end);

-- Catch up on windows opened or closed in combat.
ns.On("PLAYER_REGEN_ENABLED", function()
	for panel in pairs(registered) do
		if blizzardPanels[panel] == nil then
			Unregister(panel);
		end
	end
	for panel in pairs(blizzardPanels) do
		Register(panel);
	end
end);
