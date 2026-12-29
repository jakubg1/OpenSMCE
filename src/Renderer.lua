local Class = require("com.class")

---The Renderer class is a wrapper to some `love.graphics.*` functions, adding a few functionalities on top of it, like layer support.
---@class Renderer : Class
---@overload fun(): Renderer
local Renderer = Class:derive("Renderer")

---Creates a new Renderer.
function Renderer:new()
    self.mx, self.my = 1, 1 -- The working X and Y position multipliers
    self.r, self.g, self.b = 1, 1, 1 -- The working color
    self.alpha = 1 -- The working opacity
    self.font = love.graphics.getFont() -- The working font
    self.sx, self.sy, self.sw, self.sh = nil, nil, nil, nil -- The working scissor
    self.workStencil = {fn = nil, action = nil, value = nil, keepValues = nil, testMode = nil, testValue = nil} -- The working stencil
    self.layer = "" -- The working layer
    self.priority = 0 -- The working priority
    ---@type table<string, integer>
    self.layers = {} -- A list of layers, keyed by their names. The higher the number, the later the layer is drawn.

    ---@alias RendererQueueItem {i: integer, r: number, g: number, b: number, alpha: number,
    ---                          scissorX: number?, scissorY: number?, scissorW: number?, scissorH: number?,
    ---                          stencilFn: function?, stencilAction: love.StencilAction?, stencilValue: integer?, stencilKeepValues: boolean?,
    ---                          stencilTestMode: love.CompareMode?, stencilTestValue: number?,
    ---                          layer: string, type: string, priority: number, [any]: any}
    ---A list of commands to be performed, in the order of placing. When `:flush()` is called, this list is sorted by layer and emptied.
    ---@type RendererQueueItem[]
    self.queue = {}
    self.queueSortFn = function(a, b)
        local la, lb = self.layers[a.layer] or 0, self.layers[b.layer] or 0
        return la == lb and (a.priority == b.priority and a.i < b.i or a.priority < b.priority) or la < lb
    end -- A function to determine the final drawing order, passed to `table.sort`.
    self.lastQueueLength = 0 -- How many queue items have been processed on the last flush.
end

---Sets a list of layers which should be available for this Renderer.
---@param layers string[]? The list of layers, in order of drawing. In other words, layers later in the list will show up above the layers that appear earlier in the list.
function Renderer:setLayers(layers)
    self.layers = {}
    if layers then
        for i, layer in ipairs(layers) do
            self.layers[layer] = i
        end
    end
end

---Returns a list of available layers, in order of drawing. In other words, layers later in the list will show up above the layers that appear earlier in the list.
---@return string[]
function Renderer:getLayers()
    local layers = _Utils.tableGetSortedKeys(self.layers)
    table.sort(layers, function(a, b) return self.layers[a] < self.layers[b] end)
    return layers
end

---Sets the position multipliers, used to compensate the game's logical resolution.
---@param x number The X scale multiplier.
---@param y number The Y scale multiplier.
function Renderer:setXYScale(x, y)
    self.mx, self.my = x, y
end

---Sets a color the following `:draw*()` calls will tint the drawn elements with, using a Color instance.
---@param color Color The color to be set.
---@param alpha number? The opacity. `1` by default.
function Renderer:setColor(color, alpha)
    self.r, self.g, self.b = color.r, color.g, color.b
    self.alpha = alpha or 1
end

---Sets a color the following `:draw*()` calls will tint the drawn elements with, using raw numbers. Aliases `love.graphics.setColor()`.
---@param r number The red component value.
---@param g number The green component value.
---@param b number The blue component value.
---@param alpha number? The opacity. `1` by default.
function Renderer:setColorRGB(r, g, b, alpha)
    self.r, self.g, self.b = r, g, b
    self.alpha = alpha or 1
end

---Returns the current font used for `:draw*()` calls. Aliases `love.graphics.getFont()`.
---@return love.Font
function Renderer:getFont()
    return self.font
end

---Sets a font the following `:draw*()` calls will use. Aliases `love.graphics.setFont()`.
---@param font love.Font Font to be set.
function Renderer:setFont(font)
    self.font = font
end

---Sets a scissor for the following `:draw*()` calls. Aliases `love.graphics.setScissor()`.
---@param x number? X position of the top left corner of the scissor.
---@param y number? Y position of the top left corner of the scissor.
---@param w number? Width of the scissor.
---@param h number? Height of the scissor.
function Renderer:setScissor(x, y, w, h)
    self.sx, self.sy = x, y
    self.sw, self.sh = w, h
end

---Sets a stencil for subsequent `:draw*()` calls. Aliases `love.graphics.stencil()`.
---@param fn function? The function to be used to draw a stencil mask. Use regular `love.graphics.*` calls inside.
---@param action love.StencilAction? The stencil action to be performed.
---@param value integer? If `action` is `replace`, what value should the affected pixels be replaced by, from 0 to 255.
---@param keepValues boolean? If `true`, the unaffected pixels' stencil values won't be set to 0.
function Renderer:stencil(fn, action, value, keepValues)
    self.workStencil.fn = fn
    self.workStencil.action = action
    self.workStencil.value = value
    self.workStencil.keepValues = keepValues
end

