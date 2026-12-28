require "import"
import "com.androlua.Http"
import "com.androlua.LuaDialog"
import "android.widget.*"
import "android.view.*"
import "android.content.Context"
import "android.content.Intent"
import "android.net.Uri"
import "android.os.*"
import "android.app.*"
import "java.io.*"

local context = activity or service
local mainHandler = Handler(Looper.getMainLooper())
local mainDialog = nil

local CURRENT_VERSION = "2.8"
local HOSTS = _G.IR_HOSTS or {
  "https://ahmed-ghazy-95.github.io/app_policies/jieshuo/import-resources/",
  "https://raw.githubusercontent.com/Ahmed-ghazy-95/app_policies/main/jieshuo/import-resources/",
  "https://cdn.jsdelivr.net/gh/Ahmed-ghazy-95/app_policies@main/jieshuo/import-resources/"
}
local PLUGIN_PATH = _G.IR_ADDON_PATH or ""

local TELEGRAM_CHANNEL_URL = "https://t.me/JieshuoCommunity"
local TELEGRAM_GROUP_URL = "https://t.me/JieshuoCommunityDiscussion"
local UPDATE_BASE = "https://raw.githubusercontent.com/Ahmed-ghazy-95/radio_update1995/main/ImportResources/"
local ADS_URL = "https://raw.githubusercontent.com/Ahmed-ghazy-95/radio_update1995/main/ads.txt"
local updateInProgress = false

local ROOT = "/storage/emulated/0"

local FOLDERS = {
  { path = ROOT .. "/Download", deep = true, label = "التنزيلات" },
  { path = ROOT .. "/Download/Telegram", deep = true, label = "Telegram في التنزيلات" },
  { path = ROOT .. "/Telegram", deep = true, label = "Telegram في وحدة التخزين" },
  { path = ROOT .. "/Android/media/org.telegram.messenger/Telegram", deep = true, label = "Telegram في ميديا" },
  { path = ROOT .. "/Android/media/com.whatsapp/WhatsApp/Documents", deep = true, label = "WhatsApp Documents" },
  { path = ROOT .. "/Android/media/com.whatsapp.w4b/WhatsApp Business/Documents", deep = true, label = "WhatsApp Business Documents" },
  { path = ROOT .. "/Android/media/com.whatsapp/WhatsApp", deep = false, label = "WhatsApp في ميديا" },
  { path = ROOT .. "/解说/Download", deep = true, label = "جيشو / Download" },
  { path = ROOT, deep = false, label = "وحدة التخزين الداخلية" }
}

local EXTENSIONS = { ppk = true, xpk = true, sbk = true }

local TYPES = {
  { id = "all", label = "الكل" },
  { id = "ppk", label = "الإضافات" },
  { id = "xpk", label = "الأدوات" },
  { id = "sbk", label = "المؤثرات الصوتية" }
}

local SORTS = {
  { id = "new", label = "الأحدث" },
  { id = "old", label = "الأقدم" },
  { id = "nameAsc", label = "الاسم تصاعديًا" },
  { id = "nameDesc", label = "الاسم تنازليًا" },
  { id = "big", label = "الأكبر حجمًا" },
  { id = "small", label = "الأصغر حجمًا" }
}

local currentType = "all"
local currentSort = "new"

function trim(s)
  if s == nil then return "" end
  return tostring(s):gsub("^%s*(.-)%s*$", "%1")
end

function runOnUi(callback)
  mainHandler.post(Runnable({ run = callback }))
end

function showToast(msg)
  runOnUi(function()
    pcall(function() Toast.makeText(context, msg, Toast.LENGTH_SHORT).show() end)
  end)
end

function speakFeedback(message)
  pcall(function() service.postSpeak(0, tostring(message or "")) end)
end

function inBackground(fn)
  local ok = pcall(function()
    Thread(function() fn() end).start()
  end)
  if not ok then fn() end
end

function extensionOf(name)
  local ext = tostring(name or ""):match("%.([%w]+)$")
  if not ext then return "" end
  return ext:lower()
end

