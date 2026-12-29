local class = require "com.class"

---@class Display
---@overload fun():Display
local Display = class:derive("Display")

---Constructs a Display Manager.
function Display:new()
    self.defaultWindowW, self.defaultWindowH = 800, 600 -- Default window resolution in windowed mode.
    self.windowW, self.windowH = 800, 600 -- Current window size.
    self.canvasW, self.canvasH = 800, 600 -- The canvas resolution.
    self.logicalW, self.logicalH = 800, 600 -- The logical (native) resolution.
    self.resizable = true -- Whether the window is resizable.
    self.renderCanvas = nil
    self.debugCanvas = nil
    self.renderMode = "filtered"
    -- TODO: Move to Renderer? What about global screen effects (CRT)?
    ---@type love.Shader[]
    self.shaderStack = {}

    self.funniFlashlight = false
end

---Sets the window settings: resolution, whether it can be changed, and its title.
---@param w integer The new window width.
---@param h integer The new window height.
---@param resizable boolean Whether the window can be resized.
---@param title string The window title.
---@param maximized boolean? If set, the window will be maximized.
function Display:setResolution(w, h, resizable, title, maximized)
    self.defaultWindowW, self.defaultWindowH = w, h
    self.resizable = resizable
    local ww, wh = self:getSafeWindowSize()
	love.window.setMode(ww, wh, {resizable = resizable})
	if maximized then
		love.window.maximize()
	end
	love.window.setTitle(title)
    self.windowW, self.windowH = love.graphics.getDimensions()
end

---Sets whether the window should be fullscreen.
---@param fullscreen boolean Whether the window should be fullscreen.
function Display:setFullscreen(fullscreen)
    if fullscreen == love.window.getFullscreen() then
        return
    end
    local ww, wh = self:getSafeWindowSize()
    love.window.setMode(ww, wh, {fullscreen = fullscreen, resizable = self.resizable})
    self.windowW, self.windowH = love.graphics.getDimensions()
    self:populateSpriteAtlases()
end

---Generates a new Canvas which can be drawn on.
---@param w integer The new canvas width.
---@param h integer The new canvas height.
---@param mode "filtered"|"pixel"|"pixelPerfect" The canvas mode. If `"pixel"`, the canvas image will not be interpolated.
function Display:setCanvas(w, h, mode)
    self.canvasW, self.canvasH = w, h
    self.renderMode = mode
    -- Create the main render canvas. This is where the entire screen contents will be assembled each frame from all layers.
	self.renderCanvas = love.graphics.newCanvas(w, h)
    if mode == "pixel" or mode == "pixelPerfect" then
        self.renderCanvas:setFilter("nearest", "nearest")
        -- Crisp lines and sprite filtering
        -- TODO: This only affects newly loaded resources. If the mode is changed mid-runtime, already loaded sprites will not look right!
		love.graphics.setDefaultFilter("nearest", "nearest")
		love.graphics.setLineStyle("rough")
    end
    -- The debug canvas is active for any `love.graphics.*` calls while the Renderer is active.
    self.debugCanvas = love.graphics.newCanvas(w, h)
end

---Sets the logical game resolution. This alters the coordinate system for this game.
---@param w integer The new logical width (native width).
---@param h integer The new logical height (native height).
function Display:setLogicalResolution(w, h)
    self.logicalW, self.logicalH = w, h
end

---(Re)populates all Sprite Atlases.
---When `love.graphics.setMode()` is called, all Sprite Atlases are cleared and need to be repopulated.
---@private
function Display:populateSpriteAtlases()
    for i, atlas in ipairs(_Res:getResourceList("SpriteAtlas")) do
        _Res:getSpriteAtlas(atlas):populate()
    end
end

---Returns the safe window size. This is the desired window resolution, but can differ if the window is too big to fit on the screen.
---@private
---@return integer, integer
function Display:getSafeWindowSize()
    local _, _, flags = love.window.getMode()
    local w, h = love.window.getDesktopDimensions(flags.display)
    -- Accomodate for stuff like taskbars.
    local maxW, maxH = w * 0.9, h * 0.9
    -- We are going to preserve the aspect ratio, so we will look for the smaller of two maximum coefficients for each dimension.
    local sx, sy = maxW / self.defaultWindowW, maxH / self.defaultWindowH
    local scale = math.min(math.min(sx, sy), 1)
    return self.defaultWindowW * scale, self.defaultWindowH * scale
end

---Returns the X offset of actual screen contents.
---The game is scaled so the vertical axis is always fully covered. This means that on the X axis, the contents need to be positioned
---in such a way that the contents are exactly in the center.
---@return number
function Display:getDisplayOffsetX()
	return (self.windowW - self.canvasW * self:getCanvasScale()) / 2
