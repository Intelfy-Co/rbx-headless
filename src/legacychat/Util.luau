-- Functions with priorities, higher ones first and equal ones in the order they came.
local Util = {}

local List = {}
List.__index = List
function List:Add(id, priority, fn)
	local at = #self.items + 1
	for i, item in self.items do
		if priority > item.priority then
			at = i
			break
		end
	end
	table.insert(self.items, at, { id = id, priority = priority, fn = fn })
end
function List:Has(id)
	for _, item in self.items do
		if item.id == id then
			return true
		end
	end
	return false
end
function List:Remove(id)
	for i, item in self.items do
		if item.id == id then
			table.remove(self.items, i)
			return
		end
	end
end
-- Runs each on the arguments until one returns true, which it then returns as well.
function List:Run(what, ...)
	for _, item in table.clone(self.items) do
		local ok, result = pcall(item.fn, ...)
		if not ok then
			warn(`{what} Function '{item.id}' failed for reason: {result}`)
		elseif result == true then
			return true
		end
	end
	return false
end
function Util.List()
	return setmetatable({ items = {} }, List)
end

-- Gives an object its events: name for the signal, and "e" before it for what fires it.
function Util.Events(object, names)
	for _, name in names do
		local event = Instance.new("BindableEvent")
		object["e" .. name] = event
		object[name] = event.Event
	end
end

-- The functions that both the service and a channel take for messages.
function Util.Functions(Class, field, kind)
	Class["Register" .. kind] = function(self, id, fn, priority)
		if self[field]:Has(id) then
			error(`{kind} '{id}' already exists`)
		end
		self[field]:Add(id, priority or 10, fn)
	end
	Class[kind .. "Exists"] = function(self, id)
		return self[field]:Has(id)
	end
	Class["Unregister" .. kind] = function(self, id)
		if not self[field]:Has(id) then
			error(`{kind} '{id}' does not exists`)
		end
		self[field]:Remove(id)
	end
end

return Util
