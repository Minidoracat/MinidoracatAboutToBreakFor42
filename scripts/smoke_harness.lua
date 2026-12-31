--[[
煙霧測試：用假的 PZ 引擎載入**真正的** MOD Lua，跑行為情境並斷言結果。

    lua scripts/smoke_harness.lua        （repo 根目錄執行；Lua 5.4）

假引擎只給 MOD 用到、反編譯確認過存在的方法，叫到別的就停。每台電腦（單機、伺服器、客戶端）各有自己的全域表與世界。
限制：這是標準 Lua，不是遊戲的 Kahlua；誤用 next、xpcall 之類由 scripts/verify_mod.py 掃，畫面與真的同步要實機測。
]]
local ROOT = "MOD/MinidoracatAboutToBreakFor42/Contents/mods/MinidoracatAboutToBreakFor42/42/media/"
local PACK
do
    local f = assert(io.open(ROOT .. "texturepacks/AboutToBreak.pack", "rb"))
    PACK = f:read("a")
    f:close()
end
local now = 5000000 -- 起始時間要夠大：遊戲的 getTimestampMs 本來就是大數
local skew = 0 -- 電腦時間被往回調多少；伺服器的單調時鐘不受影響

local failures = 0
local function check(ok, label)
    if not ok then failures = failures + 1 end
    print((ok and "  PASS  " or "  FAIL  ") .. label)
end

local function class(name, m, parent)
    return function(o)
        return setmetatable(o, { __name = name, __index = function(_, k)
            local v = m[k]
            if v == nil and parent then v = parent[k] end
            if v == nil then error("[假引擎] " .. name .. " 沒有 " .. tostring(k), 2) end
            return v
        end })
    end
