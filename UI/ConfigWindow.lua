-- Gesture Commands: setup window. A scrolling list of gestures on the left; on the right, the selected gesture's name
-- and icon (also shown on the crossbar) and three slots: Tap, Hold, Long hold. Click a slot to choose a spell,
-- item, mount or macro for it, or drag one onto it; right-click clears it. On the crossbar a gesture is its
-- Tap action: Bind (controller) puts that on the button pressed next; with a mouse, drag it to a slot.
-- Editing is locked in combat because the secure configuration can only change out of combat.
--
-- Controller: the window joins Blizzard's gamepad UI like its own panels (LT / RT, View, A, B, the right stick
-- scrolls the list), or uses our own D-pad navigation with `/gestures padnav own`; see UI/Navigation.lua.

local _, ns = ...;

local ROW_HEIGHT = 30;
local VISIBLE_ROWS = 10;
local LIST_WIDTH = 222; -- Blizzard's scroll bar goes to the right of it
local SLOT_SIZE = 40;
local SLOT_HINTS = {
	trigger = "What a tap does, and what you put on the crossbar: a spell, item, toy, mount or macro. Changing it puts the new one on the crossbar buttons the gesture is bound to.",
	hold = "Cast when you hold the button (%s): a spell, item, toy, mount or macro.",
	long = "Cast when you keep holding the button (%s): a spell, item, toy, mount or macro.",
};

-- A hold length in secure ticks, in seconds (about 0.2 s each).
local function HoldSeconds(ticks)
	return ("~%.1f s"):format(ticks * 0.2);
end

local selected = nil;
local frame, list, rows, slots, statusText, enableCheck, holdSlider, longSlider;
local refreshing = false; -- Refresh is showing the settings: slider moves aren't changes
local navControls = {};
local CreateGestureRow; -- below

-------------------------------------------------------------------------------
-- Refresh
-------------------------------------------------------------------------------

