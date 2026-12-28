local class = require "com.class"
local Vec2 = require("src.Essentials.Vector2")
local Color = require("src.Essentials.Color")
local SphereEntity = require("src.Game.SphereEntity")

---Represents a single Sphere which is inside of a Sphere Group on the board. Can have a lot of properties.
---@class Sphere
---@overload fun(sphereGroup, data, color, shootOrigin, shootTime, sphereEntity, gaps, destroyedFragileSpheres, chainLevel):Sphere
local Sphere = class:derive("Sphere")

---Constructs a new Sphere.
---@param sphereGroup SphereGroup The sphere group this sphere belongs to.
---@param data table? If set, internal data will be loaded from this table.
---@param color integer The type/color ID of this Sphere.
---@param shootOrigin Vector2? If set, the position of Shot Sphere which has been transformed into this Sphere. It also implies that it will be inserted from that position.
---@param shootTime number? The duration of the sphere insertion animation.
---@param sphereEntity SphereEntity? If set, this will be the Sphere Entity used to draw this Sphere. Else, a new one will be created.
---@param gaps table? If set, this Sphere will have a list of numbers (traversed gap distances) stored so it can be used later when calculating gap shots.
---@param destroyedFragileSpheres boolean? If set, this Sphere will be marked as a sphere which has destroyed at least one fragile sphere during its lifetime as a shot sphere.
---@param chainLevel integer? If set, this Sphere will be chained and will require an extra hit to be removed completely. Currently, only Sphere Effects don't destroy chained spheres completely. This behavior is hardcoded and at some point hopefully will be made more flexible :>
function Sphere:new(sphereGroup, data, color, shootOrigin, shootTime, sphereEntity, gaps, destroyedFragileSpheres, chainLevel)
	self.sphereGroup = sphereGroup
	self.path = sphereGroup.sphereChain.path
	self.map = sphereGroup.map

	-- these two are filled by the sphere group object
	---@type Sphere?
	self.prevSphere = nil
	---@type Sphere?
	self.nextSphere = nil
	self.offset = 0

	if data then
		self:deserialize(data)
	else
		self.color = color
		self.chainLevel = chainLevel or 0
		self.appendSize = 1
		self.boostStreak = false
		self.shootOrigin = nil
		self.shootTime = nil
		---@alias SphereEffect {name: string, config: SphereEffectConfig, time: number, infectionSize: integer, infectionTime: number, effectGroupID: integer, particle: ParticlePacket?}
		---@type SphereEffect[]
		self.effects = {}
		self.gaps = gaps or {}
		self.destroyedFragileSpheres = destroyedFragileSpheres
		self.ghostTime = nil
		self.growStopped = false
		self.attachedSphere = nil -- The sphere this sphere is attached to, if its growth has been stopped.
		self.attachedAngle = nil -- The relative angle between this sphere and the attached sphere.
    end

	self:loadConfig()

	local x, y = self:getPos()
	self.entity = sphereEntity or SphereEntity(x, y, self.color)

	if shootOrigin then
		self.shootOrigin = shootOrigin
		self.shootTime = shootTime
		self.appendSize = 0
	end

	if not self.map.isDummy then
		self.map.level.colorManager:increment(self.color)
	end

	self.danger = false

	self.delQueue = false
end



