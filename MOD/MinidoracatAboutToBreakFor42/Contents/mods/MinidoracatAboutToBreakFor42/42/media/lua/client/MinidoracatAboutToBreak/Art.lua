-- 破損外觀：選哪一套圖、疊上去、借圖塊挖洞、換 3D 門的貼圖。只管畫，不記誰壞了（那在 Damage.lua、Windows.lua）。
--
-- 疊圖：addAttachedAnimSprite 掛一張只有路徑、沒有圖塊編號的圖，存檔讀回時引擎查不到就丟掉（IsoObject.java:1138-1146）。
-- 借圖塊：牆上的洞要改深度圖、3D 門要換貼圖，兩樣都記在圖塊上，Lua 不能替單一物件改。所以從自己的圖塊檔拿一格空的，
--   把原圖塊的圖、屬性、名字、編號全複製過去，只換深度圖或模型，再讓那個物件改用它。編號一樣，存檔寫的就是原本那塊
--   （IsoObject.java:1384 只存編號）；名字一樣，上漆、拆除、別的 MOD 看到的也是原本那塊。
require "MinidoracatAboutToBreak/Index"
local M = MinidoracatAboutToBreak
local Index = M.Index
local Art = {}
M.Art = Art

local DIR = "AboutToBreak/" -- 貼圖資料夾
-- 我們的疊圖名字開頭，靠它認出自己掛的。第一人稱 MOD Viewpoint 只把 walls_ 開頭的疊圖也畫到窗的背面，少了它，從屋裡看不到南、東側的窗裂開
local PRE = "walls_" .. DIR
local function file(key) return "media/textures/" .. DIR .. key .. ".png" end

-- ---------------------------------------------------------------- 這個圖塊用哪一套圖
local WORD = { { "Metal", "metal" }, { "Wood", "wood" }, { "Log", "wood" }, { "Brick", "brick" }, { "Stone", "stone" }, { "Concrete", "stone" } }
local function material(props)
    for _, k in ipairs({ "MaterialType", "Material" }) do
        local v = props:has(k) and props:get(k) or ""
        for _, w in ipairs(WORD) do
            if string.find(v, w[1], 1, true) then return w[2] end
        end
    end
    return nil
end

-- 圖形要蓋得住破損圖的範圍（容許差 3 點）：MOD 裡掛「牆」旗標的多半是矮牆、斜屋頂側牆、裝飾，套了會浮在半空
local BOX = { wall = { N = { 60, 0, 126, 226 }, W = { 0, 0, 66, 226 } }, leaf = { N = { 68, 44, 118, 222 }, W = { 8, 44, 58, 222 } } }
local function fits(sprite, box)
    local t = sprite:getTextureForCurrentFrame(IsoDirections.N)
    if not t then return false end
    local x, y = t:getOffsetX(), t:getOffsetY()
    return x <= box[1] + 3 and y <= box[2] + 3 and x + t:getWidth() >= box[3] - 3 and y + t:getHeight() >= box[4] - 3
end