local function Refresh()
	if not (frame and frame:IsShown()) then
		return;
	end
	local db = ns.DB();
	local gestures = db.gestures;
	if selected and not gestures[selected] then
		selected = #gestures > 0 and #gestures or nil;
	end

	for index = #rows + 1, #gestures do
		rows[index] = CreateGestureRow(index);
	end
	for index, row in ipairs(rows) do
		local gesture = gestures[index];
		if gesture then
			local holdName = ns.GetActionDisplay(gesture.hold);
			local longName = ns.GetActionDisplay(gesture.long);
			row.Icon:SetTexture(ns.GetGestureIcon(gesture));
			row.Text:SetText(gesture.trigger and ns.GetGestureName(gesture) or "(new gesture)");
			row.Detail:SetText(("%s / %s"):format(holdName or "-", longName or "-"));
			row.Selected:SetShown(index == selected);
			row.Conflict:SetShown(ns.conflicts and ns.conflicts[index] ~= nil);
			row:Show();
		else
			row:Hide();
		end
	end
	-- The list scrolls once there are more gestures than it shows.
	local child = list:GetScrollChild();
	child:SetHeight(math.max(#gestures, 1) * ROW_HEIGHT);
	list:UpdateScrollChildRect();
	local maxOffset = math.max(0, child:GetHeight() - list:GetHeight());
	if list:GetVerticalScroll() > maxOffset then
		list:SetVerticalScroll(maxOffset);
	end

	local gesture = selected and gestures[selected];
	local editor = frame.Editor;
	editor.Header:SetShown(gesture ~= nil);
	if gesture then
		editor.Header.Icon:SetTexture(ns.GetGestureIcon(gesture));
		editor.Header.Name:SetText(gesture.trigger and ns.GetGestureName(gesture) or "|cff999999Choose its Tap first|r");
		editor.Header.Edit:SetEnabled(gesture.trigger ~= nil);
		editor.Header.Bind:SetEnabled(gesture.trigger ~= nil);
	end
	for mode, slot in pairs(slots) do
		local name, icon = ns.GetActionDisplay(gesture and gesture[mode]);
		slot.Icon:SetTexture(icon);
		slot.Icon:SetShown(icon ~= nil);
		slot.Name:SetText(name or (gesture and "|cff999999empty - click to choose|r" or ""));
		slot:SetEnabled(gesture ~= nil);
		slot.Label:SetShown(gesture ~= nil);
		slot:SetShown(gesture ~= nil);
	end
	editor.Empty:SetShown(gesture == nil);
	editor.Delete:SetEnabled(gesture ~= nil);

	enableCheck:SetChecked(db.enabled ~= false);
	-- The long hold starts at least MIN_HOLD_GAP ticks after the hold. Locked in combat.
	refreshing = true;
	holdSlider:SetValue(ns.GetHoldTicks());
	longSlider.Slider:SetMinMaxValues(ns.GetHoldTicks() + ns.MIN_HOLD_GAP, ns.MAX_HOLD2_TICKS);
	longSlider:SetValue(ns.GetHold2Ticks());
	refreshing = false;
	holdSlider:SetEnabled(not InCombatLockdown());
	longSlider:SetEnabled(not InCombatLockdown());

	local status;
	if InCombatLockdown() then
		status = "|cffff6060Editing is locked in combat.|r";
	elseif ns.IsTotemCommandsActive() then
		status = "|cffff6060Totem Commands is on and uses the same buttons.|r";
	elseif ns.conflicts and next(ns.conflicts) then
		status = "|cffffd100Two gestures have the same Tap; only the later one is used.|r";
	elseif db.enabled == false then
		status = "Off - tick Enabled to use your gestures.";
	else
		status = "|cff33ff99On.|r Press Test to check your setup.";
	end
	statusText:SetText(status);
	frame.SwitchTotem:SetShown(ns.IsTotemCommandsActive() and not InCombatLockdown());
	local ownNavigation = ns.Nav.UsesOwnNavigation();
	frame.Footer:SetShown(ownNavigation or ns.Nav.UsesGamepadUI());
	if ownNavigation then
		frame.Footer:SetPrompts({ { GAMEPAD_FACE_BOTTOM, "Select" }, { GAMEPAD_FACE_LEFT, "Clear" }, { GAMEPAD_FACE_RIGHT, "Close" } });
	else
		frame.Footer:SetPrompts({ { GAMEPAD_FACE_BOTTOM, "Select" }, { GAMEPAD_FACE_RIGHT, "Close" } });
	end
	ns.Nav.Refresh(frame);
end
ns.OnPublished = Refresh;

-- Scrolls the list so a gesture's row shows: just into view, or to the middle (as SmartNavigation does for
-- the row its cursor moves to).
local function ScrollToRow(index, center)
	local viewHeight = list:GetHeight();
	local maxOffset = math.max(0, list:GetScrollChild():GetHeight() - viewHeight);
	local top = (index - 1) * ROW_HEIGHT;
	local offset = list:GetVerticalScroll();
	if center then
		offset = top + (ROW_HEIGHT - viewHeight) / 2;
	elseif top < offset then
		offset = top;
	elseif top + ROW_HEIGHT > offset + viewHeight then
		offset = top + ROW_HEIGHT - viewHeight;
	end
	list:SetVerticalScroll(math.min(math.max(offset, 0), maxOffset));
end

local function SelectGesture(index)
	selected = index;
	Refresh();
	if selected then
		ScrollToRow(selected);
	end
end

local function CanEdit()
	if InCombatLockdown() then
		ns.Print("can't change gestures in combat.");
		return false;
	end
	return true;
end
ns.CanEdit = CanEdit;

local function OpenNameIconPicker()
	if CanEdit() and selected then
		ns.OpenIconPicker(frame, selected);
	end
end

-------------------------------------------------------------------------------
-- Slots
-------------------------------------------------------------------------------

-- Sets a slot's action; a trigger must be something a crossbar slot shows. Returns true if it was taken.
local function AssignAction(mode, action)
	if not (CanEdit() and selected) then
		return false;
	end
	if action and mode == "trigger" then
		local trigger = ns.MakeTrigger(action);
		if not trigger then
			ns.Print("Tap can be a spell, item, toy, mount or macro.");
			return false;
		end
		action = trigger;
	end
	ns.SetGestureAction(selected, mode, action);
	return true;
end

local function OnSlotReceive(slot)
	if not (CanEdit() and selected) then
		return;
	end
	local action, cursorType = ns.ReadCursor();
	if not action then
		if cursorType then
			ns.Print(("%s can't be used in a gesture."):format(cursorType));
		end
		return;
	end
	ClearCursor();
	AssignAction(slot.mode, action);
end

local function ClearSlot(slot)
	if CanEdit() and selected then
		ns.SetGestureAction(selected, slot.mode, nil);
	end
end

local function ChooseForSlot(slot)
	if not (CanEdit() and selected) then
		return;
	end
	ns.OpenActionPicker(frame, selected, slot.mode, function(action)
		return AssignAction(slot.mode, action);
	end);
end

-- With the mouse: put the gesture's Tap on the cursor to drop on a crossbar slot.
local function PickupSelected()
	if selected then
		ns.PickupGesture(selected);
	end
end

-- With the controller (A): close the window and let the next crossbar press choose the slot, because a
-- controller can't drop a cursor action on the crossbar. (The game's own bind screen can only be opened by
-- its spellbook, bags and Macros windows; from addon code it would taint the gamepad UI.)
local function BindWithController()
	if selected then
		local index = selected;
		frame:Hide();
		ns.StartPlacing(index);
	end
