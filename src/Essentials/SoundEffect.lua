local class = require "com.class"

---Represents a list of Sound instances. Since Sound Events can play a few different instances at the same time, this class allows you to control all of them at once.
---@class SoundEffect
---@overload fun(instances: SoundInstance[]): SoundEffect
local SoundEffect = class:derive("SoundEffect")

---Constructs a new Sound Effect.
---@param instances SoundInstance[] A list of sound instances.
function SoundEffect:new(instances)
    self.sounds = instances

    self.delQueue = false
end

---Updates the Sound Effect to adapt to the game volume.
---@param dt number Time delta in seconds.
function SoundEffect:update(dt)
    if self.delQueue then
        return
    end
    for i, sound in ipairs(self.sounds) do
        sound:update(dt)
    end
    if not self:isPlaying() then
        self.delQueue = true
    end
end

---Marks this sound effect as destroyed and stops all its sounds.
function SoundEffect:stop()
    for i, sound in ipairs(self.sounds) do
        sound:stop()
    end
    self.delQueue = true
end

---Sets the volume of this sound effect.
---@param volume number The new volume, as a percentage.
function SoundEffect:setVolume(volume)
    for i, sound in ipairs(self.sounds) do
        sound:setVolume(volume)
    end
end

---Sets the pitch of this sound effect.
---@param pitch number The new pitch, as a percentage.
function SoundEffect:setPitch(pitch)
    for i, sound in ipairs(self.sounds) do
        sound:setPitch(pitch)
    end
end

---Sets the position of this sound effect.
---@param x number The new X position.
---@param y number The new Y position.
function SoundEffect:setPos(x, y)
    for i, sound in ipairs(self.sounds) do
        sound:setPos(x, y)
    end
end

---Returns whether at least one of the effect's sound instances is still being played.
---@return boolean
function SoundEffect:isPlaying()
    for i, sound in ipairs(self.sounds) do
        if sound:isPlaying() then
            return true
        end
    end
    return false
end

return SoundEffect