---Updates this Sphere.
---@param dt number Time delta in seconds.
function Sphere:update(dt)
	-- for spheres that are being added
	if self.appendSize < 1 and not self.growStopped then
		self.appendSize = self.appendSize + dt / self.shootTime
		if self.appendSize >= 1 then
			self.appendSize = 1
			self.shootOrigin = nil
			self.shootTime = nil
			self:finishShot()
		end
		self:updateOffset()
	end

	-- Update the effects.
	for i, effect in ipairs(self.effects) do
		-- If it has to infect...
		if effect.infectionSize > 0 then
			-- Tick the infection timer.
			effect.infectionTime = effect.infectionTime - dt
			-- If the timer elapses, infect neighbors.
			if effect.infectionTime <= 0 then
				effect.infectionTime = effect.infectionTime + effect.config.infectionTime
				effect.infectionSize = effect.infectionSize - 1
				if self.prevSphere and self.prevSphere.color ~= 0 then -- TODO: make a sphere tag in order to determine which spheres to infect.
					self.prevSphere:applyEffect(effect.config, effect.infectionSize, effect.infectionTime, effect.effectGroupID)
				end
				if self.nextSphere and self.nextSphere.color ~= 0 then -- TODO: as above.
					-- We need to compensate the time for the next sphere, because it will be updated in this tick!
					self.nextSphere:applyEffect(effect.config, effect.infectionSize, effect.infectionTime + dt, effect.effectGroupID)
				end
			end
		else
			-- Tick the timer.
			effect.time = effect.time - dt
			-- If the timer elapses, destroy this sphere.
			if effect.time <= 0 then
				self:matchEffect(effect.config)
			end
		end
	end

	-- Update the ghost time.
	if self.ghostTime then
		self.ghostTime = self.ghostTime - dt
		if self:isGhostForDeletion() then
			self:deleteGhost()
		end
	end

	-- if the sphere was flagged as it was a part of a combo but got obstructed, then it's unflagged. We also erase any shot sphere information.
	if self.boostStreak or self.gaps or self.destroyedFragileSpheres then
		if not self.sphereGroup:isMagnetizing() and not (self.sphereGroup.nextGroup and self.sphereGroup.nextGroup:isMagnetizing()) and not self:canKeepCascade() then
			self.boostStreak = false
			self.gaps = {}
			self.destroyedFragileSpheres = false
		end
	end

	-- count/uncount the sphere from the danger sphere counts
	if not self.map.isDummy and not self.delQueue then
		local danger = self.sphereGroup.sphereChain:getDanger()
		if self.danger ~= danger then
			self.danger = danger
			if danger then
				self.map.level.colorManager:increment(self.color, true)
			else
				self.map.level.colorManager:decrement(self.color, true)
			end
		end
	end
end



---Recalculates the offset this Sphere has from the offset of the Sphere Group it belongs to.
function Sphere:updateOffset()
	-- The offset calculation is performed using the scale on the current offset (before recalculation),
	-- which can be far away from the new point (a new group starts with all spheres having offset = 0).
	-- Since making a solver for all possible scenarios wouldn't be feasible,
	-- we'll do with just reiterating a few times, to bring the inaccuracy down enough.

	-- TODO: Pointless on certain paths. Might optimize this down at some point.
	for i = 1, 4 do
		self.offset = self.prevSphere and self.prevSphere.offset + self:getPrevSeparation() or 0
	end
end



---Executed when this Sphere finishes its growth, either naturally or by it being stopped.
---Checks the matches, combos, etc.
function Sphere:finishShot()
	local index = assert(self.sphereGroup:getSphereID(self))
	if self.sphereGroup:shouldBoostStreak(index) then
		self.boostStreak = true
	else
		self.map.level.streak = 0
	end
	if self.sphereGroup:shouldMatch(index) then
		self.sphereGroup:matchAndDelete(index)
	end
end



---Changes the color of this Sphere.
---@param color integer The new color for this Sphere to be obtained.
function Sphere:changeColor(color)
	self.map.level.colorManager:decrement(self.color)
	self.map.level.colorManager:increment(color)
	if self.danger then
		self.map.level.colorManager:decrement(self.color, true)
		self.map.level.colorManager:increment(color, true)
	end
	self.color = color
	self.entity:setColor(color)
	self:loadConfig()
end

---Spawns a particle on this Sphere.
---@param particle ParticleEffectConfig The particle effect to be used.
---@param layer string The layer this particle will be drawn on.
function Sphere:spawnParticle(particle, layer)
	local x, y = self:getPos()
	_Game:spawnParticle(particle, x, y, layer)
end



---Removes this sphere.
---Warning! The removal of the sphere itself is done in SphereGroup.lua!
---Please do not call this function if you want to remove this sphere from the board.
---@param crushed boolean? Used when this sphere is a vise and is destroyed by joining two sphere chains together. Sets a variable.
function Sphere:delete(crushed)
	if self.delQueue then
		return
	end

	self.delQueue = true

	-- Update links !!!
	if self.prevSphere then self.prevSphere.nextSphere = self.nextSphere end
	if self.nextSphere then self.nextSphere.prevSphere = self.prevSphere end

	self:deleteVisually(nil, crushed)