end

local function CreateSlot(parent, mode, y)
	local label = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal");
	label:SetPoint("TOPLEFT", 16, y);
	label:SetText(ns.MODE_LABELS[mode]);

	local slot = CreateFrame("Button", nil, parent);
	slot.mode = mode;
	slot.Label = label;
	slot:SetSize(SLOT_SIZE, SLOT_SIZE);
	slot:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -6);
	slot:RegisterForClicks("LeftButtonUp", "RightButtonUp");
	slot:RegisterForDrag("LeftButton");

	local background = slot:CreateTexture(nil, "BACKGROUND");
	background:SetAllPoints();
	background:SetAtlas("UI-HUD-ActionBar-IconFrame-Background");
	slot.Icon = slot:CreateTexture(nil, "ARTWORK");
	slot.Icon:SetPoint("TOPLEFT", 2, -2);
	slot.Icon:SetPoint("BOTTOMRIGHT", -2, 2);
	slot:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD");

	slot.Name = slot:CreateFontString(nil, "OVERLAY", "GameFontHighlight");
	slot.Name:SetPoint("LEFT", slot, "RIGHT", 10, 0);
	slot.Name:SetPoint("RIGHT", parent, "RIGHT", -12, 0);
	slot.Name:SetJustifyH("LEFT");

	slot.OnNavSecondary = ClearSlot;
	slot:SetScript("OnReceiveDrag", OnSlotReceive);
	slot:SetScript("OnClick", function(self, mouseButton)
		if mouseButton == "RightButton" then
			ClearSlot(self);
		elseif GetCursorInfo() then
			OnSlotReceive(self);
		else
			ChooseForSlot(self);
		end
	end);
	slot:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		GameTooltip:SetText(label:GetText());
		-- The hold lengths as set now.
		local ticks = (mode == "hold" and ns.GetHoldTicks()) or (mode == "long" and ns.GetHold2Ticks()) or nil;
		GameTooltip:AddLine(ticks and SLOT_HINTS[mode]:format(HoldSeconds(ticks)) or SLOT_HINTS[mode], 1, 1, 1, true);
		GameTooltip:AddLine("Click (A) to choose, or drag one here. Right-click to clear (or Clear in the list).", 0.6, 0.6, 0.6, true);
		GameTooltip:Show();
	end);
	slot:SetScript("OnLeave", GameTooltip_Hide);
	return slot;
end

