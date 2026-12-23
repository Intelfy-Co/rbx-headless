-- Small interfaces and tables whose sizes come from what they hold, each with the
-- positions and sizes of its objects.
local function measure(CASES)
local out={} local function num(n) return string.format("%.5g",if math.abs(n)<1e-4 then 0 else n) end
local gui=Instance.new("ScreenGui") gui.Name="Probe" gui.ResetOnSpawn=false gui.Parent=game.Players.LocalPlayer:WaitForChild("PlayerGui")
local C={F="Frame",L="TextLabel",B="TextButton",S="ScrollingFrame",I="ImageLabel",list="UIListLayout",grid="UIGridLayout",pad="UIPadding",lim="UISizeConstraint",asp="UIAspectRatioConstraint",scale="UIScale",flex="UIFlexItem"}
local list={}
for n,c in CASES do local os={} local i=0
 local function make(t,par) local o=Instance.new(C[t[1]]) i+=1
  if o:IsA("GuiObject") then os[#os+1]=o o.LayoutOrder=i local z=t[2] or {0,0,0,0} o.Size=UDim2.new(z[1],z[2],z[3],z[4]) if t.at then o.Position=UDim2.new(t.at[1],t.at[2],t.at[3],t.at[4]) end
   if t.t then o.Text=t.t o.TextSize=t.ts or 20 o.Font=Enum.Font.SourceSans o.TextWrapped=t.w or false elseif o:IsA("TextLabel") or o:IsA("TextButton") then o.Text="" end if t.a then o.AutomaticSize=t.a end
  elseif t[1]=="list" then o.SortOrder="LayoutOrder" o.FillDirection=t[2] or "Vertical" o.Wraps=t.w or false if t.p then o.Padding=UDim.new(0,t.p) end if t.hf then o.HorizontalFlex=t.hf end if t.vf then o.VerticalFlex=t.vf end
  elseif t[1]=="pad" then local v=UDim.new(0,t[2]) o.PaddingLeft=v o.PaddingRight=v o.PaddingTop=v o.PaddingBottom=v
  elseif t[1]=="lim" then if t.min then o.MinSize=t.min end if t.max then o.MaxSize=t.max end
  elseif t[1]=="asp" then o.AspectRatio=t[2] or 1 if t.ty then o.AspectType=t.ty end if t.dom then o.DominantAxis=t.dom end
  elseif t[1]=="scale" then o.Scale=t[2] elseif t[1]=="flex" then o.FlexMode=t[2] elseif t[1]=="grid" then o.CellSize=t[2] end
  for k=3,#t do make(t[k],o) end if t.c then for _,k in t.c do make(k,o) end end o.Parent=par return o end
 local root=Instance.new("Frame") root.Size=UDim2.fromOffset(c.W or 300,c.H or 240) make(c.t,root) root.Parent=gui list[#list+1]={n,root,os} end
for _=1,6 do task.wait() end
for _,t in list do local o={} for _,k in t[3] do local q=k.AbsolutePosition-t[2].AbsolutePosition o[#o+1]=num(q.X).." "..num(q.Y).." "..num(k.AbsoluteSize.X).." "..num(k.AbsoluteSize.Y) end out[#out+1]=t[1].." = "..table.concat(o,"; ") end
gui:Destroy() return table.concat(out,"\n") end
for line in string.gmatch((function()
local Y,X,XY=Enum.AutomaticSize.Y,Enum.AutomaticSize.X,Enum.AutomaticSize.XY
local V=Vector2.new
local C={} local function add(t,W,H) C[#C+1]={t=t,W=W,H=H} end
-- 1-8 image with ratio beside a fixed-width frame, in an automatic-height card 150 wide
for _,z in {{.2,0,.2,0},{.3,0,0,40}} do for _,w in {0,50,150,300} do add({"F",{0,150,0,0},{"list"},{"F",{0,w,0,20}},{"I",z,{"asp"}},a=Y}) end end
-- 9-12 no ratio
for _,w in {0,50,150,300} do add({"F",{0,150,0,0},{"list"},{"F",{0,w,0,20}},{"I",{.2,0,.2,0}},a=Y}) end
-- 13-16 a ratio alone; relative sibling
add({"F",{0,150,0,0},{"list"},{"I",{.2,0,.2,0},{"asp"}},a=Y})
add({"F",{0,150,0,0},{"list"},{"F",{1,0,0,20}},{"I",{.2,0,.2,0},{"asp"}},a=Y})
add({"F",{0,150,0,0},{"list"},{"F",{.5,0,0,20}},{"I",{.2,0,.2,0},{"asp"}},a=Y})
add({"F",{0,150,0,0},{"list"},{"F",{.5,0,0,20}},{"I",{.3,0,0,40},{"asp"}},a=Y})
-- 17-24 unsized padded things in automatic rows and columns
for _,d in {"Horizontal","Vertical"} do
 add({"F",{1,0,0,0},{"list",d},{"F",{0,100,0,32},{"pad",16},{"lim",min=V(60,24)}},a=Y})
 add({"F",{1,0,0,0},{"list",d},{"F",{0,100,0,20},{"pad",16}},a=Y})
 add({"F",{1,0,0,0},{"list",d},{"F",{0,0,0,0},{"pad",16}},a=Y})
 add({"F",{1,0,0,0},{"list",d},{"F",{0,0,0,0},{"lim",min=V(60,24)}},a=Y}) end
-- 25-30 None card holding things, by flex
for _,h in {"None","Fill","SpaceBetween"} do for _,d in {"Horizontal","Vertical"} do
 add({"F",{1,0,0,0},{"list",d,hf=h},{"F",{.5,0,0,0},{"list"},{"F",{0,30,0,20}}},a=Y}) end end
-- 31-33 without an inner list
for _,h in {"None","Fill","SpaceBetween"} do add({"F",{1,0,0,0},{"list","Horizontal",hf=h},{"F",{.5,0,0,0},{"F",{0,30,0,20}}},a=Y}) end
-- 34-39 automatic XY child as large as its parent, holding scales
for _,z in {{0,160,0,0},{1,0,0,0},{.5,0,0,0}} do for _,k in {{1,0,0,24},{.5,0,0,24}} do
 add({"F",{0,100,0,100},{"list"},{"F",z,{"pad",8},{"F",k},a=XY}}) end end
-- 40-45 the same, wider parent
for _,z in {{0,160,0,0},{1,0,0,0},{.5,0,0,0}} do for _,k in {{1,0,0,24},{.5,0,0,24}} do
 add({"F",{0,250,0,100},{"list"},{"F",z,{"pad",8},{"F",k},a=XY}}) end end
-- 46-49 row XY padded with a full-width child and a fixed one
for _,w in {48,200} do for _,p in {0,12} do add({"F",{1,0,0,40},{"list","Horizontal"},{"pad",p},{"F",{0,w,0,48}},{"F",{1,0,0,24}},a=XY}) end end

return measure(C)
end)(), "[^\n]+") do table.insert(out, "m1 " .. line) end
for line in string.gmatch((function()
local Y,X,XY=Enum.AutomaticSize.Y,Enum.AutomaticSize.X,Enum.AutomaticSize.XY
local V=Vector2.new
local C={} local function add(t,W,H) C[#C+1]={t=t,W=W,H=H} end
local S={{0,0,0,0},{0,160,0,0},{1,0,0,0},{.5,-4,0,0},{.5,20,0,0}}
local K={function() return {"F",{0,30,0,20}} end,function() return {"F",{1,0,0,24}} end,function() return {"F",{.5,0,0,24}} end,function() return {"L",{1,0,0,0},t="Every day to keep the streak going",w=true,a=Y} end}
for _,h in {"SpaceBetween","Fill","None"} do for _,z in S do for _,k in K do for _,l in {false,true} do
 local c={"F",z,k(),a=XY} if l then table.insert(c,3,{"list"}) end
 local o={"F",{0,40,0,10}} if h=="None" then o[3]={"flex","Grow"} end
 add({"F",{1,0,0,0},{"list","Horizontal",hf=h},c,o,a=Y}) end end end end

return measure(C)
end)(), "[^\n]+") do table.insert(out, "m2 " .. line) end
for line in string.gmatch((function()
local Y,X,XY=Enum.AutomaticSize.Y,Enum.AutomaticSize.X,Enum.AutomaticSize.XY
local V=Vector2.new
local C={} local function add(t,W,H) C[#C+1]={t=t,W=W,H=H} end
for _,z in {{0,0,0,0},{0,100,0,0},{.5,0,0,0},{1,0,0,0},{1,0,0,40}} do for _,g in {0,6} do for _,p in {0,10} do
 for _,ks in {{{0,200,0,20},{0,60,0,20},{0,90,0,20}},{{1,0,0,20},{0,30,0,20}},{{.5,0,0,20},{0,100,0,20},{.4,0,0,20}}} do
  local c={"F",z,{"list","Horizontal",w=true,p=g},{"pad",p},a=XY} for _,k in ks do c[#c+1]={"F",k} end
  add(c) end end end end

return measure(C)
end)(), "[^\n]+") do table.insert(out, "m3 " .. line) end
for line in string.gmatch((function()
local Y,X,XY=Enum.AutomaticSize.Y,Enum.AutomaticSize.X,Enum.AutomaticSize.XY
local V=Vector2.new
local C={} local function add(t,W,H) C[#C+1]={t=t,W=W,H=H} end
for _,d in {"Horizontal","Vertical"} do for _,ax in {"hf","vf"} do for _,a in {X,Y,XY} do for _,l in {false,true} do
 local c={"F",{.5,10,.4,6},{"F",{0,30,0,20}},a=a} if l then table.insert(c,3,{"list"}) end
 local L={"list",d} L[ax]="SpaceBetween" add({"F",{0,300,0,200},L,c}) end end end end
for _,ml in {false,true} do for _,m in {{{1,0,0,0},Y},{{0,200,0,100}},{{0,200,0,100},XY}} do for _,k in {{0,30,0,20},{1,0,0,20}} do for _,dd in {"Horizontal","Vertical"} do
 local c={"F",{.5,10,0,0},{"F",k},a=XY}
 local b={"F",m[1],c,a=m[2]} if ml then table.insert(b,3,{"list",dd}) end
 add({"F",{1,0,0,0},{"list","Horizontal",hf="SpaceBetween"},b,a=Y}) end end end end
for _,w in {false,true} do for _,z in {{0,0,0,0},{.5,0,0,0},{1,0,0,0},{0,120,0,30}} do
 add({"F",{1,0,0,0},{"list","Horizontal",hf="SpaceBetween",w=w},{"L",z,t="Every day to keep the streak going",w=true,a=XY},{"F",{0,40,0,10}},a=Y}) end end
for _,h in {"SpaceBetween","None"} do for _,a in {X,Y} do for _,w in {false,true} do
 add({"F",{1,0,0,0},{"list","Horizontal",hf=h},{"L",{.5,10,0,30},t="Every day to keep the streak going",w=w,a=a},{"F",{0,40,0,10}},a=Y}) end end end

return measure(C)
end)(), "[^\n]+") do table.insert(out, "m4 " .. line) end
for line in string.gmatch((function()
local Y,X,XY=Enum.AutomaticSize.Y,Enum.AutomaticSize.X,Enum.AutomaticSize.XY
local V=Vector2.new
local C={} local function add(t,W,H) C[#C+1]={t=t,W=W,H=H} end
for _,L in {{"Horizontal"},{"Horizontal",w=true},{"Vertical"},{"Horizontal",hf="SpaceBetween"},{"Horizontal",hf="SpaceBetween",w=true},{"Vertical",hf="SpaceBetween"}} do for _,z in {{0,0,0,0},{1,0,0,0}} do for _,p in {0,10} do for _,ks in {{{1,0,0,20},{0,30,0,20}},{{0,200,0,20},{0,150,0,20}}} do
 local c={"F",z,{"list","Horizontal",w=true,p=4},{"pad",p},a=XY} for _,k in ks do c[#c+1]={"F",k} end
 add({"F",{1,0,0,0},{"list",L[1],w=L.w,hf=L.hf},c,a=Y}) end end end end
for _,h in {"SpaceBetween","None"} do for _,z in {{0,100,0,0},{.5,0,0,0}} do for _,k in {{{1,0,0,24}},{{1,0,0,24},nil,true},{{0,40,0,24}},{{0,40,0,24},Y,true},{{1,0,0,24},X},{{0,0,0,0},XY,true}} do
 add({"F",{1,0,0,0},{"list","Horizontal",hf=h},{"F",z,{"L",k[1],t="Every day to keep the streak going",w=k[3],a=k[2]},a=XY},{"F",{0,40,0,10}},a=Y}) end end end
for _,h in {"SpaceBetween","None"} do for _,s in {.5,2} do for _,z in {{{1,0,0,0},Y},{{1,0,0,0},XY},{{0,100,0,30},XY}} do for _,l in {false,true} do
 local c={"F",z[1],{"scale",s},{"F",{1,0,0,24}},a=z[2]} if l then table.insert(c,3,{"list"}) end
 add({"F",{1,0,0,0},{"list","Horizontal",hf=h},c,{"F",{0,40,0,10}},a=Y}) end end end end

return measure(C)
end)(), "[^\n]+") do table.insert(out, "m5 " .. line) end
for line in string.gmatch((function()
local Y,X,XY=Enum.AutomaticSize.Y,Enum.AutomaticSize.X,Enum.AutomaticSize.XY
local V=Vector2.new
local C={} local function add(t,W,H) C[#C+1]={t=t,W=W,H=H} end
local T="Every day to keep the streak going"
for _,par in {false,true} do for _,z in {{0,0,0,0},{0,100,0,0},{.5,0,0,0},{0,280,0,0}} do for _,p in {0,10} do for _,k in {1,.5} do
 local c={"F",z,{"pad",p},{"L",{k,0,0,0},t=T,w=true,a=Y},a=XY}
 add(par and {"F",{1,0,0,0},{"list"},c,a=Y} or c) end end end end
for _,s in {1.5,.5} do for _,par in {false,true} do for _,k in {{"F",{1,0,0,24}},{"L",{1,0,0,24},t="Shop"},{"B",{1,0,0,24},t="Shop"},{"L",{1,0,0,24},t="Shop",w=true},{"L",{0,50,0,24},t="Shop"},{"L",{1,0,0,24}},{"L",{1,0,0,10},t="Shop"},{"L",{0,0,0,0},t="Shop",a=XY}} do
 local c={"F",{1,0,0,0},{"scale",s},k,a=Y} add(par and {"F",{1,0,0,0},{"list"},c,a=Y} or c) end end end

return measure(C)
end)(), "[^\n]+") do table.insert(out, "m6 " .. line) end
for line in string.gmatch((function()
local Y,X,XY=Enum.AutomaticSize.Y,Enum.AutomaticSize.X,Enum.AutomaticSize.XY
local V=Vector2.new
local C={} local function add(t,W,H) C[#C+1]={t=t,W=W,H=H} end
local K={function() return {"L",{1,0,0,24},t="Shop"} end,function() return {"L",{1,0,0,0},t="Daily Rewards",w=true,a=Y} end,function() return {"L",{0,200,0,24},t="Shop"} end,function() return {"L",{0,30,0,60},t="Daily Rewards",w=true} end}
for _,s in {.5,.75,1.5,2} do for _,k in K do
 add({"F",{0,20,0,0},{"scale",s},k(),a=XY})
 add({"F",{0,20,0,0},{"scale",s},{"F",{0,10,0,0},k(),a=XY},a=XY}) end end
for _,h in {8,16,30} do for _,s in {1,1.5,2} do add({"F",{0,20,0,0},{"scale",s},{"L",{1,0,0,h},t="Shop"},a=XY}) end end

return measure(C)
end)(), "[^\n]+") do table.insert(out, "m7 " .. line) end
for line in string.gmatch((function()
local function W() task.wait() task.wait() end
local out={}
local g = Instance.new("ScreenGui", game.Players.LocalPlayer.PlayerGui)
local A=Enum.AutomaticSize
local function fr(p,s,a,cls) local f=Instance.new(cls or "Frame",p) f.Size=s f.AutomaticSize=a or A.None return f end
local U=UDim2.fromOffset
local function run(name, fn, major, fill, rowa, rows, topa)
 local f=fr(g,U(300,200),topa)
 local l=Instance.new("UITableLayout",f) l.MajorAxis=major l.FillEmptySpaceColumns=fill
 local all={f}
 for i=1,2 do local row=fr(f,rows,rowa) all[#all+1]=row
  local c=fr(row,U(40,10)) fn(c,i) all[#all+1]=c local k=c:FindFirstChildWhichIsA("GuiObject") if k then all[#all+1]=k end
  all[#all+1]=fr(row,U(30,12)) end
 W()
 local s={} for _,o in all do s[#s+1]=`{o.AbsoluteSize.X},{o.AbsoluteSize.Y}` end
 out[#out+1]=name.." = "..table.concat(s," ")
 f:Destroy()
end
local kids={
 big=function(c) fr(c,U(60,50)) end,
 offs=function(c) fr(c,U(60,50)).Position=U(5,7) end,
 scale=function(c) fr(c,UDim2.fromScale(2,3)) end,
 one=function(c,i) if i==1 then fr(c,U(60,50)) end end,
 deep=function(c) fr(fr(c,U(20,15)),U(70,33)) end,
 autoY=function(c) c.AutomaticSize=A.Y fr(c,U(60,50)) end,
 autoX=function(c) c.AutomaticSize=A.X fr(c,U(60,50)) end,
 list=function(c) Instance.new("UIListLayout",c) fr(c,U(60,50)) fr(c,U(20,10)) end,
 pad=function(c) Instance.new("UIPadding",c).PaddingTop=UDim.new(0,9) fr(c,U(60,50)) end,
 none=function() end,
 anchor=function(c) local k=fr(c,U(60,50)) k.AnchorPoint=Vector2.new(.5,.5) k.Position=UDim2.fromScale(.5,.5) end,
 text=function(c) c.ClipsDescendants=true local t=fr(c,UDim2.fromScale(1,1),nil,"TextLabel") t.Text="Hello there" t.TextSize=24 end,
}
local names={} for k in kids do names[#names+1]=k end table.sort(names)
for _,k in names do for _,m in {Enum.TableMajorAxis.RowMajor,Enum.TableMajorAxis.ColumnMajor} do
 run(`{k} {m.Name}`,kids[k],m,false,A.None,UDim2.new(1,0,0,20)) end end
for _,ra in {A.X,A.Y,A.XY} do for _,k in {"none","big","autoY"} do for _,m in {Enum.TableMajorAxis.RowMajor,Enum.TableMajorAxis.ColumnMajor} do for _,rs in {UDim2.new(1,0,0,20),U(90,20),UDim2.new()} do
 run(`row {ra.Name} {k} {m.Name} {rs.X.Scale}{rs.X.Offset}`,kids[k],m,false,ra,rs) end end end end
for _,ta in {A.Y,A.XY} do for _,k in {"none","big"} do for _,ra in {A.None,A.Y} do for _,fill in {false,true} do
 run(`top {ta.Name} {k} {ra.Name} {fill}`,kids[k],Enum.TableMajorAxis.RowMajor,fill,ra,UDim2.new(1,0,0,20),ta) end end end end
g:Destroy()
return table.concat(out,"\n")
end)(), "[^\n]+") do table.insert(out, "cells " .. line) end
for line in string.gmatch((function()
local function W() task.wait() task.wait() end
local out={}
local g = Instance.new("ScreenGui", game.Players.LocalPlayer.PlayerGui) g.IgnoreGuiInset=true
local A=Enum.AutomaticSize local U=UDim2.fromOffset
local function fr(p,s,a) local f=Instance.new("Frame",p) f.Size=s f.AutomaticSize=a or A.None return f end
for _,ha in {"Left","Center"} do for _,ra in {A.None,A.Y} do for _,extra in {"","pad","scale","min","kid","top"} do for _,m in {Enum.TableMajorAxis.RowMajor,Enum.TableMajorAxis.ColumnMajor} do
 local f=fr(g,U(300,200)) if extra=="top" then f.Size=U(10,10) f.AutomaticSize=A.XY end
 local l=Instance.new("UITableLayout",f) l.MajorAxis=m l.Padding=UDim2.fromOffset(3,4) l.HorizontalAlignment=ha l.VerticalAlignment=if ha=="Left" then "Top" else "Center"
 local all={f}
 for i=1,2 do local row=fr(f,UDim2.new(1,0,0,20),if i==1 then ra else A.None) all[#all+1]=row
  if extra=="pad" then local p=Instance.new("UIPadding",row) p.PaddingLeft=UDim.new(0,5) p.PaddingTop=UDim.new(0,6) end
  if extra=="scale" then Instance.new("UIScale",row).Scale=2 end
  if extra=="min" then Instance.new("UISizeConstraint",row).MinSize=Vector2.new(90,33) end
  all[#all+1]=fr(row,U(40,10)) all[#all+1]=fr(row,U(30,12))
  if extra=="kid" then fr(row:FindFirstChildWhichIsA("Frame"),U(20,25)) end end
 W()
 local s={} for _,o in all do s[#s+1]=`{o.AbsolutePosition.X},{o.AbsolutePosition.Y},{o.AbsoluteSize.X},{o.AbsoluteSize.Y}` end
 out[#out+1]=`{ha} {ra.Name} {extra} {m.Name} = {l.AbsoluteContentSize} / {table.concat(s," ")}`
 f:Destroy()
end end end end
g:Destroy()
return table.concat(out,"\n")
end)(), "[^\n]+") do table.insert(out, "rows " .. line) end
for line in string.gmatch((function()
local function W() task.wait() task.wait() end
local out={}
local g = Instance.new("ScreenGui", game.Players.LocalPlayer.PlayerGui) g.IgnoreGuiInset=true
local A=Enum.AutomaticSize local U=UDim2.fromOffset
local function fr(p,s,a) local f=Instance.new("Frame",p) f.Size=s f.AutomaticSize=a or A.None return f end
for _,m in {"RowMajor","ColumnMajor"} do for _,fd in {"Vertical","Horizontal"} do for _,as in {A.X,A.Y,A.XY} do for n=1,3 do for c=1,3 do
 local f=fr(g,U(10,10),as)
 local l=Instance.new("UITableLayout",f) l.MajorAxis=m l.FillDirection=fd l.Padding=UDim2.fromOffset(3,4)
 for i=1,n do local row=fr(f,U(50+i,20)) for j=1,c do fr(row,U(40+7*i+j,10+i+5*j)) end end
 W()
 out[#out+1]=`{m} {fd} {as.Name} {n} {c} = {f.AbsoluteSize} / {l.AbsoluteContentSize}`
 f:Destroy()
end end end end end
g:Destroy()
return table.concat(out,"\n")
end)(), "[^\n]+") do table.insert(out, "sums " .. line) end
