CRAFTING_OPCODE = 13

local MAX_TOOLS = 3
local MAX_EFFECTS = 3
local MAX_RESOURCES = 9

craftingButton = nil
craftingWindow = nil
craftingList = nil

toolsPanel = nil
effectsPanel = nil
resourcesPanel = nil

selectedName = nil
descriptionLabel = nil
craftItemButton = nil

buttonCooldowns = {}

recipes = nil


function init()
	connect(g_game, { onEnterGame = online, onGameEnd   = offline })

	craftingWindow = g_ui.displayUI('crafting', modules.game_interface.getRightPanel())
	craftingWindow:hide()
	
	craftingButton = modules.client_topmenu.addRightGameToggleButton('craftingButton', tr('Crafting'), 'crafting', toggle, false, 10)
	craftingButton:setOn(false)
	
	resourcesPanel = craftingWindow:getChildById('recipePanel')
	toolsPanel = craftingWindow:getChildById('toolsPanel')
	effectsPanel = craftingWindow:getChildById('effectsPanel')
	
	craftItemButton = craftingWindow:getChildById('craftButton')
	
	local craftingPanel = craftingWindow:getChildById('craftingPanel')
	craftingList = craftingPanel:getChildById('craftingList')
	
	local descriptionPanel = craftingWindow:getChildById('descriptionPanel')
	descriptionLabel = descriptionPanel:getChildById('descriptionTextLabel')
	
    g_keyboard.bindKeyPress('Down', function()
        craftingList:focusNextChild(KeyboardFocusReason)
    end, craftingWindow)
    g_keyboard.bindKeyPress('Up', function()
        craftingList:focusPreviousChild(KeyboardFocusReason)
    end, craftingWindow)

	if g_game.isOnline() then
		online()
	end
end

function online()
	craftingButton:show()
	ProtocolGame.registerExtendedJSONOpcode(CRAFTING_OPCODE, onExtendedOpcode)
	local protocolGame = g_game.getProtocolGame()
	if protocolGame then
		protocolGame:sendExtendedJSONOpcode(CRAFTING_OPCODE, {action = "getRecipes"})
	end
end

function offline()
	ProtocolGame.unregisterExtendedJSONOpcode(CRAFTING_OPCODE, onExtendedOpcode)
    resetWindow(true)
end

function terminate()
	if g_game.isOnline() then
		offline()
	end
	craftingWindow:destroy()
	craftingButton:destroy()
	disconnect(g_game, {onEnterGame = online, onGameEnd = offline})
	craftingButton = nil
	craftingWindow = nil
end


function toggle()
	local protocolGame = g_game.getProtocolGame()
	if protocolGame then
		protocolGame:sendExtendedJSONOpcode(CRAFTING_OPCODE, {action = "getRecipes"})
	end
    if craftingButton:isOn() then
		craftItemButton:setEnabled(false)
		craftingWindow:hide()
    else
        craftingWindow:show()
        craftingWindow:raise()
        craftingWindow:focus()
    end
end


function onCraft()-- CRAFT BUTTON IS PUSHED
	if selectedName then
		resetWindow(false, true)
		sendMyCode("craft", selectedName)
	end
end

function setCraftingList()
	craftingList:destroyChildren()
	for _, itemData in ipairs(recipes) do
		local listEntry = g_ui.createWidget("CraftingEntry", craftingList)
		local itemLabel = listEntry:getChildById("craftingItemLabel")
		local itemSprite = listEntry:getChildById("craftingItem")
		local onFocusChange
		if itemData.itemId then
			local itemName = itemData.name:gsub("^%l", string.upper) -- If u dont want first letter to be capital remove. 
			itemLabel:setText(itemName)
			
			itemSprite:setId("itemSprite" .. itemData.itemId)
			itemSprite:setItemId(itemData.clientId)
			itemSprite:setItemCount(itemData.count)

			onFocusChange = function(self, focus) 
				if focus then
					selectedName = itemData.name
					fromGroundDescription =  itemData.fromGround and  " on the ground" or ""
					additionalDescription = itemData.description and "\n" .. itemData.description or ""
					description = "Craft a " .. itemData.name .. fromGroundDescription .. "." .. additionalDescription
					descriptionLabel:setText(description)
					setRequirements(itemData)
					craftItemButton:setEnabled(not buttonCooldowns[craftItemButton:getId()])
				end
			end
		else
			itemSprite:setText("???")
			itemLabel:setText("Unknown recipe")
			onFocusChange = function(self, focus)
				if focus then
					resetWindow(false, true)
					selectedName = itemData.name
					descriptionLabel:setText("You have not learned this recipe yet.")
				end
			end
		end
		listEntry.onFocusChange = onFocusChange
	end
end

function setPanelItems(parent, baseId, itemsData, maximumItems)
	for index=1, maximumItems do
		local itemSprite = parent:getChildById(baseId .. index)
		itemData = itemsData and itemsData[index]
		if itemData then
			itemSprite:setItemId(itemData.clientId)
			itemSprite:setItemCount(itemData.count or 1)
			itemSprite:setTooltip(itemData.name)
		else
			itemSprite:setItemId(nil)
			itemSprite:setItemCount(nil)
			itemSprite:setTooltip(nil)
		end
	end
end

function setRequirements(requirements) -- Set recipe, effect and tools
	setPanelItems(resourcesPanel, "item", requirements.resources, MAX_RESOURCES)
	setPanelItems(toolsPanel, "tool", requirements.tools, MAX_TOOLS)
	setPanelItems(effectsPanel, "effect", requirements.craftStation, MAX_EFFECTS)
end

function disableButtonFor(button, interval, maxCount, count, others)
	count = count or 0
	others = others or {}
	if count == 0 then
		buttonCooldowns[button:getId()] = true
		button:setEnabled(false)
		others.originalText = button:getText()
	end
	if count < maxCount then
		button:setText(others.originalText .. " (" .. (maxCount - count) .. ")")
		scheduleEvent(function()
			disableButtonFor(button, interval, maxCount, count + 1, others)
		end, interval)
	else
		buttonCooldowns[button:getId()] = false
		button:setEnabled(not buttonCooldowns[button:getId()])
		button:setText(others.originalText)
	end
end

function resetWindow(closeWindow, keepFocus)
	if closeWindow then
		craftingWindow:hide()
	end
	-- CLEAR ITEM SELECTION
	if not keepFocus then
		selectedName = nil
		craftingList:focusChild(nil)
		-- CLEAR ALL ITEM REQUIREMENT SLOTS
		descriptionLabel:setText("No craftable selected.")
		setPanelItems(resourcesPanel, "item", {}, MAX_RESOURCES)
		setPanelItems(toolsPanel, "tool", {}, MAX_TOOLS)
		setPanelItems(effectsPanel, "effect", {}, MAX_EFFECTS)
	end
	craftItemButton:setEnabled(false)
end

function sendMyCode(action, content)
	local myData = {
		["craft"] = {
			name = content
		},
		-- also available: "getRecipes", ...
	}
	data = myData[action]
	if data then
		data["action"] = action
	end
	local protocolGame = g_game.getProtocolGame()
	if protocolGame then
		protocolGame:sendExtendedJSONOpcode(CRAFTING_OPCODE, data or {action = action})
	end
end

function onExtendedOpcode(protocol, code, json_data)
	if json_data.code then
		if not buttonCooldowns[craftItemButton:getId()] then
			disableButtonFor(craftItemButton, 1000, json_data.code == "200" and 10 or 5)
		end
	elseif json_data.reset then
		resetWindow(true)
	elseif json_data.recipes then
		recipes = json_data.recipes
		setCraftingList()
	end
end