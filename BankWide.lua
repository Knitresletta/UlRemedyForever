-- Wide Bank: the bank shows every slot at once and grows sideways
-- instead of splitting into pages.
--
-- Forever's bank is one grid of 8 x 11 slots. When the bank holds more
-- slots than fit (bank bags add to the total), Blizzard splits them over
-- pages with a tab per page on the right edge. A page is not a
-- container, just the next stretch of the same run of slots. This module
-- puts the slots of the other pages in extra columns to the right of the
-- grid, widens the window to fit and hides the page tabs.
--
-- How: Blizzard still builds its own page. After it has, the module
-- takes more buttons from the same pool (BankPanel.itemButtonPool) for
-- the slots Blizzard left out, sets them up the way Blizzard does
-- (button:Init) and anchors every button itself. Because the extra
-- buttons live in Blizzard's pool, Blizzard's own refreshing, searching
-- and sorting reach them like any other, and they are handed back when
-- Blizzard rebuilds the page.
--
-- The first 88 slots stay exactly where Blizzard puts them. Slots past
-- those fill the extra columns row by row, so buying a bank bag adds
-- columns on the right and moves nothing that was already there.
--
-- Left alone on purpose: the bag slot row, the purchase button, the
-- money line and everything else in the window, and a bank that fits on
-- one page (nothing to do there).

local FIRST_X, FIRST_Y = 47, -63   -- first slot from BankPanel's top left
local STEP_X, STEP_Y = 50, 47      -- slot plus gap (37 + 13, 37 + 10)
local PAGE_COLUMNS = 8             -- Blizzard's grid

local baseWidth                    -- BankFrame's width as Blizzard set it
local working = false              -- true while the module lays out
local last = {}                    -- what the last layout did, for /ur bank

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.bankwide
end

