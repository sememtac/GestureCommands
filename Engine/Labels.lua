-- Gesture icons and names on the crossbar. A gesture with its own icon or name shows it on every crossbar
-- button it's bound to: the icon in the button's icon, the name in the text line macros use. Whenever
-- Blizzard sets either we set ours over it, in hooksecurefunc post-hooks so Blizzard's code stays untainted;
-- the icon's mask, cooldown and usable / range colouring stay Blizzard's. Out-of-combat changes to gestures
-- are applied with RefreshCrossbarLabels. While a hold stage is armed, the held button shows the icon of the
-- action that will cast on release instead (ShowHeldIcon, from Feedback.lua).

local _, ns = ...;
local Engine = ns.Engine;

local regionButtons = {}; -- crossbar button icon texture / name font string -> its button
local shownIcons, shownNames = {}, {}; -- crossbar button -> the gesture icon / name we put on it
local heldIcons = {}; -- crossbar button -> { slot, icon } of the action a hold will cast
local settingRegion = false;

local function SetRegion(region, method, value)
	settingRegion = true;
	region[method](region, value);
	settingRegion = false;
end

-- The icon we show on a crossbar button instead of Blizzard's: while a hold stage is armed, the icon of the
-- action it will cast (unless the button now shows another slot - the page changed); else its gesture's own
-- icon. Nil: Blizzard's.
local function OurIcon(button, slot, gesture)
	local held = heldIcons[button];
	if held and held.slot == slot then
		return held.icon;
	end
	return gesture and gesture.icon;
end

local function OnIconSet(texture)
	if settingRegion then
		return;
	end
	local button = regionButtons[texture];
	local slot = Engine.GetButtonSlot(button);
	local gesture = Engine.GetSlotGesture(slot);
	shownIcons[button] = gesture and gesture.icon;
	local icon = OurIcon(button, slot, gesture);
	if icon then
		SetRegion(texture, "SetTexture", icon);
	end
end

local function OnNameSet(fontString)
	if settingRegion then
		return;
	end
	local button = regionButtons[fontString];
	local gesture = Engine.GetSlotGesture(Engine.GetButtonSlot(button));
	shownNames[button] = gesture and gesture.name;
	if shownNames[button] then
		SetRegion(fontString, "SetText", shownNames[button]);
	end
end

-- Shows the icon of the action a hold will cast on the held button; nil puts its own back (the gesture's
-- icon, else the slot's).
function Engine.ShowHeldIcon(button, icon)
	if not (button and button.icon) then
		return;
	end
	local slot = Engine.GetButtonSlot(button);
	if icon then
		heldIcons[button] = { slot = slot, icon = icon };
		SetRegion(button.icon, "SetTexture", icon);
	elseif heldIcons[button] then
		heldIcons[button] = nil;
		SetRegion(button.icon, "SetTexture", OurIcon(button, slot, Engine.GetSlotGesture(slot)) or C_ActionBar.GetActionTexture(slot));
	end
end

function Engine.RefreshCrossbarLabels()
	-- Hooked once there is a gesture: any gesture's hold shows its action's icon.
	if #ns.DB().gestures > 0 then
		for _, info in ipairs(Engine.GetCrossbarButtons()) do
			local button = info.button;
			if button.icon and not regionButtons[button.icon] then
				regionButtons[button.icon] = button;
				hooksecurefunc(button.icon, "SetTexture", OnIconSet);
			end
			if button.Name and not regionButtons[button.Name] then
				regionButtons[button.Name] = button;
				hooksecurefunc(button.Name, "SetText", OnNameSet);
			end
		end
	end
	for region, button in pairs(regionButtons) do
		local slot = Engine.GetButtonSlot(button);
		local gesture = Engine.GetSlotGesture(slot);
		if region == button.icon then
			local icon = OurIcon(button, slot, gesture);
			if icon then
				SetRegion(region, "SetTexture", icon);
			elseif shownIcons[button] then
				-- No longer a gesture with an icon: back to the action's own.
				SetRegion(region, "SetTexture", C_ActionBar.GetActionTexture(slot));
			end
			shownIcons[button] = gesture and gesture.icon;
		else
			local name = gesture and gesture.name;
			if name then
				SetRegion(region, "SetText", name);
			elseif shownNames[button] then
				SetRegion(region, "SetText", C_ActionBar.UsesActionText(slot) and C_ActionBar.GetActionText(slot) or "");
			end
			shownNames[button] = name;
		end
	end
end
