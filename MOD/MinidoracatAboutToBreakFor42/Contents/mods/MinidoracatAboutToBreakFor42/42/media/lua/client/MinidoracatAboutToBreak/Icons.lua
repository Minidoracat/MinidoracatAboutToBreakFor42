-- 屋裡看不到的南牆、東牆：那一面被切低、破損看不見的時候，在快破的牆、門、窗上方放一個小圖示
require "ISUI/ISUIElement"
require "MinidoracatAboutToBreak/Windows"
local M = MinidoracatAboutToBreak

local LOOK_MS, RANGE, MOST = 100, 15, 40 -- 多久重挑一次（毫秒）、幾格內、同時最多幾個

local Overlay = ISUIElement:derive("MinidoracatAboutToBreakIcons")

function Overlay:render()
    if #self.marks == 0 then return end
    local id, tex = self.playerNum, getTexture("media/textures/AboutToBreak/icon.png")
    local size, lift = math.max(24, getTextManager():getFontHeight(UIFont.Small) * 1.4), 48 / getCore():getZoom(id)
    -- isoToScreen 回整個畫面的座標；分割畫面時每位玩家的介面從自己那一格的左上角算（ISBaseIcon.lua:408）
    local dx, dy = getPlayerScreenLeft(id) + size / 2, getPlayerScreenTop(id) + lift + size / 2
    for _, m in ipairs(self.marks) do
        self:drawTextureScaled(tex, isoToScreenX(id, m.x, m.y, m.z) - dx, isoToScreenY(id, m.x, m.y, m.z) - dy, size, size, 0.95, 1, 1, 1)
    end
end

-- 朝北的牆畫在格子的北緣、朝西的在西緣；圖示放在那條邊的中間
local function pick(o, p, now)
    local marks = {}
    for obj, e in pairs(M.worst) do
        if obj:getObjectIndex() < 0 then
            M.worst[obj] = nil
        elseif #marks < MOST and e.z == p.z and math.abs(e.x - p.x) < RANGE and math.abs(e.y - p.y) < RANGE then
            local sq = obj:getSquare()
            local cut = sq and sq:getPlayerCutawayFlag(p.id, now) or 0 -- 1＝北面、2＝西面、3＝兩面（IsoGridSquare.java:384-409）
            if e.n and cut % 2 == 1 or not e.n and cut >= 2 then
                marks[#marks + 1] = { x = e.n and e.x + 0.5 or e.x, y = e.n and e.y or e.y + 0.5, z = e.z }
            end
        end
    end
    o.marks = marks
end

local overlays, lookedAt, NONE = {}, 0, {}
function M.updateIcons()
    if not M.running then return end
    local now = getTimestampMs()
    if M.since(lookedAt, now) < LOOK_MS then return end
    lookedAt = now
    for _, o in pairs(overlays) do o.marks = NONE end -- 關掉選項、分割畫面有人離開，都不留舊的
    for _, p in ipairs(M.on.icons and M.players or NONE) do
        local o = overlays[p.id]
        if not o then
            o = Overlay:new(0, 0, 0, 0)
            o.playerNum, o.marks = p.id, NONE
            o:initialise()
            o:addToUIManager()
            o:setFollowGameWorld(true)
            o:setRenderThisPlayerOnly(p.id)
            o:backMost()
            overlays[p.id] = o
        end
        pick(o, p, now)
    end
end

Events.OnTick.Add(M.updateIcons)