end

---Returns the Y offset of actual screen contents.
---This will only be non-zero in the `"pixelPerfect"` canvas mode.
---@return number
function Display:getDisplayOffsetY()
	return (self.windowH - self.canvasH * self:getCanvasScale()) / 2
end

---Returns the scale of screen contents, depending on the current window size.
---
---If the display mode is `"pixelPerfect"`, the result is brought down to the nearest integer.
---@return number
function Display:getCanvasScale()
    local scale = self.windowH / self.canvasH
    if self.renderMode == "pixelPerfect" then
        return math.max(math.floor(scale), 1)
    end
	return scale
end

---Returns the ratio between the canvas resolution and the logical resolution, in both axes.
---This is (1, 1) unless the canvas resolution has been specifically set to something different than the logical resolution.
---
---This does NOT change with the window size, as the canvas has a constant size and is scaled to the window.
---@return number, number
function Display:getLogicalScale()
    return self.canvasW / self.logicalW, self.canvasH / self.logicalH
end

---Returns the scale of screen contents to logical coordinates.
---This is `:getCanvasScale()` multiplied by `:getLogicalScale()`.
---@return number, number
function Display:getTotalLogicalScale()
    local s = self:getCanvasScale()
    local sx, sy = self:getLogicalScale()
    return s * sx, s * sy
end

---Returns the logical position of the given onscreen point.
---@param x number The X coordinate of which the logical position will be returned.
---@param y number The Y coordinate of which the logical position will be returned.
---@return number, number
function Display:posFromScreen(x, y)
    local sx, sy = self:getTotalLogicalScale()
    x = (x - self:getDisplayOffsetX()) / sx
    y = (y - self:getDisplayOffsetY()) / sy
	return x, y
end

---Returns the onscreen position of the given logical point.
---@param x number The X coordinate of which the onscreen position will be returned.
---@param y number The Y coordinate of which the onscreen position will be returned.
---@return number, number
function Display:posOnScreen(x, y)
    local sx, sy = self:getTotalLogicalScale()
    x = x * sx + self:getDisplayOffsetX()
    y = y * sy + self:getDisplayOffsetY()
	return x, y
end

---Clears the debug render buffer and starts drawing on it.
function Display:startDebug()
    love.graphics.setCanvas({self.debugCanvas, stencil = true})
    love.graphics.clear()
end

---Clears the render buffer and starts drawing on it.
function Display:start()
    love.graphics.setCanvas({self.renderCanvas, stencil = true})
    love.graphics.clear()
end

---Draws the render buffer on the screen.
function Display:draw()
    assert(self.renderCanvas, "Display error: You must initialize a Display with `Display:setCanvas()` before interacting.")
    love.graphics.setCanvas()
    if self.funniFlashlight then
        love.graphics.stencil(function()
            love.graphics.setColor(1, 1, 1)
            local x = _MouseX * self:getCanvasScale() + self:getDisplayOffsetX()
            local y = _MouseY * self:getCanvasScale() + self:getDisplayOffsetY()
            love.graphics.circle("fill", x, y, 100 * self:getCanvasScale())
        end, "replace", 1)
        -- mark only these pixels as the pixels which can be affected
        love.graphics.setStencilTest("equal", 1)
    end
	love.graphics.setColor(1, 1, 1)
	love.graphics.draw(self.renderCanvas, self:getDisplayOffsetX(), self:getDisplayOffsetY(), 0, self:getCanvasScale())
    -- To avoid artifacts, the debug canvas is drawn as a premultiplied layer.
    love.graphics.setBlendMode("alpha", "premultiplied")
	love.graphics.draw(self.debugCanvas, self:getDisplayOffsetX(), self:getDisplayOffsetY(), 0, self:getCanvasScale())
    love.graphics.setBlendMode("alpha", "alphamultiply")
    if self.funniFlashlight then
        love.graphics.setStencilTest()
    end
end

---Pushes a new shader on the stack. The topmost shader will be used for drawing.
---@param shader Shader The shader to be pushed onto the stack.
function Display:pushShader(shader)
    table.insert(self.shaderStack, shader:getShader())
    love.graphics.setShader(self.shaderStack[#self.shaderStack])
end

---Pops the most recently inserted shader from the stack. If there are no shaders left, throws an error.
function Display:popShader()
    assert(#self.shaderStack > 0, "Attempted to pop from an empty shader stack :(")
    table.remove(self.shaderStack)
    love.graphics.setShader(self.shaderStack[#self.shaderStack])
end

---LOVE2D callback handler when the screen is resized.
---@param w integer Window width, in pixels.
---@param h integer Window height, in pixels.
function Display:resize(w, h)
    self.windowW, self.windowH = w, h
end

return Display