end



---Removes this sphere, but only visually. The sphere will remain physically on the board until `:delete()` has been called or after a given time.
---@param ghostTime number? If specified, the sphere will be physically removed after this time in seconds.
---@param crushed boolean? If specified, the targeted sphere will be destroyed as crushed. This is used for when a scarab is destroyed in a train merge event. Sets a `sphere.crushed` variable.
function Sphere:deleteVisually(ghostTime, crushed)
	if not self.entity then
		return
	end

	if not self.map.isDummy then
		-- Increment sphere collapse count.
		if self.color ~= 0 then
			self.map.level:destroySphere()
		end
		if not self.map.level.lost then
			self.path:setOffsetVars("sphere", self:getOffset())
			self:dumpVariables()
			_Vars:set("sphere.crushed", crushed or false)
			local x, y = self:getPos()
			-- Spawn collectibles, if any.
			if self.config.destroyCollectible then
				self.map.level:spawnCollectiblesFromEntry(self.config.destroyCollectible, x, y)
			end
			-- Play a sound.
			if self.config.destroySound then
				_Game:playSound(self.config.destroySound, x, y)
			end
			-- Execute a Game Event.
			if self.config.destroyEvent then
				_Game:executeGameEvent(self.config.destroyEvent)
			end
			_Vars:unset("sphere")
		end
		-- Update color count.
		self.map.level.colorManager:decrement(self.color)
		if self.danger then
			self.map.level.colorManager:decrement(self.color, true)
		end
	end

	-- Remove the entity.
	self.entity:destroy(not self.map.isDummy and not (self.map.level.lost and self:getOffset() >= self.path.length))
	self.entity = nil

	-- Remove all effects.
	self:removeAllEffects()

	-- Mark as ghosted if the SphereGroup actually does not remove this Sphere.
	self.ghostTime = ghostTime
end



---Returns whether this Sphere is chained.
---@return boolean
function Sphere:isChained()
	return self.chainLevel > 0
end

---Breaks one chain level from this Sphere, if it's a chained sphere.
function Sphere:breakChainLevel()
	if self.chainLevel == 0 then
		return
	end

	self.chainLevel = self.chainLevel - 1
	local x, y = self:getPos()
	if self.config.chainDestroySound then
		_Game:playSound(self.config.chainDestroySound, x, y)
	end
	if self.config.chainDestroyParticle then
		_Game:spawnParticle(self.config.chainDestroyParticle, x, y, self.config.chainDestroyParticleLayer)
	end
end



---Unloads this sphere's entity and particles.
function Sphere:destroy()
	if self.entity then
		self.entity:destroy(false)
	end
	for i, effect in ipairs(self.effects) do
		-- Remove particles.
		if effect.particle then
			effect.particle:destroy()
		end
	end
end



---Applies an effect to this sphere.
---@param effectConfig SphereEffectConfig The config of the Sphere Effect to be applied to this Sphere.
---@param infectionSize integer? How many spheres can this effect traverse to in one direction. If not set, data from the sphere effect config is prepended.
---@param infectionTime number? The time that needs to elapse before this effect traverses to the neighboring spheres. If not set, data from the sphere effect config is prepended.
---@param effectGroupID integer? The sphere effect group ID this sphere belongs to. Used to determine the cause sphere.
function Sphere:applyEffect(effectConfig, infectionSize, infectionTime, effectGroupID)
	-- Don't allow a single sphere to have the same effect applied twice.
	if self:hasEffect(effectConfig) then
		return
	end

	-- Create an effect group if it doesn't exist.
	if not effectGroupID then
		effectGroupID = self.path:createSphereEffectGroup(self)
	end
	self.path:incrementSphereEffectGroup(effectGroupID)
	-- Prepare effect data and insert it.
	local effect = {
		name = effectConfig._path,
		config = effectConfig,
		time = effectConfig.time,
		infectionSize = infectionSize or effectConfig.infectionSize,
		infectionTime = infectionTime or effectConfig.infectionTime,
		effectGroupID = effectGroupID
	}
	local x, y = self:getPos()
	if effectConfig.particle then
		effect.particle = _Game:spawnParticle(effectConfig.particle, x, y, effectConfig.particleLayer)
	end
	table.insert(self.effects, effect)

	-- Sound effect.
	if effectConfig.applySound then
		_Game:playSound(effectConfig.applySound, x, y)
	end
