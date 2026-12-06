-- Feedback while holding: a rumble (two for a long hold), "Release for <action> <icon>" and the action's icon
-- and cooldown on the held button when a hold stage arms.
-- A read-only poll of the secure header, which also finishes place mode and prints debug output.

local _, ns = ...;
local Engine = ns.Engine;
local header = Engine.header;

local RUMBLE_INTENSITY, RUMBLE_TIME, DOUBLE_RUMBLE_GAP = 0.5, 0.15, 0.25;

function Engine.Rumble()
	if C_GamePad and C_GamePad.SetVibration then
		C_GamePad.SetVibration("Low", RUMBLE_INTENSITY);
		C_Timer.After(RUMBLE_TIME, function() C_GamePad.StopVibration(); end);
	end
end

local lastStage, lastDebugSeq = 0, 0;
local heldButton; -- the crossbar button showing a hold action's icon
local feedback = CreateFrame("Frame");
feedback:SetScript("OnUpdate", function()
	local placeSlot = header:GetAttribute("placeSlot");
	if placeSlot and ns.IsPlacing() and not InCombatLockdown() then
		Engine.FinishPlacing(placeSlot);
	end

	local debugSeq = header:GetAttribute("debugSeq") or 0;
	if debugSeq ~= lastDebugSeq then
		lastDebugSeq = debugSeq;
		ns.Print("secure hook ran: " .. tostring(header:GetAttribute("debugLast")));
	end

	local stage = header:GetAttribute("armed") or 0;
	if stage ~= lastStage and stage > 0 then
		local gesture = ns.DB() and ns.DB().gestures[header:GetAttribute("armedGesture") or 0];
		local mode = ns.MODES[stage];
		local name, icon = ns.GetActionDisplay(gesture and gesture[mode]);
		Engine.Rumble();
		if stage == 2 then
			C_Timer.After(DOUBLE_RUMBLE_GAP, Engine.Rumble);
		end
		-- The icon, at the text's height, after the name.
		local iconMarkup = icon and (" |T" .. icon .. ":0|t") or "";
		UIErrorsFrame:AddMessage("Release for " .. (name or ns.MODE_LABELS[mode]) .. iconMarkup, 0.2, 1, 0.6);
		heldButton = Engine.GetCrossbarButtonByName(header:GetAttribute("armedButton"));
		Engine.ShowHeldIcon(heldButton, icon, gesture and gesture[mode]);
	elseif stage == 0 and heldButton then
		-- Released, or the press was dropped: the button's own icon again.
		Engine.ShowHeldIcon(heldButton, nil);
		heldButton = nil;
	end
	lastStage = stage;
end);