-- { door＝3D 門 } 或 { key＝疊圖名開頭, hole＝挖得出洞, flat＝先換成平面的圖 }；group＝好幾格一起破的門。不支援回 false
local function choose(name, sprite)
    local props = sprite:getProperties()
    local garage = props:has("GarageDoor") and tonumber(props:get("GarageDoor")) or 0 -- 1～3 關著、4～6 打開
    local group = props:has("DoubleDoor") and "gate" or garage > 0 and "garage" or nil
    if Index.doors[name] then return { door = Index.doors[name], group = group } end
    local key
    if Index.walls[name] then
        key = name
    elseif group == "gate" or garage > 3 or props:has(IsoFlagType.open) then
        return false -- MOD 的雙扇大門形狀不一定；打開的車庫門只剩上緣、拉門中間是空的，套整面的圖會浮在半空
    elseif props:has(IsoFlagType.WindowN) or props:has(IsoFlagType.WindowW) or props:has(IsoFlagType.DoorWallN) or props:has(IsoFlagType.DoorWallW) then
        return false -- 窗框、門框
    elseif props:has(IsoFlagType.WallN) ~= props:has(IsoFlagType.WallW) then
        local f = props:has(IsoFlagType.WallN) and "N" or "W"
        if not fits(sprite, BOX.wall[f]) then return false end
        key = "std_wall_" .. (material(props) or "plaster") .. "_" .. f -- 上漆、壁紙的牆多半沒寫材質，原版這種牆都是抹灰的
    elseif props:has(IsoFlagType.doorN) ~= props:has(IsoFlagType.doorW) and not props:has("SpriteGridPos") then
        local f = props:has(IsoFlagType.doorN) and "N" or "W"
        local shape = fits(sprite, BOX.wall[f]) and "wall" or fits(sprite, BOX.leaf[f]) and "leaf" -- 拉門多半佔滿整面牆
        if not shape then return false end
        return { key = "std_" .. shape .. "_" .. (material(props) == "metal" and "metal" or "wood") .. "_" .. f, flat = garage == 0, group = group }
    else
        return false
    end
    -- 多格家具認的是圖塊本身（IsoSpriteGrid.java:52-83），借別的圖塊會認不出同伴，只塗黑
    -- MOD 的車庫門也掛牆的旗標，但它是門：不挖洞、不畫牆腳
    return { key = key, hole = Index.holes[key .. "_h1"] ~= nil and not group and not props:has("SpriteGridPos"), group = group }
end

local bases = {}
function Art.base(name, sprite)
    if bases[name] == nil then bases[name] = choose(name, sprite) end
    return bases[name]
end

-- ---------------------------------------------------------------- 疊圖
local sprites = {}
-- 剛掛上、但圖還沒從硬碟載完的。牆和窗畫在整塊地形的貼圖裡，重畫那一刻圖沒載完，引擎就跳過那張（GenericSpriteRenderState.java:736），
-- 之後也不會補畫，所以自己記著，載完再叫它重畫一次
local loading = {}

local function overlay(key, north)
    local id = key .. (north and "n" or "w")
    local s = sprites[id]
    if not s then
        s = getSprite(file(key))
        s:setName(PRE .. key)
        local pr = s:getProperties()
        pr:set(IsoFlagType.WallOverlay) -- 這兩個旗標讓疊圖沿用底下那塊的深度圖、切牆時跟著一起裁
        pr:set(north and IsoFlagType.attachedN or IsoFlagType.attachedW)
        if string.sub(key, 1, 6) == "glass_" then pr:set("AttachedToGlass", "") end -- 破窗時引擎自己清掉（IsoWindow.smashWindow）
        sprites[id] = s
    end
    return s
end