end



---Removes all Sphere Effects from this Sphere.
function Sphere:removeAllEffects()
	for i, effect in ipairs(self.effects) do
		-- Remove particles.
		if effect.particle then
			effect.particle:destroy()
		end
		-- Emit destroy particles.
		if effect.config.destroyParticle then
			local x, y = self:getPos()
			_Game:spawnParticle(effect.config.destroyParticle, x, y, effect.config.destroyParticleLayer)
		end
		-- Decrement the sphere effect group counter.
		self.path:decrementSphereEffectGroup(effect.effectGroupID)
	end
	self.effects = {}
end



---Destroys this and any number of connected spheres with a given effect.
---@param effectConfig SphereEffectConfig The sphere effect config.
function Sphere:matchEffect(effectConfig)
	self.sphereGroup:matchAndDeleteEffect(assert(self.sphereGroup:getSphereID(self)), effectConfig)
end



---Destroys this and any number of connected spheres with the first found fragile effect.
function Sphere:matchEffectFragile()
	local effectConfig = nil
	for i, effect in ipairs(self.effects) do
		if effect.config.fragile then
			effectConfig = effect.config
			break
		end
	end
	self.sphereGroup:matchAndDeleteEffect(assert(self.sphereGroup:getSphereID(self)), assert(effectConfig))
end



---Returns the effect group ID of a given effect of this sphere, or `nil` if not found.
---@param effectConfig SphereEffectConfig The sphere effect config.
---@return integer?
function Sphere:getEffectGroupID(effectConfig)
	for i, effect in ipairs(self.effects) do
		if effect.name == effectConfig._path then
			return effect.effectGroupID
		end
	end
end



---Returns `true` if this sphere is inflicted with a given effect.
---@param effectConfig SphereEffectConfig The sphere effect config.
---@param effectGroupID integer? If given, this function will return `true` only if this sphere is in that particular effect group ID.
---@return boolean
function Sphere:hasEffect(effectConfig, effectGroupID)
	for i, effect in ipairs(self.effects) do
		if effect.name == effectConfig._path and (not effectGroupID or effect.effectGroupID == effectGroupID) then
			return true
		end
	end

	return false
end



---Returns the previous Sphere in this Sphere Chain, or `nil` if this is the first (backmost) sphere in the chain.
---@return Sphere?
function Sphere:getPrevSphereInChain()
	if self.prevSphere then
		return self.prevSphere
	end
	-- The previous sphere might be in the previous group.
	if self.sphereGroup.prevGroup then
		return self.sphereGroup.prevGroup:getLastSphere()
	end
end



---Returns the next Sphere in this Sphere Chain, or `nil` if this is the last (frontmost) sphere in the chain.
---@return Sphere?
function Sphere:getNextSphereInChain()
	if self.nextSphere then
		return self.nextSphere
	end
	-- The next sphere might be in the next group.
	if self.sphereGroup.nextGroup then
		return self.sphereGroup.nextGroup:getFirstSphere()
	end
end



---Returns `true` if this sphere is a stone sphere.
---@return boolean
function Sphere:isStone()
	return self.config.type == "stone"
end



---Returns `true` if this sphere is either mature or its growth has been stopped (it will never be mature).
---@return boolean
function Sphere:isReadyForMatching()
	return self.appendSize == 1 or self.growStopped
end



---Returns `true` if this sphere has an effect which prevents the level from being lost.
---@return boolean
function Sphere:hasLossProtection()
	for i, effect in ipairs(self.effects) do
		if effect.config.levelLossProtection then
			return true
		end
	end

	return false
end



---Returns `true` if this sphere has an effect which makes the group immobile.
---@return boolean
function Sphere:isImmobile()
	for i, effect in ipairs(self.effects) do
		if effect.config.immobile then
			return true
		end
	end

	return false
end



---Returns `true` if this sphere has an effect which makes it fragile.
---@return boolean
function Sphere:isFragile()
	for i, effect in ipairs(self.effects) do
		if effect.config.fragile then
			return true
		end
	end

	return false
