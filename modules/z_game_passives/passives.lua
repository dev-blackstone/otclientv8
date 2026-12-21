PASSIVES_OPCODE = 11

passivesWindow = nil
passivesButton = nil
passivesTabBar = nil

passivesPanel = nil

offensivePanel = nil
defensivePanel = nil
supportPanel = nil
utilityPanel = nil

categoryMap = {}
categories = {}

passives = nil
newPassives = {}
spellPoints = 0


function init()
	connect(g_game, { onEnterGame = online, onGameEnd   = offline })
	
	passivesWindow = g_ui.displayUI('passives', modules.game_interface.getRightPanel())
    passivesWindow:hide()

    passivesTabBar = passivesWindow:getChildById('passivesTabBar')
    passivesTabBar:setContentWidget(passivesWindow:getChildById('passivesPanel'))
	
	passivesButton = modules.client_topmenu.addRightGameToggleButton('passivesButton', tr('Passives'), 'passives', toggle, false, 9)
	passivesButton:setOn(false)

    offensivePanel = g_ui.loadUI('passive_category')
    passivesTabBar:addTab(tr('Offensive'), offensivePanel, '/images/game/passives/offensive')
	categoryMap["offensive"] = offensivePanel
	
    defensivePanel = g_ui.loadUI('passive_category') -- Replace
    passivesTabBar:addTab(tr('Defensive'), defensivePanel, '/images/game/passives/defensive')
	categoryMap["defensive"] = defensivePanel
	
	if g_game.isOnline() then
		online()
	end
end

function online()
	passivesButton:show()
	ProtocolGame.registerExtendedJSONOpcode(PASSIVES_OPCODE, onExtendedOpcode)
	local protocolGame = g_game.getProtocolGame()
	if protocolGame then
		protocolGame:sendExtendedJSONOpcode(PASSIVES_OPCODE, {action = "getPassiveAbilitities"})
	end
end

function offline()
	ProtocolGame.unregisterExtendedJSONOpcode(PASSIVES_OPCODE, onExtendedOpcode)
    resetWindow(true)
end

function terminate()
	if g_game.isOnline() then
		offline()
	end
	passivesWindow:destroy()
	passivesButton:destroy()
	disconnect(g_game, {onEnterGame = online, onGameEnd = offline})
	passivesButton = nil
	passivesWindow = nil
end


function toggle()
	local protocolGame = g_game.getProtocolGame()
	if protocolGame then
		protocolGame:sendExtendedJSONOpcode(PASSIVES_OPCODE, {action = "getPassiveAbilitities"})
		protocolGame:sendExtendedJSONOpcode(PASSIVES_OPCODE, {action = "getPoints"})
	end
    if passivesButton:isOn() then
		passivesWindow:hide()
    else
        passivesWindow:show()
        passivesWindow:raise()
        passivesWindow:focus()
    end
end


function getImageClip(index)
    return (((index - 1) % 12) * 32) .. ' ' .. ((math.ceil(index / 12) - 1) * 32) .. ' 32 32'
end


function passiveTooltip(passiveDetails)
	return passiveDetails.name .. " [" .. passiveDetails.pointsPerLevel .. " AP]\n" .. passiveDetails.description  .. "\n=> " .. passiveDetails.value .. " per level (" .. (passiveDetails.playerPoints or 0) .. "/" .. passiveDetails.passiveLevels .. ")"
end

function getPassiveDetails(category, tier, passiveIndex)
	return passives[category][tier].abilities[passiveIndex]
end

function getTierDetails(category, tier)
	return passives[category][tier]
end

