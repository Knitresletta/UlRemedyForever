-- Wishlist in the profession window: a recipe's materials in one go.
--
-- A small "Wishlist" button on the recipe page opens the chooser for the
-- recipe that is selected: click a character and every required material
-- of that recipe goes on its list, click again and they come off. Only
-- the recipe you are looking at, never the whole profession.
--
-- Forever uses the newer profession window (ProfessionsFrame, loaded on
-- demand), and the materials are read the way Reagent Tooltip reads them,
-- from C_TradeSkillUI.GetRecipeSchematic. Optional and finishing reagents
-- are left out.

local Wishlist = UlRemedy.Wishlist
local button

local function Enabled()
    return UlRemedy.enabled and UlRemedy.enabled.wishlist and UlRemedy.Inventory ~= nil
end

local function Form()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    return page and page.SchematicForm
end

-- The selected recipe's ID and name.
local function Selected()
    local form = Form()
    if not form then return end
    local info = (form.GetRecipeInfo and form:GetRecipeInfo()) or form.currentRecipeInfo
    if type(info) ~= "table" or type(info.recipeID) ~= "number" then return end
    return info.recipeID, type(info.name) == "string" and info.name or nil
end

local function Materials(recipeID)
    local items, seen = {}, {}
    local schematic = C_TradeSkillUI.GetRecipeSchematic(recipeID, false)
    if not (schematic and schematic.reagentSlotSchematics) then return items end
    local basic = Enum.CraftingReagentType and Enum.CraftingReagentType.Basic
    for _, slot in ipairs(schematic.reagentSlotSchematics) do
        local required = (slot.required ~= false)
            and (basic == nil or slot.reagentType == nil or slot.reagentType == basic)
        if required and slot.reagents then
            for _, reagent in ipairs(slot.reagents) do
                if type(reagent.itemID) == "number" and not seen[reagent.itemID] then
                    seen[reagent.itemID] = true
                    items[#items + 1] = reagent.itemID
                end
            end
        end
    end
    return items
end

local function OnClick()
    local recipeID, name = Selected()
    if not recipeID then
        print(UlRemedy.name .. ": wishlist: no recipe is selected.")
        return
    end
    local items = Materials(recipeID)
    if #items == 0 then
        print(UlRemedy.name .. ": wishlist: this recipe has no materials to list.")
        return
    end
    Wishlist.ChooseFor(items, (name or "Recipe") .. " (" .. #items .. ")")
end

local function Update()
    local form = Form()
    if not form then return end
    if not button then
        button = CreateFrame("Button", "UlRemedyWishlistRecipeButton", form, "UIPanelButtonTemplate")
        button:SetSize(70, 20)
        button:SetPoint("TOPRIGHT", form, "TOPRIGHT", -12, -36)
        button:SetText("Wishlist")
        button:SetFrameLevel(form:GetFrameLevel() + 10)
        button:SetScript("OnClick", function()
            local ok, err = pcall(OnClick)
            if not ok then print(UlRemedy.name .. ": wishlist in the profession window: " .. tostring(err)) end
        end)
        button:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Wishlist")
            GameTooltip:AddLine("Put this recipe's materials on a character's list.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    button:SetShown(Enabled())
end

Wishlist.OnChange(Update)

local frame = CreateFrame("Frame", "UlRemedyWishlistProfessionFrame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("TRADE_SKILL_SHOW")
frame:SetScript("OnEvent", function()
    if ProfessionsFrame then Update() end
end)

-- For the headless test.
Wishlist.RecipeMaterials = Materials