end



---Returns `true` if this Sphere has an effect which makes its sphere train/path able to keep the current cascade combo.
---@return boolean
function Sphere:canKeepCascade()
	for i, effect in ipairs(self.effects) do
		if effect.config.canKeepCascade then
			return true
		end
	end

	return false
end



---Destroys this and any number of connected spheres if their ghost time has expired.
function Sphere:deleteGhost()
	self.sphereGroup:deleteGhost(assert(self.sphereGroup:getSphereID(self)))
end



---Returns `true` if this sphere is a ghost, i.e. has no visual representation and no hitbox, but exists.
---@return boolean
function Sphere:isGhost()
	return self.ghostTime and self.ghostTime >= 0 or false
end



---Returns `true` if this sphere is a ghost and can be now removed entirely from the board.
---@return boolean
function Sphere:isGhostForDeletion()
	return self.ghostTime and self.ghostTime <= 0 or false
end



---Makes the Sphere's appending size locked at the current value so it never grows further.
function Sphere:stopGrowing()
	if self.growStopped or self.appendSize == 1 then
		return
	end
	self.growStopped = true
	-- Attach to the nearest sphere.
	local x, y = self:getPos()
	if self.prevSphere and not self.nextSphere then
		self.attachedSphere = self.prevSphere
	elseif not self.prevSphere and self.nextSphere then
		self.attachedSphere = self.nextSphere
	else
		-- TODO: This will cause a crash if we are attaching to nothing. Potentially possible with no scarabs and multishot enabled. Investigate at some point.
		local prevDistance = _V.distance(x, y, self.prevSphere:getPos())
		local nextDistance = _V.distance(x, y, self.nextSphere:getPos())
		self.attachedSphere = prevDistance < nextDistance and self.prevSphere or self.nextSphere
	end
	local attachedX, attachedY = self.attachedSphere:getPos()
	self.attachedAngle = _V.angle(attachedX - x, attachedY - y) - self.attachedSphere:getAngle()
	-- Calculate the matches and so on.
	self:finishShot()
end



---Returns the current global offset of this sphere on its path.
---@return number
function Sphere:getOffset()
	return self.sphereGroup.offset + self.offset
end



---Returns the current global position of this Sphere.
---@return number, number
function Sphere:getPos()
	if self.appendSize < 1 then
		local targetX, targetY = self.path:getPos(self:getOffset() + self.config.size / 2 * (1 - self.appendSize))
		return _Utils.lerp(self.shootOrigin.x, targetX, self.appendSize), _Utils.lerp(self.shootOrigin.y, targetY, self.appendSize)
	end
	return self.path:getPos(self:getOffset())
end



---Returns the current rotation of this Sphere.
---@return number
function Sphere:getAngle()
	return self.path:getAngle(self:getOffset())
end



---Returns the current scale of this Sphere, taking only path into the account.
---@return number
function Sphere:getScale()
	return self.path:getScale(self:getOffset())
end



---Returns the diameter of this Sphere, in pixels. This includes the normal Sphere size, its appending and path scaling.
---@return number
function Sphere:getSize()
	return self.config.size * self.appendSize * self:getScale()
end

---Same as `sphere:getSize()`, but will not include the appending size.
---@return number
function Sphere:getDesiredSize()
	return self.config.size * self:getScale()
end



---Returns the separation this Sphere should have compared to its previous sphere. If there's no previous sphere, this returns 0.
function Sphere:getPrevSeparation()
	if not self.prevSphere then
		return 0
	end
	if not self.prevSphere.prevSphere then
		-- This is a correction for spheres being appended at the back. They are instantly correctly aligned, so no need to counter it here.
		return (self:getSize() + self.prevSphere.config.size) / 2
	end
	return (self:getSize() + self.prevSphere:getSize()) / 2
end



---Returns `true` if this Sphere is near a path node flagged as hidden. This will make it impossible to shoot at.
---@return boolean
function Sphere:getHidden()
	return self.path:getHidden(self:getOffset())
end



---Returns the color tint the sphere should have.
---@return Color
function Sphere:getColor()
	local brightness = self.path:getBrightness(self:getOffset())
	return Color(brightness)