-- A hold length: Blizzard's slider with < > arrows, as in Options, at a fixed height above the frame's
-- bottom edge. Its value is in secure ticks - steps of about 0.2 s, the finest the gesture engine can time
-- (it counts the state driver's 0.2 s updates; secure code has no clock) - shown in seconds. A controller
-- steps it with the arrows.
local function CreateHoldSlider(parent, bottom, key, label, tooltip)
	local text = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
	text:SetPoint("BOTTOMLEFT", 262, bottom + 4);
	text:SetText(label);
	local slider = CreateFrame("Frame", nil, parent, "MinimalSliderWithSteppersTemplate");
	slider:SetSize(170, 20);
	slider:SetPoint("BOTTOMLEFT", 330, bottom);
	local min = key == "holdTicks" and ns.MIN_HOLD_TICKS or ns.MIN_HOLD_TICKS + ns.MIN_HOLD_GAP;
	local max = key == "holdTicks" and ns.MAX_HOLD_TICKS or ns.MAX_HOLD2_TICKS;
	slider:Init(min, min, max, max - min, { [MinimalSliderWithSteppersMixin.Label.Right] = HoldSeconds });
	slider:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, ticks)
		ticks = math.floor(ticks + 0.5);
		local current = key == "holdTicks" and ns.GetHoldTicks() or ns.GetHold2Ticks();
		if refreshing or ticks == current then
			return;
		end
		if CanEdit() then
			ns.DB()[key] = ticks;
			ns.Publish();
		else
			Refresh();
		end
	end, slider);
	-- (hooked: the template's own hover look stays)
	slider.Slider:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		GameTooltip:SetText(label);
		GameTooltip:AddLine(tooltip, 1, 1, 1, true);
		GameTooltip:AddLine("In steps of about 0.2 s, the finest the game lets combat-safe code time; a hold can arm up to 0.2 s sooner than shown.", 0.6, 0.6, 0.6, true);
		GameTooltip:Show();
	end);
	slider.Slider:HookScript("OnLeave", GameTooltip_Hide);
	table.insert(navControls, slider.Back);
	table.insert(navControls, slider.Forward);
	return slider;
end

-------------------------------------------------------------------------------
-- Window
-------------------------------------------------------------------------------

local function CreateEditorHeader(editor)
	local header = CreateFrame("Frame", nil, editor);
	header:SetPoint("TOPLEFT", 0, 0);
	header:SetPoint("TOPRIGHT", 0, 0);
	header:SetHeight(60);
	editor.Header = header;

	local iconButton = CreateFrame("Button", nil, header);
	iconButton:SetSize(40, 40);
	iconButton:SetPoint("TOPLEFT", 12, -12);
	iconButton:RegisterForDrag("LeftButton");
	header.Icon = iconButton:CreateTexture(nil, "ARTWORK");
	header.Icon:SetAllPoints();
	iconButton:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD");
	iconButton:SetScript("OnClick", OpenNameIconPicker);
	iconButton:SetScript("OnDragStart", PickupSelected);
	iconButton:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		GameTooltip:SetText("Gesture");
		GameTooltip:AddLine("Click to change the name and icon. Drag onto your crossbar to place it.", 1, 1, 1, true);
		GameTooltip:Show();
	end);
	iconButton:SetScript("OnLeave", GameTooltip_Hide);
	header.IconButton = iconButton;

	header.Name = header:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge");
	header.Name:SetPoint("TOPLEFT", iconButton, "TOPRIGHT", 8, -1);
	header.Name:SetPoint("RIGHT", -10, 0);
	header.Name:SetJustifyH("LEFT");

	header.Edit = CreateFrame("Button", nil, header, "UIPanelButtonTemplate");
	header.Edit:SetSize(110, 20);
	header.Edit:SetPoint("BOTTOMLEFT", iconButton, "BOTTOMRIGHT", 8, 0);
	header.Edit:SetText("Name & icon");
	header.Edit:SetScript("OnClick", OpenNameIconPicker);

	header.Bind = CreateFrame("Button", nil, header, "UIPanelButtonTemplate");
	header.Bind:SetSize(110, 20);
	header.Bind:SetPoint("LEFT", header.Edit, "RIGHT", 6, 0);
	header.Bind:SetText("Bind");
	header.Bind:SetScript("OnClick", PickupSelected);
	-- A controller's A press (SmartNavigation, or our own navigation) calls this instead of clicking.
	header.Bind.OnSmartNavClick = BindWithController;
	header.Bind:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		GameTooltip:SetText("Bind");
		GameTooltip:AddLine("Controller (A): closes this window - then press the crossbar button you want the gesture on (L1 / R1 for the other bars; both shoulders + D-pad left / right change the page). Nothing is cast by that press. With another window still open, press View first to get back to the game.", 1, 1, 1, true);
		GameTooltip:AddLine("Mouse: puts the gesture on your cursor to drop on a crossbar slot.", 0.6, 0.6, 0.6, true);
		GameTooltip:Show();
	end);
	header.Bind:SetScript("OnLeave", GameTooltip_Hide);