-- Every slot of the character bank in Blizzard's order: tab by tab,
-- slot by slot.
local function AllSlots()
    local slots = {}
    local ok, ids = pcall(C_Bank.FetchPurchasedBankTabIDs, BankPanel.bankType)
    if not ok or type(ids) ~= "table" then return slots end
    for _, tabID in ipairs(ids) do
        for slot = 1, C_Container.GetContainerNumSlots(tabID) do
            slots[#slots + 1] = { tab = tabID, slot = slot }
        end
    end
    return slots
end

local function HidePageTabs()
    local pool = BankFrame.bankPageTabPool
    if not (pool and pool.EnumerateActive) then return end
    for tab in pool:EnumerateActive() do tab:Hide() end
end

local function SetWidth(width)
    BankFrame:SetWidth(width)
    BankPanel:SetWidth(width)
end

local function LayoutNow()
    if working or not Enabled() then return end
    if not (BankFrame and BankPanel and BankFrame:IsShown()) then return end
    local pool = BankPanel.itemButtonPool
    local perPage = BankPanel.maximumTotalSlotsPerPage
    if not (pool and pool.EnumerateActive and pool.Acquire and perPage) then
        last = { note = "the bank panel is not built the way the module expects" }
        return
    end
    if BankPanel.bankType ~= Enum.BankType.Character then return end

    local slots = AllSlots()
    local total = #slots
    last = { total = total, perPage = perPage, blizzard = 0, added = 0 }
    if total <= perPage then
        -- One page: Blizzard's layout is already the whole bank.
        if baseWidth and BankFrame:GetWidth() ~= baseWidth then SetWidth(baseWidth) end
        return
    end

    working = true
    local byKey = {}
    for button in pool:EnumerateActive() do
        if button.bankTabID and button.containerSlotID then
            byKey[button.bankTabID * 1000 + button.containerSlotID] = button
            last.blizzard = last.blizzard + 1
        end
    end

    local rows = math.ceil(perPage / PAGE_COLUMNS)
    local extraColumns = math.ceil((total - perPage) / rows)
    for i, s in ipairs(slots) do
        local key = s.tab * 1000 + s.slot
        local button = byKey[key]
        if not button then
            button = pool:Acquire()
            if button.Init then
                button:Init(BankPanel.bankType, s.tab, s.slot)
            else
                button.bankType, button.bankTabID, button.containerSlotID = BankPanel.bankType, s.tab, s.slot
                if button.Refresh then button:Refresh() end
            end
            button:Show()
            last.added = last.added + 1
        end
        local index = i - 1
        local column, row
        if index < perPage then
            column, row = index % PAGE_COLUMNS, math.floor(index / PAGE_COLUMNS)
        else
            local over = index - perPage
            column, row = PAGE_COLUMNS + over % extraColumns, math.floor(over / extraColumns)
        end
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", BankPanel, "TOPLEFT", FIRST_X + column * STEP_X, FIRST_Y - row * STEP_Y)
    end

    if not baseWidth then baseWidth = 479 end
    SetWidth(baseWidth + extraColumns * STEP_X)
    HidePageTabs()
    last.extraColumns = extraColumns
    last.width = BankFrame:GetWidth()
    working = false
end

-- A Lua error halfway through must not leave the module switched off
-- for the rest of the session.
local function Layout()
    local ok, err = pcall(LayoutNow)
    working = false
    if not ok then last.note = "layout failed: " .. tostring(err) end
end

-- Blizzard's own layout, back the way it was.
local function Restore()
    if not (BankFrame and BankPanel) then return end
    if baseWidth then SetWidth(baseWidth) end
    if not BankFrame:IsShown() then return end
    working = true
    pcall(BankPanel.GenerateItemSlotsForSelectedTab, BankPanel)
    pcall(BankFrame.UpdateWidthForSelectedTab, BankFrame)
    pcall(BankFrame.RefreshPageTabs, BankFrame)
    working = false
end

function UlRemedy.RefreshBankWide()
    if Enabled() then Layout() else Restore() end
end

local hooked = false
local function Hook()
    if hooked or not (BankFrame and BankPanel) then return end
    hooked = true
    if BankPanel.GenerateItemSlotsForSelectedTab then
        hooksecurefunc(BankPanel, "GenerateItemSlotsForSelectedTab", Layout)
    end
    if BankFrame.UpdateWidthForSelectedTab then
        hooksecurefunc(BankFrame, "UpdateWidthForSelectedTab", function()
            -- Blizzard has just set its own width: remember it, then widen again.
            if not working then
                baseWidth = BankFrame:GetWidth()
                Layout()
            end
        end)
    end
    if BankFrame.RefreshPageTabs then
        hooksecurefunc(BankFrame, "RefreshPageTabs", function()
            if not working and Enabled() and last.extraColumns then HidePageTabs() end
        end)
    end
    BankFrame:HookScript("OnShow", Layout)
end

local frame = CreateFrame("Frame", "UlRemedyBankWideFrame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("BANKFRAME_OPENED")
frame:SetScript("OnEvent", function()
    Hook()
    if hooked and BankFrame:IsShown() then Layout() end
end)

-- /ur bank: what the module saw and did on its last layout. The method
-- names of the item buttons and page tabs go to the saved variables
-- (UlRemedyForeverDB.probe), read after a /reload.
function UlRemedy.BankWideDebug()
    local p = "|cffffcc00Wide Bank|r: "
    print(p .. (Enabled() and "on" or "off") .. ", hooked " .. tostring(hooked)
        .. ", bank " .. ((BankFrame and BankFrame:IsShown()) and "open" or "closed") .. ".")
    if last.note then print(p .. last.note .. ".") end
    if last.total then
        print(p .. last.total .. " slots, " .. tostring(last.perPage) .. " per page, "
            .. last.blizzard .. " buttons from Blizzard, " .. last.added .. " added, "
            .. tostring(last.extraColumns or 0) .. " extra columns, width "
            .. tostring(last.width and math.floor(last.width + 0.5) or "unchanged")
            .. " (Blizzard's " .. tostring(baseWidth and math.floor(baseWidth + 0.5)) .. ").")
    else
        print(p .. "no layout yet. Open the bank first.")
    end
    local out = { "bank debug at " .. date("%Y-%m-%d %H:%M:%S") }
    local function Methods(label, object)
        local names = {}
        for k, v in pairs(object or {}) do
            if type(k) == "string" then names[#names + 1] = k .. " (" .. type(v) .. ")" end
        end
        table.sort(names)
        out[#out + 1] = label .. ": " .. table.concat(names, ", ")
    end
    Methods("BankPanelItemButtonMixin", BankPanelItemButtonMixin)
    Methods("CamelotBankPanelItemButtonMixin", CamelotBankPanelItemButtonMixin)
    Methods("BankPageTabMixin", BankPageTabMixin)
    if BankFrame and BankFrame.bankPageTabPool and BankFrame.bankPageTabPool.EnumerateActive then
        local n, shown = 0, 0
        for tab in BankFrame.bankPageTabPool:EnumerateActive() do
            n = n + 1
            if tab:IsShown() then shown = shown + 1 end
        end
        out[#out + 1] = "page tabs: " .. n .. " active, " .. shown .. " shown"
        print(p .. n .. " page tabs, " .. shown .. " shown.")
    end
    UlRemedyForeverDB.probe = out
end