end



---Returns `true` if this sphere has not escaped the spawn point.
---@return boolean
function Sphere:isOffscreen()
	return self:getOffset() < 32
end



---Sets the Expression Variables in the `sphere` context:
--- - `sphere.object` - The Sphere object. The only thing that can be done with this field is comparison, to see if two spheres are the same sphere.
--- - `sphere.color` - The color ID of this Sphere.
--- - `sphere.isOffscreen` - Whether this Sphere is close enough to the spawning point that it should be considered offscreen.
---If `x` and `y` are given, additional variables will be available:
--- - `sphere.distance` - The linear distance between the given position and the current sphere position.
--- - `sphere.distanceX` - Ditto, but only considering the X axis.
---The context can be changed, but defaults to `sphere`.
---
---@param context string? The context to be used for the variables, `"sphere"` by default.
---@param x number? The X position relative to which additional variables can be inserted.
---@param y number? The Y position relative to which additional variables can be inserted.
function Sphere:dumpVariables(context, x, y)
	context = context or "sphere"
	_Vars:set(context .. ".object", self)
	_Vars:set(context .. ".color", self.color)
	_Vars:set(context .. ".chainLevel", self.chainLevel)
	_Vars:set(context .. ".isOffscreen", self:isOffscreen())
	if x and y then
		local px, py = self:getPos()
		_Vars:set(context .. ".distance", _V.distance(x, y, px, py))
		_Vars:set(context .. ".distanceX", math.abs(px - x))
	end
end



---Draws this Sphere.
function Sphere:draw()
	if not self.entity then
		return
	end

	local x, y = self:getPos()
	if self.attachedSphere and self.attachedAngle then
		local attachedX, attachedY = self.attachedSphere:getPos()
		local ox, oy = _V.rotate(self:getSize() + self.attachedSphere:getSize(), 0, self.attachedAngle + self.attachedSphere:getAngle())
		x, y = attachedX - ox, attachedY - oy
	end
	local angle = self:getAngle()
	local scale = self:getScale()
	local colorM = self:getColor()
	local roll = self.appendSize == 1 and self:getOffset() or nil
	local hidden = self:getHidden()

	-- Update the entity position, rotation, scale, frame, etc.
	self.entity:setPos(x, y)
	self.entity:setAngle(angle)
	self.entity:setScale(scale)
	self.entity:setRoll(roll)
	self.entity:setState(hidden and "hidden" or "normal")
	self.entity:setColorM(colorM)

	self:dumpVariables("sphere")
	self.entity:draw()
	_Vars:unset("sphere")

	-- Update particle positions.
	for i, effect in ipairs(self.effects) do
		if effect.particle then
			effect.particle:setPos(x, y)
		end
	end

	if _Debug.gameDebugVisible and self.appendSize < 1 then
		local x1, y1 = self.path:getPos(self:getOffset() + self.config.size / 2 * (1 - self.appendSize))
		local x2, y2 = self.shootOrigin.x, self.shootOrigin.y
		love.graphics.setColor(1, 0.5, 0)
		love.graphics.setLineWidth(3)
		love.graphics.line(x1, y1, x2, y2)
		love.graphics.setColor(1, 1, 1)
		love.graphics.setLineWidth(1)
		love.graphics.circle("line", x1, y1, 15)
	end

	-- debug: you can peek some sphere-related values here
	--[[
	local effectConfig = _Res:getSphereEffectConfig("sphere_effects/match.json")
	if not shadow and self:hasEffect(effectConfig) then
		local x, y = self:getPos()
		love.graphics.print(self:getEffectGroupID(effectConfig), x, y + 20)
	end
	]]

	-- Sphere appending
	--[[
	if not shadow and _Debug.gameDebugVisible and self.appendSize < 1 then
		local x, y = self:getPos()
		local s = ""
		s = s .. "offset: " .. tostring(self.offset) .. "\n"
		s = s .. "getOffset(): " .. tostring(self:getOffset()) .. "\n"
		s = s .. "appendSize: " .. tostring(self.appendSize) .. "\n"
		s = s .. "\nResult: " .. tostring(self:getOffset() + 32 - self.appendSize * 32)
		love.graphics.print(s, x, y + 20)
	end
	]]
