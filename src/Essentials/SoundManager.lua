local Class = require("com.class")

---SoundManager handles the active sound effects.
---@class SoundManager : Class
---@overload fun(): SoundManager
local SoundManager = Class:derive("SoundManager")

---Creates a new Sound Manager.
function SoundManager:new()
    ---@type SoundEffect[]
    self.effects = {}
end

---Updates the Sound Manager.
---Sets the appropriate volume for the sound effects and removes finished ones.
---@param dt number Time delta in seconds.
function SoundManager:update(dt)
    for i, effect in ipairs(self.effects) do
        effect:update(dt)
    end
    _Utils.removeDeadObjects(self.effects)

    -- Update all Music Tracks, because they aren't governed yet.
    -- TODO: Remove the need for these updates.
    for i, path in ipairs(_Res:getResourceList("MusicTrack")) do
        local musicTrack = _Res:getMusicTrack(path)
        musicTrack:update(dt)
    end
end

---Plays a sound event, creating and returning a sound effect.
---@param soundEvent SoundEvent The sound event that will be played.
---@param x number? The initial X position of the sound effect. If not specified, the sound will not be affected by 3D effects.
---@param y number? The initial Y position of the sound effect. If not specified, the sound will not be affected by 3D effects.
---@return SoundEffect
function SoundManager:playSound(soundEvent, x, y)
    local effect = soundEvent:play(x, y)
    table.insert(self.effects, effect)
    return effect
end

---Returns the amount of active effects in this Sound Manager.
---@return integer
function SoundManager:getSoundEffectCount()
	return #self.effects
end

return SoundManager