local ps = game:GetService("Players")
local AT = Enum.AccessoryType
local function D() return Instance.new("HumanoidDescription") :: any end
local function kids(d) local r = {} for _, c in d:GetChildren() do local c = c :: any table.insert(r, if c:IsA("BodyPartDescription") then `{c.BodyPart.Name}:{c.AssetId}` elseif c:IsA("AccessoryDescription") then `A{c.AccessoryType.Name}:{c.AssetId}:{c.IsLayered}:{c.Order}` else c.ClassName) end return "[" .. table.concat(r, " ") .. "]" end
local function body(part, id) local b = Instance.new("BodyPartDescription") :: any b.BodyPart = part b.AssetId = id return b end
local function acc(kind, id, layered) local a = Instance.new("AccessoryDescription") :: any a.AccessoryType = kind a.AssetId = id a.IsLayered = layered or false return a end
-- What a description tells while fn changes it.
local function told(d, fn) local r = {} local name = {} for i, c in d:GetChildren() do name[c] = i end
	local cons = { d.Changed:Connect(function(k) table.insert(r, "c" .. k) end), d.ChildAdded:Connect(function(c) table.insert(r, "a" .. (c :: any).AssetId) end), d.ChildRemoved:Connect(function(c) table.insert(r, "r" .. (c :: any).AssetId) end) }
	local ok, e = pcall(fn, r) task.wait() task.wait() for _, c in cons do c:Disconnect() end return table.concat(r, " ") .. (if ok then "" else "!" .. tostring(e)) end
