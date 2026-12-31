-- 多人：伺服器那份牆和自己蓋的門破了洞也要看得過去。殭屍歸別人的電腦管時，牠看不看得到你是伺服器說了算
--（IsoPlayer.java:5684-5769、ServerLOS.java），少了這裡，同一個洞後面的人有的殭屍看得到、有的看不到。
-- 只管看不看得過去：子彈、棍棒由出手的那台算，伺服器不複查。不存資料、不傳封包。
require "MinidoracatAboutToBreak/Index"
if not isServer() then return end
local M = MinidoracatAboutToBreak
local Index = M.Index

local RADIUS, SQUARES = 10, 30 -- 巡每位玩家周圍幾格、每 tick 巡幾格（伺服器一秒 10 tick，約 1.5 秒巡完）

-- 這種圖塊破洞後要加哪個旗標；不會破出洞、本來就看得透的回 nil。
-- 和客戶端 Art.lua 的 choose 同一套，只差別的 MOD 的牆：這裡沒有貼圖，量不了形狀，一律當整面牆
local function flagFor(name, p)
    local f
    local door = Index.doors[name]
    if door then
        f = door.tex ~= "fences" and "doorTrans" or nil
    elseif not Index.walls[name] and (p:has(IsoFlagType.open) or p:has(IsoFlagType.WindowN) or p:has(IsoFlagType.WindowW) or p:has(IsoFlagType.DoorWallN) or p:has(IsoFlagType.DoorWallW)) then
        return nil
    elseif p:has(IsoFlagType.WallN) ~= p:has(IsoFlagType.WallW) and not (p:has("GarageDoor") or p:has("DoubleDoor") or p:has("SpriteGridPos"))
        and (not Index.walls[name] or Index.holes[name .. "_h1"]) then
        f = p:has(IsoFlagType.WallN) and IsoFlagType.transparentN or IsoFlagType.transparentW
    end
    return f and not p:has(f) and f or nil
end

-- 看得透的複本：名字、編號、屬性都和原本一樣，只多一個旗標。存檔和傳給玩家的都是編號，所以兩邊都還是原本那塊
local copies = {} -- 圖塊名 -> { s＝複本, door }，false＝不支援
local function copy(name, orig)
    if copies[name] == nil then
        copies[name] = false
        local f = flagFor(name, orig:getProperties())
        if f then
            local s = IsoSpriteManager.new():AddSprite(name, orig:getID()) -- 自己的管理員：不動遊戲的編號對照表
            local p = s:getProperties()
            s:setName(name)
            s:setTileType(orig:getTileType())
            s:AddProperties(orig)
            if f == "doorTrans" then p:set(f, "") else p:set(f) end
            p:CreateKeySet() -- 沒有鍵清單，算格子屬性時文字屬性會漏（PropertyContainer.java:53-73）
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
local function tick()
    local on = getSandboxOptions():getOptionByName("MinidoracatAboutToBreak.ShootThrough"):getValue()
    for i = #open, 1, -1 do -- 修好、著火、開關門、關掉選項、拆掉
        local o = open[i]
        if o:getObjectIndex() < 0 or not update(o, on) then
            listed[o] = nil
            open[i] = open[#open]
            open[#open] = nil
        end
    end
    if not on then return end
    local ps, cell, side = getOnlinePlayers(), getCell(), 2 * RADIUS + 1
    for _ = 1, SQUARES do
        at = (at + 1) % (side * side)
        for i = 0, ps:size() - 1 do
            local p = ps:get(i)
            local sq = cell:getGridSquare(math.floor(p:getX()) - RADIUS + at % side, math.floor(p:getY()) - RADIUS + math.floor(at / side), math.floor(p:getZ()))
            local objs = sq and sq:getSpecialObjects()
            for n = 0, (objs and objs:size() or 0) - 1 do
                local o = objs:get(n)
                if instanceof(o, "IsoThumpable") and not listed[o] and update(o, true) then
                    listed[o] = true
                    open[#open + 1] = o
                end
            end
        end
    end
end
Events.OnTick.Add(tick)