---Sets how the stencil should affect subsequent `:draw*()` calls. Aliases `love.graphics.setStencilTest()`.
---@param mode love.CompareMode? The comparison mode.
---@param value number? The number to be compared to.
function Renderer:setStencilTest(mode, value)
    self.workStencil.testMode = mode
    self.workStencil.testValue = value
end

---Sets a layer the following `:draw*()` calls will draw to.
---@param layer string Layer name.
function Renderer:setLayer(layer)
    assert(layer, string.format("Renderer error: Could not find a layer called %s", layer))
    self.layer = layer
end

---Sets or resets priority for the next `:draw*()` calls. Objects with higher priority will be drawn on top of objects with lower priority within the same layer.
---You should avoid using this and use layers instead.
---@param priority number? The rendering priority. Not providing this will reset the priority to 0.
function Renderer:setPriority(priority)
    self.priority = priority or 0
end

---Returns a generic table with fields that each queue item has to have.
---@private
---@return RendererQueueItem
function Renderer:getBaseQueueItem()
    return {
        i = #self.queue,
        r = self.r, g = self.g, b = self.b,
        alpha = self.alpha,
        font = self.font,
        scissorX = self.sx and self.sx * self.mx, scissorY = self.sy and self.sy * self.my,
        scissorW = self.sw and self.sw * self.mx, scissorH = self.sh and self.sh * self.my,
        stencilFn = self.workStencil.fn,
        stencilAction = self.workStencil.action,
        stencilValue = self.workStencil.value,
        stencilKeepValues = self.workStencil.keepValues,
        stencilTestMode = self.workStencil.testMode,
        stencilTestValue = self.workStencil.testValue,
        layer = self.layer,
        priority = self.priority,
        type = ""
    }
end

---Draws a rectangle. Aliases `love.graphics.rectangle()`.
---@param mode "fill"|"line" Rectangle drawing mode.
---@param x number X position of the top left corner of the rectangle.
---@param y number Y position of the top left corner of the rectangle.
---@param w number Width of the rectangle.
---@param h number Height of the rectangle.
function Renderer:drawRectangle(mode, x, y, w, h)
    local item = self:getBaseQueueItem()
    item.type = "rectangle"
    item.mode = mode
    item.x, item.y = x * self.mx, y * self.my
    item.w, item.h = w * self.mx, h * self.my
    table.insert(self.queue, item)
end

---Draws an image. Aliases `love.graphics.draw()`.
---@param image love.Image|love.Canvas The image to be drawn.
---@param quad love.Quad The quad of an image to be drawn.
---@param x number X position of the image.
---@param y number Y position of the image.
---@param rot number? Rotation in radians.
---@param sx number? Horizontal scale.
---@param sy number? Vertical scale.
---@param ox number? Horizontal anchor offset in pixels.
---@param oy number? Vertical anchor offset in pixels.
function Renderer:drawImage(image, quad, x, y, rot, sx, sy, ox, oy)
    local item = self:getBaseQueueItem()
    item.type = "image"
    item.image = image
    item.quad = quad
    item.x, item.y = x * self.mx, y * self.my
    item.rot = rot
    item.sx, item.sy = sx, sy
    item.ox, item.oy = ox, oy
    table.insert(self.queue, item)
end

---Draws text. Aliases `love.graphics.print()`.
---@param text string Text to be drawn.
---@param x number X position of the text.
---@param y number Y position of the text.
---@param rot number? Rotation in radians.
---@param sx number? Horizontal scale.
---@param sy number? Vertical scale.
function Renderer:drawText(text, x, y, rot, sx, sy)
    local item = self:getBaseQueueItem()
    item.type = "text"
    item.text = text
    item.x, item.y = x * self.mx, y * self.my
    item.rot = rot
    item.sx, item.sy = sx, sy
    table.insert(self.queue, item)
end

---Draws all queued draw instructions on the screen and clears the queue.
function Renderer:flush()
    table.sort(self.queue, self.queueSortFn)
    for i, item in ipairs(self.queue) do
        if item.stencilFn then
            love.graphics.stencil(item.stencilFn, item.stencilAction, item.stencilValue, item.stencilKeepValues)
        end
        love.graphics.setStencilTest(item.stencilTestMode, item.stencilTestValue)
        love.graphics.setColor(item.r, item.g, item.b, item.alpha)
        love.graphics.setFont(item.font)
        love.graphics.setScissor(item.scissorX, item.scissorY, item.scissorW, item.scissorH)
        if item.type == "image" then
            love.graphics.draw(item.image, item.quad, item.x, item.y, item.rot, item.sx, item.sy, item.ox, item.oy)
        elseif item.type == "rectangle" then
            love.graphics.rectangle(item.mode, item.x, item.y, item.w, item.h)
        elseif item.type == "text" then
            love.graphics.print(item.text, item.x, item.y, item.rot, item.sx, item.sy)
        else
            error(string.format("Illegal render work item type: %s", item.type))
        end
    end
    self.lastQueueLength = #self.queue
    _Utils.emptyTable(self.queue)
    -- Clean up just a bit.
    love.graphics.setScissor()
end

---Returns how many entries in the queue were processed on the last frame.
---@return integer
function Renderer:getLastQueueLength()
    return self.lastQueueLength
end

return Renderer