function setPassiveLists()
	local localPlayer = g_game.getLocalPlayer()
	for _, panel in pairs(categoryMap) do
		panel:destroyChildren()
	end
	-- Check category where to render the passive (loop for all)
	for category, categoryDetails in pairs(passives) do
		local categoryName = categories[category]
		local activePanel = categoryName and categoryMap[categoryName] or nil
		if activePanel then
			-- Check tier level for the passive (loop for all)
			for tier, tierDetails in pairs(categoryDetails) do
				local enoughLevel = localPlayer:getLevel() >= tierDetails.levelRequirement
				-- If first, create: FirstTierPanel, else NTierPanel
				local tierPanel = g_ui.createWidget((tier == 1 and "FirstTierPanel" or "NTierPanel"), activePanel)
				tierPanel:setId(categoryName .. "-" .. tier)
				local tierLabel = tierPanel:getChildById("tierLabel")
				tierLabel:setText(tierDetails.title .. " - Level " .. tierDetails.levelRequirement .. " (Max: " .. tierDetails.maxSlots .. ")")
				if not enoughLevel then
					tierLabel:setColor("#ef6a54")
				end
				-- For all passives of this tier
				for i, passiveDetails in pairs(tierDetails.abilities) do
					
					-- If first, create: FirstPassive, else NPassive
					local passiveIcon = g_ui.createWidget(i == 1 and "FirstPassive" or "NPassive", tierPanel)
					passiveIcon:setId(categoryName .. "-" .. tier .. "-" .. i)
					passiveIcon:setImageClip(getImageClip(passiveDetails.icon))
					passiveIcon.tooltip =  passiveTooltip(passiveDetails)
					if enoughLevel then
						passiveIcon:enable()
					else
						passiveIcon:disable()
					end
					if passiveIcon:isEnabled() then
						local isOn = (passiveDetails.playerPoints or 0) > 0
						tierDetails.activatedPassives = tierDetails.activatedPassives or {}
						if isOn then
							passiveIcon:setText(passiveDetails.playerPoints)
							if not table.contains(tierDetails.activatedPassives, i) then
								table.insert(tierDetails.activatedPassives, i)
							end
						end
						
						passiveIcon:setOn(isOn)
						passiveIcon.onClick = function()
							local _tierDetails = getTierDetails(category, tier)
							if _tierDetails and (#_tierDetails.activatedPassives < tierDetails.maxSlots or table.contains(_tierDetails.activatedPassives, i)) then
								local _passiveDetails = getPassiveDetails(category, tier, i)
								if _passiveDetails and _passiveDetails.playerPoints < _passiveDetails.passiveLevels and spellPoints >= _passiveDetails.pointsPerLevel then
									spellPoints = spellPoints - _passiveDetails.pointsPerLevel
									passivesWindow:getChildById('points'):setText(spellPoints .. ' ability points')
									if not table.contains(_tierDetails.activatedPassives, i) then
										table.insert(_tierDetails.activatedPassives, i)
									end
									_passiveDetails.playerPoints = (_passiveDetails.playerPoints or 0) + 1
									passiveIcon:setText(_passiveDetails.playerPoints)
									if _passiveDetails.color then
										passiveIcon:setColor(_passiveDetails.color)
									end
									passiveIcon.tooltip = passiveTooltip(_passiveDetails)
									passiveIcon:setOn(true)
								end
							end
						end
					end
				end
			end
		end
	end
end


function resetWindow(closeWindow)
	if closeWindow then
		passivesWindow:hide()
		passivesButton:setOn(false)
	end
end

function confirm()
	local newPassives = {}
	for category, categoryDetails in pairs(passives) do
		newPassives[category] = {}
		for tier, tierDetails in pairs(categoryDetails) do
			newPassives[category][tier] = {}
			for i, passiveDetails in pairs(tierDetails.abilities) do
				if passiveDetails.playerPoints then
					newPassives[category][tier][i] = passiveDetails.playerPoints
				end
			end
		end
	end
	sendMyCode("setPassiveAbilitities", newPassives)
end

function sendMyCode(action, content)
	local myData = {
		["setPassiveAbilitities"] = {
			passives = content
		},
		-- also available: "getPassiveAbilitities", "getPoints", "reset" ...
	}
	data = myData[action]
	if data then
		data["action"] = action
	end
	local protocolGame = g_game.getProtocolGame()
	if protocolGame then
		protocolGame:sendExtendedJSONOpcode(PASSIVES_OPCODE, data or {action = action})
	end
end

function onExtendedOpcode(protocol, code, json_data)
	if json_data.code then
		print(json_data.code)
	end
	if json_data.reset then
		resetWindow()
	end
	if json_data.points then
		spellPoints = json_data.points
		passivesWindow:getChildById('points'):setText(spellPoints .. ' ability points')
	end
	if json_data.categories then
		categories = json_data.categories
	end
	if json_data.passives then
		passives = json_data.passives
		setPassiveLists()
	end
	-- passive cooldowns, shown with the spell cooldowns
	if modules.game_cooldown and modules.game_cooldown.onPassiveCooldown then
		if type(json_data.passiveCooldown) == 'table' then
			modules.game_cooldown.onPassiveCooldown(json_data.passiveCooldown)
		end
		if type(json_data.cooldowns) == 'table' then
			for i, cooldown in ipairs(json_data.cooldowns) do
				if i > 50 then break end
				modules.game_cooldown.onPassiveCooldown(cooldown)
			end
		end
	end
end