end

-- A row of the gesture list: the gesture at that place in the list.
function CreateGestureRow(index)
	local row = CreateFrame("Button", nil, list:GetScrollChild());
	row.listIndex = index;
	row:SetSize(LIST_WIDTH, 28);
	row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT);
	row.Icon = row:CreateTexture(nil, "ARTWORK");
	row.Icon:SetSize(24, 24);
	row.Icon:SetPoint("LEFT", 2, 0);
	-- Name, and the Hold / Long hold actions below it.
	row.Text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
	row.Text:SetPoint("TOPLEFT", row.Icon, "TOPRIGHT", 6, 0);
	row.Text:SetPoint("RIGHT", -16, 0);
	row.Text:SetJustifyH("LEFT");
	row.Text:SetWordWrap(false);
	row.Detail = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall");
	row.Detail:SetPoint("BOTTOMLEFT", row.Icon, "BOTTOMRIGHT", 6, 0);
	row.Detail:SetPoint("RIGHT", -16, 0);
	row.Detail:SetJustifyH("LEFT");
	row.Detail:SetWordWrap(false);
	row.Selected = row:CreateTexture(nil, "BACKGROUND");
	row.Selected:SetAllPoints();
	row.Selected:SetColorTexture(1, 0.82, 0, 0.18);
	row.Conflict = row:CreateFontString(nil, "OVERLAY", "GameFontRedSmall");
	row.Conflict:SetPoint("RIGHT", -2, 0);
	row.Conflict:SetText("!");
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD");
	-- Selecting another gesture closes the picker, which edits the selected one.
	row:SetScript("OnClick", function()
		ns.ClosePicker();
		selected = index;
		Refresh();
	end);
	row:RegisterForDrag("LeftButton");
	row:SetScript("OnDragStart", function()
		ns.ClosePicker();
		selected = index;
		Refresh();
		ns.PickupGesture(index);
	end);
	row:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		GameTooltip:SetText(self.Text:GetText() or "");
		GameTooltip:AddLine("Hold / Long hold: " .. (self.Detail:GetText() or ""), 0.6, 0.6, 0.6, true);
		GameTooltip:AddLine("Click (A) to edit. Drag onto your crossbar to place this gesture.", 1, 1, 1, true);
		GameTooltip:Show();
	end);
	row:SetScript("OnLeave", GameTooltip_Hide);
	table.insert(navControls, row);
	return row;
end

