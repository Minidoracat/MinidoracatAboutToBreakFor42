-- 多人：伺服器那份牆和自己蓋的門破了洞也要看得過去。殭屍歸別人的電腦管時，牠看不看得到你是伺服器說了算
--（IsoPlayer.java:5684-5769、ServerLOS.java），少了這裡，同一個洞後面的人有的殭屍看得到、有的看不到。
-- 只管看不看得過去：子彈、棍棒由出手的那台算，伺服器不複查。不存資料、不傳封包。
require "MinidoracatAboutToBreak/Index"
if not isServer() then return end
local M = MinidoracatAboutToBreak
local Index = M.Index

local RADIUS, SQUARES = 20, 40 -- 巡每位玩家周圍幾格（殭屍最遠看 20 格，IsoZombie.java:5430）、每 tick 巡幾格（伺服器一秒 10 tick，約 4 秒巡完）
local SIDE = 2 * RADIUS + 1

-- 這種圖塊破洞後借哪一格空圖塊、加哪個旗標；不會破出洞、本來就看得透的回 nil。
-- 和客戶端 Art.lua 的 choose 同一套，只差別的 MOD 的牆：這裡沒有貼圖，量不了形狀，一律當整面牆
local used = { n = 0, w = 0 }
local function pick(name, p)
    local door, own = Index.doors[name], Index.walls[name]
    if door then
        if door.tex == "fences" or p:has("doorTrans") then return nil end
        return M.doorTile(door.slot + 2), "doorTrans"
    end
    local north = p:has(IsoFlagType.WallN)
    local f = north and IsoFlagType.transparentN or IsoFlagType.transparentW
    if north == p:has(IsoFlagType.WallW) or p:has(f) or p:has("GarageDoor") or p:has("DoubleDoor") or p:has("SpriteGridPos") then return nil end
    if own then
        if Index.holes[name .. "_h1"] then return "abouttobreak_wall_01_" .. own, f end
        return nil
    end
    if p:has(IsoFlagType.open) or p:has(IsoFlagType.WindowN) or p:has(IsoFlagType.WindowW) or p:has(IsoFlagType.DoorWallN) or p:has(IsoFlagType.DoorWallW) then return nil end
    local s = north and "n" or "w"
    if used[s] >= Index.holeSlots then return nil end
    used[s] = used[s] + 1
    return "abouttobreak_" .. s .. "_01_" .. used[s] - 1, f
end

local copies = {} -- 圖塊名 -> { s＝看得透的複本, door }，false＝不支援
local function copy(name, spr)
    if copies[name] == nil then
        copies[name] = false
        local slot, f = pick(name, spr:getProperties())
        if slot then
            local s = M.borrow(slot, name)
            if f == "doorTrans" then s:getProperties():set(f, "") else s:getProperties():set(f) end
            copies[name] = { s = s, door = f == "doorTrans" }
        end
    end
    return copies[name]
end

-- 換成該有的樣子，回傳現在有沒有洞。著火的牆換回來：燒成哪張焦圖看的是原本那塊（IsoGridSquare.java:6280-6345）
local function update(o, on)
    local spr = o:getSprite()
    local name = spr and spr:getName()
    local c = name and copy(name, spr)
    if not c then return false end
    local hole = on and M.stage(o:getThumpCondition()) == 2 and (c.door or not o:getSquare():haveFire())
    if hole ~= (spr == c.s) then
        o:setSprite(hole and c.s or getSprite(name))
        o:getSquare():RecalcAllWithNeighbours(true)
    end
    return hole
end

local open, listed, at = {}, {}, 0 -- 有洞的物件；同一批，查有沒有；巡到第幾格
function M.updateHoles()
    local on = getSandboxOptions():getOptionByName("MinidoracatAboutToBreak.ShootThrough"):getValue()
    for i = #open, 1, -1 do -- 修好、著火、開關門、關掉選項、拆掉；整塊地離場時 chunk 先斷開、格子裡的東西晚一點才清（ServerMap.java:997），中間不能碰
        local o = open[i]
        if o:getObjectIndex() < 0 or not o:getSquare():getChunk() or not update(o, on) then
            listed[o] = nil
            open[i] = open[#open]
            open[#open] = nil
        end
    end
    if not on then return end
    local ps, cell = getOnlinePlayers(), getCell()
    for i = 0, ps:size() - 1 do
        local p = ps:get(i)
        local x, y, z = math.floor(p:getX()) - RADIUS, math.floor(p:getY()) - RADIUS, math.floor(p:getZ())
        for n = at, at + SQUARES - 1 do
            local sq = cell:getGridSquare(x + n % SIDE, y + math.floor(n / SIDE) % SIDE, z)
            local objs = sq and sq:getSpecialObjects()
            for k = 0, (objs and objs:size() or 0) - 1 do
                local o = objs:get(k)
                if instanceof(o, "IsoThumpable") and not listed[o] and update(o, true) then
                    listed[o] = true
                    open[#open + 1] = o
                end
            end
        end
    end
    at = (at + SQUARES) % (SIDE * SIDE)
end
Events.OnTick.Add(function() M.updateHoles() end)
