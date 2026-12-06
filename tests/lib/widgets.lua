-- Strict widget mocks. Each widget type has an explicit method table; anything else is nil, as in the game,
-- so calling an unimplemented method fails the test instead of silently doing nothing. Events go to every
-- frame registered for them and OnUpdate runs on visible frames, like the game, so tests never need to find
-- the addon's frames.
--
-- Fields tests can read: kind, name, parent, template, shown, scripts, attrs, events, text, texture, atlas,
-- point (last SetPoint args), strata, level, enabled, checked, desaturated, textColor, locked, protected,
-- inputKey, center (set by tests for GetCenter).
local W = { frames = {}, focused = nil, inSecure = false, violations = {} }
local world -- set by W.install

local function classOf(kind)
	if kind == "Button" or kind == "CheckButton" or kind == "EditBox" or kind == "Frame" or kind == "Minimap" then return "Frame" end
	return kind
end

local Region = {}
function Region:SetPoint(...) self.point = { ... }; self.points = self.points or {}; self.points[#self.points + 1] = self.point end
function Region:ClearAllPoints() self.point = nil; self.points = {} end
function Region:SetAllPoints(target) self.point = { "ALL", target } end
function Region:SetSize(w, h) self.width, self.height = w, h end
function Region:SetWidth(w) self.width = w end
function Region:SetHeight(h) self.height = h end
function Region:GetWidth() return self.width or 0 end
function Region:GetHeight() return self.height or 0 end
function Region:SetAlpha(a) self.alpha = a end
function Region:IsShown() return self.shown end
function Region:IsVisible()
	if not self.shown then return false end
	if self.parent and self.parent.IsVisible then return self.parent:IsVisible() end
	return true
end
function Region:Show()
	local was = self.shown
	self.shown = true
	if not was and self.scripts and self.scripts.OnShow then self.scripts.OnShow(self) end
end
function Region:Hide()
	local was = self.shown
	self.shown = false
	if was and self.scripts and self.scripts.OnHide then self.scripts.OnHide(self) end
end
function Region:SetShown(v) if v then self:Show() else self:Hide() end end
function Region:GetParent() return self.parent end
function Region:IsObjectType(t)
	if self.kind == t then return true end
	if t == "Button" and self.kind == "CheckButton" then return true end
	if t == "Frame" and classOf(self.kind) == "Frame" then return true end
	return false
end

local Texture = setmetatable({}, { __index = Region })
function Texture:SetTexture(t) self.texture = t end
function Texture:SetAtlas(a) self.atlas = a end
function Texture:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
function Texture:SetTexCoord(...) self.texCoord = { ... } end
function Texture:SetBlendMode(m) self.blend = m end
function Texture:SetDesaturated(v) self.desaturated = v end
function Texture:SetVertexColor(r, g, b, a) self.vertexColor = { r, g, b, a } end
function Texture:AddMaskTexture(m) self.masks = self.masks or {}; self.masks[#self.masks + 1] = m end

local MaskTexture = setmetatable({}, { __index = Region })
function MaskTexture:SetTexture(t) self.texture = t end

local FontString = setmetatable({}, { __index = Region })
function FontString:SetText(t) self.text = t end
function FontString:GetText() return self.text end
function FontString:SetJustifyH(v) self.justifyH = v end
function FontString:SetJustifyV(v) self.justifyV = v end
function FontString:SetWordWrap(v) self.wordWrap = v end
function FontString:SetTextColor(r, g, b) self.textColor = { r, g, b } end

local Frame = setmetatable({}, { __index = Region })
function Frame:SetScript(k, fn) self.scripts[k] = fn end
function Frame:GetScript(k) return self.scripts[k] end
function Frame:HookScript(k, fn)
	local old = self.scripts[k]
	self.scripts[k] = function(...) if old then old(...) end; fn(...) end
end
function Frame:RegisterEvent(e) self.events[e] = true end
function Frame:UnregisterEvent(e) self.events[e] = nil end
function Frame:SetAttribute(k, v)
	if self.protected and world.inCombat() and not W.inSecure then
		error("addon SetAttribute on a protected frame in combat: " .. tostring(k), 2)
	end
	if self.blizzard and not W.inSecure then W.violations[#W.violations + 1] = tostring(k) end
	if world.onSetAttribute then world.onSetAttribute(self, k, v) else self.attrs[k] = v end
end
function Frame:GetAttribute(k) return self.attrs[k] end
function Frame:CreateTexture() return W.region("Texture", self) end
function Frame:CreateFontString() return W.region("FontString", self) end
function Frame:CreateMaskTexture() return W.region("MaskTexture", self) end
function Frame:SetFrameStrata(v) self.strata = v end
function Frame:GetFrameStrata() return self.strata or "MEDIUM" end
function Frame:SetFrameLevel(v) self.level = v end
function Frame:GetFrameLevel() return self.level or 1 end
function Frame:EnableMouse(v) self.mouse = v end
function Frame:SetMovable(v) self.movable = v end
function Frame:RegisterForDrag(...) self.drag = { ... } end
function Frame:StartMoving() self.moving = true end
function Frame:StopMovingOrSizing() self.moving = false end
function Frame:SetClampedToScreen(v) self.clamped = v end
function Frame:SetToplevel(v) self.toplevel = v end
function Frame:GetName() return self.name end
function Frame:GetCenter() if self.center then return self.center[1], self.center[2] end end
function Frame:GetEffectiveScale() return self.scale or 1 end
function Frame:GetID() return self.id or 0 end
function Frame:SetID(id) self.id = id end

local Button = setmetatable({}, { __index = Frame })
function Button:RegisterForClicks(...) self.clicks = { ... } end
function Button:SetHighlightTexture(t) self.highlight = t end
function Button:SetEnabled(v) self.enabled = not not v end
function Button:Enable() self.enabled = true end
function Button:Disable() self.enabled = false end
function Button:IsEnabled() return self.enabled end
function Button:LockHighlight() self.locked = true end
function Button:UnlockHighlight() self.locked = false end
function Button:SetText(t) self.text = t end
function Button:GetText() return self.text end
function Button:Click(mouseButton)
	if not self.enabled then return end -- a disabled button doesn't click, as in the game
	if self.kind == "CheckButton" then self.checked = not self.checked end
	if self.scripts.OnClick then self.scripts.OnClick(self, mouseButton or "LeftButton", false) end
end

local CheckButton = setmetatable({}, { __index = Button })
function CheckButton:SetChecked(v) self.checked = not not v end
function CheckButton:GetChecked() return self.checked end

local EditBox = setmetatable({}, { __index = Frame })
function EditBox:SetText(t) self.text = t end
function EditBox:GetText() return self.text end
function EditBox:SetAutoFocus(v) self.autoFocus = v end
function EditBox:SetMaxLetters(n) self.maxLetters = n end
function EditBox:SetFocus() W.focused = self end
function EditBox:ClearFocus() if W.focused == self then W.focused = nil end end
function EditBox:HasFocus() return W.focused == self end
function EditBox:IsEnabled() return self.enabled ~= false end

-- InputIconTextureFrameTemplate (Blizzard's controller-glyph widget).
local InputIcon = setmetatable({}, { __index = Frame })
function InputIcon:SetInputKey(key) assert(type(key) == "string", "SetInputKey needs a key name"); self.inputKey = key end

-- ScrollFrame: the scroll child is drawn shifted up by the vertical scroll and clipped to the frame. The range
-- is what the child sticks out below; setting the scroll isn't clamped here (the addon clamps it).
local ScrollFrame = setmetatable({}, { __index = Frame })
function ScrollFrame:SetScrollChild(child) self.scrollChild = child end
function ScrollFrame:GetScrollChild() return self.scrollChild end
function ScrollFrame:GetVerticalScroll() return self.verticalScroll or 0 end
function ScrollFrame:GetVerticalScrollRange()
	return math.max(0, (self.scrollChild and self.scrollChild:GetHeight() or 0) - self:GetHeight())
end
function ScrollFrame:SetVerticalScroll(offset)
	self.verticalScroll = offset
	if self.scripts.OnVerticalScroll then self.scripts.OnVerticalScroll(self, offset) end
end
function ScrollFrame:UpdateScrollChildRect() self.childRectUpdates = (self.childRectUpdates or 0) + 1 end

-- MinimalScrollBar, as ScrollFrameTemplate's OnLoad makes it: a Track with a Thumb; marked ignored by
-- SmartNavigation through its template's KeyValue.
local ScrollBar = setmetatable({}, { __index = Frame })
function ScrollBar:SetHideIfUnscrollable(v) self.hideIfUnscrollable = v end
function ScrollBar:Update() end

-- Slider: SetValue and SetMinMaxValues keep the value in range and fire OnValueChanged when it changes,
-- also when code sets it.
local Slider = setmetatable({}, { __index = Frame })
function Slider:SetMinMaxValues(min, max)
	self.min, self.max = min, max
	if self.value then self:SetValue(self.value) end
end
function Slider:GetMinMaxValues() return self.min, self.max end
function Slider:SetValueStep(step) self.step = step end
function Slider:GetValueStep() return self.step end
function Slider:GetValue() return self.value end
function Slider:SetValue(value)
	value = math.max(self.min or value, math.min(self.max or value, value))
	if value ~= self.value then
		self.value = value
		if self.scripts.OnValueChanged then self.scripts.OnValueChanged(self, value) end
	end
end
function Slider:SetEnabled(v) self.enabled = not not v end
function Slider:IsEnabled() return self.enabled end

-- MinimalSliderWithSteppersTemplate (MinimalSlider.lua): a Slider between < > arrows that step it by its
-- value step; Init sets the range, the step ((max - min) / steps) and the label formatters, then shows the
-- value and tells the callbacks whenever it changes. SetEnabled greys it and turns the arrows off.
local SliderWithSteppers = setmetatable({}, { __index = Frame })
function SliderWithSteppers:FormatValue(value)
	for id, format in pairs(self.formatters or {}) do self.Labels[id]:SetText(format(value)) end
end
function SliderWithSteppers:UpdateStepperStates()
	if self.sliderEnabled == false then return end
	local value, step = self.Slider:GetValue(), self.Slider:GetValueStep()
	self.Back:SetEnabled(value > self.Slider.min + step / 2)
	self.Forward:SetEnabled(value < self.Slider.max - step / 2)
end
function SliderWithSteppers:Init(value, min, max, steps, formatters)
	self.Slider:SetMinMaxValues(min, max)
	self.Slider:SetValueStep((max - min) / steps)
	self.Slider:SetValue(value)
	self.formatters = formatters
	self:FormatValue(value)
	self:UpdateStepperStates()
	self.Slider:SetScript("OnValueChanged", function(_, v)
		self:FormatValue(v)
		self:UpdateStepperStates()
		for _, callback in ipairs(self.callbacks) do callback.fn(callback.owner, v) end
	end)
end
function SliderWithSteppers:SetValue(value) self.Slider:SetValue(value) end
function SliderWithSteppers:RegisterCallback(event, fn, owner)
	assert(event == MinimalSliderWithSteppersMixin.Event.OnValueChanged, "unexpected slider event")
	self.callbacks[#self.callbacks + 1] = { fn = fn, owner = owner }
end
function SliderWithSteppers:SetEnabled(enabled)
	self.sliderEnabled = enabled
	self.Slider:SetEnabled(enabled)
	if enabled then self:UpdateStepperStates() else self.Back:SetEnabled(false); self.Forward:SetEnabled(false) end
end

-- Secret values: what the game hands addon code instead of some numbers while addon restrictions are on
-- (combat, encounters...). Addon code may pass them only to APIs that take them; W.secret wraps a number.
local SECRET = {}
function W.secret(value) return setmetatable({ value = value }, SECRET) end
function W.isSecret(value) return getmetatable(value) == SECRET end

-- Cooldown: what it shows - { kind = "clear" }, { kind = "numbers", start, length } or { kind = "duration",
-- duration }. SetCooldown refuses a secret value from addon code (its SecretArguments: AllowedWhenUntainted).
local Cooldown = setmetatable({}, { __index = Frame })
function Cooldown:SetCooldown(start, length)
	if (W.isSecret(start) or W.isSecret(length)) and not W.inSecure then
		error("Cooldown:SetCooldown: secret value from addon code", 2)
	end
	self.shows = { kind = "numbers", start = start, length = length }
end
function Cooldown:Clear() self.shows = { kind = "clear" } end
function Cooldown:SetCooldownFromDurationObject(duration) self.shows = { kind = "duration", duration = duration } end

local CLASSES = { Texture = Texture, FontString = FontString, MaskTexture = MaskTexture, Frame = Frame, Button = Button,
	CheckButton = CheckButton, EditBox = EditBox, InputIcon = InputIcon, ScrollFrame = ScrollFrame, ScrollBar = ScrollBar,
	Slider = Slider, SliderWithSteppers = SliderWithSteppers, Cooldown = Cooldown }

local function new(kind, parent, class)
	local o = { kind = kind, parent = parent, shown = true, scripts = {}, attrs = {}, events = {}, enabled = true, checked = false }
	return setmetatable(o, { __index = CLASSES[class or kind] or Frame })
end

function W.region(kind, parent)
	local r = new(kind, parent)
	W.frames[#W.frames + 1] = r
	return r
end

local function hasTemplate(template, name)
	return template ~= nil and (", " .. template .. ","):find(", " .. name .. ",", 1, true) ~= nil
end
W.hasTemplate = hasTemplate

function W.CreateFrame(kind, name, parent, template)
	local class = kind
	if hasTemplate(template, "UICheckButtonTemplate") then kind, class = "CheckButton", "CheckButton" end
	if hasTemplate(template, "InputBoxTemplate") then kind, class = "EditBox", "EditBox" end
	if hasTemplate(template, "InputIconTextureFrameTemplate") then class = "InputIcon" end
	if hasTemplate(template, "MinimalSliderWithSteppersTemplate") then class = "SliderWithSteppers" end
	assert(CLASSES[class] or class == "Frame", "CreateFrame: unsupported type " .. tostring(kind))
	local f = new(kind, parent, class)
	f.name, f.template = name, template
	if template and (template:find("SecureHandler") or template:find("SecureActionButton")) then f.protected = true end
	if hasTemplate(template, "BasicFrameTemplateWithInset") then
		-- UIPanelCloseButton_OnClick -> HideUIPanel, which refuses addon (insecure) code in combat with
		-- "Interface action failed" (UIParentPanelManager.lua's CheckProtectedFunctionsAllowed).
		f.CloseButton = W.CreateFrame("Button", nil, f)
		f.CloseButton.scripts.OnClick = function(self)
			if world.inCombat() then
				W.blockedMessages = (W.blockedMessages or 0) + 1
				return
			end
			self.parent:Hide()
		end
	end
	if hasTemplate(template, "ScrollFrameTemplate") then
		-- ScrollFrame_OnLoad: a MinimalScrollBar to the right, and the mouse wheel steps it.
		assert(kind == "ScrollFrame", "ScrollFrameTemplate is a ScrollFrame template")
		local bar = new("EventFrame", f, "ScrollBar")
		bar.template, bar.smartNavigationIgnored = "MinimalScrollBar", true
		bar.Track = new("Frame", bar)
		bar.Track.Thumb = new("Button", bar.Track)
		W.frames[#W.frames + 1], W.frames[#W.frames + 2], W.frames[#W.frames + 3] = bar, bar.Track, bar.Track.Thumb
		f.ScrollBar = bar
		f.scripts.OnMouseWheel = function(self, delta) self.wheeled = (self.wheeled or 0) + delta end
	end
	if hasTemplate(template, "MinimalSliderWithSteppersTemplate") then
		f.Slider = new("Slider", f)
		f.Back, f.Forward = new("Button", f), new("Button", f)
		f.Back.scripts.OnClick = function() f.Slider:SetValue(f.Slider:GetValue() - f.Slider:GetValueStep()) end
		f.Forward.scripts.OnClick = function() f.Slider:SetValue(f.Slider:GetValue() + f.Slider:GetValueStep()) end
		f.Labels, f.callbacks = {}, {}
		for id = 1, 5 do f.Labels[id] = new("FontString", f) end
		f.RightText = f.Labels[MinimalSliderWithSteppersMixin.Label.Right]
		W.frames[#W.frames + 1], W.frames[#W.frames + 2], W.frames[#W.frames + 3] = f.Slider, f.Back, f.Forward
	end
	if hasTemplate(template, "FocusFramesInterfaceTemplate") then
		for _, key in ipairs({ "LeftJumpHint", "RightJumpHint", "FocusJumpHint" }) do
			f[key] = W.CreateFrame("Frame", nil, f, "InputIconTextureFrameTemplate")
			f[key].shown = false
		end
		local glow = W.CreateFrame("Frame", nil, f)
		glow.shown = false
		glow.OnLoad = function(self) self.loadedWithLayout = rawget(f, "layoutType") end
		f.FrameGlow = glow
	end
	if name then _G[name] = f end
	W.frames[#W.frames + 1] = f
	return f
end

-- The game's event delivery: every frame registered for the event, in creation order.
function W.fireEvent(event, ...)
	for _, f in ipairs(W.frames) do
		if f.events and f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end

-- One frame: OnUpdate on every visible frame.
function W.update(elapsed)
	for _, f in ipairs(W.frames) do
		if f.scripts and f.scripts.OnUpdate and f:IsVisible() then f.scripts.OnUpdate(f, elapsed or 0.016) end
	end
end

function W.findByText(text, parent)
	for _, f in ipairs(W.frames) do
		if f.text == text and (not parent or f.parent == parent) then return f end
	end
end

-- world: inCombat(), onSetAttribute(frame, k, v) (optional).
function W.install(w)
	world = w
	CreateFrame = W.CreateFrame
end

return W