end
local List = class("List", { size = function(s) return #s.a end, get = function(s, i)
    assert(i >= 0 and i < #s.a, "超出範圍 " .. i)
    return s.a[i + 1]
end })
local function f32(v) return (string.unpack("f", string.pack("f", v))) end -- 引擎的血量比例是 float

-- 圖塊屬性：只列情境用到的
local PROPS = {
    carpentry_02_81 = { WallN = true, SnowTile = "object_snow_overlay_01_0177" }, walls_interior_house_01_1 = { WallN = true, MaterialType = "Plaster" }, walls_interior_house_01_5 = { WallN = true },
    walls_exterior_wooden_01_25 = { WallN = true, SnowTile = "no_such_tile_1" }, walls_exterior_wooden_01_33 = { WallN = true, DoorWallN = true }, mod_low_wall_1 = { WallN = true, low = true },
    fixtures_doors_01_5 = { doorN = true }, fixtures_doors_01_7 = { doorW = true }, mod_door_1 = { doorN = true, Material = "Wood" },
    fixtures_doors_01_109 = { doorN = true }, fixtures_doors_01_111 = { doorN = true, open = true }, -- 打開的那張，旗標是引擎開機時補的（IsoWorld.java:1507-1512）
    mod_garage_1 = { GarageDoor = "2", WallN = true },
    carpentry_01_57 = { doorN = true }, carpentry_01_56 = { doorW = true }, walls_exterior_wooden_01_24 = { WallW = true }, carpentry_01_59 = { doorW = true, open = true }, fixtures_doors_01_17 = { doorN = true, doorTrans = "" }, fixtures_doors_01_53 = { doorN = true, MaterialType = "Metal_Large" },
    fencing_01_57 = { WallN = true, transparentN = true, exterior = true }, fixtures_doors_fences_01_104 = { doorW = true, DoorWallW = true, DoubleDoor = "1" },
    walls_garage_01_3 = { GarageDoor = "1", WallN = true }, walls_garage_01_4 = { GarageDoor = "2", WallN = true }, walls_garage_01_5 = { GarageDoor = "3", WallN = true },
    fixtures_bathroom_01_40 = { WallW = true, MaterialType = "Wood" }, map_corner = { WallNW = true, MaterialType = "Wood" }, map_paper_W = { WallW = true, IsPaintable = "" }, map_frame_N = { WallN = true, DoorWallN = true, MaterialType = "Wood" },
    map_railing_N = { WallN = true, HoppableN = true, MaterialType = "Metal" }, map_screen_N = { WallNTrans = true, collideN = true }, walls_exterior_roofs_03_1 = { WallN = true, MaterialType = "Wood" },
    map_lamp_N = { attachedN = true }, map_lamp_S = { attachedS = true }, map_lamp_W = { attachedW = true },
}
for k, m in pairs({ wood = "Wood", board = "Wood_Solid", brick = "Brick", plaster = "Plaster", stone = "Stone", metal = "Metal_Large" }) do
    for _, d in ipairs({ "N", "W" }) do PROPS["map_" .. k .. "_" .. d] = { ["Wall" .. d] = true, MaterialType = m } end
end
local SANDBOX
do
    local f = assert(io.open(ROOT .. "sandbox-options.txt", "rb"))
    SANDBOX = f:read("a"):gsub("\r", "")
    f:close()
    assert(SANDBOX:find("^VERSION = 1,\n"), "沙盒檔第一行要是版本")
end

local function boot(opt)
    local G = { log = {}, sent = {}, events = {}, squares = {}, windows = {}, horde = {}, draws = {}, players = opt.players or 1, x = 100, y = 100, zoom = 1, recalcs = 0, lights = 0, slots = {} }
    local env = setmetatable({}, { __index = _G })
    G.env = env
    local function fire(n, ...) for _, f in ipairs({ table.unpack(G.events[n] or {}) }) do f(...) end end
    G.fire = fire
    env.LuaEventManager = { AddEvent = function(n) G.events[n] = G.events[n] or {} end }
    env.Events = setmetatable({}, { __index = function(_, n)
        assert(n ~= "GrappleGrabCollisionCheck" or G.events[n], "這個事件引擎沒登記，要先 AddEvent")
        G.events[n] = G.events[n] or {}
        return { Add = function(f) table.insert(G.events[n], f) end, Remove = function(f)
            for i, g in ipairs(G.events[n]) do if g == f then table.remove(G.events[n], i) end end
        end }
    end })
    env.type = function(o) local m = getmetatable(o); return m and m.__name and "userdata" or type(o) end
    env.next, env.xpcall = false, false -- Kahlua 沒有
    env.instanceof = function(o, n) return o.class == n end
    env.getTimestampMs = function() return now + skew end
    env.GameTime = { getServerTimeMills = function() assert(opt.server, "客戶端對時前是 0"); return now end }
    -- 選項和預設值照沙盒檔；SandboxVars 不給，讀錯來源就會停下來
    env.getSandboxOptions = function() return class("SandboxOptions", { getOptionByName = function(_, n)
        local k = n == "MinidoracatAboutToBreak.ShootThrough" and "shoot" or n
        if G[k] == nil then
            local block = n == "ZombieLore.ThumpOnConstruction" and "type = boolean, default = true," or assert(SANDBOX:match("option " .. n:gsub("%.", "%%.") .. "\n(%b{})"), "沙盒檔裡沒有 " .. n)
            local v = block:match("default = (%w+),")
            if block:find("type = boolean,", 1, true) then G[k] = v == "true" else G[k] = assert(block:find("type = enum,", 1, true) and tonumber(v)) end
        end
        return class("SandboxOption", { getValue = function() return G[k] end })({})
    end })({}) end
    env.invalidateLighting = function() G.lights = G.lights + 1 end
    env.isServer = function() return opt.server == true end
    env.isClient = function() return opt.client == true end
    env.IsoFlagType = setmetatable({}, { __index = function(_, k) return k end })
    env.IsoDirections, env.UIFont, env.FBORenderChunk = { N = "N", W = "W" }, { Small = "small" }, { DIRTY_OBJECT_MODIFY = 1 }

    -- ------------------------------------------------------------ 圖塊
    local Props = class("Props", { has = function(s, k) return s.f[k] ~= nil end, get = function(s, k) return s.f[k] end,
        set = function(s, k, v) assert((k == "doorTrans" or k == "AttachedToGlass") == (v ~= nil), "文字屬性要給值，旗標不用"); s.f[k] = v or true end, unset = function(s, k) s.f[k] = nil end,
        Clear = function(s) s.f, s.keys = {}, false end, CreateKeySet = function(s) s.keys = true end })
    local Tex = class("Texture", { isReady = function(s) return now >= s.at end, getOffsetX = function(s) return s.b[1] end, getOffsetY = function(s) return s.b[2] end,
        getWidth = function(s) return s.b[3] end, getHeight = function(s) return s.b[4] end })
    local Model = class("SpriteModel", { set = function(s, o) s.base = o.name; s.run = nil end, setTextureName = function(s, t) s.tex = t end, getRuntimeString = function(s) return "run" end,
        setRuntimeString = function(s, r) s.run = r end })
    local Sprite = class("Sprite", {
        getName = function(s) return s.n end, setName = function(s, n) s.n = n end, getID = function(s) return s.id end, getProperties = function(s) return s.p end,
        LoadSingleTexture = function(s, n)
            if n:find("_p%d$") then -- 圖塊包的一頁第一次有人要才開始載
                assert(PACK:find(string.pack("<s4", n), 1, true), "圖塊包裡沒有這張圖：" .. n)
                G.page = G.page or now + 40
            end
            s.tex, s.at = n, n:find("_p%d$") and G.page or 0
        end, AddProperties = function(s, o) for k, v in pairs(o.p.f) do s.p.f[k] = v end end,
        getTileType = function() return "wall" end, setTileType = function() end, setSnowSprite = function(s, w) s.snow = w and w.n or false end,
        getTextureForCurrentFrame = function(s)
            local b = s.p.f.doorN and { 68, 44, 50, 178 } or s.p.f.low and { 60, 98, 66, 128 } or { 60, 0, 66, 226 }
            return Tex{ b = b, at = rawget(s, "at") or 0 }
        end })
    local sprites, nextId = {}, 1000
    function env.getSprite(n)
        if not sprites[n] then
            if n:find("^media/") then
                local f = assert(io.open(ROOT:gsub("media/$", "") .. n, "rb"), "沒有這張圖：" .. n)
                f:close()
            end
            nextId = nextId + 1
            sprites[n] = Sprite{ n = n, id = nextId, at = n:find("^media/") and now + 40 or 0, p = Props{ keys = true, f = { table.unpack({}) } } }
            for k, v in pairs(PROPS[n] or {}) do sprites[n].p.f[k] = v end
        end
        return sprites[n]
    end
    env.IsoSpriteManager = {
        instance = class("IsoSpriteManager", { getSprite = function(_, n) assert(n:find("^abouttobreak_")); G.borrowed = n; local s = env.getSprite(n); G.slots[s] = n; return s end })({}),
        new = function() return class("IsoSpriteManager", { AddSprite = function(s, n, id)
            s.ids[id] = true
        end })({ ids = {} }) end }
    env.IsoSprite = { setSpriteID = function(m, id, s) assert(m ~= env.IsoSpriteManager.instance, "不能動遊戲的編號表"); assert(m.ids[s.id]); s.id = id end }
    env.TileGeometryManager = { getInstance = function() return class("TileGeometryManager", { getModIDs = function() return List{ a = { "game" } } end, getTileProperty = function() return nil end })({}) end }
    env.TileDepthTextureManager = { getInstance = function() return class("T", { getTextureFromTileName = function(_, n)
        assert(n:find("^abouttobreak_hole_%d%d_%d+$"), n)
        return class("D", { isEmpty = function() return G.nodepth or false end })({})
    end })({}) end }
    env.TileDepthTextureAssignmentManager = { getInstance = function() return class("T", { assignTileName = function(_, m, a) assert(m == "game" and a:find("^abouttobreak_")) end, assignDepthTextureToSprite = function(_, _, n) G.depth = n end })({}) end }
    env.Texture = { getSharedTexture = function(n) local f = assert(io.open(ROOT:gsub("media/$", "") .. n, "rb"), n); f:close() end }
    env.getScriptManager = function() return class("SM", { getSpriteModel = function(_, n) return Model{ name = n } end })({}) end
    env.getTexture = function(n)
        if n:find("_p%d$") then G.page = G.page or now + 40 end
        return not n:find("^no_such") and n or nil
    end

    -- ------------------------------------------------------------ 世界
    local Square = class("Square", {
        getX = function(s) return s.x end, getY = function(s) return s.y end, getZ = function() return 0 end,
        getObjects = function(s) return List{ a = s.objs } end, getSpecialObjects = function(s) local a = {}; for _, o in ipairs(s.objs) do if rawget(o, "special") then a[#a + 1] = o end end; return List{ a = a } end, getMovingObjects = function(s) return List{ a = s.moving } end,
        haveFire = function(s) assert(not s.gone, "離場中的格子不能碰"); return s.fire end, getChunk = function(s) return not s.gone and s or nil end, getPlayerCutawayFlag = function(s) return s.cut end,
        RecalcAllWithNeighbours = function(s, all) assert(all == true); assert(not s.gone, "離場中的格子不能重算"); G.recalcs = G.recalcs + 1; s:engine() end,
        getProperties = function(s) return s.p end,
        getRoomDef = function(s) return rawget(s, "room") end, getBuildingDef = function(s) local r = rawget(s, "room"); return r and r.def or nil end,
        AddSpecialObject = function(s, o, i) o.sq = s; o.special = true; table.insert(s.objs, i >= 0 and i <= #s.objs and i + 1 or #s.objs + 1, o); s:engine() end, -- 只動自己這份，不會告訴別台
        RemoveTileObject = function(s, o, safe) assert(safe == false); table.remove(s.objs, o:getObjectIndex() + 1); s:engine() end,
        transmitRemoveItemFromSquare = function(s, o) local i = o:getObjectIndex(); assert(i >= 0); table.remove(s.objs, i + 1); s:engine(); return i end,
        getAdjacentSquare = function(s, d) return G.square(s.x - (d == "W" and 1 or 0), s.y - (d == "N" and 1 or 0)) end,
        -- 格子的旗標＝當下每個物件的圖塊加起來（IsoGridSquare.java:7216）；之後圖塊再變也不會自己更新
        RecalcProperties = function(s)
            s.p = Props{ keys = true, f = {} }
            for _, o in ipairs(s.objs) do for k, v in pairs(o.spr.p.f) do s.p.f[k] = v end end
        end,
        -- 牆看不看得過去，兩邊的格子各記一份（IsoGridSquare.java:7061-7078、7414）
        ReCalculateVisionBlocked = function(s, o)
            assert(math.abs(s.x - o.x) + math.abs(s.y - o.y) == 1, "只準備了隔壁那格")
            local d, own = s.y ~= o.y and "N" or "W", (s.x > o.x or s.y > o.y) and s or o
            s.blocked[o] = own.p.f["Wall" .. d] ~= nil and own.p.f["transparent" .. d] == nil
        end,
        engine = function(s) -- 整格重算
            s:RecalcProperties()
            for _, d in ipairs({ "N", "W" }) do
                local o = s:getAdjacentSquare(d)
                s:ReCalculateVisionBlocked(o)
                o:ReCalculateVisionBlocked(s)
            end
        end })
    function G.square(x, y)
        local k = x .. "," .. y
        G.squares[k] = G.squares[k] or Square{ x = x, y = y, objs = {}, moving = {}, fire = false, gone = false, cut = 0, p = Props{ keys = true, f = {} }, blocked = {} }
        return G.squares[k]
    end
    -- 視線、子彈過不過得去這個東西。關著的門每次直接看圖塊（IsoThumpable.java:951）；地圖上的門不管怎樣都擋子彈（CombatManager.java:2092）
    function G.clear(o)
        if (o.spr.p.f.doorN or o.spr.p.f.doorW) and not o.spr.p.f.open then return o.class ~= "IsoDoor" and o.spr.p.f.doorTrans ~= nil end
        local a = o.sq
        local b = a:getAdjacentSquare(o.north and "N" or "W")
        return not a.blocked[b] and not b.blocked[a]
    end
    -- 兩邊的格子都擋住了沒。引擎從哪邊看過來就問哪邊，只擋一邊不算
    function G.sealed(o)
        local a = o.sq
        local b = a:getAdjacentSquare(o.north and "N" or "W")
        return a.blocked[b] == true and b.blocked[a] == true
    end
    local Obj = {
        getX = function(s) return s.sq.x end, getY = function(s) return s.sq.y end, getZ = function() return 0 end, getSquare = function(s) return s.sq end, getNorth = function(s) return s.north end,
        getSprite = function(s) return s.spr end, setSprite = function(s, v) s.spr = v end, getThumpCondition = function(s) return f32(s.h / s.max) end,
        getObjectIndex = function(s) for i, o in ipairs(s.sq.objs) do if o == s then return i - 1 end end; return -1 end,
        getAttachedAnimSprite = function(s) return #s.att > 0 and List{ a = s.att } or nil end, getAttachedAnimSpriteCount = function(s) return #s.att end,
        addAttachedAnimSprite = function(s, v) table.insert(s.att, class("Inst", { getName = function(i) return i.n end })({ n = v.n })) end, RemoveAttachedAnim = function(s, i) table.remove(s.att, i + 1) end,
        isAttachedAnimSprite = function(s, v) for _, i in ipairs(s.att) do if i.n == v.n then return true end end; return false end,
        invalidateRenderChunkLevel = function(s) s.redraws = s.redraws + 1 end, isDoor = function(s) return s.door end,
        getSpriteModel = function() return Model{ name = "slot" } end,
        IsOpen = function(s) return s.open end, HasCurtains = function(s) return s.cloth and s or nil end, isCurtainOpen = function(s) return s.cloth == "open" end, isNorth = function(s) return s.north end, isDestroyed = function(s) return s.broken end, getHealth = function(s) return s.h end, setHealth = function(s, h) s.h = h; s.sets = (rawget(s, "sets") or 0) + 1 end, getMaxHealth = function(s) return s.max end,
        getEntityScript = function(s) local e = rawget(s, "entity"); return e and class("EntityScript", { getName = function() return e end })({}) or nil end, getProperties = function(s) return s.spr.p end, hasProperty = function(s, k) return s.spr.p.f[k] ~= nil end,
        getObjectName = function(s) return s.class == "IsoObject" and "IsoObject" or "Thumpable" end, getModData = function(s) if not rawget(s, "md") then s.md = {} end; return s.md end, dumpContentsInSquare = function(s) s.dumped = true end,
        setAttachedAnimSprite = function(s, l) s.att = l and l.a or {} end, getOverlaySprite = function(s) return rawget(s, "over") end, getOverlaySpriteColor = function(s) return rawget(s, "ink") end,
        setOverlaySprite = function(s, n, r, g, b, a, send) if g == nil then r, send = nil, r end; assert(send == false); s.over, s.ink = env.getSprite(n), r and class("ColorInfo", { getR = function() return r end, getG = function() return g end, getB = function() return b end, getA = function() return a end })({}) or nil end,
        getCustomColor = function(s) return rawget(s, "tint") end, setCustomColor = function(s, v) s.tint = v end,
        hasModData = function(s) for _ in pairs(rawget(s, "md") or {}) do return true end; return false end, getContainerCount = function(s) return rawget(s, "boxes") or 0 end }
    G.methods = Obj
    function G.put(kind, tile, x, y, more)
        local o = { class = kind, spr = env.getSprite(tile), sq = G.square(x, y), north = true, h = 100, max = 100, att = {}, redraws = 0, door = false, open = false, cloth = false, broken = false, special = kind ~= "IsoObject" }
        for k, v in pairs(more or {}) do o[k] = v end
        o = class(kind, Obj)(o)
        table.insert(o.sq.objs, o)
        o.sq:engine()
        if kind == "IsoWindow" then table.insert(G.windows, o) end
        return o
    end
    function G.remove(o)
        table.remove(o.sq.objs, o:getObjectIndex() + 1)
        for i, w in ipairs(G.windows) do if w == o then table.remove(G.windows, i) end end
        o.sq = G.square(9000, 9000) -- 離場後那一格會被引擎回收、換成別的座標（IsoGridSquare.java:1040-1111、4228）
    end
    function G.zombie(x, y)
        local z = class("IsoZombie", { setAlphaAndTarget = function(s, i, a) s.alpha[i] = a end, isDead = function(s) return s.dead end })({ class = "IsoZombie", alpha = {}, dead = false })
        table.insert(G.square(x, y).moving, z)
        return z
    end
    env.IsoThumpable = { new = function(_, sq, tile, north, tbl) -- 第五個參數存在另一個欄位，getModData 讀不到（IsoThumpable.java:145、411）
        return class("IsoThumpable", Obj)({ class = "IsoThumpable", spr = env.getSprite(tile), sq = sq, north = north, h = 500, max = 500, att = {}, redraws = 0, door = false, open = false, cloth = false, broken = false, tbl = tbl })
    end }
    env.IsoObject = { new = function(_, _, slot) assert(slot:find("^abouttobreak_door_0%d_%d+$"), slot); return Obj and class("IsoObject", Obj)({ class = "IsoObject", slot = slot }) end }
    local function mate(o, d) for _, q in ipairs(G.square(o.sq.x + d, o.sq.y).objs) do if q.spr.p.f.GarageDoor then return q end end end
    env.IsoDoor = { getDoubleDoorIndex = function(o) return tonumber(o.spr.p.f.DoubleDoor or -1) end, getDoubleDoorObject = function(o, i) return o.mates and o.mates[i] end,
        getGarageDoorPrev = function(o) return mate(o, -1) end, getGarageDoorNext = function(o) return mate(o, 1) end }
    local cell = class("Cell", { getGridSquare = function(_, x, y, z) local k = math.tointeger(x) .. "," .. math.tointeger(y); if z ~= 0 then return G.floors and G.floors[z] and G.floors[z][k] end; return G.squares[k] end, getWindowList = function() return List{ a = G.windows } end, getZombieList = function() return List{ a = G.horde } end })({})
    env.getCell = function() return cell end
    local Player = class("Player", { getX = function(s) return s.x end, getY = function(s) return s.y end, getZ = function() return 0 end, getOnlineID = function(s) return s.id end, isDead = function() return false end, isInvisible = function() return false end, isGhostMode = function() return false end, getCurrentBuildingDef = function() end })
    G.me = {}
    for i = 0, G.players - 1 do G.me[i] = Player{ x = G.x + 0.5, y = G.y + 0.5, id = (opt.id or 0) + i } end
    env.getNumActivePlayers = function() return G.players end
    env.getSpecificPlayer = function(i) return G.me[i] end
    env.getGameTime = function() return class("GameTime", { getTimeDelta = function() return 0.016 * (G.speed or 1) end })({}) end
    env.IsoPlayer = { getPlayers = function() return List{ a = { G.you } } end } -- 躲在屋裡的人（house 放的）

    -- ------------------------------------------------------------ 選項頁、小圖示、連線
    env.PZAPI = { ModOptions = { create = function(_, id)
        G.options = { id = id, boxes = {}, addTickBox = function(s, k, name, v, tip) assert(name and tip); local b = { id = k, v = v, getValue = function(b) return b.v end }; s.boxes[k] = b; return b end }
        return G.options
    end } }
    env.ISUIElement = { derive = function(_, _) local c = {}; c.__index = c
        function c:new() return setmetatable({}, c) end
        function c:initialise() end
        function c:addToUIManager() G.ui = G.ui or {}; table.insert(G.ui, self) end
        function c:setFollowGameWorld() end
        function c:setRenderThisPlayerOnly(i) self.only = i end
        function c:backMost() end
        function c:drawTextureScaled(t, x, y, w) table.insert(G.draws, { t = t, x = x, y = y, w = w }) end
        return c
    end }
    env.getTextManager = function() return class("TM", { getFontHeight = function() return 16 end })({}) end
    env.getCore = function() return class("Core", { getZoom = function() return G.zoom end, getOptionTextureCompression = function() return false end })({}) end
    env.isoToScreenX = function(i, x, y) return 1000 * i + 64 * (x - y) end
    env.isoToScreenY = function(_, x, y) return 32 * (x + y) end
    env.getPlayerScreenLeft = function(i) return 1000 * i end
    env.getPlayerScreenTop = function() return 0 end
    env.sendClientCommand = function(p, m, c, a) assert(type(p) == "table" and p.id); table.insert(G.sent, { m, c, a, p }) end
    env.getOnlinePlayers = function() return List{ a = opt.online or { G.you } } end
    env.sendServerCommand = function(p, m, c, a) local b = {}; for k, v in pairs(a) do b[k] = v end; table.insert(G.sent, { m, c, b, p }) end -- 送出的當下就定了，之後再改原本的表不算

    local loaded = {}
    function env.require(n)
        if loaded[n] or n:find("^ISUI/") then return true end
        loaded[n] = true
        for _, dir in ipairs({ "shared", "server", not opt.server and "client" or nil }) do
            local f = loadfile(ROOT .. "lua/" .. dir .. "/" .. n .. ".lua", "t", env)
            if f then f(); return true end
        end
        error("require 找不到：" .. n)
    end
    -- 單機和客戶端也會載 server 資料夾，那裡的檔要自己認得該不該做事
    for _, n in ipairs(opt.server and {} or { "Options", "Art", "Damage", "Windows", "Icons" }) do env.require("MinidoracatAboutToBreak/" .. n) end
    for _, n in ipairs({ "WindowServer", "HoleServer", "WallServer" }) do env.require("MinidoracatAboutToBreak/" .. n) end
    function G.ticks(n, still) for _ = 1, n or 1 do now = now + (still and 0 or 16); fire("OnTick") end end
    function G.start() fire("OnGameStart"); G.ticks(1) end
    function G.set(k, v) G.options.boxes[k].v = v; G.options.apply() end
    G.M = env.MinidoracatAboutToBreak
    return G
end

-- 物件上我們的疊圖，照名字排好；others＝別人的
local function worn(o)
    local ours, others = {}, 0
    for _, s in ipairs(o.att) do
        local k = s.n:match("^walls_AboutToBreak/(.*)$")
        if k then ours[#ours + 1] = k else others = others + 1 end
    end
    table.sort(ours)
    return table.concat(ours, " "), others
end

print("牆：分段、真的洞、牆腳、修好、上漆、著火、疊圖被清掉")
do
    local G = boot({})
    local w = G.put("IsoThumpable", "walls_exterior_wooden_01_25", 101, 100)
    local orig, id = w.spr, w.spr.id
    G.start()
    local at = {}
    for _, h in ipairs({ 81, 80, 41, 40, 39 }) do w.h = h; G.ticks(40); at[h] = worn(w) end
    check(at[81] == "" and at[80] == "walls_exterior_wooden_01_25_1 walls_exterior_wooden_01_25_f1", "81% 完好、剛好 80% 裂開並有牆腳")
    check(at[41] == at[80] and at[40]:find("_h%d$") and at[40]:find("_f2") and at[39] == at[40], "41% 還是裂開、剛好 40% 破洞")
    check(w.spr ~= orig and w.spr.id == id and w.spr.n == orig.n and w.spr.p.keys and w.spr.p.f.WallN, "破洞的牆借了圖塊，但編號、名字、屬性和原本一樣（存檔不變）")
    check(G.borrowed:find("^abouttobreak_wall_01_"), "可建造的牆用固定配好的格子")
    check(w.spr.tex == orig.n, "沒裝 Viewpoint：用原本的牆面圖，不多載挖空的")
    check(w.spr.snow == false, "積雪的圖不存在就不掛，牆不會在雪天消失")
    G.set("feet", false)
    check(not worn(w):find("_f2"), "關掉牆腳立刻不見、洞還在")
    G.set("feet", true)
    w.att = {}; G.ticks(40)
    check(worn(w) == at[40], "引擎把疊圖清掉後會補回來")
    table.insert(w.att, G.env.getSprite("other_mod_sign_1")); G.ticks(40)
    local _, others = worn(w)
    check(worn(w) == at[40] and others == 1, "別人的疊圖不碰，也不會重掛我們的")
    w.h, w.att = 60, {}; G.set("feet", false); G.ticks(40)
    w.att[1].n = "other_mod_mirror_1"; G.ticks(40) -- 引擎把同一個疊圖實例回收給別人的圖用
    check(worn(w) == "walls_exterior_wooden_01_25_1" and select(2, worn(w)) == 1, "疊圖被換成別人的、張數剛好一樣，也會補回來")
    w.h = 40; w.att = { G.env.getSprite("other_mod_sign_1") }; G.set("feet", true); G.ticks(40)
    w.sq.fire = true; G.ticks(40)
    check(w.spr == orig and worn(w) == "walls_exterior_wooden_01_25_2 walls_exterior_wooden_01_25_f2", "著火時換回原本的牆、改用塗黑的")
    w.sq.fire = false; G.ticks(40)
    check(w.spr ~= orig and worn(w) == at[40], "火滅了，洞又是真的")
    w.spr = G.env.getSprite("walls_interior_house_01_5"); G.ticks(40) -- 上漆
    check(w.spr.n == "walls_interior_house_01_5" and worn(w):find("std_wall_plaster_N_h%d"), "上漆後照新的牆面破，不會換回舊的")
    w.h = 100; G.ticks(40)
    check(w.spr == G.env.getSprite("walls_interior_house_01_5") and select(2, worn(w)) == 1 and worn(w) == "", "修好就乾淨，別人的疊圖還在")
    G.shoot = false; w.h = 10; G.ticks(40); G.set("walls", false)
    check(w.spr == G.env.getSprite("walls_interior_house_01_5") and worn(w) == "", "沙盒沒開洞的規則時，關掉牆的選項立刻還原")
end

print("Viewpoint 的 3D 視角：可建造的牆真的挖空，上漆的塗黑")
do
    local G = boot({})
    local view = false
    G.env.Viewpoint = { Loot = { viewOn = function() return view end } }
    local own = G.put("IsoThumpable", "walls_exterior_wooden_01_25", 101, 100, { h = 60 })
    local late = G.put("IsoThumpable", "carpentry_02_81", 102, 100, { h = 10 })
    local paint = G.put("IsoThumpable", "walls_interior_house_01_5", 103, 100, { h = 10 })
    local orig, plaster = own.spr, paint.spr
    G.fire("OnLoadedTileDefinitions"); G.ticks(3)
    local entered = now
    G.start(); G.ticks(40)
    check(late.spr.tex:find("^carpentry_02_81_p%d$") and late.spr.at <= entered, "一進場就快破：挖空的圖進遊戲前就載好了，不會少一面牆")
    check(late.spr.snow == false, "挖空的牆不帶積雪的圖：Viewpoint 雪天會改用那張、洞就不見")
    check(own.spr == orig and worn(own):find("_1 "), "還只是裂開，牆面不換")
    own.h = 40; G.ticks(1)
    check(own.spr.tex:find("^walls_exterior_wooden_01_25_p%d$") and own.spr.id == orig.id, "破洞用圖塊包裡挖空的圖，編號和原本一樣")
    local before = worn(own)
    check(worn(paint):find("_h%d") and paint.spr.tex == plaster.n, "平常視角：上漆的牆照樣挖洞，用原本的牆面圖")
    view = true; G.ticks(40)
    check(own.spr ~= orig and worn(own) == before, "3D 視角裡可建造的牆，洞還是真的")
    check(worn(paint):find("_2 ") and not worn(paint):find("_h%d"), "3D 視角裡上漆的牆，洞改成塗黑")
    check(G.clear(paint) and paint.spr ~= plaster, "塗黑只是畫法，照樣看得過去、打得過去")
    G.shoot = false; G.ticks(40)
    check(not G.clear(paint) and not G.clear(own), "沙盒關掉就都過不去")
    G.shoot = true; G.ticks(40)
    own.sq.fire = true; G.ticks(40)
    check(own.spr == orig and worn(own):find("_2 "), "3D 視角裡著火，一樣換回原本的牆")
    own.sq.fire, view = false, false; G.ticks(40)
    check(own.spr ~= orig and worn(own) == before and worn(paint):find("_h%d"), "切回原本的視角，洞都是真的")
    own.h = 100; G.ticks(40)
    check(own.spr == orig and worn(own) == "", "修好就乾淨")
end

print("不支援的、圖沒載完、洞後的殭屍、借的格子用完")
do
    local G = boot({ players = 2 })
    local frame = G.put("IsoThumpable", "walls_exterior_wooden_01_33", 101, 100, { h = 10 })
    local low = G.put("IsoThumpable", "mod_low_wall_1", 102, 100, { h = 10 })
    local w = G.put("IsoThumpable", "carpentry_02_81", 103, 100, { h = 10 })
    G.start(); G.ticks(1)
    check(worn(frame) == "" and worn(low) == "", "門框與 MOD 的矮牆不畫")
    G.ticks(40)
    check(w.redraws == 2 and worn(w) ~= "", "兩張疊圖各自載完後叫引擎重畫一次")
    check(w.spr.snow == "object_snow_overlay_01_177", "先破洞、後下雪：積雪的圖破洞時就填好")
    local z, far = G.zombie(103, 99), G.zombie(103, 97)
    G.ticks(10)
    check(z.alpha[0] == 1 and z.alpha[1] == 1 and next(far.alpha) == nil, "貼著破牆的殭屍對兩位分割畫面玩家都看得到，遠的不動")
    w.sq.fire = true; G.ticks(40); z.alpha = {}; G.ticks(10)
    check(next(z.alpha) == nil, "塗黑的洞不透視")
    local d = G.put("IsoDoor", "fixtures_doors_01_5", 101, 103, { h = 10 })
    G.fire("LoadGridsquare", d.sq)
    local flat = G.put("IsoDoor", "mod_door_1", 103, 103, { h = 10 })
    G.fire("LoadGridsquare", flat.sq)
    local zd, zf = G.zombie(101, 102), G.zombie(103, 102)
    G.ticks(40)
    check(zd.alpha[0] == 1, "破洞的門後面，殭屍也看得到")
    check(worn(flat) ~= "" and next(zf.alpha) == nil, "洞是塗黑的門（MOD 的門）不透視")
    d.open = true; G.ticks(1); zd.alpha = {}; G.ticks(10)
    check(next(zd.alpha) == nil, "門開著時不硬把殭屍顯示出來")
    d.open = false; d.cloth = "shut"; G.ticks(1); zd.alpha = {}; G.ticks(10)
    check(next(zd.alpha) == nil, "門簾拉上時看不到門後")
    d.cloth = "open"; G.ticks(10)
    check(zd.alpha[0] == 1, "門簾拉開，又看得到門後")
    d.cloth = false; d.h = 60; G.ticks(40); zd.alpha = {}; G.ticks(10)
    check(next(zd.alpha) == nil, "只裂開的門看不到後面")
    G.nodepth = true
    local b = G.put("IsoThumpable", "walls_interior_house_01_1", 104, 100, { h = 10 })
    G.ticks(60)
    check(worn(b) == "std_wall_plaster_N_2 std_wall_plaster_N_f2" and b.spr.n == "walls_interior_house_01_1", "挖不了洞就塗黑（單機新放的牆靠巡邏登記）")
    local many = {}
    G.nodepth = false
    for i = 1, 300 do
        local n = "mod_wall_" .. i
        PROPS[n] = { WallN = true, Material = "Brick" }
        many[i] = G.put("IsoThumpable", n, 101, 101, { h = 10 })
        G.fire("OnObjectAdded", many[i])
    end
    G.ticks(60)
    local real = 0
    for _, o in ipairs(many) do if worn(o):find("std_wall_brick_N_h") then real = real + 1 elseif not worn(o):find("std_wall_brick_N_2") then real = -999 end end
    check(real == 256, "別的 MOD 的牆借滿 256 格以後塗黑，不會搶用中的格子")
    G.remove(b); G.ticks(10)
    check(G.M.worst[b] == nil, "拆掉就不再記著")
end

print("門：借圖塊換貼圖、開關、MOD 的門、車庫門、和 Visible Door Damage 同裝")
do
    local G = boot({})
    local log = {}
    G.env.DDV01 = { Visual = { enabled = true, setEnabled = function(v) G.env.DDV01.Visual.enabled = v; log[#log + 1] = v end } }
    local d = G.put("IsoDoor", "fixtures_doors_01_5", 101, 100, { h = 50 })
    local shut, opened = d.spr, G.env.getSprite("fixtures_doors_01_7")
    local modded = G.put("IsoDoor", "mod_door_1", 102, 100, { h = 50 })
    local g = {}
    for i = 1, 3 do g[i] = G.put("IsoDoor", "walls_garage_01_" .. 2 + i, 104 + i, 100) end
    g[3].h = 30
    for _, sq in pairs(G.squares) do G.fire("LoadGridsquare", sq) end
    G.fire("OnTick")
    check(d.spr == shut and #log == 0, "載入地圖時只登記，選項讀進來之前不畫")
    G.start(); G.ticks(1)
    check(d.spr ~= shut and d.spr.id == shut.id and d.spr.n == shut.n and worn(d) == "", "3D 門換成借來的圖塊、不疊圖，存檔編號不變")
    check(G.borrowed and worn(modded):find("^std_leaf_wood_N_1$") and modded.spr.n == "mod_door_1", "MOD 的門改用平面圖疊破損")
    check(worn(g[1]):find("_2$") and worn(g[2]):find("_2$"), "車庫門一格快破、整排一起")
    local mg = G.put("IsoDoor", "mod_garage_1", 110, 100, { h = 10 })
    G.fire("OnObjectAdded", mg); G.ticks(20)
    check(worn(mg) == "std_wall_plaster_N_2" and mg.spr == G.env.getSprite("mod_garage_1"), "MOD 的車庫門只塗黑，不當成牆去挖洞")
    d.spr = opened; G.ticks(1)
    check(d.spr ~= opened and d.spr.n == opened.n, "開門後下一個 tick 就換成打開的破損樣子")
    local glass = G.put("IsoDoor", "fixtures_doors_01_109", 111, 100, { h = 20 })
    G.fire("OnObjectAdded", glass); G.ticks(20)
    check(worn(glass) == "fixtures_doors_01_109_2", "玻璃拉門關著有裂痕")
    glass.spr = G.env.getSprite("fixtures_doors_01_111"); G.ticks(1)
    check(worn(glass) == "" and glass.spr.n == "fixtures_doors_01_111", "玻璃拉門打開後那裡是空的，不留裂痕")
    d.spr = shut; G.ticks(1); d.h = 100; G.ticks(5)
    check(d.spr == shut, "修好換回原本的門")
    check(#log == 1 and log[1] == false, "門由我們畫時請 VDD 停手一次")
    d.h = 50; G.ticks(5); G.set("doors", false)
    check(d.spr == shut and #log == 2 and log[2] == true, "關掉門的選項：先還原、再還給 VDD")
    G.env.DDV01.Visual.enabled = false; G.set("doors", true); G.set("doors", false)
    check(log[#log] == false, "玩家原本就關著 VDD 的話，不會替他打開")
end

print("從破洞開槍：看得過去的只有破洞的牆和自己蓋的門")
do
    local G = boot({})
    local w = G.put("IsoThumpable", "walls_exterior_wooden_01_25", 101, 100, { h = 41 })
    local orig = w.spr
    G.start(); G.ticks(40)
    check(not G.clear(w) and G.recalcs == 0 and G.lights == 0, "只裂開：過不去，也不叫引擎重算")
    w.h = 40; G.ticks(40)
    local f = w.spr.p.f
    check(G.clear(w) and G.recalcs == 1 and G.lights == 1, "破洞：看得過去，格子重算一次、視野清一次")
    check(f.SpearOnlyAttackThrough and f.exterior and f.WallN, "棍棒過不去、屋裡照樣切低、還是一面牆")
    check(not orig.p.f.transparentN and not orig.p.f.SpearOnlyAttackThrough and not orig.p.f.exterior, "原本的圖塊沒被動到，別的完好的牆不受影響")
    G.ticks(200)
    check(G.recalcs == 1 and G.lights == 1, "沒變化就不再重算")
    w.spr = orig; w.sq:engine(); G.ticks(40)
    check(w.spr ~= orig and G.clear(w), "引擎或別的 MOD 換回原本的牆面，我們換回來後也重新算過")
    w.sq.fire = true; G.ticks(40)
    check(not G.clear(w), "著火時換回原本的牆，過不去")
    w.sq.fire = false; G.ticks(40)
    check(G.clear(w), "火滅了又過得去")
    w.spr = G.env.getSprite("walls_interior_house_01_5"); w.sq:engine(); G.ticks(40)
    check(G.clear(w) and w.spr.n == "walls_interior_house_01_5", "上漆的牆也一樣")
    G.set("walls", false); G.ticks(40)
    check(G.clear(w) and worn(w):find("_h%d"), "關掉牆的外觀：規則不變，打得過去的洞還是看得到")
    w.h = 60; G.ticks(40)
    check(not G.clear(w) and worn(w) == "", "修到只剩裂開：過不去，外觀關著就什麼都不畫")
    w.h = 10; G.ticks(40); G.shoot = false; G.ticks(40)
    check(not G.clear(w) and worn(w) == "" and w.spr == G.env.getSprite("walls_interior_house_01_5"), "中途關掉沙盒選項就還原")
    G.shoot = true; G.ticks(40)
    check(G.clear(w), "中途打開又過得去")
    w.h = 100; G.ticks(40)
    check(not G.clear(w) and w.spr == G.env.getSprite("walls_interior_house_01_5"), "修好就過不去")

    local fence = G.put("IsoThumpable", "fencing_01_57", 103, 100, { h = 10 })
    PROPS.mod_open_wall = { WallN = true, transparentN = true, exterior = true, Material = "Wood" }
    local open = G.put("IsoThumpable", "mod_open_wall", 104, 100, { h = 10 })
    G.ticks(60)
    local n = G.recalcs
    check(open.spr ~= G.env.getSprite("mod_open_wall") and G.clear(open) and not open.spr.p.f.SpearOnlyAttackThrough, "本來就看得透的牆不加任何東西（棍棒照原版）")
    G.shoot = false; G.ticks(60)
    check(G.clear(open) and open.spr.p.f.transparentN and open.spr.p.f.exterior and G.clear(fence) and G.recalcs == n, "關掉沙盒選項，也不會把它原本的旗標拿掉")
    G.shoot = true; G.ticks(60)

    local own = G.put("IsoThumpable", "carpentry_01_57", 101, 103, { h = 20, door = true })
    local map = G.put("IsoDoor", "carpentry_01_57", 103, 103, { h = 20 })
    local glass = G.put("IsoThumpable", "fixtures_doors_01_17", 105, 103, { h = 20, door = true })
    local metal = G.put("IsoThumpable", "fixtures_doors_01_53", 107, 101, { h = 20, door = true })
    G.ticks(120)
    check(G.clear(own) and own.spr.p.f.doorTrans and own.spr.id == G.env.getSprite("carpentry_01_57").id, "自己蓋的門破洞：過得去，編號不變")
    check(G.clear(metal), "自己蓋的金屬門也過得去")
    check(map.spr ~= own.spr and not map.spr.p.f.doorTrans and map.spr.n == own.spr.n and map.spr ~= G.env.getSprite("carpentry_01_57"), "同一種圖塊的地圖門：有破洞的樣子，但還是過不去")
    -- 拿不同的東西打下去：push＝推人
    local function hit(class, weapon, push, x)
        G.fire("OnWeaponSwingHitPoint", { class = "IsoPlayer", isLocalPlayer = function() return class == "me" end, isDoShove = function() return push or false end,
            getX = function() return x or 101.5 end, getY = function() return 101.05 end, getZ = function() return 0 end }, { canAttackPierceTransparentWall = function() return weapon == "gun" end })
    end
    w.h = 10
    local far = G.put("IsoThumpable", "walls_exterior_wooden_01_25", 111, 100, { h = 10 })
    G.ticks(120)
    hit("me", "gun")
    check(G.clear(own) and G.clear(w), "開槍時洞還在")
    hit("other", "bat")
    check(G.clear(own) and G.clear(w), "別人揮棍棒不影響這台")
    n = G.recalcs
    hit("me", "bat")
    check(not G.clear(own) and G.clear(glass), "自己揮棍棒：那一刻門當作沒有洞；本來就有玻璃的門不動")
    check(G.sealed(w) and G.clear(far) and w.spr.p.f.transparentN, "近處的破牆也一樣（退一步、隔著中間那格打也過不去），遠處的牆和共用的圖塊不動")
    local edge = G.put("IsoThumpable", "walls_exterior_wooden_01_24", 109, 101, { h = 10, north = false })
    G.ticks(120)
    local was = G.clear(edge)
    hit("me", "bat", false, 106.99)
    check(was and G.sealed(edge), "站在格子邊緣，往東兩格多的破牆也收起來")
    n = G.recalcs
    hit("me", "bat")
    hit("me", "gun")
    check(G.clear(own) and G.clear(w), "分割畫面：同一個 tick 裡前一位揮棍棒，後一位開槍照樣打得過去")
    hit("me", "gun", true)
    check(not G.clear(own) and G.sealed(w), "手上拿著槍推人，也過不去")
    G.ticks(1)
    check(G.clear(own) and G.clear(w) and G.recalcs == n, "下一個 tick 放回來，不必整格重算")
    G.fire("GrappleGrabCollisionCheck", { class = "IsoPlayer", isLocalPlayer = function() return true end, getX = function() return 101.5 end, getY = function() return 100.5 end, getZ = function() return 0 end }, {})
    check(not G.clear(own) and G.sealed(w), "抓人不管手上拿什麼都過不去")
    G.shoot = false; G.ticks(120)
    check(not own.spr.p.f.doorTrans and not G.clear(own), "剛好在揮的時候關掉沙盒選項，也不會把洞放回來")
    G.shoot = true; G.ticks(120)
    check(G.clear(own) and G.clear(w), "再打開又過得去")
    own.spr = G.env.getSprite("carpentry_01_59"); own.sq:engine(); G.ticks(1)
    check(own.spr.p.f.doorTrans and own.spr.n == "carpentry_01_59", "打開門，馬上換成打開的破洞樣子")
    G.set("doors", false); G.ticks(60)
    check(own.spr.p.f.doorTrans and map.spr == G.env.getSprite("carpentry_01_57"), "關掉門的外觀：自己蓋的門還看得到洞，地圖門還原")
    local swapped = G.put("IsoThumpable", "mod_door_1", 107, 103, { h = 20, door = true })
    G.ticks(120)
    check(not G.clear(swapped), "MOD 的平面門沒有挖空")
    swapped.spr = G.env.getSprite("carpentry_01_57"); G.ticks(120)
    check(G.clear(swapped), "別的 MOD 把它換成有挖空的門：關掉外觀的人也照現在的樣子算")

    -- 朝西的，和同一格的兩面牆
    local wd = G.put("IsoThumpable", "carpentry_01_56", 101, 106, { h = 20, door = true, north = false })
    local cn = G.put("IsoThumpable", "walls_exterior_wooden_01_25", 103, 106, { h = 20 })
    local cw = G.put("IsoThumpable", "walls_exterior_wooden_01_24", 103, 106, { h = 60, north = false })
    G.ticks(120)
    check(G.clear(wd), "朝西的門破洞：過得去")
    check(G.clear(cn) and not G.clear(cw), "同一格兩面牆，只有破洞的那面過得去")
    cw.h = 20; G.ticks(120)
    check(G.clear(cn) and G.clear(cw) and cw.spr.p.f.transparentW and not cw.spr.p.f.transparentN, "朝西的牆破洞：過得去")
    G.shoot = false; G.ticks(120)
    check(not G.clear(cn) and not G.clear(cw), "關掉沙盒選項：兩面都過不去")
    G.set("walls", true)
    local corners = {} -- 三組：不管巡到哪裡，總有一組是北牆先看
    for i = 1, 3 do
        corners[i] = { G.put("IsoThumpable", "walls_exterior_wooden_01_25", 103 + i * 2, 109, { h = 20 }), G.put("IsoThumpable", "walls_exterior_wooden_01_24", 103 + i * 2, 109, { h = 20, north = false }) }
    end
    G.ticks(120)
    G.shoot = true
    for _, c in ipairs(corners) do c[2].h = 100 end
    G.ticks(120)
    local right = 0
    for _, c in ipairs(corners) do if G.clear(c[1]) and not G.clear(c[2]) then right = right + 1 end end
    check(right == 3, "打開選項的同時西牆剛好修好：同一格的北牆先重算，也不會讓西牆留著洞（" .. right .. "/3）")
end

print("中途切沙盒選項：第一個 tick 就全部換完，不等輪到")
do
    local G = boot({})
    local all = {}
    for i = 0, 299 do
        all[#all + 1] = G.put("IsoThumpable", "walls_exterior_wooden_01_25", 300 + i % 30, 200 + i // 30, { h = 10 })
        G.fire("OnObjectAdded", all[#all])
    end
    local function count(f) local n = 0; for _, o in ipairs(all) do if f(o) then n = n + 1 end end; return n end
    G.start(); G.ticks(40)
    local before = count(G.clear)
    G.shoot = false; G.ticks(1)
    local shut = count(G.sealed)
    G.shoot = true; G.ticks(1)
    check(before == 300 and shut == 300 and count(G.clear) == 300, "300 面破牆：關掉的那個 tick 全部擋住（" .. shut .. "），打開的那個 tick 全部過得去（" .. count(G.clear) .. "）")
end

print("多人：伺服器那份的洞（殭屍歸別人的電腦管時，看不看得到你由伺服器決定）")
do
    -- 同一批東西，單機（客戶端程式）和伺服器各放一份，過不過得去要一樣
    local function world(opt)
        local G = boot(opt)
        G.all = {}
        local function put(kind, tile, more)
            local n = #G.all
            G.all[n + 1] = G.put(kind, tile, 93 + n % 5 * 3, 93 + n // 5 * 3, more)
            G.fire("OnObjectAdded", G.all[n + 1])
        end
        for _, h in ipairs({ 41, 40 }) do
            for _, t in ipairs({ "walls_exterior_wooden_01_25", "carpentry_02_81", "walls_interior_house_01_1", "fencing_01_57", "walls_exterior_wooden_01_33", "mod_open_wall" }) do put("IsoThumpable", t, { h = h }) end
            put("IsoThumpable", "walls_exterior_wooden_01_24", { h = h, north = false })
            for _, t in ipairs({ "carpentry_01_57", "fixtures_doors_01_53", "fixtures_doors_01_17", "mod_door_1", "fixtures_doors_fences_01_104" }) do put("IsoThumpable", t, { h = h, door = true, mates = {} }) end
            put("IsoDoor", "carpentry_01_57", { h = h })
        end
        return G
    end
    local C, me = world({}), { getX = function() return 85.5 end, getY = function() return 100.5 end, getZ = function() return 0 end, isDead = function() return false end, isInvisible = function() return false end, isGhostMode = function() return false end, getCurrentBuildingDef = function() end } -- 離東西 8～20 格：殭屍最遠看 20 格
    local S = world({ server = true, online = { me } })
    C.start()
    local function compare(text, ticks)
        C.ticks(120); S.ticks(ticks or 45)
        local bad, holes = {}, 0
        for i, o in ipairs(C.all) do
            if C.clear(o) then holes = holes + 1 end
            if C.clear(o) ~= S.clear(S.all[i]) then bad[#bad + 1] = o.spr.n .. "@" .. o.h end
        end
        check(#bad == 0, text .. "：和客戶端一樣（" .. #C.all .. " 件裡 " .. holes .. " 件過得去" .. (#bad > 0 and "，不一樣的：" .. table.concat(bad, " ") or "") .. "）")
        return holes
    end
    check(compare("剩四成") > 6, "真的有東西過得去")
    local function find(G, tile, kind) for _, o in ipairs(G.all) do if o.h == 40 and o.spr.n == tile and o.class == (kind or "IsoThumpable") then return o end end end
    local W, P, D = "walls_exterior_wooden_01_25", "carpentry_02_81", "carpentry_01_57"
    local w, d = find(S, W), find(S, D)
    local touched = {}
    for _, o in ipairs({ find(S, "fencing_01_57"), find(S, "mod_open_wall"), find(S, "fixtures_doors_01_17"), find(S, "mod_door_1"), find(S, "fixtures_doors_fences_01_104"), find(S, D, "IsoDoor") }) do
        if o.spr ~= S.env.getSprite(o.spr.n) then touched[#touched + 1] = o.spr.n end
    end
    check(#touched == 0, "伺服器：本來就看得透的、沒有挖空的、地圖上的門都不動" .. table.concat(touched, " "))
    local tile = S.env.getSprite(W)
    check(w.spr ~= tile and w.spr.id == tile.id and w.spr.n == tile.n and w.spr.p.keys and not tile.p.f.transparentN, "伺服器：編號、名字和原本一樣（存檔不變），原本的圖塊沒被動到")
    local slots, bad = { [W] = "abouttobreak_wall_01_", [P] = "abouttobreak_wall_01_", walls_interior_house_01_1 = "abouttobreak_n_01_", [D] = "abouttobreak_door_0" }, {}
    for t, pre in pairs(slots) do if not S.slots[find(S, t).spr]:find("^" .. pre) then bad[#bad + 1] = t end end
    check(#bad == 0, "伺服器：借的是標好方向的空圖塊，引擎拆牆、燒牆時還認得它是牆" .. table.concat(bad, " "))
    check(#S.sent == 0, "伺服器不為這個送封包")
    local n = S.recalcs
    S.ticks(60)
    check(S.recalcs == n, "沒變化就不再重算")
    for _, G in ipairs({ C, S }) do find(G, W).sq.fire = true end
    S.ticks(1)
    check(w.spr == tile and not S.clear(w), "伺服器：著火的那個 tick 就換回原本的牆，燒成的焦圖才對")
    compare("著火")
    for _, G in ipairs({ C, S }) do find(G, W).sq.fire = false; find(G, P).h = 100 end
    compare("火滅了、另一面修好")
    d.spr = S.env.getSprite("carpentry_01_59"); S.ticks(1)
    check(d.spr.n == "carpentry_01_59" and d.spr.p.f.doorTrans, "伺服器：開門後下一個 tick 換成打開那張的複本")
    d.spr = S.env.getSprite("carpentry_01_57")
    for _, G in ipairs({ C, S }) do G.shoot = false end
    S.ticks(1)
    compare("關掉沙盒選項", 1)
    local left = 0
    for _, o in ipairs(S.all) do if o.spr ~= S.env.getSprite(o.spr.n) then left = left + 1 end end
    check(left == 0, "關掉後伺服器全部用回原本的圖塊")
    for _, G in ipairs({ C, S }) do G.shoot = true end
    compare("再打開")
    local gone = find(S, "walls_interior_house_01_1")
    local kept = gone.spr
    S.remove(gone); gone.h = 100; S.ticks(45)
    check(gone.spr == kept and kept ~= S.env.getSprite(kept.n), "拆掉的不再碰（那一格可能已經換成別的座標）")
    -- 整塊地離場：chunk 先斷開，格子裡的東西晚一點才清掉（ServerMap.java:997），這中間切選項也不能碰
    for who, G in pairs({ ["客戶端"] = C, ["伺服器"] = S }) do
        local o = find(G, W)
        local hole = o.spr
        o.sq.gone, G.shoot = true, false
        G.ticks(45)
        check(hole ~= G.env.getSprite(W) and o.spr == hole and not G.clear(find(G, D)), who .. "：離場中的牆不碰，其他的照換")
    end
end

-- 一棟 4×4 的房子（100～103），中間 x＝102 有一道隔間；skin＝外牆材質，門在南邊 x＝100
local function house(G, skin, partition)
    local def = class("BuildingDef", { isFullyStreamedIn = function(s) return s.ready end, getRooms = function(s) return List{ a = s.rooms } end })({ ready = true, rooms = {} })
    for i = 0, 1 do
        local rect = class("RoomRect", { getX = function() return 100 + 2 * i end, getX2 = function() return 102 + 2 * i end, getY = function() return 100 end, getY2 = function() return 104 end })({})
        local room = class("RoomDef", { getZ = function() return 0 end, isEmptyOutside = function() return false end, getRects = function() return List{ a = { rect } } end })({ def = def })
        def.rooms[i + 1] = room
        for x = 100 + 2 * i, 101 + 2 * i do for y = 100, 103 do G.square(x, y).room = room end end
    end
    for x = 98, 114 do for y = 98, 114 do G.square(x, y) end end
    G.wall = {}
    for i = 100, 103 do
        G.wall["n" .. i] = G.put("IsoObject", "map_plaster_N", i, 100) -- 北邊、西邊畫的是屋裡那面
        G.wall["w" .. i] = G.put("IsoObject", "map_plaster_W", 100, i, { north = false })
        G.wall["s" .. i] = G.put("IsoObject", i == 100 and "map_frame_N" or "map_" .. skin .. "_N", i, 104)
        G.wall["e" .. i] = G.put("IsoObject", "map_" .. skin .. "_W", 104, i, { north = false })
        G.wall["p" .. i] = G.put("IsoObject", partition or "map_plaster_W", 102, i, { north = false })
    end
    G.put("IsoDoor", "fixtures_doors_01_5", 100, 104)
    G.you = class("IsoPlayer", { getOnlineID = function() return 1 end, getX = function(s) return s.x end, getY = function(s) return s.y end, getZ = function() return 0 end, getCurrentBuildingDef = function(s) return rawget(s, "def") end, isDead = function(s) return s.dead end,
        isInvisible = function(s) return s.hidden end, isGhostMode = function(s) return s.ghost end, hasTimedActions = function(s) return s.working end })({ class = "IsoPlayer", x = 102.5, y = 101.5, def = def, dead = false, hidden = false, ghost = false, working = false })
    return def
end
local function chaser(G, x, y, target)
    local z = class("IsoZombie", { getX = function(s) return s.x end, getY = function(s) return s.y end, getZ = function(s) return s.z end, isDead = function(s) return s.dead end,
        getTarget = function(s) G.looks = (G.looks or 0) + 1; return rawget(s, "target") end, getThumpTarget = function(s) return rawget(s, "thump") end, setAlphaAndTarget = function() end,
        CanSee = function(s, p) assert(p.class == "IsoPlayer"); return s.sees end, getCurrentSquare = function(s) return rawget(s, "at") or G.square(math.floor(s.x), math.floor(s.y)) end,
        getRealState = function(s) return G.env.isServer() and s.state or "idle" end, getCurrentActionContextStateName = function(s) return s.state end -- 單機沒有人更新 realState
    })({ class = "IsoZombie", x = x, y = y, z = 0, dead = false, state = "pathfind", target = target, sees = true })
    table.insert(G.horde, z)
    table.insert(G.square(math.floor(x), math.floor(y)).moving, z)
    return z
end
local function swapped(G) -- 換掉了哪幾面
    local out = {}
    for k, w in pairs(G.wall) do if w:getObjectIndex() < 0 then out[#out + 1] = k end end
    table.sort(out)
    return table.concat(out, " ")
end
local OPT = "MinidoracatAboutToBreak."

print("自己蓋的磚、石、金屬牆打不壞（單機和伺服器）")
for who, opt in pairs({ ["單機"] = {}, ["伺服器"] = { server = true } }) do
    local G = boot(opt)
    if not opt.server then G.start() end
    local function put(tile, x, y, entity, more)
        local o = G.put("IsoThumpable", tile, x, y, more)
        o.h, o.entity = o.h == 100 and 50 or o.h, entity
        return o
    end
    chaser(G, 100.5, 100.5); chaser(G, 105.5, 105.5) -- 沒有目標也算：正在敲的不一定還看得到人
    local brick, stone, metal = put("map_brick_N", 100, 100, "BrickWallLvl1"), put("map_stone_N", 100, 101, "StoneWall"), put("map_metal_W", 101, 100, "MetalWallLvl2", { north = false })
    local painted, frame, modded = put("map_plaster_N", 105, 105, "BrickWallLvl2"), put("map_frame_N", 105, 106, "MetalWindowFrameLvl1"), put("map_brick_W", 106, 105, nil, { north = false })
    local wood, plaster = put("map_wood_N", 100, 100, "WoodenWallLvl3"), put("map_plaster_W", 100, 100, "WoodenWallLvl2", { north = false })
    local door, fence = put("fixtures_doors_01_5", 100, 101, "MetalDoorLvl1", { door = true }), put("fencing_01_57", 105, 105, "MetalFence")
    local named, low = put("map_brick_N", 101, 101, "MetalWallGate", { door = true }), put("map_railing_N", 100, 102, "BrickWallLow")
    chaser(G, 100.5, 101.5)
    local bones, gate, garage = put("map_metal_N", 100, 101, "MetalWallFrame"), put("map_railing_N", 101, 100), put("map_metal_N", 105, 105, nil, { door = true })
    local far, little = put("map_brick_N", 102, 100, "BrickWallLvl1"), put("map_brick_W", 105, 105, "BrickWallLvl1", { north = false, h = 91 })
    G.ticks(140)
    check(brick.h == 100 and stone.h == 100 and metal.h == 100, who .. "：磚、石、金屬牆，兩秒內補滿")
    check(painted.h == 100 and frame.h == 100 and modded.h == 100, who .. "：抹灰上漆的磚牆、金屬窗框、別的 MOD 的磚牆也算")
    check(wood.h == 50 and plaster.h == 50 and door.h == 50 and fence.h == 50, who .. "：木牆、抹灰的木牆、門、圍籬照樣會壞")
    check(bones.h == 50 and gate.h == 50 and garage.h == 50, who .. "：還沒釘板子的金屬骨架、有標材質的矮柵欄和金屬車庫門，也照樣會壞")
    check(named.h == 50 and low.h == 50, who .. "：名稱像磚牆、金屬牆，其實是門或柵欄的，也照樣會壞")
    check(far.h == 50 and little.h == 91, who .. "：旁邊沒有殭屍的不動；只掉一點的先不補，少送封包")
    local slant, hitter = put("map_brick_N", 121, 121, "BrickWallLvl1"), chaser(G, 120.9, 120.6)
    hitter.state = "thump"
    if opt.server then hitter.at = slant.sq else hitter.thump = slant end -- 伺服器上沒有目標，但登記在牆那一格
    G.ticks(140)
    check(slant.h == 100, who .. "：斜著敲、牆在對角那一格的，也補")
    brick.sets = 0; G.ticks(300)
    check(brick.sets == 0, who .. "：滿血就不再寫")
    brick.h, G.speed = 50, 40; G.ticks(12)
    check(brick.h == 100, who .. "：快轉 40 倍，照遊戲裡的時間補（真實時間 0.2 秒）")
    brick.h, G.speed = 50, 130; G.ticks(1)
    check(brick.h == 100, who .. "：大家都在睡覺，一個 tick 就過了兩秒，也來得及補")
    G.speed = nil
    G[OPT .. "HardWalls"] = false; brick.h = 50; G.ticks(300)
    check(brick.h == 50, who .. "：關掉選項就照原版會破")
    local weak = put("map_brick_N", 110, 110, "BrickWallLvl1", { h = 9 })
    G.fire("LoadGridsquare", weak.sq)
    G[OPT .. "HardWalls"], G["ZombieLore.ThumpOnConstruction"] = true, false
    G.fire("LoadGridsquare", weak.sq)
    check(weak.h == 9, who .. "：選項關著，或原版設成殭屍不敲自己蓋的東西，讀進來的都不補")
    G[OPT .. "HardWalls"], G["ZombieLore.ThumpOnConstruction"] = false, true
    for _ = 1, 9 do chaser(G, 90.5, 90.5) end
    G[OPT .. "HardWalls"] = true; G.ticks(1)
    G[OPT .. "HardWalls"], G[OPT .. "MapWalls"] = false, 1; G.ticks(1) -- 兩個都關過，再打開
    brick.h, wood.h = 1, 1; G[OPT .. "HardWalls"], G[OPT .. "MapWalls"] = true, 2; G.ticks(1)
    check(brick.h == 100 and wood.h == 1, who .. "：剛打開選項，下一個 tick 就把只剩一滴的先補起來")
    local cracked = put("map_brick_W", 110, 110, "BrickWallLvl1", { north = false, h = 11 })
    G.fire("LoadGridsquare", weak.sq)
    check(weak.h == 100 and cracked.h == 11, who .. "：讀進來就快倒的馬上補；還撐得住的等旁邊有殭屍再說")
end

print("地圖上原本的牆：哪些打得壞、什麼時候開始敲")
do
    local function siege(skin, set, zombies, more, server)
        local G = boot({ server = server })
        house(G, skin, more and more.partition)
        for k, v in pairs(set or {}) do G[k == "lore" and "ZombieLore.ThumpOnConstruction" or OPT .. k] = v end
        G.zs = {}
        for i, p in ipairs(zombies) do G.zs[i] = chaser(G, p[1], p[2]) end -- 平常看不到屋裡的人，沒有目標
        if more and more.with then more.with(G) end
        if not server then G.start() end
        for _ = 1, more and more.secs or 16 do -- 卡住 10 秒才算；實際看到的是第 5 輪，最晚 12 秒
            G.ticks(60)
            if more and more.each then more.each(G) end
        end
        return G, swapped(G)
    end
    local SOUTH, INSIDE = { { 102.3, 104.4 }, { 102.6, 104.4 }, { 102.5, 104.6 } }, { { 101.6, 101.3 }, { 101.6, 101.5 }, { 101.5, 101.6 } }
    local G, got = siege("wood", nil, SOUTH, { with = function(G)
        local w = G.wall.s102
        w.att, w.over, w.tint = { G.env.getSprite("grime_1") }, G.env.getSprite("paper_1"), "red"
        G.me[0].x, G.me[0].y = 70, 70 -- 看畫面的人離得遠，不會自己掃到這一帶
        G.lampN, G.lampS, G.lampW = G.put("IsoObject", "map_lamp_N", 102, 104), G.put("IsoObject", "map_lamp_S", 102, 103), G.put("IsoObject", "map_lamp_W", 102, 104)
    end })
    check(got == "s102", "預設：木造房子，三隻卡在牆邊就換那一面（換了：" .. got .. "）")
    local t, old = G.square(102, 104).objs[1], G.wall.s102
    check(t.class == "IsoThumpable" and t.spr == old.spr and t.north and t.h == 500, "換成同一張圖、同一個位置、血量 500")
    check(#t.att == 1 and t.att[1].n == "grime_1" and t.over.n == "paper_1" and #old.att == 0, "髒污和壁紙跟著搬，舊牆不再握著（回收時會清空）")
    t.h = 30; G.ticks(60)
    check(t.spr ~= old.spr, "離玩家很遠也一樣：換好就開始看血量，快破時真的有洞")
    t.h = 500; G.ticks(60)
    check(t.tint == "red" and rawget(t, "ink") == nil and t.special and #G.square(102, 104).objs == 3, "上的顏色跟著搬；登記成殭屍敲得到的東西；舊牆不在了")
    t.h = 100; G.ticks(140)
    check(t.h == 100, "換過的地圖牆不會被當成磚牆補血")
    G.fire("OnDestroyIsoThumpable", t)
    check(G.lampN:getObjectIndex() < 0 and G.lampS:getObjectIndex() < 0 and G.lampN.dumped and G.lampW:getObjectIndex() >= 0, "牆倒了，掛在兩面的燈一起拿掉；掛在西牆的留著")
    local own = G.put("IsoThumpable", "walls_exterior_wooden_01_25", 110, 110)
    local keep = G.put("IsoObject", "map_lamp_N", 110, 110)
    G.fire("OnDestroyIsoThumpable", own)
    check(keep:getObjectIndex() >= 0, "自己蓋的牆倒了照原版，不多動")

    local function case(want, text, ...) local _, g = siege(...); check(g == want, text .. "（換了：" .. (g == "" and "無" or g) .. "）") end
    case("s102", "伺服器也一樣", "wood", nil, SOUTH, nil, true)
    local function heading(sq) return function(G) for i, z in ipairs(G.zs) do z.at = G.square(sq[1], sq[2]); G.square(102, 104).moving[i], G.square(102, 105).moving[i] = nil, nil; table.insert(z.at.moving, z) end end end
    case("s102", "伺服器把殭屍登記在牠要去的那一格，照真正站的地方算", "wood", nil, SOUTH, { with = heading({ 102, 101 }) }, true)
    case("", "登記在同一格、其實站得很散的，不算擠", "wood", nil, { SOUTH[1], { 98.5, 104.4 }, { 107.5, 104.4 } }, { with = heading({ 102, 104 }) }, true)
    case("s102", "實木板牆也算木造", "board", nil, SOUTH)
    case("", "磚房的外牆不會破", "brick", { MapWalls = 3, MapWallsWhen = 2 }, SOUTH)
    case("", "磚房的北面外牆，圖是屋裡的石膏面，也不會被當成隔間", "brick", { MapWalls = 3, MapWallsWhen = 2 }, { { 102.5, 99.5 } })
    case("n102", "木造房子的北面外牆，照南面、東面認得出是木造", "wood", { MapWallsWhen = 2 }, { { 102.5, 99.5 } })
    case("", "外牆是灰泥的房子不算木造，外牆也不是隔間", "plaster", { MapWalls = 3, MapWallsWhen = 2 }, SOUTH)
    case("", "有一面不是木頭就不算木造", "wood", nil, SOUTH, { with = function(G) G.wall.e103.spr = G.env.getSprite("map_brick_W") end })
    case("", "選「都打不壞」就不換", "wood", { MapWalls = 1, MapWallsWhen = 2 }, SOUTH)
    case("", "原版設成殭屍不敲自己蓋的東西，也不換", "wood", { lore = false }, SOUTH)
    case("", "磚房的隔間：預設不換", "brick", nil, INSIDE)
    case("p101", "磚房的隔間：選了室內隔間才換", "brick", { MapWalls = 3 }, INSIDE)
    case("p101", "木造房子的隔間，預設就算", "wood", nil, INSIDE)
    case("p101", "貼過壁紙的沒標材質，也認得", "wood", nil, INSIDE, { partition = "map_paper_W" })
    case("", "磚砌的隔間不換", "brick", { MapWalls = 3 }, INSIDE, { partition = "map_brick_W" })
    case("", "廁所隔板沒有裂痕圖，不換", "wood", nil, INSIDE, { partition = "fixtures_bathroom_01_40" })
    case("", "疊了兩面牆的那一邊不換", "wood", nil, INSIDE, { with = function(G) G.wall.p101b = G.put("IsoObject", "map_plaster_W", 102, 101, { north = false }) end })
    case("", "屋頂側牆沒有裂痕圖，不換", "wood", nil, SOUTH, { with = function(G) G.wall.s102.spr = G.env.getSprite("walls_exterior_roofs_03_1") end })
    case("", "別的 MOD 在牆上記了東西，不換", "wood", nil, SOUTH, { with = function(G) G.wall.s102.md = { TheirKey = 1 } end })
    case("", "裡面裝了東西的牆，不換", "wood", nil, SOUTH, { with = function(G) G.wall.s102.boxes = 1 end })
    case("", "圖塊沒有名字，不換（引擎會換成透明的）", "wood", nil, SOUTH, { with = function(G) local s = G.wall.s102.spr; G.wall.s102.spr = setmetatable({ getName = function() return "" end }, { __index = s }) end })
    case("", "地下室不換", "wood", nil, SOUTH, { with = function(G) G.floors = { [-1] = G.squares }; for _, z in ipairs(G.zs) do z.z = -1 end end })
    case("", "二樓外牆是磚的，不算木造", "wood", nil, SOUTH, { with = function(G)
        local up = G.square(202, 204) -- 樓上那一格放在別處，只給 z＝1 查
        G.put("IsoObject", "map_brick_N", 202, 204)
        G.floors = { [1] = { ["102,104"] = up } }
        local rect = G.you.def.rooms[2]:getRects():get(0)
        G.you.def.rooms[3] = setmetatable({ getZ = function() return 1 end, getRects = function() return { size = function() return 1 end, get = function() return rect end } end }, { __index = G.you.def.rooms[1] })
    end })
    case("s102", "玩家在木屋外牆補了一面磚牆，還是木造", "wood", nil, SOUTH, { with = function(G) G.remove(G.wall.e103); G.wall.e103 = nil; G.put("IsoThumpable", "map_brick_W", 104, 103, { north = false }) end })
    case("s102", "木造房子旁邊接著金屬柵欄，還是木造", "wood", nil, SOUTH, { with = function(G) G.put("IsoObject", "map_railing_N", 103, 104) end })
    for _, west in ipairs({ true, false }) do -- 人在東邊那棟、在西邊那棟
        case("", "兩棟磚房共用的牆，兩邊都是室內，也不是隔間（隔壁棟在" .. (west and "西" or "東") .. "邊）", "brick", { MapWalls = 3 }, INSIDE, { with = function(G)
            local next = setmetatable({}, { __index = G.you.def })
            for x = west and 100 or 102, west and 101 or 103 do for y = 100, 103 do G.square(x, y).room = setmetatable({ def = next }, { __index = G.you.def.rooms[1] }) end end
            if west then return end
            G.you.x = 100.5
            for _, z in ipairs(G.zs) do
                table.remove(G.square(math.floor(z.x), math.floor(z.y)).moving, 1)
                z.x = z.x + 1
                table.insert(G.square(math.floor(z.x), math.floor(z.y)).moving, z)
            end
        end })
    end
    case("", "只有兩隻不算擠", "wood", nil, { SOUTH[1], SOUTH[2] })
    case("", "兩隻卡住、一隻在敲門窗，也不算擠", "wood", nil, SOUTH, { with = function(G) G.zs[3].thump = { getSquare = function() end } end })
    case("", "兩隻卡住、第三隻只是路過，也不算擠", "wood", nil, SOUTH, { each = function(G) local z = G.zs[3]; z.n = (rawget(z, "n") or 0) + 1; z.x, z.y = z.n % 3 == 0 and 102.9 or 102.1, z.n % 3 == 1 and 104.9 or 104.1 end })
    case("", "卡不到十秒還不算，先讓牠們找門窗", "wood", nil, SOUTH, { secs = 8 })
    case("", "有人正在旁邊上漆，先不換", "wood", nil, SOUTH, { with = function(G) G.you.y, G.you.working = 103.3, true end })
    case("", "屋裡有人躲，另一個人在屋外的牆邊上漆，也先不換", "wood", nil, SOUTH, { with = function(G)
        local out = setmetatable({ y = 105.5, working = true }, { __index = G.you, __newindex = rawset })
        out.getCurrentBuildingDef = function() end
        G.env.IsoPlayer.getPlayers = function() return { size = function() return 2 end, get = function(_, i) return i == 0 and G.you or out end } end
    end })
    case("s102", "正在做事的人離得遠，照換", "wood", nil, SOUTH, { with = function(G) G.you.working = true; G.you.y = 100.5 end })
    case("", "一隻卡住、兩隻在旁邊發呆，不算擠", "wood", nil, SOUTH, { with = function(G) G.zs[2].state, G.zs[3].state = "idle", "idle" end })
    case("", "三隻本來都在發呆，剛開始要進來，重新算", "wood", nil, SOUTH, { each = function(G) G.n = (rawget(G, "n") or 0) + 1; for _, z in ipairs(G.zs) do z.state = G.n < 11 and "idle" or "pathfind" end end })
    case("", "剛敲完窗戶轉過來的，重新算", "wood", nil, SOUTH, { each = function(G) G.n = (rawget(G, "n") or 0) + 1; for _, z in ipairs(G.zs) do z.state = G.n < 11 and "thump" or "pathfind" end end })
    case("", "敲了幾下、窗戶破了，重新算", "wood", nil, SOUTH, { each = function(G) G.n = (rawget(G, "n") or 0) + 1; for _, z in ipairs(G.zs) do z.state = G.n > 5 and G.n < 10 and "thump" or "pathfind" end end })
    case("", "隔壁兩隻剛找到窗戶敲，剩一隻不算擠", "wood", nil, SOUTH, { each = function(G) G.n = (rawget(G, "n") or 0) + 1; if G.n > 10 then G.zs[2].state, G.zs[3].state = "thump", "thump" end end })
    case("", "兩隻在牆外、一隻在牆內，不算擠在同一邊", "wood", nil, { SOUTH[1], SOUTH[2], { 102.5, 103.6 } })
    case("", "其中兩隻剛好發呆滿四輪，不算擠", "wood", nil, SOUTH, { each = function(G) G.n = (rawget(G, "n") or 0) + 1; if G.n >= 5 then G.zs[2].state, G.zs[3].state = "idle", "idle" end end })
    case("", "其中兩隻剛走開，不算擠", "wood", nil, SOUTH, { each = function(G) G.n = (rawget(G, "n") or 0) + 1; if G.n == 11 then G.zs[2].y, G.zs[3].y = 105.3, 105.5 end end })
    case("", "其中兩隻往旁邊挪了一點點，已經不在隔壁格", "wood", nil, { { 102.45, 104.4 }, { 103.8, 104.4 }, { 103.9, 104.4 } }, { each = function(G) G.n = (rawget(G, "n") or 0) + 1; if G.n == 11 then G.zs[2].x, G.zs[3].x = 104.1, 104.2 end end, secs = 12 })
    case("", "其中兩隻剛換到樓上", "wood", nil, SOUTH, { each = function(G) G.n = (rawget(G, "n") or 0) + 1; if G.n == 11 then G.zs[2].z, G.zs[3].z = 1, 1 end end })
    case("s102", "卡住的偶爾愣一下，還是算", "wood", nil, SOUTH, { each = function(G) G.n = (rawget(G, "n") or 0) + 1; for i, z in ipairs(G.zs) do z.state = (G.n + i) % 5 == 0 and "idle" or "pathfind" end end })
    case("", "還走得動就不算卡住", "wood", nil, SOUTH, { each = function(G) for _, z in ipairs(G.zs) do z.x = z.x + 0.7 end end })
    case("", "已經在敲門窗的不算（單機）", "wood", nil, SOUTH, { with = function(G) for _, z in ipairs(G.zs) do z.thump = { getSquare = function() end } end end })
    case("", "已經在敲門窗的不算（伺服器只看得到狀態）", "wood", nil, SOUTH, { with = function(G) for _, z in ipairs(G.zs) do z.state = "thump" end end }, true)
    case("", "前面是門就不換牆", "wood", { MapWallsWhen = 2 }, { { 100.4, 104.4 }, { 100.5, 104.5 }, { 100.6, 104.6 } }, { with = function(G) G.you.x = 100.5 end })
    case("", "站在離牆三格外不算擠在牆邊", "wood", nil, { { 102.5, 107.3 }, { 102.4, 107.5 }, { 102.6, 107.5 } })
    case("s102", "還記得人的，朝那個人的方向找", "wood", nil, SOUTH, { with = function(G) for _, z in ipairs(G.zs) do z.target = G.you end end })
    case("", "追的人在屋外，就不拿屋裡別人的牆出氣", "wood", { MapWallsWhen = 2 }, SOUTH, { with = function(G) for _, z in ipairs(G.zs) do z.target = {} end end })
    case("", "站在旁邊發呆的不算，沒有要進來", "wood", nil, SOUTH, { with = function(G) for _, z in ipairs(G.zs) do z.state = "idle" end end })
    case("", "發呆的不算（伺服器）", "wood", { MapWallsWhen = 2 }, SOUTH, { with = function(G) for _, z in ipairs(G.zs) do z.state = "idle" end end }, true)
    case("", "隱身的管理員不算", "wood", nil, SOUTH, { with = function(G) G.you.hidden = true end })
    case("", "幽靈模式的管理員不算（伺服器）", "wood", nil, SOUTH, { with = function(G) G.you.ghost = true end }, true)
    case("", "人已經死了", "wood", { MapWallsWhen = 2 }, SOUTH, { with = function(G) G.you.dead = true end })
    case("", "離屋裡的人 20 格以上，不知道牠要去哪", "wood", { MapWallsWhen = 2 }, SOUTH, { with = function(G) G.you.y = 80 end })
    case("", "人不在這一棟", "wood", { MapWallsWhen = 2 }, SOUTH, { with = function(G) G.you.def = {} end })
    case("", "人在屋外", "wood", { MapWallsWhen = 2 }, SOUTH, { with = function(G) G.you.def = nil end })
    case("", "整棟還沒載入完，先不判斷", "wood", { MapWallsWhen = 2 }, SOUTH, { with = function(G) G.you.def.ready = false end })
    case("", "轉角那一格不換", "wood", { MapWallsWhen = 2 }, SOUTH, { with = function(G) G.wall.s102.spr = G.env.getSprite("map_corner") end })
    local function seen(G) for _, z in ipairs(G.zs) do z.target = G.you end end
    local function walk(d) return function(G) G.zs[1].y = G.zs[1].y + d end end
    case("", "前面是轉角，也不會去換後面那道隔間", "wood", { MapWallsWhen = 2 }, { { 105.5, 101.5 } }, { with = function(G) seen(G); G.you.x = 100.5; G.wall.e101.spr = G.env.getSprite("map_corner") end })
    case("s102", "主動敲近的牆：看得到人，一隻、離牆七格就換", "wood", { MapWallsWhen = 2 }, { { 102.5, 111.5 } }, { with = seen })
    case("s102", "主動敲近的牆：看不到人，但越走越近", "wood", { MapWallsWhen = 2 }, { { 102.5, 112.9 } }, { each = walk(-0.35), secs = 10 })
    case("", "主動敲近的牆：往別處走的不算", "wood", { MapWallsWhen = 2 }, { { 102.5, 105.5 } }, { each = walk(0.4) })
    case("", "主動敲近的牆：貼著牆往別處走，也不算", "wood", { MapWallsWhen = 2 }, { { 102.5, 104.4 } }, { each = walk(0.7) })
    case("", "主動敲近的牆：已經在屋裡、正離開那個人的，不算", "wood", { MapWallsWhen = 2 }, { { 102.5, 102.6 } }, { each = walk(0.3), secs = 5 })
    case("", "主動敲近的牆：沿著牆邊路過，離屋裡的人越來越近，也不算", "wood", { MapWallsWhen = 2 }, { { 106.5, 113.5 } }, { each = function(G) G.zs[1].y = G.zs[1].y - 0.7 end, secs = 15 })
    case("", "主動敲近的牆：人剛進屋、還記得他但看不到了，沿著牆邊走也不算", "wood", { MapWallsWhen = 2 }, { { 106.5, 113.5 } }, { with = function(G) seen(G); G.zs[1].sees = false end, each = function(G) G.zs[1].y = G.zs[1].y - 0.7 end, secs = 15 })
    case("", "主動敲近的牆：看不到人、停在遠處的不算", "wood", { MapWallsWhen = 2 }, { { 102.5, 108.5 } })
    case("s102", "主動敲近的牆：一隻卡在牆邊就換，不必三隻", "wood", { MapWallsWhen = 2 }, { SOUTH[1] }, { secs = 7 })
    case("", "主動敲近的牆：正在敲門窗的讓牠敲", "wood", { MapWallsWhen = 2 }, { { 102.5, 104.5 } }, { with = function(G) seen(G); G.zs[1].thump = { getSquare = function() end } end })
    case("", "主動敲近的牆：十格以外先不管", "wood", { MapWallsWhen = 2 }, { { 102.5, 114.5 } }, { with = seen })
    case("", "主動敲近的牆：中間隔著一道擋路的柵，先不管後面的牆", "wood", { MapWallsWhen = 2 }, { { 102.5, 107.5 } }, { with = function(G) seen(G); G.put("IsoObject", "map_screen_N", 102, 106) end })
    case("e101", "斜著來的，換的是直線上第一面", "wood", { MapWallsWhen = 2 }, { { 107.5, 102.5 } }, { with = seen })
end

print("多人換牆：每台電腦自己認出舊牆")
do
    local far = class("IsoPlayer", { getOnlineID = function() return 2 end, getX = function() return 700 end, getY = function() return 700 end, getZ = function() return 0 end, isDead = function() return false end, isInvisible = function() return false end, isGhostMode = function() return false end, getCurrentBuildingDef = function() end })({ class = "IsoPlayer" })
    local S, C = boot({ server = true }), boot({ client = true })
    house(S, "wood"); house(C, "wood")
    S.env.getOnlinePlayers = function() return { size = function() return 2 end, get = function(_, i) return ({ S.you, far })[i + 1] end } end
    local w = S.wall.s102
    w.over, w.ink = S.env.getSprite("sign_1"), S.env.getSprite("sign_1") and setmetatable({}, { __index = { getR = function() return 1 end, getG = function() return 0 end, getB = function() return 0 end, getA = function() return 0.8 end } })
    local mine = C.wall.s102
    mine.att, mine.over = { C.env.getSprite("grime_1") }, C.env.getSprite("sign_1")
    mine.ink = w.ink
    local extra, lamp = C.put("IsoObject", "map_lamp_W", 102, 104), C.put("IsoObject", "map_lamp_N", 102, 104)
    table.remove(C.square(102, 104).objs, 2); table.insert(C.square(102, 104).objs, 1, extra) -- 這台多一件東西，排在牆前面：照序號拆就會拆錯
    for i = 1, 3 do chaser(S, 102.3 + i / 10, 104.4) end
    S.ticks(16 * 60)
    check(swapped(S) == "s102", "伺服器換了（" .. swapped(S) .. "）")
    local said = { S.sent[1], #S.sent > 1 and S.sent[2] or nil }
    check(#said == 1 and said[1][2] == "wall" and said[1][4] == S.you, "只告訴附近的人（送了 " .. #said .. " 封）")
    local function hear(m) C.fire("OnServerCommand", m[1], m[2], m[3]) end
    hear(said[1])
    local objs, now1 = C.square(102, 104).objs, S.square(102, 104).objs[1]
    check(#objs == 3 and objs[1] == extra and objs[2].class == "IsoThumpable" and objs[3] == lamp and mine:getObjectIndex() < 0, "客戶端：拆掉的是舊牆，不是序號對到的那件；新牆就在舊牆的位置")
    check(objs[2].h == 500 and objs[2].special and #objs[2].att == 1 and objs[2].ink:getR() == 1 and objs[2].ink:getA() == 0.8, "客戶端：血量、髒污、紅色的記號都在")
    objs[2].h = 321
    now1.h = 444
    S.ticks(700)
    check(#S.sent == #said, "沒人問就不再說")
    hear(said[1])
    check(#objs == 3 and objs[2].h == 321, "已經換過的，再聽到不會多換一面；晚到的舊血量不會把剛打出的洞補回去")
    C.fire("OnServerCommand", said[1][1], "wall", setmetatable({ h = 199 }, { __index = said[1][3] }))
    check(objs[2].h == 199, "那塊地下載完、載好之前又挨打的，補問後血量跟上")
    local B = boot({ client = true })
    local built = B.put("IsoThumpable", "map_wood_N", 102, 104)
    B.fire("OnServerCommand", said[1][1], "wall", said[1][3])
    check(built:getObjectIndex() == 0 and built.h == 100, "同一張圖、同一邊，但那是玩家自己蓋的，不換也不改血量")
    local P = boot({ client = true, players = 2 }) -- 分割畫面，第一位在很遠的地方
    P.me[0].x = 700
    P.fire("OnServerCommand", said[1][1], "wall", said[1][3]); house(P, "wood"); P.fire("LoadGridsquare", P.square(102, 104))
    check(#P.sent == 1 and P.sent[1][4] == P.me[1], "分割畫面：由站在附近的那位去問，伺服器才會理")
    for _, first in ipairs({ "地毯先拆", "換牆先到" }) do -- 伺服器：先有人搬走地毯（拆第 0 個），再換牆。兩封包不保證照順序到
        local E = boot({ client = true })
        E.put("IsoObject", "map_rug", 102, 104)
        house(E, "wood")
        local s = E.square(102, 104)
        if first == "地毯先拆" then E.remove(s.objs[1]) end
        E.fire("OnServerCommand", said[1][1], "wall", said[1][3])
        if first == "換牆先到" then E.remove(s.objs[1]) end
        check(#s.objs == 1 and s.objs[1].class == "IsoThumpable", first .. "：剩下的都是新牆")
    end

    -- 剛進場、那塊地還沒載好的人：手上是換之前的樣子，問了才換
    local D = boot({ client = true })
    hear = function(m) D.fire("OnServerCommand", m[1], m[2], m[3]) end
    hear(said[1]); hear(said[1]); house(D, "wood")
    D.fire("LoadGridsquare", D.square(101, 104))
    check(#D.sent == 0, "載好的是別格，不用問")
    D.fire("LoadGridsquare", D.square(102, 104)); D.fire("LoadGridsquare", D.square(102, 104))
    check(#D.sent == 1 and D.sent[1][2] == "wall" and D.sent[1][3].x == 102 and D.sent[1][3].y == 104, "通知來的時候那塊地還沒載好，載好就問一次")
    local function ask(command, a, who) local n = #S.sent; S.fire("OnClientCommand", S.M.MODULE, command, who or S.you, a); return #S.sent - n end
    check(ask("wall", D.sent[1][3]) == 1, "伺服器回答現在的樣子")
    hear(S.sent[#S.sent])
    check(swapped(D) == "s102" and D.square(102, 104).objs[1].h == 444, "問了就換好，血量也對")
    check(ask("wall", { x = 101, y = 104, z = 0 }) == 0 and ask("wall", { x = 102, y = 104, z = 0 }, far) == 0 and ask("wall", nil) == 0 and ask("other", {}) == 0, "沒換過的、離太遠的、亂問的，都不回")
    check(ask("hello", nil) == 1 and S.sent[#S.sent][2] == "wall" and ask("hello", nil, far) == 0, "剛進場的人，附近換過的都告訴他")
    hear({ "OtherMod", "wall", { x = 101, y = 104, z = 0, n = true, s = "map_wood_N", h = 1, i = 0 } })
    hear({ said[1][1], "wall", { x = 101, y = 104, z = 0, n = true, s = "map_brick_N", h = 1, i = 0 } })
    check(swapped(D) == "s102", "別的 MOD 的訊息、對不上的圖，都不動")
    for i, z in ipairs(S.horde) do z.x = 101.2 + i / 10 end
    S.ticks(16 * 60)
    check(swapped(S) == "s101 s102", "換到隔壁那面（" .. swapped(S) .. "）")
    S.remove(S.square(101, 104).objs[1])
    check(ask("hello", nil) == 1 and ask("wall", { x = 101, y = 104, z = 0 }) == 0, "牆已經倒了就不再說，免得有人又裝回去")
end

print("看殭屍的速度")
do
    local G = boot({ server = true })
    house(G, "wood")
    for i = 1, 300 do chaser(G, 300 + i % 30, 300 + i // 30) end
    G.ticks(140); G.looks = 0
    G.ticks(125)
    check(G.looks >= 295 and G.looks <= 305, "300 隻：兩秒看一輪（看了 " .. G.looks .. " 次）")
    G.looks, G.speed = 0, 5000; G.ticks(1); G.speed = nil
    check(G.looks >= 295 and G.looks <= 300, "時間過得再快，一個 tick 最多看一輪（看了 " .. G.looks .. " 次）")
    local n = G.looks
    G.horde = {}; G.ticks(10); chaser(G, 100, 100); G.ticks(260)
    check(G.looks > n and G.looks <= n + 3, "殭屍突然全沒了，也不會超出範圍")
    check(boot({ client = true }).M.updateSiege == nil, "多人的客戶端不做，全由伺服器做")
end

print("效能：每次更新問引擎幾件事（實機量毫秒，這裡防止又多問）")
do
    local G = boot({})
    local asked, all = 0, {}
    for i = 0, 299 do all[#all + 1] = G.put("IsoWindow", "fixtures_windows_01_1", 200 + i % 30, 200 + i // 30, { h = 50, max = 50 }) end
    for i = 0, 299 do
        all[#all + 1] = G.put("IsoThumpable", "walls_exterior_wooden_01_25", 300 + i % 30, 200 + i // 30)
        G.fire("OnObjectAdded", all[#all])
    end
    G.start(); G.ticks(40)
    for _, o in ipairs(all) do
        for name in pairs(G.methods) do
            local get = o[name]
            rawset(o, name, function(...) asked = asked + 1; return get(...) end)
        end
    end
    asked = 0; G.M.updateWindows()
    check(asked <= 60, "完好的窗只問血量（這次問了 " .. asked .. " 件）")
    asked = 0; G.M.updateWalls()
    check(asked <= 2 * 50, "完好的牆只問在不在、血量（這次問了 " .. asked .. " 件）")
    for _, o in ipairs(all) do o.h = 5 end
    local odd = 0
    for _ = 1, 40 do
        local was, lit = G.recalcs, G.lights
        G.ticks(1)
        if (G.recalcs > was) ~= (G.lights > lit) or G.lights > lit + 1 or G.recalcs > was + 50 then odd = odd + 1 end
    end
    asked = 0; G.M.updateWindows()
    check(asked <= 60 * 5, "裂過的窗沒變就不重算（這次問了 " .. asked .. " 件）")
    asked = 0; G.M.updateWalls()
    check(asked <= 50 * 6, "破過的牆沒變就不重算（這次問了 " .. asked .. " 件）")
    check(G.recalcs == 300 and odd == 0, "300 面一起破：每格重算一次（" .. G.recalcs .. "），一個 tick 最多 50 格；有重算的那個 tick 清一次視野，沒有就不清")
end

print("窗：裂痕、破掉、關掉選項；小圖示")
do
    local G = boot({ players = 2 })
    local w = G.put("IsoWindow", "fixtures_windows_01_1", 101, 100, { h = 40, max = 50 })
    G.options.apply() -- 主選單按套用：還沒有世界，不能出錯
    G.start(); G.ticks(10)
    check(worn(w) == "glass_fixtures_windows_01_1_1", "50 血的窗剩 40 裂開")
    w.h = 20; G.ticks(10)
    check(worn(w) == "glass_fixtures_windows_01_1_2" and #G.ui == 2 and G.ui[2].only == 1, "剩 20 快破；兩位玩家各有自己的圖示層")
    w.att = {}; G.ticks(10)
    check(worn(w) == "glass_fixtures_windows_01_1_2", "窗的疊圖被引擎清掉後會補回來")
    w.att[1].n = "other_mod_mirror_1"; G.ticks(10)
    check(worn(w) == "glass_fixtures_windows_01_1_2" and select(2, worn(w)) == 1, "疊圖被換成別人的、張數剛好一樣，也會補回來")
    w.att = {}; G.ticks(10); w.redraws = 0
    for _, o in ipairs(G.ui) do o:render() end
    check(#G.draws == 0, "牆沒被切低就沒有圖示")
    w.sq.cut = 2; G.ticks(20); G.ui[1]:render()
    check(#G.draws == 0, "切低的是另一面也沒有")
    w.sq.cut = 3; G.ticks(20); G.ui[1]:render(); G.ui[2]:render()
    check(#G.draws == 2 and G.draws[1].x == G.draws[2].x, "北面被切低就有，分割畫面兩邊各自的座標正確")
    G.players = 1; G.ticks(20); G.draws = {}; G.ui[1]:render(); G.ui[2]:render()
    check(#G.draws == 1, "第二位玩家離開，他那邊的圖示不會留著")
    G.players = 2; G.set("icons", false); G.ticks(10); G.draws = {}; G.ui[1]:render()
    check(#G.draws == 0, "關掉小圖示就沒有")
    G.set("windows", false); G.ticks(10)
    check(worn(w) == "" and G.M.worst[w] == nil, "關掉窗的選項還原")
    G.set("windows", true); G.ticks(10); w.broken, w.att = true, {}; G.ticks(10)
    check(worn(w) == "" and G.M.worst[w] == nil, "破掉的窗不畫、不標")
    local v = G.put("IsoWindow", "fixtures_windows_01_1", 102, 100, { h = 10, max = 50 })
    G.ticks(10)
    local marked = G.M.worst[v] ~= nil
    G.remove(v); G.ticks(700)
    check(marked and G.M.worst[v] == nil, "小圖示關著，走遠或拆掉的窗也不會一直記著")
end

print("多人窗戶共用血量")
do
    local TILE = "fixtures_windows_01_1"
    local S, A, B, ws, wa, wb, there, epoch, away
    local wire, count, gap, last, delay -- 在路上的封包；delay()＝這封要走多久（毫秒）
    local function window(c, hp) return c.put("IsoWindow", TILE, 101, 100, { h = hp or 50, max = 50, epoch = epoch }) end
    local function setup(noZombie)
        skew, wire, count, gap, last, delay, epoch, away = 0, {}, 0, math.huge, {}, function() return 0 end, 1, {}
        A, B = boot({ client = true, id = 1 }), boot({ client = true, id = 5, players = 2 })
        -- 伺服器上的玩家是另一份物件，位置跟著客戶端走，除非 stuck
        there = {}
        for i, p in ipairs({ A.me[0], B.me[0], B.me[1] }) do there[i] = setmetatable({ x = p.x, y = p.y, id = p.id, own = p, stuck = false }, getmetatable(p)) end
        S = boot({ server = true, online = { there[1], there[2], there[3] } })
        ws, wa, wb = window(S), window(A), window(B)
        if not noZombie then for _, c in ipairs({ S, A, B }) do c.zombie(101, 99) end end
        A.start(); B.start()
    end
    local function calm() for _, c in ipairs({ S, A, B }) do c.square(101, 99).moving = {} end end
    local function send(f) wire[#wire + 1] = { at = now + delay(), f = f } end
    local function online(p) for _, q in ipairs(there) do if q.own == p then return q end end end
    -- 封包都會到，但各走各的時間，不照順序
    local function net()
        for _, q in ipairs(there) do if not q.stuck then q.x, q.y = q.own.x, q.own.y end end
        for _, c in ipairs({ A, B }) do
            for _, m in ipairs(c.sent) do
                if m[2] == "window" then
                    count = count + 1
                    if m[3].h then
                        if last[c] then gap = math.min(gap, now - last[c]) end
                        last[c] = now
                    end
                end
                send(function() S.fire("OnClientCommand", m[1], m[2], online(m[4]), m[3]) end)
            end
            c.sent = {}
        end
        for _, m in ipairs(S.sent) do send(function() (m[4].id == 1 and A or B).fire("OnServerCommand", m[1], m[2], m[3]) end) end
        S.sent = {}
        local todo = wire
        wire = {}
        for _, m in ipairs(todo) do if m.at <= now then m.f() else wire[#wire + 1] = m end end
    end
    local function run(n) for _ = 1, n do now = now + 16; A.ticks(1, true); B.ticks(1, true); S.ticks(1, true); net() end end
    local hits = 0 -- 伺服器換上這扇窗之後總共打了幾下，兩台分開算
    local function hit(w) w.h = w.h - 3; hits = hits + 1 end
    -- 原版開關窗、修理：把那台的血量整個送上來，伺服器採用、轉給別台（IsoWindow.java:765-788）。換過窗的就不算
    local function vanilla(from)
        local v, e = from.h, from.epoch
        send(function()
            if ws.epoch ~= e then return end
            ws.h = v
            send(function() local o = from == wa and wb or wa; if o.epoch == e then o.h = v end end)
        end)
    end
    -- 拆掉、裝上新窗：伺服器先換，兩台各自晚一點才收到（和我們的封包不保證誰先到）
    local function replace(da, db)
        epoch, hits = epoch + 1, 0
        S.remove(ws); ws = window(S)
        local e = epoch
        wire[#wire + 1] = { at = now + (da or 0), f = function() if e == epoch and not away[A] then A.remove(wa); wa = window(A) end end }
        wire[#wire + 1] = { at = now + (db or 0), f = function() if e == epoch and not away[B] then B.remove(wb); wb = window(B) end end }
    end
    -- 整台走遠（那扇窗從這台卸載）、再回來（從伺服器拿到那一刻的血量，晚一點才載入好）
    local function leave(c)
        away[c] = true
        for _, p in pairs(c.me) do p.x = 900 end
        c.remove(c == A and wa or wb)
    end
    local function back(c)
        local h, e = ws.h, epoch
        for _, p in pairs(c.me) do p.x = 101 end
        away[c] = "loading"
        wire[#wire + 1] = { at = now + math.random(0, 500), f = function()
            away[c] = nil
            local w = window(c, e == epoch and h or ws.h)
            if c == A then wa = w else wb = w end
        end }
    end
    local function same(v) return wa.h == ws.h and wb.h == ws.h and (not v or ws.h == v), "（" .. wa.h .. "/" .. wb.h .. "/" .. ws.h .. "）" end
    local function agree(v, text) local ok, s = same(v); check(ok, text .. s) end
    local function quiet(text) local n = count; run(400); check(count == n, text .. "（又送了 " .. count - n .. " 封）") end

    setup()
    for _ = 1, 8 do hit(wa); hit(wb); run(24) end -- 同一隻殭屍，兩台各扣一次
    run(100)
    agree(26, "兩台同時扣同一下只算一次，三邊一致")
    check(gap >= 1000, "每扇窗每秒最多回報一次（共 " .. count .. " 封，最近的兩封回報隔 " .. gap .. " 毫秒）")
    setup()
    for _ = 1, 4 do hit(wb); run(90) end -- 只有一台在扣，而且那台有兩位分割畫面玩家
    run(100)
    agree(38, "只有一台扣血也算數，分割畫面不會把自己的回報當成別台的")
    run(200)
    for _ = 1, 4 do hit(wa); run(90) end
    run(100)
    agree(26, "原本那台停了，換一台接手")
    setup(true)
    hit(wa); run(200)
    agree(50, "伺服器上旁邊沒有殭屍就不收，並把回報的人改回來")
    setup()
    hit(wa); calm(); run(200)
    agree(50, "只有一台打到一下、殭屍馬上不見：退回大家的值，不會只有那台有傷")
    setup()
    run(20); hit(wa); run(1000)
    agree(47, "只被打一下就停手，大家也都知道")
    wa.h = 50; run(300)
    agree(47, "隔很久之後，晚到的原版封包只把一台改回滿血，也會再對一次")
    quiet("對完就安靜")
    setup() -- 一秒內又打一下，補報前最後一隻殭屍被打死，伺服器的電腦時間還被往回調
    hit(wa); run(5); hit(wa); run(20); calm(); skew = -3600000; run(300)
    agree(44, "殭屍剛死、電腦時間往回調，最後那一下還是算數")

    setup() -- 第一個回答還在路上，比它新的通知先到
    hit(wb); run(1); delay = function() return 2000 end; run(1); delay = function() return 0 end
    wb.h = 50; hit(wa); run(300)
    agree(47, "先聽到新的、後聽到舊的回答，不會停在舊的")

    setup() -- 來回要 1.3 秒，等回答時又挨兩下
    hit(wa); run(200)
    delay = function() return 650 end
    local low, up = 99, false
    for i = 1, 400 do
        if i == 1 or i == 60 or i == 75 then hit(wa) end
        run(1)
        if wa.h > low then up = true end
        low = math.min(low, wa.h)
    end
    delay = function() return 0 end; run(200)
    check(not up, "等回答的時候又挨打，血量不會先回升再掉")
    agree(38, "等回答時挨的那幾下都算數")

    setup()
    local function report(who, a) S.fire("OnClientCommand", S.M.MODULE, "window", who, a) end
    local function number(x, n) S.sent = {}; report(there[1], { x = x, y = 100, z = 0, n = n, k = 1 }); local g = S.sent[1][3].g; S.sent = {}; return g end
    local ok = { x = 101, y = 100, z = 0, n = true, k = 1, h = 5, c = 50, g = number(101, true) }
    local function but(t) local a = {}; for k, v in pairs(ok) do a[k] = v end; for k, v in pairs(t) do a[k] = v ~= "nil" and v or nil end; return a end
    local bad = { but{ h = 0 }, but{ h = -5 }, but{ h = 12.5 }, but{ h = 0 / 0 }, but{ h = "1" }, but{ x = math.huge }, but{ x = "nil" }, but{ n = false }, but{ x = 901 }, but{ k = "nil" }, but{ k = "a" } }
    local west = S.put("IsoWindow", TILE, 102, 100, { h = 50, max = 50, north = false }) -- 朝西的窗：方向漏填、填錯都不能當成朝西
    for _, n in ipairs({ "nil", "false", 0 }) do bad[#bad + 1] = but{ x = 102, n = n } end
    for _, a in ipairs(bad) do report(there[1], a) end
    report(there[1], nil)
    S.fire("OnClientCommand", "OtherMod", "window", there[1], ok)
    check(ws.h == 50 and west.h == 50 and #S.sent == 0, "亂填的回報一律不理")
    for _, k in ipairs({ 99999, 100000, 2000000 }) do report(there[1], but{ h = "nil", k = k }) end
    check(#S.sent == 3 and S.sent[3][3].k == 2000000, "玩很久、問過幾十萬次也照樣回答")
    local w2 = { x = 102, y = 100, z = 0, k = 1, h = 40, c = 50, g = number(102, false) }
    w2.n = false
    report(there[1], w2)
    check(west.h == 40, "朝西的窗正確回報就收")
    report(there[1], but{ h = 30, c = 47 }); report(there[1], but{ h = 30, c = "nil" }); report(there[1], but{ h = 30, g = "nil" }); report(there[1], but{ h = 30, g = 99 })
    check(ws.h == 50, "他以為原本是多少、幾號窗，有一樣不符就不收")
    report(there[1], but{ h = 30 })
    S.sent = {}
    report(there[2], but{ h = 10, c = 30 })
    check(ws.h == 30 and #S.sent == 1 and S.sent[1][4] == there[2] and S.sent[1][3].h == 30, "三秒內只聽一台，另一台收到現在的值")
    S.sent = {}
    report(there[1], but{ h = 45, c = 30 })
    check(ws.h == 30 and #S.sent == 1, "不能把窗補回去")
    S.sent = {}
    for _ = 1, 3 do S.fire("OnClientCommand", S.M.MODULE, "hello", there[1], {}) end
    check(#S.sent == 2, "進場問一次就答一次（兩扇），重複問不理")
    ws.broken = true
    report(there[1], but{ h = 5, c = 30 })
    check(ws.h == 30, "破掉的窗不理")

    setup()
    hit(wa); run(20); hit(wa); wb.h = 0; run(100)
    check(wb.h == 0 and ws.h == 44, "破窗前那一刻的 0 血不碰，別台的通知也不會把它補回來")
    local fine, s = true, nil
    for i = 1, 4 do
        setup(); hit(wa); run(80 + 5 * i)
        ws.h, wb.h = 50, 50; run(1); ws.h = 47; run(100) -- 原版先送到修好的、又送到舊的，中間剛好有人問
        fine, s = same(47)
        if not fine then break end
    end
    check(fine, "原版把值換過去又換回來，中間來問的人不會停在那個值" .. s)

    setup() -- 進場滿五秒的補問，剛好和一筆回報、又挨的一下碰在一起
    hit(wa); run(280); delay = function() return 600 end
    hit(wa); run(20); hit(wa); run(300); delay = function() return 0 end; run(200)
    agree(41, "進場補問不會把剛挨的那一下蓋掉")
    setup() -- 乙開窗的封包還在往甲的路上，殭屍死了、窗修好了
    hit(wa); run(20); vanilla(wb); delay = function() return 1500 end; run(1); delay = function() return 0 end
    calm(); wa.h, wb.h, ws.h = 50, 50, 50; run(400)
    agree(50, "修好之後才到的舊血量，不會被當成新的傷")

    -- 換新窗
    setup() -- 乙第一次問的回答還沒到，只聽過通知；這時伺服器換了新窗，乙手上還是舊的
    hit(wb); run(1); delay = function() return 2000 end; run(1); delay = function() return 0 end
    hit(wa); run(20); hit(wb); replace(0, 4000); run(600)
    agree(50, "舊窗的傷，不會因為剛好第一次問就算到新窗頭上")
    setup() -- 新窗已經對過了，更早的舊窗通知才到
    hit(wa); for _ = 1, 50 do if ws.h == 50 then run(1) end end
    delay = function() return 3000 end; run(1); delay = function() return 0 end
    replace(); run(2)
    hit(wb); run(1); delay = function() return 400 end; run(1); delay = function() return 0 end -- 乙第一次問的回答慢一點
    hit(wa); run(260); hit(wb); run(100)
    agree(44, "更早的舊通知不會把窗的編號改回去，之後挨的打照算")
    for _, late in ipairs({ 300, 3000 }) do -- 舊窗的通知晚到，那一格已經換成新窗；收到的人馬上去開窗
        setup()
        for _ = 1, 4 do hit(wa); run(80) end
        hit(wa); run(1); delay = function() return late end; run(1); delay = function() return 0 end -- 伺服器收下了，通知還在路上
        check(ws.h == 35, "（舊窗剩 35）")
        replace(); calm()
        for _ = 1, 260 do run(1); vanilla(wb) end
        run(200)
        agree(50, "原地換一扇新窗，晚 " .. late .. " 毫秒到的舊通知不會寫進新窗，馬上去開窗也不會傳開")
    end
    check(worn(wa) == "" and worn(wb) == "", "新窗也沒有裂痕")
    setup() -- 舊窗的回報還在路上，伺服器先換了新窗，殭屍還在旁邊
    for _ = 1, 4 do hit(wa); run(80) end
    delay = function() return 1500 end
    hit(wa); run(20); replace(); run(200); delay = function() return 0 end; run(200)
    agree(50, "晚到的舊窗回報，不會算在新窗頭上")
    setup() -- 新窗先挨打、通知先到，舊窗還沒從 B 那邊拆掉
    wb.broken = true; wa.broken = true; ws.broken = true; run(80)
    replace(0, 2500); run(10); hit(wa); run(400)
    agree(47, "通知比拆裝先到，換好之後會補上")
    setup() -- 同上，但 B 早就在看舊窗：通知寫進了舊窗，換上的是滿血的新窗
    hit(wb); run(400); replace(0, 2500); run(10); hit(wa); run(400)
    agree(47, "通知寫進還沒拆掉的舊窗，換好之後也會補上")

    -- 晚進場：地圖下載完之後、進場之前挨的打，沒有人通知他
    setup()
    local everyone = { there[2], there[3] }
    there[2], there[3] = nil, nil
    S.env.getOnlinePlayers = function() return { size = function() return 1 end, get = function() return there[1] end } end
    B.ticks(1, true); B.sent = {}
    hit(wa); run(80)
    check(wb.h == 50 and ws.h == 47, "（還沒進場的人這時候看不到）")
    there[2], there[3] = everyone[1], everyone[2]
    S.env.getOnlinePlayers = function() return { size = function() return 3 end, get = function(_, i) return there[i + 1] end } end
    run(400)
    agree(47, "進場後會補到")
    setup() -- 人在附近，那一格還沒載入就收到通知
    run(400) -- 早就問過「最近變過哪些」
    B.remove(wb); hit(wa); run(200); wb = window(B); run(100)
    agree(47, "那一格載入後會補上")
    setup() -- 原版的開窗封包比我們的先到，那一格還沒載入的人沒收到
    run(400)
    B.remove(wb); hit(wa); ws.h = 47; run(200); wb = window(B); run(200)
    agree(47, "伺服器第一次聽說時已經有傷，也會告訴大家")

    -- 分割畫面
    setup() -- 窗在第二位玩家旁邊，第一位很遠
    B.me[0].x = 900; run(5)
    hit(wb); run(300)
    agree(47, "第一位玩家不在旁邊，由近的那位回報")
    B.me[0].x = 101; hit(wb); run(5); B.me[1].x, B.me[0].x = 900, 900; B.me[1].x = 101; hit(wb); run(400)
    check((same()), "同一台換另一位玩家回報，也不會各走各的")
    setup() -- 伺服器以為第一位玩家已經走遠，不回答；之後他真的走遠，第二位還在
    hit(wa); run(300); there[2].stuck, there[2].x = true, 900
    hit(wb); run(250); B.me[0].x = 900; run(800)
    check((same()), "沒人回答就換近的人再問")
    setup()
    for i = 2, 3 do there[i].stuck, there[i].x = true, 900 end
    hit(wb); run(1200)
    local n0 = count
    run(8000)
    check(count - n0 <= 6, "一直沒人理就越問越慢（128 秒內 " .. count - n0 .. " 封）")
    there[2].stuck, there[3].stuck = false, false
    for _ = 1, 2 do hit(wa); run(100) end
    agree(44, "又聽得到伺服器了就馬上重新核對，不會停在舊的")
    quiet("對完又安靜")

    setup() -- 自己多扣的當場還原，畫面不能先跳到下一段
    for _ = 1, 9 do hit(wa); run(70) end -- 剩 23
    wa.h = 21; run(70)
    wb.h = 18; B.ticks(1)
    check(wb.h == 21 and worn(wb):find("_1$") and B.M.worst[wb] == nil, "還原前的血量不會先畫出來（" .. wb.h .. " " .. worn(wb) .. "）")

    -- 亂數情境：挨打、開關窗、修好、殭屍走了又來、玩家走遠再回來、換一扇新窗、時鐘往回調，每封包走 0 到 2 秒、不照順序。
    -- 停手後三邊一定要一樣、這扇窗的傷不能比它自己挨過的還多（承接舊窗的傷）、而且不再送封包。
    -- 承接舊傷約一萬組會中一組（種子 61157：換窗那一秒內，原版的舊開窗封包又晚到一秒以上），已知、不再補
    local wrong, moved, seeds = {}, 0, tonumber(arg[1]) or 40 -- lua scripts/smoke_harness.lua 1000＝多跑幾組
    for seed = 1, seeds do
        math.randomseed(seed)
        setup()
        hits = 0
        local swapped = 0
        delay = function() return math.random(0, 3) == 0 and math.random(0, 2000) or math.random(0, 120) end
        for _ = 1, 40 do
            local r, mine = math.random(1, 100), math.random(1, 2) == 1 and wa or wb
            local here = not away[mine == wa and A or B]
            if r <= 35 then for _, w in ipairs({ wa, wb }) do if w.h > 6 and not away[w == wa and A or B] then hit(w) end end
            elseif r <= 65 then if here and mine.h > 6 then hit(mine) end
            elseif r <= 78 then if here then vanilla(mine) end
            elseif r <= 84 then if here then mine.h = 50; vanilla(mine) end
            elseif r <= 90 then calm()
            elseif r <= 95 then for _, c in ipairs({ S, A, B }) do c.zombie(101, 99) end
            elseif r <= 96 then skew = skew - 3600000
            elseif r <= 98 then local c = mine == wa and A or B; if not away[c] then leave(c) elseif away[c] == true then back(c) end
            elseif now - swapped > 3000 then swapped = now; replace(math.random(0, 2000), math.random(0, 2000)) end -- 拆一扇裝一扇至少要幾秒
            run(math.random(1, 120))
        end
        for _, c in ipairs({ A, B }) do if away[c] == true then back(c) end end
        run(1000)
        local n = count
        run(300)
        if not (same()) or ws.h < 50 - 3 * hits or count > n then wrong[#wrong + 1] = seed end
        if ws.h < 50 then moved = moved + 1 end
    end
    check(#wrong == 0 and moved > seeds / 4, seeds .. " 組亂數情境停手後三邊一樣、不承接舊窗的傷、不再送封包（" .. moved .. " 組結束時窗還有傷；出錯的種子：" .. table.concat(wrong, " ") .. "）")

    -- 只有一台在扣、沒有別的事：不管封包怎麼晚到，每一下都要算到
    wrong = {}
    for seed = 1, seeds do
        math.randomseed(seed)
        setup()
        delay = function() return math.random(0, 3) == 0 and math.random(0, 2000) or math.random(0, 120) end
        local n = math.random(1, 15)
        for _ = 1, n do hit(wa); run(math.random(1, 90)) end
        run(700)
        if not (same(50 - 3 * n)) then wrong[#wrong + 1] = seed end
    end
    check(#wrong == 0, seeds .. " 組只有一台在扣的亂數情境，每一下都算到（出錯的種子：" .. table.concat(wrong, " ") .. "）")

    setup() -- 進場時旁邊有舊傷窗：剛挨打的那扇要先問。晚了的話殭屍已經被打死，伺服器會當成亂報
    for i = 1, 2 do for _, c in ipairs({ S, A, B }) do c.put("IsoWindow", TILE, 101 + i, 100, { h = 30, max = 50 }) end end
    run(1); hit(wa); run(3); calm(); run(100)
    agree(47, "旁邊有舊傷窗時，剛進場就挨的那一下照算")

    setup(true) -- 很多本來就有傷、沒人在打的窗：不能一次全問，問完就安靜、不能每 tick 都看
    for i = 1, 300 do for _, c in ipairs({ S, A, B }) do c.put("IsoWindow", TILE, 60 + i % 30, 60 + i // 30, { h = 30, max = 50 }) end end
    local most, before = 0, count
    for _ = 1, 500 do local n = count; run(1); most = math.max(most, count - n) end
    check(most <= 2 and count - before == 600, "300 扇舊傷窗，每台每個 tick 最多問一扇，每扇問一次（共 " .. count - before .. " 封）")
    run(900)
    local looked = 0
    for _, w in ipairs(A.windows) do
        local get = w.getHealth
        rawset(w, "getHealth", function(o) looked = looked + 1; return get(o) end)
    end
    local n = count
    A.ticks(1); net()
    check(looked <= 60 and count == n, "之後只輪流看、不再送（這個 tick 看了 " .. looked .. " 扇）")
end

print()
if failures > 0 then
    print(failures .. " 項失敗")
    os.exit(1)
end
print("全部通過")