local function CreateConfigFrame()
	frame = CreateFrame("Frame", "GestureCommandsFrame", UIParent, "BasicFrameTemplateWithInset, FocusFramesInterfaceTemplate");
	frame:SetSize(560, 500);
	frame:SetPoint("CENTER");
	frame:SetFrameStrata("DIALOG");
	frame:SetMovable(true);
	frame:EnableMouse(true);
	frame:RegisterForDrag("LeftButton");
	frame:SetScript("OnDragStart", frame.StartMoving);
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing);
	frame:SetScript("OnShow", function(self)
		if ns.IsPlacing() then
			ns.CancelPlacing(true);
		end
		Refresh();
		ns.Nav.Open(self);
	end);
	frame:SetScript("OnHide", function(self)
		ns.ClosePicker();
		ns.Nav.Close(self);
	end);
	-- The X: hide it ourselves. The template's goes through HideUIPanel, which refuses addon code in combat.
	frame.CloseButton:SetScript("OnClick", function()
		frame:Hide();
	end);
	-- Controller B: close it ourselves. Without this, Blizzard's gamepad UI would press the close button,
	-- running its panel manager from our frame.
	function frame:SmartNavigationCloseHandler()
		self:Hide();
		return true;
	end
	frame:Hide();
	tinsert(UISpecialFrames, "GestureCommandsFrame");

	local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal");
	title:SetPoint("TOP", 0, -5);
	title:SetText("Gesture Commands");

	local intro = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
	intro:SetPoint("TOPLEFT", 14, -30);
	intro:SetPoint("TOPRIGHT", -14, -30);
	intro:SetJustifyH("LEFT");
	intro:SetText("A gesture gives one crossbar button three actions: choose what a Tap, a Hold and a Long hold do - spells, items, mounts or your own macros - then bind it to your crossbar.");

	-- Gesture list: Blizzard's scroll frame and scroll bar (mouse wheel; the right stick in the gamepad UI).
	-- Rows are made as gestures are added (CreateGestureRow).
	list = CreateFrame("ScrollFrame", nil, frame, "ScrollFrameTemplate");
	list:SetPoint("TOPLEFT", 14, -62);
	list:SetSize(LIST_WIDTH, VISIBLE_ROWS * ROW_HEIGHT);
	if list.ScrollBar then
		list.ScrollBar:SetHideIfUnscrollable(true);
		list.ScrollBar:Update();
	end
	local child = CreateFrame("Frame", nil, list);
	child:SetSize(LIST_WIDTH, ROW_HEIGHT);
	list:SetScrollChild(child);
	frame.List = list;
	rows = {};

	local new = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate");
	new:SetSize(110, 22);
	new:SetPoint("BOTTOMLEFT", 14, 84);
	new:SetText("New gesture");
	new:SetScript("OnClick", function()
		if CanEdit() then
			SelectGesture(ns.AddGesture({}));
			-- Straight on to choosing its trigger.
			ns.Nav.Select(slots.trigger);
		end
	end);
	frame.New = new;
	table.insert(navControls, new);

	frame.Footer = ns.Nav.CreatePromptFooter(frame);
	frame.Footer:SetPoint("BOTTOMLEFT", 16, 38);

	-- Editor for the selected gesture
	local editor = CreateFrame("Frame", nil, frame, "InsetFrameTemplate");
	editor:SetPoint("TOPLEFT", 256, -60);
	editor:SetPoint("BOTTOMRIGHT", -12, 116);
	frame.Editor = editor;
	CreateEditorHeader(editor);
	slots = {
		trigger = CreateSlot(editor, "trigger", -66),
		hold = CreateSlot(editor, "hold", -136),
		long = CreateSlot(editor, "long", -206),
	};
	editor.Empty = editor:CreateFontString(nil, "OVERLAY", "GameFontDisable");
	editor.Empty:SetPoint("CENTER");
	editor.Empty:SetText("Select or create a gesture.");
	editor.Delete = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate");
	editor.Delete:SetSize(120, 22);
	editor.Delete:SetPoint("BOTTOMRIGHT", -8, 8);
	editor.Delete:SetText("Delete gesture");
	editor.Delete:SetScript("OnClick", function()
		if CanEdit() and selected then
			ns.ClosePicker();
			ns.RemoveGesture(selected);
			SelectGesture(selected);
		end
	end);
	for _, control in ipairs({ editor.Header.IconButton, editor.Header.Edit, editor.Header.Bind, slots.trigger, slots.hold, slots.long, editor.Delete }) do
		table.insert(navControls, control);
	end

	-- Bottom: on/off, hold lengths, test, status
	enableCheck = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate");
	enableCheck:SetPoint("BOTTOMLEFT", 254, 30);
	enableCheck.text = enableCheck:CreateFontString(nil, "OVERLAY", "GameFontNormal");
	enableCheck.text:SetPoint("LEFT", enableCheck, "RIGHT", 2, 0);
	enableCheck.text:SetText("Enabled");
	enableCheck:SetScript("OnClick", function(self)
		if not ns.SetEnabled(self:GetChecked()) then
			self:SetChecked(not self:GetChecked());
		end
		Refresh();
	end);
	table.insert(navControls, enableCheck);

	local test = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate");
	test:SetSize(70, 22);
	test:SetPoint("LEFT", enableCheck.text, "RIGHT", 16, 0);
	test:SetText("Test");
	test:SetScript("OnClick", ns.RunTest);
	table.insert(navControls, test);

	holdSlider = CreateHoldSlider(frame, 88, "holdTicks", "Hold", "How long you hold a gesture's button before letting go casts its Hold action (/gestures hold <ticks>).");
	longSlider = CreateHoldSlider(frame, 64, "hold2Ticks", "Long hold", "How long you hold it before letting go casts its Long hold action instead (/gestures hold2 <ticks>).");

	statusText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
	statusText:SetPoint("BOTTOMLEFT", 16, 12);
	statusText:SetPoint("BOTTOMRIGHT", -16, 12);
	statusText:SetJustifyH("LEFT");

	-- Shown while Totem Commands (which this grew out of) is on: move its gesture over and turn it off.
	frame.SwitchTotem = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate");
	frame.SwitchTotem:SetSize(190, 22);
	frame.SwitchTotem:SetPoint("BOTTOMRIGHT", -14, 8);
	frame.SwitchTotem:SetText("Switch from Totem Commands");
	frame.SwitchTotem:SetScript("OnClick", function()
		local index = ns.SwitchFromTotemCommands();
		if index then
			SelectGesture(index);
		end
	end);
	frame.SwitchTotem:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		GameTooltip:SetText("Switch from Totem Commands");
		GameTooltip:AddLine("Sets up the same totem gesture here (Tap Call of the Elements, Hold Totemic Recall, Long hold Totemic Call) with your hold lengths, and turns Totem Commands off.", 1, 1, 1, true);
		GameTooltip:Show();
	end);
	frame.SwitchTotem:SetScript("OnLeave", GameTooltip_Hide);
	frame.SwitchTotem:Hide();
	table.insert(navControls, frame.SwitchTotem);

	-- Controller navigation
	function frame:GetNavControls()
		return navControls;
	end
	function frame:GetNavDefault()
		return rows[selected or 0] or new;
	end
	-- The list scrolls: Blizzard's gamepad UI scrolls it with the right stick and keeps its cursor on rows in
	-- view; our own navigation asks which rows are in view and scrolls to the one it selects.
	function frame:GetNavScrollFrame()
		return list;
	end
	-- Blizzard's gamepad UI skips these (the hold sliders are stepped with their arrows).
	function frame:GetNavIgnored()
		return { list.ScrollBar, holdSlider.Slider, longSlider.Slider };
	end
	function frame:IsNavControlInView(control)
		if not control.listIndex then
			return true;
		end
		local center = (control.listIndex - 0.5) * ROW_HEIGHT - list:GetVerticalScroll();
		return center > 0 and center < list:GetHeight();
	end
	function frame:OnNavSelected(control)
		if control.listIndex then
			ScrollToRow(control.listIndex, true);
		end
	end

	ns.Nav.SetUpFocusVisuals(frame);

	frame:RegisterEvent("PLAYER_REGEN_DISABLED");
	frame:RegisterEvent("PLAYER_REGEN_ENABLED");
	frame:SetScript("OnEvent", Refresh);
end

function ns.ToggleConfig()
	if not frame then
		CreateConfigFrame();
	end
	frame:SetShown(not frame:IsShown());
end

function ns.CloseConfig()
	if frame and frame:IsShown() then
		frame:Hide();
	end
end

-- Opens the window unless it is open.
function ns.OpenConfig()
	if not (frame and frame:IsShown()) then
		ns.ToggleConfig();
	end
end
