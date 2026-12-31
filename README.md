# Minidoracat About To Break

門、窗和牆被殭屍打到快破時，會先裂開、再破洞，一眼就看出哪裡最危險

> 地圖上房子原本的牆，原版沒有血量、打不壞。裝了這個 MOD，預設只有木造房子（外牆全是木頭）的牆會被殭屍打壞；磚、石、水泥、金屬的外牆照樣打不壞。沙盒選項可以改。

Project Zomboid Build 42 MOD。

## 功能

- 血量剩八成時裂開，剩四成時牆和門破洞、窗戶布滿裂痕；修好就變回原樣
- 自己蓋的牆和柵欄（木、原木、金屬、磚、石、灰泥）、自己蓋的和地圖上的門（單扇、柵門、雙扇大門、車庫門）、窗戶都有
- 牆和多數單扇門上的洞看得到後面，也看得到正在打的殭屍
- 人在屋裡、面前的牆被遊戲壓低時，牆腳露出破損，快破的地方放一個小圖示
- 牆和你蓋的單扇門破洞後，可以從洞開槍，殭屍和其他玩家也看得到你；人和殭屍照樣過不去。沙盒選項「從破洞開槍」可以關掉（預設打開）
- 地圖上木造房子的牆：三隻以上殭屍在你那棟的牆邊卡了大約十秒，就會開始敲那面牆。沙盒選項可以改成都打不壞、加上別棟的木板和石膏隔間，或一隻就會主動敲近的牆。被盯上的牆還沒挨打也算打得壞，玩家也打得壞。轉角那一格和地下室不會破
- 自己蓋的磚、石、金屬牆預設打不壞（殭屍照樣會敲），沙盒選項可以關掉
- 木牆和門的耐久照原版。例外是多人的窗戶，同一扇窗的血量大家共用、傷會留著（伺服器也要裝）
- 窗戶、門、牆、牆腳、小圖示在「選項 → 模組」各有開關
- 搭配 Project Viewpoint 的 3D 視角（單人測過）：牆、門、窗都看得出破損，自己蓋的牆破洞看得到後面；上漆、壁紙和其他 MOD 的牆洞是黑的，沒有小圖示
- 移除後，門、窗、自己蓋的牆都是原版的樣子。被殭屍盯上過的地圖牆例外：會存進存檔（還沒挨打也算），移除後殭屍和玩家都還是打得壞，倒掉的不會回來

## 安裝

- Steam Workshop：https://steamcommunity.com/sharedfiles/filedetails/?id=3867014129
- 手動安裝：把 `MOD/MinidoracatAboutToBreakFor42/Contents/mods/MinidoracatAboutToBreakFor42` 複製到 `%USERPROFILE%\Zomboid\mods\` 並將資料夾改名為 `MinidoracatAboutToBreakFor42`

## 開發

- `link_workshop.bat`：手動同步、唯讀狀態與歸檔卸載；MOD 以實體副本放入 `Zomboid\Workshop\` 與 `Zomboid\mods\`，不使用目錄連結
- `PZ_Test.bat`：暗色點選視窗，啟動前增量同步目前 MOD 與家族依賴；首次預設 no-Steam，之後記住各專案的選擇。需要換檔但遊戲仍在執行時拒絕同步與新啟動，不停止既有遊戲；完整驗證與資料邊界見 `../pz-family-docs/tools.md`
- `Publish_Workshop.bat`：發布到 Steam Workshop（需 Steam 用戶端已登入；可選擇只更新內容／封面／簡介；首發仍走遊戲內上傳器）

### 重做貼圖

`scripts/art/gen.py` 從本機的遊戲檔產生全部貼圖、圖塊檔與 `Index.lua`（約 6 分鐘，需要 Pillow、NumPy）。遊戲更新後圖塊有變才要重跑。

## 版本

版本號格式：`{PZ 版本}-{mod 版本}`（例 `42.23.0-0.1.0`），詳見 [CHANGELOG.md](CHANGELOG.md)。

## 作者

Minidoracat — [Discord](https://discord.gg/Gur2V67) | [Twitch](https://www.twitch.tv/minidoracat)
