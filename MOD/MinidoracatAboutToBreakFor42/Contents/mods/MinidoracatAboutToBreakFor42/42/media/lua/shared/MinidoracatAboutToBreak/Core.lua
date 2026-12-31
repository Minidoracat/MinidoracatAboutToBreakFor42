-- 兩端共用：命名空間、分段門檻、窗戶血量封包的名字與間隔
MinidoracatAboutToBreak = MinidoracatAboutToBreak or {}
local M = MinidoracatAboutToBreak

M.MODULE = "MinidoracatAboutToBreakFor42"
M.LOCK = 3000 -- 一扇窗聽同一台的，這麼久沒回報才換人（毫秒）
M.GAP = 1000 -- 一扇窗多久送一次（毫秒）

-- 0 完好、1 裂開（剩八成以下）、2 快破（剩四成以下）。
-- 血量比例是 Java 的 float，剛好八成讀到的是 0.80000001、四成是 0.40000001，門檻不留一點就會漏掉
function M.stage(cond)
    if cond > 0.80001 then return 0 end
    if cond > 0.40001 then return 1 end
    return 2
end

-- 過了多久；電腦時間往回調過就當作很久，不然會一直等
function M.since(at, now)
    if now < at then return math.huge end
    return now - at
end

function M.near(p, x, y)
    return math.abs(p:getX() - x) < 100 and math.abs(p:getY() - y) < 100
end

function M.findWindow(x, y, z, north)
    local sq = getCell():getGridSquare(x, y, z)
    local objs = sq and sq:getObjects()
    for i = 0, (objs and objs:size() or 0) - 1 do
        local o = objs:get(i)
        if instanceof(o, "IsoWindow") and o:isNorth() == north then return o end
    end
    return nil
end

-- 借一格自己的空圖塊（AboutToBreak.tiles）裝成 name：編號、名字、屬性都照抄，所以存檔和封包裡還是原本那塊。
-- 空圖塊先標好了 cutN／cutW、BurntTile：這些是 Java 欄位、Lua 設不了，引擎切牆、拆牆、燒牆直接看它們（IsoGridSquare.java:4560、6280）
local ids
function M.borrow(slot, name)
    local s, orig = IsoSpriteManager.instance:getSprite(slot), getSprite(name)
    s:getProperties():Clear()
    s:AddProperties(orig)
    s:getProperties():CreateKeySet() -- Clear 把鍵清單也清了；不重建，算格子屬性時文字屬性會漏（PropertyContainer.java:53-73）
    s:setTileType(orig:getTileType())
    s:setName(name)
    -- setSpriteID 會連帶改「編號 -> 圖塊」對照表。遊戲那份在載入地圖的執行緒也會讀，所以在自己的管理員上改，不去動它
    ids = ids or IsoSpriteManager.new()
    ids:AddSprite(slot, s:getID())
    IsoSprite.setSpriteID(ids, orig:getID(), s)
    return s
end

-- 門的空圖塊一組 512 格，第 n 格叫什麼
function M.doorTile(n)
    return "abouttobreak_door_0" .. math.floor(n / 512) + 1 .. "_" .. n % 512
end