local function why(f) local ok, e = pcall(f) return `{ok} {e}` end
local function H(i, o) local t = { AssetId = i, AccessoryType = AT.Hat } :: any for k, v in o or {} do t[k] = v end return t end
local function S(i, o) local t = { AssetId = i, AccessoryType = AT.Shirt, Order = 1 } :: any for k, v in o or {} do t[k] = v end return t end
local function setd(l, x) local d = D() d:SetAccessories(l, x ~= false) return d end
T("order rigid", function() return kids(setd({ H(9), H(3), H(7), H(1) })) end)
T("order layered", function() return kids(setd({ S(9), S(3), S(7), S(1) })) end)
T("order mixed", function() return kids(setd({ S(9), H(3), S(7), H(1), H(20), S(15) })) end)
T("order types", function() return kids(setd({ H(5, { AccessoryType = AT.Waist }), H(5, { AccessoryType = AT.Hat }), H(5, { AccessoryType = AT.Neck }), H(5, { AccessoryType = AT.Hair }) })) end)
T("order layered types", function() return kids(setd({ S(5), S(5, { AccessoryType = AT.Pants }), S(5, { AccessoryType = AT.Jacket }), S(5, { AccessoryType = AT.Hat }) })) end)
T("order big", function() local l = {} for i = 1, 12 do table.insert(l, H((i * 7) % 13 + 100)) end return kids(setd(l)) end)
T("doubles rigid", function() local d = setd({ H(5, { Position = V(1, 0, 0) }), H(6), H(5, { Position = V(2, 0, 0) }) }) local r = {} for _, a in d:GetAccessories(true) do table.insert(r, `{a.AssetId}:{a.Position}`) end return table.concat(r, " ") end)
T("doubles layered", function() return kids(setd({ S(5, { Order = 1 }), S(6), S(5, { Order = 2 }) })) end)
T("doubles across", function() return kids(setd({ H(5), H(5, { Order = 3 }) })) .. kids(setd({ H(5, { Order = 3 }), H(5) })) .. kids(setd({ H(5, { Order = 3 }), H(6), H(5) })) end)
T("doubles across types", function() return kids(setd({ H(5), S(5) })) .. kids(setd({ S(5), H(5) })) .. kids(setd({ S(5), S(5, { AccessoryType = AT.Pants, Order = 4 }) })) end)
T("layered without order", function() return kids(setd({ H(5, { IsLayered = true }) })) .. kids(setd({ H(5, { IsLayered = 1 }) })) .. kids(setd({ S(5, { IsLayered = "x" }) })) end)
T("set changes kept", function() local d = setd({ H(5), S(6) }) local a, b = d:GetChildren()[1], d:GetChildren()[2] a.Name = "a" b.Name = "b" local t = told(d, function() d:SetAccessories({ S(6, { Order = 4, Puffiness = 0.25 }), H(5, { Position = V(1, 2, 3) }) }, true) end) local r = {} for _, c in d:GetChildren() do table.insert(r, `{c.Name}:{(c :: any).Order}:{(c :: any).Puffiness}:{(c :: any).Position}`) end return t .. table.concat(r, " ") end)
T("set clears kept", function() local d = setd({ H(5, { Position = V(1, 2, 3) }), S(6, { Puffiness = 0.25 }) }) d:SetAccessories({ S(6), H(5) }, true) local r = {} for _, c in d:GetChildren() do table.insert(r, `{(c :: any).Order}:{(c :: any).Puffiness}:{(c :: any).Position}`) end return table.concat(r, " ") end)
T("set removes", function() local d = setd({ H(5), H(6), S(7), S(8), H(9, { AccessoryType = AT.Hair }) }) return told(d, function() d:SetAccessories({ H(6), S(8) }, true) end) .. kids(d) end)
T("set removes two hats", function() local d = D() d.HatAccessory = "5,6" return told(d, function() d:SetAccessories({}, true) end) .. kids(d) end)
T("set replaces", function() local d = D() d.HatAccessory = "5,6" return told(d, function() d:SetAccessories({ H(7), S(3) }, true) end) .. kids(d) end)
T("set adds", function() local d = D() d.HatAccessory = "5" return told(d, function() d:SetAccessories({ H(2), H(5), H(1) }, true) end) .. kids(d) end)
T("set layered hat", function() local d = D() return told(d, function() d:SetAccessories({ H(7, { Order = 1 }) }, false) end) .. kids(d) .. " | " .. told(d, function() d:SetAccessories({ H(7, { Order = 2 }) }, false) end) .. kids(d) .. " | " .. told(d, function() d:SetAccessories({ H(8, { Order = 2 }) }, false) end) .. kids(d) .. " | " .. told(d, function() d:SetAccessories({}, false) end) end)
T("set with instance child", function() local d = D() local a = acc(AT.Hat, 0) a.Instance = Instance.new("Folder") a.Parent = d local b = acc(AT.Shirt, 0, true) b.Instance = Instance.new("Folder") b.Parent = d d:SetAccessories({ H(4) }, true) return kids(d) .. d.HatAccessory end)
T("set with odd children", function() local d = D() acc(AT.Shirt, 5).Parent = d acc(AT.Unknown, 6).Parent = d acc(AT.Unknown, 7, true).Parent = d acc(AT.Hat, 0).Parent = d d:SetAccessories({ H(4) }, false) local r = kids(d) d:SetAccessories({ H(4) }, true) return r .. kids(d) end)
T("set dictionary", function() local d = D() return why(function() d:SetAccessories({ a = H(5) } :: any, true) end) .. kids(d) end)
T("set gap", function() local d = D() return why(function() d:SetAccessories({ [1] = H(5), [3] = H(6) } :: any, true) end) .. kids(d) end)
T("set mixed keys", function() local d = D() return why(function() d:SetAccessories({ H(5), a = H(6) } :: any, true) end) .. kids(d) end)
T("string with instance", function() local d = D() local a = acc(AT.Hat, 9) a.Instance = Instance.new("Folder") a.Parent = d local s = d.HatAccessory d.HatAccessory = "4" local r = kids(d) d.HatAccessory = "" return s .. r .. kids(d) .. "<" .. d.HatAccessory .. ">" end)
T("string over layered", function() local d = D() acc(AT.Hat, 5, true).Parent = d d.HatAccessory = "5" local r = kids(d) d.HatAccessory = "6,5" return r .. kids(d) end)
T("instance reads", function() local d = D() local a = acc(AT.Hat, 0) a.Instance = Instance.new("Folder") a.Parent = d return `<{d.HatAccessory}>` end)
T("body by name", function() local d = D() d.Head = 5 local b = d:GetChildren()[1] return told(d, function() b.Name = "x" end) end)
T("body by hand coloured", function() local d = D() local b = body(Enum.BodyPart.Head, 0) b.Color = Color3.new(1, 0, 0) return told(d, function() b.Parent = d end) .. " | " .. told(d, function() b.BodyPart = Enum.BodyPart.Torso end) end)
T("body by hand empty", function() local d = D() local b = body(Enum.BodyPart.Head, 0) return told(d, function() b.Parent = d end) .. " | " .. told(d, function() b.Parent = nil end) end)
T("acc by hand empty", function() local d = D() local b = acc(AT.Hat, 0) return told(d, function() b.Parent = d end) .. " | " .. told(d, function() b.Parent = nil end) end)
T("moved between", function() local d, e = D(), D() d.Head = 5 local b = d:GetChildren()[1] local r = "" local got = told(d, function() r = told(e, function() b.Parent = e end) end) return got .. " | " .. r end)
T("colour written same", function() local d = D() d.HeadColor = Color3.new(1, 0, 0) return told(d, function() d.HeadColor = Color3.new(1, 0, 0) d.Head = 0 end) end)
T("attribute and tag", function() local d = D() d.HatAccessory = "5" local a = d:GetChildren()[1] return told(d, function() a:SetAttribute("x", 1) end) .. " | " .. told(d, function() a:AddTag("t") end) .. " | " .. told(d, function() a.Archivable = false end) .. " | " .. told(d, function() Instance.new("Folder").Parent = a end) end)
T("write with two bodies", function() local d = D() body(Enum.BodyPart.Head, 5).Parent = d body(Enum.BodyPart.Head, 6).Parent = d d.Head = 7 return kids(d) end)
T("blob", function() return why(function() return D().AccessoryBlob end) .. why(function() D().AccessoryBlob = "" end) end)