local function attach(o, key, north)
    local s = overlay(key, north)
    o:addAttachedAnimSprite(s)
    local tex = s:getTextureForCurrentFrame(IsoDirections.N)
    if tex and not tex:isReady() then loading[#loading + 1] = { o = o, tex = tex } end
end

-- 讓物件上剛好掛著 a、b 這兩張（nil＝不要），回傳 a 那張圖。別人的疊圖不碰；已經掛著的不重掛
function Art.overlays(o, a, b, north)
    local list, mark = o:getAttachedAnimSprite(), a and overlay(a, north) or nil
    for i = (list and list:size() or 0) - 1, 0, -1 do
        local s = list:get(i):getName()
        if s and string.sub(s, 1, #PRE) == PRE then
            s = string.sub(s, #PRE + 1)
            if s == a then a = nil elseif s == b then b = nil else o:RemoveAttachedAnim(i) end
        end
    end
    if a then attach(o, a, north) end
    if b then attach(o, b, north) end
    return mark
end

-- 引擎把「看不看得過去」記在格子上，換了圖塊要叫它重算；視野也有快取，同一輪改完再清一次就好（引擎開關門時做同一件事）
local stale = false
local function recalc(o)
    o:getSquare():RecalcAllWithNeighbours(true)
    stale = true
end

function Art.tick()
    if stale then
        stale = false
        invalidateLighting()
    end
    for i = #loading, 1, -1 do
        local e = loading[i]
        local gone = e.o:getObjectIndex() < 0
        if gone or e.tex:isReady() then
            if not gone then e.o:invalidateRenderChunkLevel(FBORenderChunk.DIRTY_OBJECT_MODIFY) end
            loading[i] = loading[#loading]
            loading[#loading] = nil
        end
    end
end

-- ---------------------------------------------------------------- 借圖塊
local ids
local function borrow(slot, name)
    local s, orig = IsoSpriteManager.instance:getSprite(slot), getSprite(name)
    s:LoadSingleTexture(name)
    s:getProperties():Clear()
    s:AddProperties(orig)
    s:getProperties():CreateKeySet() -- Clear 把鍵清單也清了；不重建，算格子屬性時文字屬性會漏（PropertyContainer.java:53-73）
    s:setTileType(orig:getTileType())
    -- 雪天換哪張圖：引擎到第一次下雪才替原本的圖塊填上（ErosionIceQueen.java:39-48），先破洞、後下雪就會漏，所以照同一條規則自己填；不下雪時引擎不看它
    local snow = orig:getProperties():get("SnowTile")
    snow = snow and string.gsub(snow, "_0+(%d+)$", "_%1")
    s:setSnowSprite(snow and getTexture(snow) and getSprite(snow) or nil) -- 查無此名時 getSprite 會造一個空的，牆在雪天就不見了，所以先看有沒有圖
    s:setName(name)
    -- setSpriteID 會連帶改「編號 -> 圖塊」對照表。遊戲那份在載入地圖的執行緒也會讀，所以在自己的管理員上改，不去動它
    ids = ids or IsoSpriteManager.new()
    ids:AddSprite(slot, s:getID())
    IsoSprite.setSpriteID(ids, orig:getID(), s)
    return s
end

-- ---------------------------------------------------------------- 洞看得過去、開槍打得過去（沙盒選項）
-- 只在有洞的借用圖塊上加旗標：引擎就當它和鐵絲網一樣看得透。碰撞不動，人和殭屍照樣過不去。這是規則不是外觀，每台電腦要一樣：不看個人選項和視角
Art.shoot = false
local passes = {} -- 借來的圖塊 -> 替它加的旗標
local function switch(s, v)
    local pr = s:getProperties()
    for _, f in ipairs(passes[s]) do
        if f == "doorTrans" then
            if v then pr:set(f, "") else pr:unset(f) end
        elseif v then pr:set(f) else pr:unset(f) end
    end
end
local function through(s, ...)
    local pr, add = s:getProperties(), {}
    for i, f in ipairs({ ... }) do
        if not pr:has(f) then add[#add + 1] = f elseif i == 1 then return end -- 本來就看得透的（鐵絲網、有玻璃的門）照原版
    end
    passes[s] = add
    if Art.shoot then switch(s, true) end
end
function Art.setShoot(v)
    Art.shoot = v
    for s in pairs(passes) do switch(s, v) end
end
-- 揮棍棒、推、抓的那一刻先當它沒有洞（v＝false），之後再放回來（v＝true）。門：引擎每次直接看圖塊
function Art.doorHoles(v)
    for s, add in pairs(passes) do
        if add[1] == "doorTrans" then switch(s, v) end
    end
end
-- 牆：記在兩邊那兩格上，只改這一面，不動大家共用的圖塊
function Art.wallHole(sq, north, v)
    local other = sq:getAdjacentSquare(north and IsoDirections.N or IsoDirections.W)
    if not other then return end
    if v then sq:RecalcProperties() else sq:getProperties():unset(north and IsoFlagType.transparentN or IsoFlagType.transparentW) end
    sq:ReCalculateVisionBlocked(other)
    other:ReCalculateVisionBlocked(sq)
end

-- 原版把柵欄、鐵絲網、金屬牆標成半透明（tileGeometry.txt 的 Translucent）：引擎留到最後才畫，而且不占深度。
-- 標記是載入圖塊時設的、Lua 改不了，所以這類牆借另一組已經標好的格子
local function translucent(name)
    local sheet, i = string.match(name, "^(.*)_(%d+)$")
    if not sheet then return false end
    local man = TileGeometryManager.getInstance()
    local from = man:getModIDs()
    i = tonumber(i)
    for m = 0, from:size() - 1 do
        if man:getTileProperty(from:get(m), sheet, i % 8, math.floor(i / 8), "Translucent") == "true" then return true end
    end
    return false
end

-- 第一、第三人稱 MOD Viewpoint 把牆畫成平面、不看深度圖，洞裡會露出原本的牆。可建造的牆在圖塊包裡另有三張挖成透明的牆面圖
-- （<圖塊>_p1～3），裝了它才用；上漆、貼壁紙和別的 MOD 的牆沒有這種圖，在它的視角裡洞只能塗黑
function Art.punched(spr)
    return Viewpoint ~= nil and spr ~= nil and type(Index.walls[spr:getName()]) == "number"
end
-- 圖塊包的一頁第一次用到才從硬碟載，沒載完的牆引擎會整面跳過不畫，所以載入地圖前先叫一次；全部都在同一頁
Events.OnLoadedTileDefinitions.Add(function()
    if Viewpoint then getTexture("carpentry_02_81_p1") end
end)

-- 引擎畫牆時每一點都查深度圖，深度是 0 就不畫（著色器 tileWithDepth.frag 的 discard），牆上疊的東西用同一張深度圖、也跟著不畫。
-- 所以換一張有洞的深度圖就是真的洞。格子用完、深度圖沒載到都回 false，照舊塗黑
-- shortcut: 格子用完的那台，那面牆也打不過去，和別台不一樣；要同一方向 86 種別的 MOD 的牆在同一次遊戲都破過洞才會發生，真的有人遇到再加格子
local holes, used = {}, { n = 0, w = 0, nt = 0, wt = 0 }
local function holed(name, key, v, north)
    local id = name .. ">" .. v
    if holes[id] == nil then
        holes[id] = false
        local tile = "abouttobreak_hole_" .. Index.holes[key .. "_h" .. v]
        local depth = TileDepthTextureManager.getInstance():getTextureFromTileName(tile)
        local own, slot = Index.walls[name], nil
        if not depth or depth:isEmpty() then return false end
        if own then
            slot = "abouttobreak_wall_01_" .. own + v - 1
        else
            local f = (north and "n" or "w") .. (translucent(name) and "t" or "")
            if used[f] >= Index.holeSlots then return false end
            slot = "abouttobreak_" .. f .. "_01_" .. used[f]
            used[f] = used[f] + 1
        end
        local assign = TileDepthTextureAssignmentManager.getInstance()
        assign:assignTileName("game", slot, tile)
        assign:assignDepthTextureToSprite("game", slot)
        local s = borrow(slot, name)
        if Art.punched(s) then
            s:LoadSingleTexture(name .. "_p" .. v)
            s:setSnowSprite(nil) -- Viewpoint 雪天會改用積雪的圖，那張沒有洞
        end
        -- exterior：看得透的牆引擎不會跟著切低，屋裡的破牆會一片片立著擋住人；圖塊有這個旗標就照切（IsoGridSquare.java:2359）。格子算不算室外另外算，不受影響
        through(s, north and IsoFlagType.transparentN or IsoFlagType.transparentW, IsoFlagType.SpearOnlyAttackThrough, IsoFlagType.exterior)
        holes[id] = s
    end
    return holes[id]
end

-- MOD 的 3D 門沒有破損貼圖：換成沒有模型的圖塊，引擎就改畫它的平面圖，才疊得上通用的破損圖
local flats, flatUsed = {}, 0
local function flattened(name)
    if flats[name] == nil then
        if flatUsed >= Index.flatSlots then return false end
        flats[name] = borrow("abouttobreak_flat_01_" .. flatUsed, name)
        flatUsed = flatUsed + 1
    end
    return flats[name]
end

-- 3D 門：模型、位置、開關動畫全照原版，只換貼圖。每種門的格子由產生器固定配好（common/media/spriteModels.txt 先登記假模型，這裡換掉內容）：
-- 裂開、破洞、玩家自己蓋的門破洞。同一種圖塊地圖上的門也在用，而關著的地圖門引擎一律不讓子彈過（CombatManager.java:2092），只看得過去會變成殭屍看得到人、人打不到牠，所以分開
local doors = {}
local function modelled(o, name, d, st)
    local n = d.slot + st - 1
    if st == 2 and not instanceof(o, "IsoDoor") then n = n + 1 end
    if doors[n] == nil then
        doors[n] = false
        local slot = "abouttobreak_door_0" .. math.floor(n / 512) + 1 .. "_" .. n % 512
        local base = getScriptManager():getSpriteModel(name)
        local m = base and IsoObject.new(getCell(), o:getSquare(), slot):getSpriteModel()
        if m then
            local tex = DIR .. "door_" .. d.tex .. "_" .. st
            -- mipmap（旗標 64）要和原版那張一致：引擎看貼圖有沒有 mipmap 決定混色（IsoObjectModelDrawer.java:570-572），門半透明時
            --（打開、牆被切低）沒有的那種比較深。一般門的貼圖來自圖塊包，有；柵門圖集是單獨的 PNG，沒有。
            -- 同名貼圖只認第一次載入的旗標，所以趕在模型用到之前載
            Texture.getSharedTexture("media/textures/" .. tex .. ".png", (getCore():getOptionTextureCompression() and 4 or 0) + (d.tex == "fences" and 0 or 64))
            m:set(base)
            m:setTextureName(tex)
            m:setRuntimeString(base:getRuntimeString()) -- set() 不複製這個
            doors[n] = borrow(slot, name)
            if n == d.slot + 2 and d.tex ~= "fences" then through(doors[n], "doorTrans") end
        end
    end
    return doors[n]
end

-- ---------------------------------------------------------------- 一個物件
-- 座標決定用哪一款洞：每台電腦、每次讀檔都一樣，不用存也不用同步
local function variant(x, y)
    return math.abs(x * 5 + y * 7 + math.floor(x / 3) + math.floor(y / 3) * 2) % 3 + 1
end

-- 讓牆或門看起來像第 st 段（0＝完好）。flat＝洞只塗黑：fire 連圖塊也不借，dark 照借（規則不變，只是畫不出洞）。
-- k.mine＝它現在用著的借來的圖塊、k.mark＝掛上去的破損圖、k.hole＝真的有洞、看得穿、k.pass＝引擎當它看得透、k.stale＝剛切過沙盒選項，格子要重算
function Art.wear(o, k, st, flat)
    local spr, north = o:getSprite(), o:getNorth()
    local name = spr and spr:getName()
    local b = st > 0 and name and Art.base(name, spr)
    local mine, hole, key, foot = nil, false, nil, nil
    if b and b.door then
        mine = modelled(o, name, b.door, st)
        hole = mine and st == 2 and b.door.tex ~= "fences" -- 柵欄門只畫破損，沒有挖空
    elseif b then
        key = b.key .. "_" .. st
        if b.flat then
            mine = flattened(name)
            if not mine then key = nil end
        elseif st == 2 and b.hole and flat ~= "fire" then
            local v = variant(o:getX(), o:getY())
            mine = holed(name, b.key, v, north)
            if mine and not flat then key, hole = b.key .. "_h" .. v, true end
        end
        if M.on.feet and Index.feet[b.key] and not b.group then foot = b.key .. "_f" .. st end
    end
    local want = mine or spr
    if not mine and spr and spr == k.mine then want = getSprite(name) end -- 不是我們那塊：開關門、上漆時引擎已經換掉了，不要換回舊的
    if want ~= spr then o:setSprite(want) end
    local pass = Art.shoot and mine and passes[mine] ~= nil or false
    if pass ~= (k.pass or false) or k.stale and k.mine and passes[k.mine] or pass and want ~= spr then recalc(o) end -- 開關門、上漆時引擎自己照原本的圖塊算過一次，換回來要再算
    k.mine, k.hole, k.pass, k.stale = mine or nil, hole, pass, false
    k.mark = Art.overlays(o, key, foot, north)
end
