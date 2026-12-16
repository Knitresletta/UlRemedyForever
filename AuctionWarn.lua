-- Auction vendor warning: a small box under the Post button when what you
-- are about to post would pay no more than a vendor does.
--
-- The auction house keeps 5% of a sale (seen in the sale letters on
-- Forever: 6500 of 130000, 36 of 720, rounded down). So an auction is only
-- worth it when price minus that cut is above the vendor price. The
-- deposit is left out of the sum: it comes back when the auction sells.
--
-- The box only tells you; it never stops a post. It follows the Auction
-- Prices switch.
--
-- It reads the sell panel a few times a second while the auction house is
-- open: the item (ItemDisplay:GetItemID), the price per item
-- (PriceInput:GetAmount) and the quantity (GetQuantity). Names verified by
-- probe on the commodities panel 13.12.2026; the item panel is assumed to
-- be built the same way and every read is guarded. Nothing is written to
-- the client's frames: the box is a child of the auction house window,
-- anchored under the panel's Post button.
--
-- While it is at it, it tells AuctionSales.lua the name of the item in the
-- panel: the letter you get for a sale carries only the name.

local CUT = 0.05              -- your faction's house; the goblin house takes 15% (UlRemedy.AuctionCut)
local PANELS = { "CommoditiesSellFrame", "ItemSellFrame" }

local box, watcher
local last = { why = "not run yet" }

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.auction
end

local function Plain(v)
    if type(v) ~= "number" then return nil end
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end

local function Call(obj, method)
    if type(obj) ~= "table" or type(obj[method]) ~= "function" then return nil end
    local ok, value = pcall(obj[method], obj)
    if ok then return value end
end

local function ShownPanel()
    local ah = AuctionHouseFrame
    if not ah then return nil end
    for _, key in ipairs(PANELS) do
        local p = ah[key]
        if type(p) == "table" and Call(p, "IsShown") then return p, key end
    end
end

-- What the panel holds: itemID, price per item, quantity. nil when empty.
local function Read(panel)
    local itemID = Plain(Call(panel.ItemDisplay, "GetItemID"))
    if not itemID or itemID <= 0 then return nil end
    local price = Plain(Call(panel.PriceInput, "GetAmount")) or 0
    local qty = Plain(Call(panel, "GetQuantity")) or 1
    if qty < 1 then qty = 1 end
    return itemID, price, qty
end

-- Returns vendorTotal, netTotal when the vendor pays as much or more.
local function Verdict(itemID, price, qty)
    if price <= 0 then return nil end
    local vendor = Plain(UlRemedy.ItemVendorPrice and UlRemedy.ItemVendorPrice(itemID))
    if not vendor or vendor <= 0 then return nil end
    local total = price * qty
    local cut = (UlRemedy.AuctionCut and UlRemedy.AuctionCut()) or CUT
    local net = total - math.floor(total * cut)
    local vendorTotal = vendor * qty
    if net <= vendorTotal then return vendorTotal, net end
end

local function Build()
    box = CreateFrame("Frame", "UlRemedyAuctionWarnBox", AuctionHouseFrame, "BackdropTemplate")
    box:SetSize(300, 46)
    -- Same reason as the Scan button: the window's art covers children at
    -- nearby frame levels.
    box:SetFrameStrata("DIALOG")
    box:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    box:SetBackdropColor(0.25, 0.05, 0.05, 0.95)
    box:SetBackdropBorderColor(1, 0.3, 0.3)
    box.title = box:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    box.title:SetPoint("TOP", 0, -7)
    box.title:SetTextColor(1, 0.4, 0.4)
    box.title:SetText("A vendor pays more")
    box.text = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    box.text:SetPoint("TOP", box.title, "BOTTOM", 0, -4)
    box:Hide()
end

local function Refresh()
    if not Enabled() then
        if box then box:Hide() end
        last.why = "switched off"
        return
    end
    local panel, key = ShownPanel()
    if not panel then
        if box then box:Hide() end
        last.why = "no sell panel shown"
        return
    end
    local itemID, price, qty = Read(panel)
    last.panel, last.itemID, last.price, last.qty = key, itemID, price, qty
    if not itemID then
        if box then box:Hide() end
        last.why = "no item in the panel"
        return
    end
    if UlRemedy.AuctionSalesLearn then
        local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)
        if type(name) == "string" then UlRemedy.AuctionSalesLearn(name, itemID) end
    end
    local vendorTotal, net = Verdict(itemID, price, qty)
    if not vendorTotal then
        if box then box:Hide() end
        last.why = "auction pays more, or no vendor price"
        return
    end
    if not box then Build() end
    local of = qty > 1 and (" for " .. qty) or ""
    box.text:SetText("Vendor " .. UlRemedy.MoneyText(vendorTotal) .. of .. "   Auction " .. UlRemedy.MoneyText(net) .. " after the cut")
    box:SetWidth(math.max(220, (box.text:GetStringWidth() or 0) + 24))
    box:ClearAllPoints()
    if type(panel.PostButton) == "table" then
        box:SetPoint("TOP", panel.PostButton, "BOTTOM", 0, -6)
    else
        box:SetPoint("BOTTOM", panel, "BOTTOM", 0, 8)
    end
    box:Show()
    last.why = "shown"
end

local function Safe()
    local ok, err = pcall(Refresh)
    if not ok and err ~= last.error then
        last.error = err
        print(UlRemedy.name .. ": auction warning: " .. tostring(err))
    end
end

-- The watcher is a child of the auction house window, so it only runs
-- while that is open.
local function Watch()
    if watcher or not AuctionHouseFrame then return end
    watcher = CreateFrame("Frame", nil, AuctionHouseFrame)
    local since = 0
    watcher:SetScript("OnUpdate", function(_, elapsed)
        since = since + elapsed
        if since < 0.15 then return end
        since = 0
        Safe()
    end)
end

function UlRemedy.AuctionWarnDebug()
    print(UlRemedy.name .. ": auction warning: " .. tostring(last.why)
        .. ", panel " .. tostring(last.panel) .. ", item " .. tostring(last.itemID)
        .. ", price " .. tostring(last.price) .. ", quantity " .. tostring(last.qty)
        .. (last.error and (", last error: " .. tostring(last.error)) or ""))
end

-- For the headless test.
UlRemedy.AuctionWarnVerdict = Verdict

local frame = CreateFrame("Frame", "UlRemedyAuctionWarnFrame")
pcall(frame.RegisterEvent, frame, "AUCTION_HOUSE_SHOW")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 ~= "Blizzard_AuctionHouseUI" then return end
    Watch()
    if not watcher then C_Timer.After(1, Watch) end
end)
