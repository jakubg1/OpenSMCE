local class = require "com.class"
local Vec2 = require("src.Essentials.Vector2")

---@class UIWidgetSpriteButton
---@overload fun(parent, sprite, clickSound, releaseSound, hoverSound, orbMasterHoverEffect):UIWidgetSpriteButton
local UIWidgetSpriteButton = class:derive("UIWidgetSpriteButton")

function UIWidgetSpriteButton:new(parent, sprite, clickSound, releaseSound, hoverSound, orbMasterHoverEffect)
	self.type = "spriteButton"

	self.parent = parent

	self.hovered = false
	self.clicked = false
	self.clickedV = false
	self.enabled = true
	self.disabled = false

	local success
	success, self.sprite = pcall(function() return _Res:getSprite(sprite) end)
	if not success then
		-- TODO: Add a checkbox in the Boot Screen to toggle these errors in the visible console.
		_Log:print(string.format("WIDGET ERROR: Could not load sprite %s for widget %s", sprite, parent:getFullName()))
		self.sprite = nil
	end
	self.size = self.sprite and self.sprite.config.frameSize or Vec2()
	self.clickSound = clickSound and _Res:getSoundEvent(clickSound) or _Game.uiManager:getButtonClickSound()
	self.releaseSound = releaseSound and _Res:getSoundEvent(releaseSound) or _Game.uiManager:getButtonReleaseSound()
	self.hoverSound = hoverSound and _Res:getSoundEvent(hoverSound) or _Game.uiManager:getButtonHoverSound()

	self.orbMasterHoverEffect = orbMasterHoverEffect
	self.orbMasterHoverTime = 0
end

function UIWidgetSpriteButton:click()
	if not self.hovered or self.clicked then return end
	self.clicked = true
	if self.clickSound then
		_Game:playSound(self.clickSound)
	end
	print("Button clicked: " .. self.parent:getFullName())
end

function UIWidgetSpriteButton:unclick()
	if not self.clicked then return end
	if self.hovered then
		self.parent:executeAction("buttonClick")
	end
	if self.releaseSound then
		_Game:playSound(self.releaseSound)
	end
	self.clicked = false
end

function UIWidgetSpriteButton:keypressed(key)
	if not self.enabled then return end
	if key == self.parent.hotkey then
		self.parent:executeAction("buttonClick")
	end
end

function UIWidgetSpriteButton:setEnabled(enabled)
	self.disabled = not enabled
end

function UIWidgetSpriteButton:getEnabled()
	return not self.disabled
end

function UIWidgetSpriteButton:update(dt)
	self.enabled = not self.disabled and ((self.parent:getAlpha() == 1 and self.parent.active) or self.parent.neverDisabled)
	if self.hovered then
		self.orbMasterHoverTime = math.min(self.orbMasterHoverTime + dt / 0.25, 1)
	else
		self.orbMasterHoverTime = math.max(self.orbMasterHoverTime - dt / 0.25, 0)
	end
end

function UIWidgetSpriteButton:draw()
	if not self.sprite then
		return
	end
	local x, y = self.parent:getPos()
	local drawX, drawY = x, y
	local alpha = self.parent:getAlpha()
	local size = self.size
	local scale = 1

	if self.orbMasterHoverEffect then
		local t = math.sqrt(self.orbMasterHoverTime)
		drawX = drawX + t * 20
		scale = 1 + t * 0.2
		size = size * scale
	end

	local hovered = self.enabled and self.parent.active and _Utils.isPointInsideBox(_MouseX, _MouseY, x, y, size.x - 1, size.y - 1) and not _Debug.uiDebug:isHovered()
	if hovered ~= self.hovered then
		self.hovered = hovered
		--if not self.hovered and self.clicked then self:unclick() end
		if hovered and self.hoverSound then
			_Game:playSound(self.hoverSound)
		end
	end

	_Renderer:setLayer(self.parent.layer)
	self.sprite:draw(drawX, drawY, nil, nil, self:getState(), nil, nil, nil, alpha, scale)
end

function UIWidgetSpriteButton:getState()
	if not self.enabled then return 4 end
	if self.clicked or self.clickedV then return 3 end
	if self.hovered then return 2 end
	return 1
end

function UIWidgetSpriteButton:getSize()
	return self.size
end

return UIWidgetSpriteButton
