shopWindow = nil
shopWindowButton = nil
selectedItem = nil
points = 0

MARKET_OPCODE = 10
shopItems = {}
itemIndice = nil

function string.capitalize(self)
    return (self:gsub("^%l", string.upper))
end

function init()
	connect(g_game, {
		onGameStart = online,
		onGameEnd = offline,
	})
	shopWindow = g_ui.displayUI('shop', modules.game_interface.getRightPanel())
	shopWindow:hide()

	shopWindowButton = modules.client_topmenu.addRightGameToggleButton('shopButton', tr('Shop'), 'shop', toggle, false, 11)
	if g_game.isOnline() then
		online()
	end
end

function online()
	ProtocolGame.registerExtendedJSONOpcode(MARKET_OPCODE, onExtendedOpcode)
	local protocolGame = g_game.getProtocolGame()
	if protocolGame then
		protocolGame:sendExtendedJSONOpcode(MARKET_OPCODE, {action = "getPoints"})
		protocolGame:sendExtendedJSONOpcode(MARKET_OPCODE, {action = "readAll"})
	end
end

function initScreen()
	itemIndice = {}
	shopWindow:getChildById('points'):setText(points .. ' RC available')
	local superPan = shopWindow:getChildById('superPan')
	for category, items in pairs(shopItems) do
		for name, details in pairs(items) do
			if details then
				table.insert(itemIndice, {category=category, name=name, costs=details.costs})
				local completePanel = superPan:getChildById("s" .. #itemIndice)
				if not completePanel then
					completePanel = g_ui.createWidget('SuperPanel', superPan)
					completePanel:setId("s" .. #itemIndice)
				end

				local itemWidget = completePanel:getChildById('itemWidget')
				itemWidget:setItemId(details.clientId)

				completePanel:setHeight(100)
				completePanel:setWidth(superPan:getWidth())

				local detailPanel = completePanel:getChildById('detailPanel')

				detailPanel:recursiveGetChildById('description'):setText(category:capitalize() .. ": " .. name)
				detailPanel:recursiveGetChildById('count'):setText(details.count or 1)
				detailPanel:recursiveGetChildById('duration'):setText(details.duration and details.duration .. ' minutes' or "-")
				detailPanel:recursiveGetChildById('note'):setText(details.note or "-")
				detailPanel:recursiveGetChildById('cost'):setText(details.costs .. ' RC')
			end
		end
	end
	shopWindowButton:show()
end

function offline()
	ProtocolGame.unregisterExtendedJSONOpcode(MARKET_OPCODE, onExtendedOpcode)
	shopWindowButton:hide()
	shopWindow:hide()
end

function buyItem()
	if selectedItem then
		local id = selectedItem:getId():gsub('s', '')
		local index = tonumber(id)
		local shopItem = itemIndice[index]
		if shopItem and points - shopItem.costs > 0 then
			points = points - shopItem.costs
			sendMyCode(shopItem)
			shopWindow:getChildById('points'):setText(points .. ' RC available')
		end
	end
end

function terminate()
  if g_game.isOnline() then
     offline()
  end
  
  shopWindow:destroy()
  shopWindowButton:destroy()
  
  disconnect(g_game, {
	onGameStart = online,
	onGameEnd = offline,
  })
  
  shopWindow = nil
  shopWindowButton = nil
end

function toggle()
	local protocolGame = g_game.getProtocolGame()
	if protocolGame then
		protocolGame:sendExtendedJSONOpcode(MARKET_OPCODE, {action = "getPoints"})
		protocolGame:sendExtendedJSONOpcode(MARKET_OPCODE, {action = "readAll"})
	end
    if shopWindow:isVisible() then
        shopWindow:hide()
    else
        shopWindow:show()
        shopWindow:focus()
    end
end

local locked = false
function onCheckChange(checkbox)
	if not locked then
		locked = true
		if selectedItem then
			selectedItem:setChecked(false)
			selectedItem:setBorderColor('#000000')
			if selectedItem == checkbox then
				selectedItem = nil
				shopWindow:getChildById('buy'):setEnabled(false)
			else
				selectedItem = checkbox
				selectedItem:setBorderColor('#ffffff')
				shopWindow:getChildById('buy'):setEnabled(true)
			end
		else
			selectedItem = checkbox
			selectedItem:setChecked(true)
			selectedItem:setBorderColor('#ffffff')
			shopWindow:getChildById('buy'):setEnabled(true)
		end
		locked = false
	end
end

function hide()
  shopWindow:hide()
end

function sendMyCode(shopItem)
  local myData = {
	action = "buy",
	item = shopItem
  }

  local protocolGame = g_game.getProtocolGame()
  if protocolGame then
    protocolGame:sendExtendedJSONOpcode(MARKET_OPCODE, myData)
  end
end

function onExtendedOpcode(protocol, code, json_data)
  if json_data.code then
	print(json_data.code)
  elseif json_data.points then
	points = json_data.points
  elseif json_data.items then
	shopItems = json_data.items
	initScreen()
  end
end