function addFile(list, file)
  local name = file.getName()
  if not EXTENSIONS[extensionOf(name)] then return end
  table.insert(list, {
    path = file.getAbsolutePath(),
    name = name,
    size = file.length(),
    time = file.lastModified(),
    folder = ""
  })
end

function scanFolder(folder, list, seen)
  local dir = File(folder.path)
  if not dir.exists() then return end
  local function walk(d, depth)
    local files = d.listFiles()
    if not files then return end
    for i = 0, #files - 1 do
      local f = files[i]
      if f.isDirectory() then
        if folder.deep and depth < 6 then
          walk(f, depth + 1)
        end
      else
        local path = f.getAbsolutePath()
        if not seen[path] then
          seen[path] = true
          local before = #list
          addFile(list, f)
          if #list > before then
            list[#list].folder = folder.label
          end
        end
      end
    end
  end
  walk(dir, 0)
end

function scanAll()
  local list = {}
  local seen = {}
  for _, folder in ipairs(FOLDERS) do
    pcall(function() scanFolder(folder, list, seen) end)
  end
  return list
end

function sortList(list, mode)
  local function nameOf(item) return tostring(item.name):lower() end
  table.sort(list, function(a, b)
    if mode == "new" then return a.time > b.time end
    if mode == "old" then return a.time < b.time end
    if mode == "nameAsc" then return nameOf(a) < nameOf(b) end
    if mode == "nameDesc" then return nameOf(a) > nameOf(b) end
    if mode == "big" then return a.size > b.size end
    if mode == "small" then return a.size < b.size end
    return a.time > b.time
  end)
  return list
end

function sizeText(bytes)
  if bytes >= 1048576 then
    return string.format("%.1f ميجا", bytes / 1048576)
  elseif bytes >= 1024 then
    return string.format("%.0f كيلو", bytes / 1024)
  end
  return tostring(bytes) .. " بايت"
end

function dateText(ms)
  local ok, text = pcall(function()
    local fmt = java.text.SimpleDateFormat("yyyy/MM/dd HH:mm")
    return fmt.format(java.util.Date(ms))
  end)
  if ok and text then return tostring(text) end
  return ""
end

function fileUri(path)
  local uri = nil
  pcall(function() uri = service.getUriForPath(path) end)
  if not uri then
    pcall(function() uri = Uri.fromFile(File(path)) end)
  end
  return uri
end

function importFile(path)
  local uri = fileUri(path)
  if not uri then
    showToast("تعذر فتح الملف")
    return false
  end
  local ok = pcall(function()
    local intent = Intent(Intent.ACTION_VIEW)
    intent.setDataAndType(uri, "application/octet-stream")
    intent.addFlags(0x10000000)
    intent.addFlags(1)
    pcall(function() intent.setPackage(service.getPackageName()) end)
    service.startActivity(intent)
  end)
  return ok
end

function shareFile(item)
  local uri = fileUri(item.path)
  if not uri then
    showToast("تعذر مشاركة الملف")
    return
  end
  local ok = pcall(function()
    local intent = Intent(Intent.ACTION_SEND)
    intent.setType("*/*")
    intent.putExtra(Intent.EXTRA_STREAM, uri)
    intent.addFlags(0x10000000)
    intent.addFlags(1)
    service.startActivity(intent)
  end)
  if not ok then
    showToast("تعذرت المشاركة")
    return
  end
  mainHandler.postDelayed(Runnable({ run = function()
    if mainDialog then pcall(function() mainDialog.dismiss() end) end
  end }), 400)
end

function deleteFile(item)
  local ok = false
  pcall(function() ok = File(item.path).delete() end)
  if ok then
    showToast("تم حذف " .. item.name)
    speakFeedback("اتحذف")
  else
    showToast("تعذر حذف " .. item.name)
    speakFeedback("تعذر الحذف")
  end
  return ok
end

function renameFile(item, newName)
  local ok = false
  pcall(function()
    local oldFile = File(item.path)
    local parent = oldFile.getParentFile()
    local target = File(parent, newName)
    ok = oldFile.renameTo(target)
  end)
  if ok then
    showToast("تم تغيير الاسم إلى " .. newName)
    speakFeedback("تم تغيير الاسم")
  else
    showToast("تعذر تغيير الاسم")
    speakFeedback("تعذر تغيير الاسم")
  end
  return ok
end

function twoButtonDialog(title, text, okLabel, onOk)
  local views = {}
  local layout = {
    LinearLayout,
    orientation = "vertical",
    padding = "20dp",
    layout_width = "fill",
    layout_height = "wrap",
    {
      TextView,
      text = text,
      textSize = 16,
      textColor = "#333333",
      paddingBottom = "16dp"
    },
    {
      LinearLayout,
      orientation = "horizontal",
      layoutDirection = 0,
      layout_width = "fill",
      layout_height = "wrap",
      {
        Button,
        id = "noBtn",
        text = "إلغاء",
        layout_width = "0dp",
        layout_weight = "1",
        padding = "10dp",
        layout_marginRight = "5dp"
      },
      {
        Button,
        id = "yesBtn",
        text = okLabel,
        layout_width = "0dp",
        layout_weight = "1",
        padding = "10dp",
        layout_marginLeft = "5dp"
      }
    }
  }
  local dlg = LuaDialog(context)
  dlg.setTitle(title)
  dlg.setView(loadlayout(layout, views))
  dlg.setCancelable(true)
  views.yesBtn.onClick = function()
    dlg.dismiss()
    if onOk then onOk() end
  end
  views.noBtn.onClick = function()
    dlg.dismiss()
  end
  dlg.show()
end

function confirmImport(item)
  local ok = importFile(item.path)
  if ok then
    showToast("تم إرسال الملف إلى جيشو للاستيراد")
    speakFeedback("تم إرسال الملف إلى جيشو")
  else
    showToast("تعذر الاستيراد")
    speakFeedback("تعذر الاستيراد")
  end
end

function showRename(item)
  local views = {}
  local layout = {
    LinearLayout,
    orientation = "vertical",
    padding = "20dp",
    layout_width = "fill",
    layout_height = "wrap",
    {
      TextView,
      text = "الاسم الجديد",
      textSize = 15,
      textColor = "#333333",
      paddingBottom = "8dp"
    },
    {
      EditText,
      id = "nameInput",
      text = item.name,
      layout_width = "fill",
      layout_height = "wrap",
      padding = "10dp"
    },
    {
      LinearLayout,
      orientation = "horizontal",
      layoutDirection = 0,
      layout_width = "fill",
      layout_height = "wrap",
      layout_marginTop = "12dp",
      {
        Button,
        id = "cancelBtn",
        text = "إلغاء",
        layout_width = "0dp",
        layout_weight = "1",
        padding = "10dp",
        layout_marginRight = "5dp"
      },
      {
        Button,
        id = "okBtn",
        text = "تغيير",
        layout_width = "0dp",
        layout_weight = "1",
        padding = "10dp",
        layout_marginLeft = "5dp"
      }
    }
  }
  local dlg = LuaDialog(context)
  dlg.setTitle("إعادة تسمية")
  dlg.setView(loadlayout(layout, views))
  dlg.setCancelable(true)
  views.okBtn.onClick = function()
    local newName = trim(views.nameInput.getText().toString())
    dlg.dismiss()
    if newName == "" then
      showToast("يرجى كتابة الاسم")
      return
    end
    renameFile(item, newName)
    if afterChange then afterChange() end
  end
  views.cancelBtn.onClick = function()
    dlg.dismiss()
  end
  dlg.show()
end

function showFileMenu(item)
  local labels = { "تحديد", "استيراد", "حذف", "مشاركة", "إعادة تسمية" }
  local views = {}
  local layout = {
    LinearLayout,
    orientation = "vertical",
    padding = "16dp",
    layout_width = "fill",
    layout_height = "wrap",
    {
      TextView,
      text = item.name,
      textSize = 15,
      textColor = "#333333",
      paddingBottom = "12dp"
    }
  }
  for i, label in ipairs(labels) do
    table.insert(layout, {
      Button,
      id = "m" .. i,
      text = label,
      layout_width = "fill",
      layout_height = "wrap",
      padding = "10dp",
      layout_marginBottom = "6dp"
    })
  end
  table.insert(layout, {
    Button,
    id = "mClose",
    text = "إغلاق",
    layout_width = "fill",
    layout_height = "wrap",
    padding = "10dp"
  })
  local dlg = LuaDialog(context)
  dlg.setTitle("خيارات الملف")
  dlg.setView(loadlayout(layout, views))
  dlg.setCancelable(true)
  views.m1.onClick = function()
    dlg.dismiss()
    if onSelectToggle then onSelectToggle(item) end
  end
  views.m2.onClick = function()
    dlg.dismiss()
    confirmImport(item)
  end
  views.m3.onClick = function()
    dlg.dismiss()
    twoButtonDialog("حذف", "هل تريد حذف " .. item.name .. "؟", "حذف", function()
      deleteFile(item)
      if afterChange then afterChange() end
    end)
  end
  views.m4.onClick = function()
    dlg.dismiss()
    shareFile(item)
  end
  views.m5.onClick = function()
    dlg.dismiss()
    showRename(item)
  end
  views.mClose.onClick = function()
    dlg.dismiss()
  end
  dlg.show()
end

function statePath()
  if PLUGIN_PATH == "" then return "" end
  local dir = PLUGIN_PATH:match("^(.*)/[^/]+$")
  if not dir then return "" end
  return dir .. "/state.txt"
end

function readState()
  local st = { first = false, campaign = 0 }
  local p = statePath()
  if p == "" then return st end
  local f = io.open(p, "r")
  if f then
    local text = f:read("*a") or ""
    f:close()
    if text:match("first=1") then st.first = true end
    local c = text:match("campaign=(%d+)")
    if c then st.campaign = tonumber(c) end
  end
  return st
end

function writeState(st)
  local p = statePath()
  if p == "" then return end
  local f = io.open(p, "w")
  if f then
    f:write("first=" .. (st.first and "1" or "0") .. "\n")
    f:write("campaign=" .. tostring(st.campaign or 0) .. "\n")
    f:close()
  end
end

function openUrl(url)
  if not url or url == "" then return false end
  return pcall(function()
    local intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
    intent.addFlags(0x10000000)
    service.startActivity(intent)
  end)
end

function openJoinLinks()
  openUrl(TELEGRAM_GROUP_URL)
  mainHandler.postDelayed(Runnable({ run = function()
    openUrl(TELEGRAM_CHANNEL_URL)
    if mainDialog then pcall(function() mainDialog.dismiss() end) end
  end }), 1500)
end

function parseAds(text)
  local campaign = 0
  local ad = 0
  local links = {}
  for line in tostring(text):gmatch("[^\r\n]+") do
    local key, value = line:match("^%s*([%w]+)%s*=%s*(.-)%s*$")
    if key == "campaign" then
      campaign = tonumber(value) or 0
    elseif key == "ad" then
      ad = tonumber(value) or 0
    elseif key and key:match("^%d+$") then
      local url = value:match('^"(.*)"$') or value
      links[tonumber(key)] = url
    end
  end
  return campaign, ad, links
end

function checkAds(silent)
  if ADS_URL == "" then return end
  Http.get(ADS_URL .. "?t=" .. os.time(), function(code, body)
    if code ~= 200 or not body then return end
    local campaign, ad, links = parseAds(body)
    if campaign <= 0 then return end
    local st = readState()
    if silent then
      st.campaign = campaign
      writeState(st)
      return
    end
    if campaign > (st.campaign or 0) then
      local url = links[ad]
      if url and url ~= "" then
        openUrl(url)
      end
      st.campaign = campaign
      writeState(st)
    end
  end)
end

function newerThan(a, b)
  local function parts(v)
    local t = {}
    for n in tostring(v):gmatch("%d+") do table.insert(t, tonumber(n)) end
    return t
  end
  local x, y = parts(a), parts(b)
  for i = 1, math.max(#x, #y) do
    local xi, yi = x[i] or 0, y[i] or 0
    if xi > yi then return true end
    if xi < yi then return false end
  end
  return false
end

function askUpdate(online, newCode)
  runOnUi(function()
    local views = {}
    local layout = {
      LinearLayout,
      orientation = "vertical",
      padding = "20dp",
      layout_width = "fill",
      layout_height = "wrap",
      {
        TextView,
        text = "صدرت النسخة " .. online .. ". يجب التحديث للمتابعة.",
        textSize = 16,
        textColor = "#333333",
        paddingBottom = "16dp"
      },
      {
        Button,
        id = "okBtn",
        text = "تحديث",
        layout_width = "fill",
        layout_height = "wrap",
        padding = "10dp"
      }
    }
    local dlg = LuaDialog(context)
    dlg.setTitle("تحديث متاح")
    dlg.setView(loadlayout(layout, views))
    dlg.setCancelable(true)
    views.okBtn.onClick = function()
      dlg.dismiss()
      performUpdate(newCode, online)
    end
    pcall(function()
      dlg.setOnCancelListener({
        onCancel = function()
          pcall(function() dlg.dismiss() end)
          if mainDialog then pcall(function() mainDialog.dismiss() end) end
        end
      })
    end)
    dlg.show()
  end)
end

function performUpdate(newCode, online)
  if updateInProgress or PLUGIN_PATH == "" then return end
  updateInProgress = true
  local ok = pcall(function()
    local out = io.open(PLUGIN_PATH, "w")
    out:write(newCode)
    out:close()
  end)
  updateInProgress = false
  if ok and File(PLUGIN_PATH).length() > 500 then
    showToast("تم التحديث إلى النسخة " .. tostring(online or ""))
    speakFeedback("تم التحديث")
    if mainDialog then pcall(function() mainDialog.dismiss() end) end
    mainHandler.postDelayed(Runnable({
      run = function()
        local func = loadfile(PLUGIN_PATH)
        if func then pcall(func) end
      end
    }), 1200)
  else
    showToast("تعذر التحديث")
    speakFeedback("تعذر التحديث")
  end
end

function checkUpdate()
  if PLUGIN_PATH == "" or updateInProgress then return end
  local stamp = tostring(os.time())
  local queue = {}
  for _, host in ipairs(HOSTS) do table.insert(queue, host) end
  table.insert(queue, UPDATE_BASE)
  local index = 0

  local function tryNext()
    index = index + 1
    local host = queue[index]
    if not host then return end
    Http.get(host .. "version.txt?t=" .. stamp, function(code, response)
      local online = trim(response)
      if code ~= 200 or online == "" or not newerThan(online, CURRENT_VERSION) then
        tryNext()
        return
      end
      Http.get(host .. "main.lua?t=" .. stamp, function(code2, newCode)
        if code2 ~= 200 or not newCode or #newCode < 500 then
          tryNext()
          return
        end
        askUpdate(online, newCode)
      end)
    end)
  end
  tryNext()
end

function showMain()
  local views = {}
  local allFiles = {}
  local listFiles = {}
  local selected = {}

  local function selectedItems()
    local out = {}
    for _, item in ipairs(listFiles) do
      if selected[item.path] then table.insert(out, item) end
    end
    return out
  end

  local function allSelectedNow()
    if #listFiles == 0 then return false end
    for _, item in ipairs(listFiles) do
      if not selected[item.path] then return false end
    end
    return true
  end

  local render = function()
    views.listLayout.removeAllViews()
    if allSelectedNow() then
      views.selectAllBtn.setText("إلغاء تحديد الكل")
    else
      views.selectAllBtn.setText("تحديد الكل")
    end
    if #listFiles == 0 then
      local empty = TextView(context)
      empty.setText("لا توجد ملفات")
      empty.setTextSize(15)
      views.listLayout.addView(empty)
      return
    end
    for _, item in ipairs(listFiles) do
      local btn = Button(context)
      local mark = ""
      if selected[item.path] then mark = "محدد: " end
      btn.setText(mark .. item.name .. "\n" .. item.folder .. " · " .. sizeText(item.size) .. " · " .. dateText(item.time))
      btn.setTextSize(14)
      btn.setAllCaps(false)
      btn.setOnClickListener({
        onClick = function()
          confirmImport(item)
        end
      })
      btn.setOnLongClickListener({
        onLongClick = function()
          showFileMenu(item)
          return true
        end
      })
      views.listLayout.addView(btn)
    end
  end

  function afterChange()
    render()
  end

  function onSelectToggle(item)
    selected[item.path] = not selected[item.path]
    if selected[item.path] then
      speakFeedback("تم التحديد")
    else
      speakFeedback("تم إلغاء التحديد")
    end
    render()
  end

  local function applyFilter()
    listFiles = {}
    for _, item in ipairs(allFiles) do
      if currentType == "all" or extensionOf(item.name) == currentType then
        table.insert(listFiles, item)
      end
    end
    sortList(listFiles, currentSort)
  end

  local layout = {
    LinearLayout,
    orientation = "vertical",
    padding = "14dp",
    layout_width = "fill",
    layout_height = "fill",
    {
      TextView,
      text = "استيراد الموارد " .. CURRENT_VERSION,
      textSize = 16,
      textColor = "#333333",
      paddingBottom = "6dp"
    },
    {
      Spinner,
      id = "typeSpin",
      layout_width = "fill",
      layout_height = "wrap",
      layout_marginBottom = "4dp"
    },
    {
      Spinner,
      id = "sortSpin",
      layout_width = "fill",
      layout_height = "wrap",
      layout_marginBottom = "6dp"
    },
    {
      LinearLayout,
      orientation = "horizontal",
      layout_width = "fill",
      layout_height = "wrap",
      layout_marginBottom = "6dp",
      {
        Button,
        id = "scanBtn",
        text = "فحص",
        layout_width = "fill",
        layout_height = "wrap",
        padding = "8dp"
      }
    },
    {
      ScrollView,
      layout_width = "fill",
      layout_height = "0dp",
      layout_weight = "1",
      {
        LinearLayout,
        id = "listLayout",
        orientation = "vertical",
        layout_width = "fill",
        layout_height = "wrap"
      }
    },
    {
      LinearLayout,
      orientation = "horizontal",
      layout_width = "fill",
      layout_height = "wrap",
      layout_marginTop = "6dp",
      {
        Button,
        id = "deleteSelBtn",
        text = "حذف المحدد",
        layout_width = "0dp",
        layout_weight = "1",
        textSize = "12sp",
        padding = "6dp",
        layout_marginRight = "3dp"
      },
      {
        Button,
        id = "clearListBtn",
        text = "مسح الكل",
        layout_width = "0dp",
        layout_weight = "1",
        textSize = "12sp",
        padding = "6dp",
        layout_marginLeft = "1dp",
        layout_marginRight = "1dp"
      },
      {
        Button,
        id = "importSelBtn",
        text = "استيراد المحدد",
        layout_width = "0dp",
        layout_weight = "1",
        textSize = "12sp",
        padding = "6dp",
        layout_marginLeft = "1dp",
        layout_marginRight = "1dp"
      },
      {
        Button,
        id = "selectAllBtn",
        text = "تحديد الكل",
        layout_width = "0dp",
        layout_weight = "1",
        textSize = "12sp",
        padding = "6dp",
        layout_marginLeft = "3dp"
      }
    },
    {
      LinearLayout,
      orientation = "horizontal",
      layout_width = "fill",
      layout_height = "wrap",
      layout_gravity = "center",
      gravity = "center",
      layout_marginTop = "6dp",
      {
        Button,
        id = "joinBtn",
        text = "الانضمام إلى المجموعات",
        layout_width = "wrap",
        layout_height = "wrap",
        padding = "10dp",
        layout_marginRight = "6dp"
      },
      {
        Button,
        id = "exitBtn",
        text = "خروج",
        layout_width = "wrap",
        layout_height = "wrap",
        padding = "10dp"
      }
    }
  }

  mainDialog = LuaDialog(context)
  mainDialog.setTitle("استيراد الموارد")
  mainDialog.setView(loadlayout(layout, views))
  mainDialog.setCancelable(true)

  local typeLabels = {}
  for _, t in ipairs(TYPES) do table.insert(typeLabels, t.label) end
  local typeAdapter = ArrayAdapter(context, android.R.layout.simple_spinner_item, typeLabels)
  typeAdapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item)
  views.typeSpin.setAdapter(typeAdapter)

  local sortLabels = {}
  for _, t in ipairs(SORTS) do table.insert(sortLabels, t.label) end
  local sortAdapter = ArrayAdapter(context, android.R.layout.simple_spinner_item, sortLabels)
  sortAdapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item)
  views.sortSpin.setAdapter(sortAdapter)

  local doScan

  doScan = function()
    views.scanBtn.setText("جارٍ الفحص…")
    views.scanBtn.setEnabled(false)
    inBackground(function()
      local found = scanAll()
      runOnUi(function()
        allFiles = found
        selected = {}
        applyFilter()
        render()
        speakFeedback("تم العثور على " .. #listFiles .. " ملف")
        views.scanBtn.setText("فحص")
        views.scanBtn.setEnabled(true)
      end)
    end)
  end

  views.typeSpin.onItemSelectedListener = {
    onItemSelected = function(p, v, pos)
      local chosen = TYPES[pos + 1]
      if chosen then
        currentType = chosen.id
        applyFilter()
        render()
      end
    end
  }

  views.sortSpin.onItemSelectedListener = {
    onItemSelected = function(p, v, pos)
      local chosen = SORTS[pos + 1]
      if chosen then
        currentSort = chosen.id
        sortList(listFiles, currentSort)
        render()
      end
    end
  }

  views.scanBtn.onClick = doScan

  views.selectAllBtn.onClick = function()
    if #listFiles == 0 then
      showToast("لا توجد ملفات")
      return
    end
    if allSelectedNow() then
      selected = {}
      speakFeedback("تم إلغاء تحديد الكل")
    else
      for _, item in ipairs(listFiles) do selected[item.path] = true end
      speakFeedback("تم تحديد الكل")
    end
    render()
  end

  views.clearListBtn.onClick = function()
    if #listFiles == 0 then
      showToast("لا توجد ملفات")
      return
    end
    local targets = {}
    for _, item in ipairs(listFiles) do table.insert(targets, item) end
    twoButtonDialog("مسح الكل", "هل تريد حذف جميع الملفات من الجهاز؟ عددها " .. #targets, "نعم", function()
      for _, item in ipairs(targets) do
        deleteFile(item)
      end
      doScan()
    end)
  end

  views.importSelBtn.onClick = function()
    local items = selectedItems()
    if #items == 0 then
      showToast("لم يتم تحديد أي ملف")
      speakFeedback("لم يتم تحديد أي ملف")
      return
    end
    if #items == 1 then
      confirmImport(items[1])
      return
    end
    twoButtonDialog("استيراد المحدد", "هل تريد استيراد " .. #items .. " ملف؟", "استيراد", function()
      for _, item in ipairs(items) do
        importFile(item.path)
      end
      showToast("تم إرسال " .. #items .. " ملف إلى جيشو")
      speakFeedback("تم إرسال الملفات إلى جيشو")
    end)
  end

  views.deleteSelBtn.onClick = function()
    local items = selectedItems()
    if #items == 0 then
      showToast("لم يتم تحديد أي ملف")
      speakFeedback("لم يتم تحديد أي ملف")
      return
    end
    twoButtonDialog("حذف", "هل تريد حذف " .. #items .. " ملف من الجهاز؟", "حذف", function()
      for _, item in ipairs(items) do
        deleteFile(item)
      end
      doScan()
    end)
  end

  views.joinBtn.onClick = function()
    openJoinLinks()
  end

  views.exitBtn.onClick = function()
    mainDialog.dismiss()
  end

  mainDialog.show()
  mainHandler.postDelayed(Runnable({ run = function()
    doScan()
    checkUpdate()
  end }), 300)
end

local state = readState()
if not state.first then
  state.first = true
  writeState(state)
  openJoinLinks()
  checkAds(true)
else
  runOnUi(showMain)
  checkAds(false)
end
return true