end



---Reloads the configuration variables of the current sphere color.
function Sphere:loadConfig()
	self.config = _Res:getSphereConfig("spheres/sphere_" .. self.color .. ".json")
end



---Returns the config of this Sphere.
---@return table
function Sphere:getConfig()
	return self.config
end



---Returns a table of IDs, which at the very moment identify this very sphere. Use if you want to reference this Sphere in the save file.
---@return table
function Sphere:getIDs()
	local s = self
	local g = s.sphereGroup
	local c = g.sphereChain
	local p = c.path
	local m = p.map

	local sphereID = g:getSphereID(s)
	local groupID = c:getSphereGroupID(g)
	local chainID = p:getSphereChainID(c)
	local pathID = m:getPathID(p)

	return {
		sphereID = sphereID,
		groupID = groupID,
		chainID = chainID,
		pathID = pathID
	}
end



---Serializes this Sphere's data for reusing it later.
---@return table|integer
function Sphere:serialize()
	local t = {
		color = self.color,
		shootOrigin = self.shootOrigin and {x = self.shootOrigin.x, y = self.shootOrigin.y} or nil,
		shootTime = self.shootTime,
		ghostTime = self.ghostTime,
		attachedSphere = self.attachedSphere and self.attachedSphere:getIDs(),
		attachedAngle = self.attachedAngle
	}

	if self.chainLevel ~= 0 then
		t.chainLevel = self.chainLevel
	end
	if self.appendSize ~= 1 then
		t.appendSize = self.appendSize
	end
	if self.boostStreak then
		t.boostStreak = self.boostStreak
	end

	if #self.effects > 0 then
		t.effects = {}
	end
	for i, effect in ipairs(self.effects) do
		local tt = {
			name = effect.name,
			time = effect.time,
			infectionSize = effect.infectionSize,
			infectionTime = effect.infectionTime,
			effectGroupID = effect.effectGroupID
		}
		table.insert(t.effects, tt)
	end

	if #self.gaps > 0 then
		t.gaps = self.gaps
	end
	if self.destroyedFragileSpheres then
		t.destroyedFragileSpheres = self.destroyedFragileSpheres
	end
	if self.growStopped then
		t.growStopped = self.growStopped
	end

	-- If the only data to be saved is the sphere's color, serialize to an integer value.
	if not t.chainLevel and not t.shootOrigin and not t.shootTime and not t.ghostTime and not t.appendSize and not t.boostStreak and not t.effects and not t.gaps and not t.destroyedFragileSpheres and not t.growStopped then
		return t.color
	end

	return t
end



---Deserializes the Sphere's data so the saved data can be reused.
---@param t table|integer Previously serialized Sphere's data.
function Sphere:deserialize(t)
	if type(t) == "number" then
		t = {color = t}
	end

	self.color = t.color
	self.chainLevel = t.chainLevel or 0
	self.appendSize = t.appendSize or 1
	self.boostStreak = t.boostStreak or false
	self.shootOrigin = t.shootOrigin and Vec2(t.shootOrigin.x, t.shootOrigin.y) or nil
	self.shootTime = t.shootTime
	self.ghostTime = t.ghostTime
	-- The `attachedSphere` field is loaded in `Level:deserialize()` because of the loading order (the reference is incomplete during the loading progress).
	self.attachedAngle = t.attachedAngle

	self.effects = {}
	if t.effects then
		for i, effect in ipairs(t.effects) do
			local effectConfig = _Res:getSphereEffectConfig(effect.name)
			local x, y = self:getPos()
			local e = {
				name = effect.name,
				config = effectConfig,
				time = effect.time,
				infectionSize = effect.infectionSize,
				infectionTime = effect.infectionTime,
				effectGroupID = effect.effectGroupID,
				particle = effectConfig.particle and _Game:spawnParticle(effectConfig.particle, x, y, effectConfig.particleLayer)
			}
			table.insert(self.effects, e)
		end
	end

	self.gaps = t.gaps or {}
	self.destroyedFragileSpheres = t.destroyedFragileSpheres or false
	self.growStopped = t.growStopped or false
end



return Sphere
