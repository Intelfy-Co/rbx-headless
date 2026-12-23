-- Paths over ground of different costs: materials, modifiers and jumps.
for _, c in workspace:GetChildren() do if c:IsA("BasePart") and c.ClassName ~= "Terrain" then c:Destroy() end end
local function probe(prefix, run)
	for line in run():gmatch("[^\n]+") do
		local name, answer = line:match("^(.-) = (.*)$")
		if name then P(prefix .. " " .. name, answer) end
	end
end
-- Two ways, one dearer.
probe("costs", function()
local out={"PCOA"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o
local function at(k) o=V(k*128+32,900,-8928) end
local function block(size,p,mat) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Material=mat or Enum.Material.Plastic b.Parent=workspace J[#J+1]=b return b end
local function zone(size,p,label,pass) local b=block(size,p) b.CanCollide=false b.Transparency=.5 local m=Instance.new("PathfindingModifier") m.Label=label or "" m.PassThrough=pass or false m.Parent=b return b end
local function go(n,opt,a,b) opt.WaypointSpacing=opt.WaypointSpacing or 1000 local p=PS:CreatePath(opt) p:ComputeAsync(o+a,o+b) local t={} for _,w in p:GetWaypoints() do local q=w.Position-o t[#t+1]=string.format("%.2f,%.2f,%.2f",q.X,q.Y,q.Z)..(w.Action.Name=="Walk" and "" or w.Action.Name)..":"..w.Label end out[#out+1]=n.." = "..p.Status.Name.." "..table.concat(t," ") end
local G=Enum.Material.Grass
-- 1: grass strip across the whole floor
at(0) block(V(20,1,56),V(-18,-.5,0)) block(V(16,1,56),V(0,-.5,0),G) block(V(20,1,56),V(18,-.5,0))
-- 2: grass patch in the middle, only patch raised a hair
at(1) block(V(56,1,56),V(0,-.5,0)) block(V(16,.4,24),V(0,0,0),G)
-- 3: modifier region in the middle
at(2) block(V(56,1,56),V(0,-.5,0)) zone(V(16,6,24),V(0,3,0),"Zone")
-- 4: modifier without label
at(3) block(V(56,1,56),V(0,-.5,0)) zone(V(16,6,24),V(0,3,0),"")
-- 5: wall with door passing
at(4) block(V(56,1,56),V(0,-.5,0)) local w=block(V(2,10,56),V(0,5,0)) local m=Instance.new("PathfindingModifier") m.Label="Door" m.PassThrough=true m.Parent=w
-- 6: overlapping
at(5) block(V(56,1,56),V(0,-.5,0)) zone(V(16,6,24),V(-6,3,0),"A") zone(V(16,6,24),V(6,3,4),"B")
task.wait(4)
local R={{V(-20,3,0),V(20,3,0)},{V(-20,3,-6),V(20,3,5)},{V(-20,3,-15),V(20,3,8)},{V(-20,3,4),V(1,3,2)},{V(1,3,2),V(20,3,4)}}
local C={{"none"},{"half",{Grass=.5,Zone=.5,Door=.5,A=.5,B=.5}},{"two",{Grass=2,Zone=2,Door=2,A=2,B=4}},{"five",{Grass=5,Zone=5,Door=5,A=5,B=2}},{"inf",{Grass=math.huge,Zone=math.huge,Door=math.huge,A=math.huge}},{"plas",{Plastic=5}},{"zero",{Grass=0,Zone=0,Door=0,A=0}}}
for k=0,5 do at(k) for _,c in C do for i,r in R do go(k.." "..c[1].." "..i,{AgentRadius=1,AgentHeight=5,AgentCanJump=true,Costs=c[2]},r[1],r[2]) end end go(k.." spaced",{WaypointSpacing=4},R[2][1],R[2][2]) end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- Where areas begin and end.
probe("areas", function()
local out={"PCOD"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,mat) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Material=mat or Enum.Material.Plastic b.Parent=workspace J[#J+1]=b return b end
local function mark(b,label,pass) local m=Instance.new("PathfindingModifier") m.Label=label or "" m.PassThrough=pass or false m.Parent=b return b end
local function zone(size,p,label,pass) local b=block(size,p) b.CanCollide=false return mark(b,label,pass) end
local function go(n,opt,a,b) opt.WaypointSpacing=opt.WaypointSpacing or 1000 local p=PS:CreatePath(opt) p:ComputeAsync(o+a,o+b) local t={} for _,w in p:GetWaypoints() do local q=w.Position-o t[#t+1]=string.format("%.2f,%.2f,%.2f",q.X,q.Y,q.Z)..(w.Action.Name=="Walk" and "" or w.Action.Name)..":"..w.Label end out[#out+1]=n.." = "..p.Status.Name.." "..table.concat(t," ") end
local S={}
local function set(f) tile() f() S[#S+1]={o,f} end
local G=Enum.Material.Grass
local todo={}
local function later(n,opt,a,b) local at=o todo[#todo+1]=function() o=at go(n,opt,a,b) end end
local function floor() block(V(56,1,56),V(0,-.5,0)) end
-- PassThrough: a zone over a wall; the wall wholly in, center in, center out
for i,c in {{V(6,12,56),0},{V(6,12,20),0},{V(6,4,56),0},{V(3,12,56),2.5},{V(3,12,56),1.4},{V(1,12,56),0},{V(6,12,56),0,"no"}} do tile() floor() block(V(2,8,56),V(0,4,0),G) zone(c[1],V(c[2],c[1].Y/2,0),"P",c[3]==nil) later("pass "..i,{WaypointSpacing=2},V(-10,3,0),V(10,3,3)) end
-- marked wall as model
tile() floor() do local m=Instance.new("Model") m.Parent=workspace local w=block(V(2,8,56),V(0,4,0),G) w.Parent=m local x=Instance.new("PathfindingModifier") x.Label="M" x.PassThrough=true x.Parent=m J[#J+1]=m end later("model",{WaypointSpacing=2},V(-10,3,0),V(10,3,3))
-- costs of Jump: gap with a way around
tile() block(V(24,1,56),V(-14,-.5,0)) block(V(24,1,56),V(14,-.5,0)) block(V(10,1,6),V(0,-.5,-25))
for _,c in {0,.5,1,2,3,3.9,4.1,5,8,20,math.huge} do later("jump cost "..c,{Costs={Jump=c}},V(-6,3,0),V(6,3,0)) later("jump cost z-12 "..c,{Costs={Jump=c}},V(-6,3,-12),V(6,3,-12)) end
-- Plastic very dear: jumps relative
for _,c in {.25,.5,2,4,10} do later("plastic "..c,{Costs={Plastic=c}},V(-6,3,-12),V(6,3,-12)) end
-- label equal to a material, empty label, odd values
tile() floor() zone(V(16,6,24),V(0,3,0),"Grass") for _,c in {{Grass=5},{Grass=math.huge},{Grass=-1},{Grass=0/0},{[""]=5},{Zone=5}} do local key,v=next(c) later("label Grass "..key..tostring(v),{Costs=c},V(-20,3,1),V(20,3,1)) end
tile() floor() zone(V(16,6,24),V(0,3,0),"") for _,c in {{[""]=5},{[""]=math.huge},{Plastic=5}} do local key,v=next(c) later("label none "..key..tostring(v),{Costs=c},V(-20,3,1),V(20,3,1)) end
-- choosing: a zone with a band beside of width; thresholds
tile() floor() zone(V(10,6,40),V(0,3,0),"Z") for _,c in {1,1.5,2,2.5,3,3.5,4,5,6} do for _,z in {0,8,14,18} do later("choose "..c.." z"..z,{Costs={Z=c}},V(-10,3,z),V(10,3,z)) later("cheap "..c.." z"..z,{Costs={Plastic=c}},V(-10,3,z),V(10,3,-z)) end end
-- inf pushes: corridor between an inf zone and a wall
for _,g in {1,2,3,4} do tile() floor() zone(V(4,6,20),V(0,3,-18),"Z") block(V(4,8,56-28+4-g),V(0,4,-8+g+(56-28+4-g)/2),G) for _,r in {.5,1,1.5,2} do later("corridor "..g.." r"..r,{AgentRadius=r,AgentCanJump=false,Costs={Z=math.huge}},V(-10,3,0),V(10,3,0)) end end
task.wait(6)
for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- Zones of every height over the ground.
probe("zones", function()
local out={"PCOE"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,mat) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Material=mat or Enum.Material.Plastic b.Parent=workspace J[#J+1]=b return b end
local function mark(b,label,pass) local m=Instance.new("PathfindingModifier") m.Label=label or "" m.PassThrough=pass or false m.Parent=b return b end
local function zone(size,p,label,pass) local b=block(size,p) b.CanCollide=false return mark(b,label,pass) end
local names={Plastic=".",Grass="g",Wood="w",[""]="_"}
local todo={}
local function label(at,off) local p=PS:CreatePath({AgentRadius=1,AgentHeight=5,AgentCanJump=false}) p:ComputeAsync(o+at,o+at+(off or V(3,0,3))) local w=p:GetWaypoints()[1] return w and (names[w.Label] or w.Label) or "!" end
local function map(n,x0,x1,z0,z1,y) local at=o todo[#todo+1]=function() o=at for z=z0,z1 do local t={} for x=x0,x1 do t[#t+1]=label(V(x+.5,y or 1,z+.5)) end out[#out+1]=n.." z"..z.." = "..table.concat(t) end end end
local function one(n,at,off) local a=o todo[#todo+1]=function() o=a out[#out+1]=n.." = "..label(at,off) end end
local function floor() block(V(56,1,56),V(0,-.5,0)) end
tile() floor() zone(V(8,6,8),V(0,3,0),"A").Orientation=V(0,45,0) map("zone 45",-8,7,-8,7)
tile() floor() block(V(8,1,8),V(0,-.4,0),Enum.Material.Grass).Orientation=V(0,45,0) map("solid 45",-8,7,-8,7,2)
tile() floor() zone(V(10,10,10),V(0,3,0),"A").Shape=Enum.PartType.Ball map("zone ball",-7,6,-7,6)
tile() floor() zone(V(10,2,8),V(0,2,0),"A").Orientation=V(0,0,30) map("zone tilt",-7,6,-5,-2)
tile() floor() zone(V(10,6,6),V(.3,3,.2),"A").Orientation=V(0,30,0) map("zone 30",-7,7,-7,6)
tile() floor() zone(V(8,8,8),V(.3,2,.2),"A").Orientation=V(30,20,10) map("zone odd",-8,7,-8,7)
tile() floor() do local w=zone(V(10,6,8),V(.3,3,.2),"A") w.Shape=Enum.PartType.Wedge end map("zone wedge",-6,6,-6,6)
for i=1,6 do tile() if i%2==0 then block(V(8,1,8),V(0,-.5,0),Enum.Material.Grass) end floor() if i%2==1 then block(V(4+i*2,1,8),V(i-3,-.5,0),Enum.Material.Grass) end one("flush "..i,V(.5,1,.5)) end
for i=1,4 do tile() block(V(28,1,56),V(-14,-.5,0)) block(V(28,1,56),V(14,-.5,0)) block(V(4+i*4,.8,8),V(0,-.4,0),Enum.Material.Grass) one("flush thin "..i,V(.5,1,.5)) end
-- modifiers under models, folders, attachments
local function model(class,label,pass) tile() floor() local m=Instance.new(class) m.Parent=workspace J[#J+1]=m local w=block(V(8,4,8),V(0,2,0)) w.CanCollide=false w.Parent=m mark(m,label,pass) return m end
model("Model","M") one("model label",V(.5,1,.5)) model("Folder","M") one("folder label",V(.5,1,.5)) model("Model","M").PrimaryPart=J[#J] one("model primary",V(.5,1,.5))
tile() floor() do local w=block(V(8,4,8),V(0,2,0)) w.CanCollide=false local a=Instance.new("Attachment") a.Parent=w mark(a,"M") end one("attachment label",V(.5,1,.5))
tile() floor() do local w=block(V(8,4,8),V(0,2,0)) w.CanCollide=false mark(w,"M") mark(w,"N") end one("two modifiers",V(.5,1,.5))
tile() floor() do local w=zone(V(8,4,8),V(0,2,0),"M") w.CanQuery=false end one("no query",V(.5,1,.5))
tile() floor() do local w=zone(V(8,4,8),V(0,2,0),"M") w.CanTouch=false end one("no touch",V(.5,1,.5))
tile() floor() do local w=zone(V(8,4,8),V(0,2,0),"M") w.Anchored=false w.CanCollide=true end one("loose",V(.5,1,.5)) one("loose top",V(.5,4,.5))
-- PassThrough: which walls
for _,x in {-2.4,-1.5,-1.1,-.9,0,.9,1.1,1.5,2.4} do tile() floor() block(V(2,8,56),V(0,4,0)) zone(V(2,4,20),V(x,2,0),"P",true) one("through "..x,V(-6,1,.5),V(12,0,0)) end
for _,y in {2,3.9,4.1,6} do tile() floor() block(V(2,8,56),V(0,4,0)) zone(V(6,y,20),V(0,y/2,0),"P",true) one("through high "..y,V(-6,1,.5),V(12,0,0)) end
for _,w in {{10,20},{20,20},{30,20},{56,20},{56,4}} do tile() floor() block(V(2,8,w[1]),V(0,4,0)) block(V(2,8,23),V(0,4,-(w[1]+23)/2)) block(V(2,8,23),V(0,4,(w[1]+23)/2)) zone(V(6,8,w[2]),V(0,4,8),"P",true) one("through wide "..w[1].." "..w[2],V(-6,1,.5),V(12,0,0)) end
task.wait(6)
for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- Turned blocks, balls and cylinders as zones.
probe("turned", function()
local out={"PCOF"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,mat) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Material=mat or Enum.Material.Plastic b.Parent=workspace J[#J+1]=b return b end
local function mark(b,label,pass) local m=Instance.new("PathfindingModifier") m.Label=label or "" m.PassThrough=pass or false m.Parent=b return b end
local function zone(size,p,label,pass) local b=block(size,p) b.CanCollide=false return mark(b,label,pass) end
local names={Plastic=".",Grass="g",Wood="w",[""]="_"}
local todo={}
local function label(at,off,h) local p=PS:CreatePath({AgentRadius=1,AgentHeight=h or 5,AgentCanJump=false}) p:ComputeAsync(o+at,o+at+(off or V(3,0,3))) local w=p:GetWaypoints()[1] return w and (names[w.Label] or w.Label) or "!" end
local function row(n,x0,x1,z,off) local at=o todo[#todo+1]=function() o=at local t={} for x=x0,x1 do t[#t+1]=label(V(x+.5,1,z+.5),off) end out[#out+1]=n.." = "..table.concat(t) end end
local function one(n,at,off,h) local a=o todo[#todo+1]=function() o=a out[#out+1]=n.." = "..label(at,off,h) end end
local function floor() block(V(56,1,56),V(0,-.5,0)) end
-- tilted zones: bottom at the middle b, rising to +x
for _,a in {10,-10,20,45} do for _,b in {0,.25,.5,.75} do tile() floor() local c=math.cos(math.rad(a)) zone(V(24,4,8),V(0,b+2/c,0),"A").Orientation=V(0,0,a) row("rise "..a.." b"..b,-12,11,0) end end
for _,a in {10,30} do for _,b in {-.75,-.5,-.25,0,.25,.5} do tile() floor() local c=math.cos(math.rad(a)) zone(V(24,4,8),V(0,b-2/c,0),"A").Orientation=V(0,0,a) row("top "..a.." b"..b,-12,11,0) end end
for _,b in {.5,.7,.8,.9,.95,.99,.999} do tile() floor() zone(V(8,4,8),V(0,b+2,0),"A") one("flat bottom "..b,V(.5,1,.5)) end
for _,b in {-.5,-.9,-.95,-.99,-.999} do tile() floor() zone(V(8,4,8),V(0,b-2,0),"A") one("flat top "..b,V(.5,1,.5)) end
for _,b in {.5,.9} do tile() floor() zone(V(8,4,8),V(0,b+2,0),"A").Orientation=V(0,30,0) one("turned bottom "..b,V(.5,1,.5)) end
-- PassThrough by height
for _,y0 in {0,1,2} do for _,y1 in {2,2.5,3,3.1,4,5,6,8} do if y1>y0 then tile() floor() block(V(2,8,56),V(0,4,0)) zone(V(6,y1-y0,20),V(0,(y0+y1)/2,0),"P",true) for _,h in {2,3,5,7} do one("through "..y0.." to "..y1.." h"..h,V(-6,1,.5),V(12,0,0),h) end end end end
-- a wide wall opened in part only
tile() floor() block(V(2,8,56),V(0,4,0)) zone(V(6,8,6),V(0,4,0),"P",true) for z=-7,7 do one("part z"..z,V(-.5,1,z+.5),V(-6,0,0)) end
-- opened from above: does its top stay
tile() floor() block(V(12,3,12),V(0,1.5,0),Enum.Material.Grass) zone(V(6,2.5,20),V(0,1.25,0),"P",true) row("low under",-8,7,0,V(12,0,0)) one("top of it",V(.5,4,.5),V(2,0,0))
tile() floor() block(V(12,3,12),V(0,1.5,0),Enum.Material.Grass) zone(V(6,8,20),V(0,4,0),"P",true) one("top of it 2",V(.5,4,.5),V(2,0,0)) one("top beside",V(-4.5,4,.5),V(-1,0,3))
task.wait(6)
for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- What a jump may cost before it is not worth it.
probe("jumps", function()
local out={"PCOH"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,mat) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Material=mat or Enum.Material.Plastic b.Parent=workspace J[#J+1]=b return b end
local function zone(size,p,label,pass) local b=block(size,p) b.CanCollide=false local m=Instance.new("PathfindingModifier") m.Label=label or "" m.PassThrough=pass or false m.Parent=b return b end
local function jumps(costs,a,b) local p=PS:CreatePath({AgentRadius=1,AgentHeight=5,WaypointSpacing=1000,Costs=costs}) p:ComputeAsync(o+a,o+b) for _,w in p:GetWaypoints() do if w.Action.Name=="Jump" then return true end end return false end
local function least(n,costs,a,b) local lo,hi=0,400 costs.Jump=hi if jumps(costs,a,b) then out[#out+1]=n.." = always" return end for i=1,17 do local m=(lo+hi)/2 costs.Jump=m if jumps(costs,a,b) then lo=m else hi=m end end out[#out+1]=string.format("%s = %.2f",n,lo) end
local todo={}
for _,g in {2,4,6} do for _,h in {0,3} do tile() local at=o block(V(26-g/2,1,56),V(-13-g/4,-.5,0)) block(V(26-g/2,1+h,56),V(13+g/4,-.5-h/2,0)) block(V(g+2,1,6),V(0,-.5,-25)) if h>0 then block(V(g+2,1,6),V(1,-1.5,-25)) block(V(g+2,1,6),V(2,-2.5,-25)) end
 todo[#todo+1]=function() o=at for _,c in {.1,.25,.5,1,2,4} do for _,z in {-12,0,10} do least("gap "..g.." drop "..h.." walk "..c.." z"..z,{Plastic=c},V(-8,3,z),V(8,3,z)) end end end end end
task.wait(5)
for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- A PassThrough zone that reaches into the floor.
probe("doors", function()
local NAME="PCOU" local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Parent=workspace J[#J+1]=b return b end
local function mark(b) b.CanCollide=false local m=Instance.new("PathfindingModifier") m.PassThrough=true m.Label="zone" m.Parent=b return b end
local todo={}
local function go(n) local at=o todo[#todo+1]=function() local s={} for _,pr in {{-15,15},{-15,.5}} do local p=PS:CreatePath({AgentCanJump=false,WaypointSpacing=1000}) p:ComputeAsync(at+V(pr[1],2,3),at+V(pr[2],2,3)) s[#s+1]=p.Status.Name:sub(1,4) for _,w in p:GetWaypoints() do local q=w.Position-at s[#s+1]=string.format("%.2f,%.2f,%.2f%s",q.X,q.Y,q.Z,w.Label=="Plastic" and "" or w.Label:sub(1,2)) end end out[#out+1]=n.." = "..table.concat(s," ") end end
local function case(n,lo,hi,make) tile() make() mark(block(V(8,hi-lo,22),V(0,(lo+hi)/2,0))) go(n) end
local function floor(top,thick) block(V(40,thick,20),V(0,top-thick/2,0)) end
for _,t in {1,2,3} do for _,lo in {-1.5,-2.5,-6} do case(("floor %g lo%g"):format(t,lo),lo,10,function() floor(0,t) end) end end
for _,lo in {-1.5,-2.5,-6} do case("two floors 1 "..lo,lo,10,function() floor(0,1) floor(-1,1) end) case("floor 1, block 2 "..lo,lo,10,function() floor(0,1) block(V(4,2,20),V(0,1,0)) end) case("floor 1, gap under block "..lo,lo,10,function() floor(0,1) floor(-3,1) end) end
for _,y in {1,2,3,4} do for _,t in {1,2,4} do case(("hung %g thick %g"):format(y,t),-.5,12,function() floor(0,1) block(V(4,t,20),V(0,y+t/2,0)) end) end end
for _,h in {1,2,3} do case("rug "..h,-.5,12,function() floor(0,1) block(V(4,h,20),V(0,h/2,0)) end) case("rug0 "..h,0,12,function() floor(0,1) block(V(4,h,20),V(0,h/2,0)) end) case("step deep "..h,-6,12,function() floor(0,4) block(V(4,h,20),V(0,h/2,0)) end) end
case("half floor",-6,10,function() floor(0,.5) end) case("raised .4",-6,10,function() floor(.4,1) end) case("thick 1.4",-6,10,function() floor(0,1.4) end) case("ends at -.2",-6,-.2,function() floor(0,4) end) case("ends at -1",-6,-1,function() floor(0,4) end) case("ends at 0",-6,0,function() floor(0,1) end)
task.wait(5) for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- What is left of solids in a PassThrough zone.
probe("opened", function()
local NAME="PCOW" local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Parent=workspace J[#J+1]=b return b end
local function mark(b) b.CanCollide=false local m=Instance.new("PathfindingModifier") m.PassThrough=true m.Label="zone" m.Parent=b return b end
local todo={}
-- solids: list of {bottom,top}; everything 12 wide inside a zone 30 wide
local function case(n,lo,hi,list) tile() for _,s in list do block(V(12,s[2]-s[1],12),V(0,(s[1]+s[2])/2,0)) end if hi then mark(block(V(30,hi-lo,30),V(0,(lo+hi)/2,0))) end
 local at=o todo[#todo+1]=function() local s={} for _,y in {14,9,6,3,.5,-1.5,-4} do local p=PS:CreatePath({AgentCanJump=false,AgentHeight=2}) p:ComputeAsync(at+V(0.5,y,.5),at+V(0.5,y,1)) local w=p:GetWaypoints()[1] s[#s+1]=if w then string.format("%.4g%s",w.Position.Y-900,w.Label=="Plastic" and "" or w.Label:sub(1,1)) else "!" end out[#out+1]=n.." = "..table.concat(s," ") end end
for _,t in {1,2,3,4} do for _,lo in {0,-.5,-1,-1.5,-2,-2.5,-3,-6} do case(("solid %g lo%g"):format(t,lo),lo,10,{{-t,0}}) end end
for _,lo in {-1,-2,-2.5,-3,-3.5,-4,-6} do case(("two slabs lo%g"):format(lo),lo,10,{{-1,0},{-4,-3}}) end
for _,lo in {0,-.5,-1,-2,-6} do case(("slab and hung lo%g"):format(lo),lo,10,{{-1,0},{3,4}}) case(("thick and hung lo%g"):format(lo),lo,10,{{-3,0},{3,6}}) case(("only hung lo%g"):format(lo),lo,10,{{3,6}}) end
for _,hi in {-3,-2,-1.5,-1,-.5,0,.5,1} do case(("solid 4 hi%g"):format(hi),-6,hi,{{-4,0}}) case(("solid 4 lo-3 hi%g"):format(hi),-3,math.max(hi,-2.5),{{-4,0}}) end
for _,hi in {1,2,3,4,5} do case(("tall hi%g"):format(hi),-.5,hi,{{-1,6}}) case(("block3 hi%g"):format(hi),0,hi,{{0,3}}) end
case("plain",0,nil,{{-1,0},{3,4}})
task.wait(5) for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- The same with several solids above each other.
probe("several", function()
local NAME="PCOY" local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Parent=workspace J[#J+1]=b return b end
local function mark(b,l) b.CanCollide=false local m=Instance.new("PathfindingModifier") m.PassThrough=true m.Label=l or "zone" m.Parent=b return b end
local todo={}
local function case(n,zones,list) tile() for _,s in list do block(V(12,s[2]-s[1],12),V(0,(s[1]+s[2])/2,0)) end for i,z in zones do mark(block(V(30,z[2]-z[1],30),V(0,(z[1]+z[2])/2,0)),({"zone","yone"})[i]) end
 local at=o todo[#todo+1]=function() local s={} for _,y in {14,9,6,3,.5,-1.5,-4} do local p=PS:CreatePath({AgentCanJump=false,AgentHeight=2}) p:ComputeAsync(at+V(0.5,y,.5),at+V(0.5,y,1)) local w=p:GetWaypoints()[1] s[#s+1]=if w then string.format("%.4g%s",w.Position.Y-900,w.Label=="Plastic" and "" or w.Label:sub(1,1)) else "!" end out[#out+1]=n.." = "..table.concat(s," ") end end
local Z={{-.5,5},{-2,5},{0,5},{1,5},{-6,2.4},{3,7}}
local L={{{-1,0},{3,8}},{{-3,0},{3,8}},{{-1,0},{2,3},{6,9}},{{2,3},{5,9}},{{-1,0},{0,8}},{{-1,0},{4,5},{8,9}},{{-4,-3},{-1,0},{3,8}},{{-1,8}},{{0,8}}}
for zi,z in Z do for li,l in L do case(("z%d l%d"):format(zi,li),{z},l) end end
case("two zones a",{{-.5,3},{3,8}},{{-1,0},{2,7}}) case("two zones b",{{3,8},{-.5,3}},{{-1,0},{2,7}}) case("two zones c",{{-.5,3},{1,8}},{{-1,8}}) case("two zones d",{{-6,8},{1,5}},{{-1,0},{2,4}}) case("two zones e",{{1,5},{-6,8}},{{-1,0},{2,4}})
task.wait(5) for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- 320 routes over random maps that were kept out of the work on costs.
probe("maps", function()
local NAME,SEEDS="PCRB",{103,104} local function gen(NAME,SEEDS) local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local M={Enum.Material.Plastic,Enum.Material.Grass,Enum.Material.Wood,Enum.Material.Slate}
local function f2(v) return string.format("%.2f",v) end
for _,seed in SEEDS do local R=Random.new(seed) local todo={}
 for m=1,40 do local o=V(((m-1)%14)*128+32,900,-8928+((m-1)//14)*128)
  local function block(size,p,mat) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Material=mat or Enum.Material.Plastic b.Parent=workspace J[#J+1]=b return b end
  local function zone(size,p,label,pass) local b=block(size,p) b.CanCollide=false b.Transparency=.5 local x=Instance.new("PathfindingModifier") x.Label=label x.PassThrough=pass x.Parent=b return b end
  local kind=m%4
  local cut=R:NextInteger(1,3)
  local n=if kind==0 then 1 else cut+1
  local xs={-40} for i=1,n-1 do xs[#xs+1]=R:NextInteger(-28,28) end xs[#xs+1]=40 table.sort(xs)
  for i=1,#xs-1 do local a,b=xs[i],xs[i+1] if b>a then
   if R:NextNumber()<.5 then block(V(b-a,1,80),V((a+b)/2,-.5,0),M[R:NextInteger(1,4)]) else local c=R:NextInteger(-25,25) block(V(b-a,1,c+40),V((a+b)/2,-.5,(c-40)/2),M[R:NextInteger(1,4)]) block(V(b-a,1,40-c),V((a+b)/2,-.5,(c+40)/2),M[R:NextInteger(1,4)]) end end end
  for gx=-1,1 do for gz=-1,1 do local r=R:NextNumber() local sx,sz=R:NextInteger(3,18),R:NextInteger(3,18) local px,pz=gx*21+R:NextInteger(-1,1)+(sx%2)/2,gz*21+R:NextInteger(-1,1)+(sz%2)/2
   if seed>104 then local w=R:NextNumber()
    if w<.35 then local h=R:NextInteger(2,9) local b=block(V(sx,h,sz+4),V(px,h/2+R:NextInteger(0,2)*.25,pz),M[R:NextInteger(1,4)]) b.Shape=Enum.PartType.Wedge b.Orientation=V(0,R:NextInteger(0,if R:NextNumber()<.6 then 3 else 0)*90+(if R:NextNumber()<.3 then R:NextInteger(1,8)*10 else 0),0)
    elseif w<.45 then local h=R:NextInteger(2,8) local b=Instance.new("CornerWedgePart") b.Anchored=true b.Size=V(sx,h,sz) b.Position=o+V(px,h/2,pz) b.Orientation=V(0,R:NextInteger(0,3)*90,0) b.Parent=workspace J[#J+1]=b
    elseif w<.65 then block(V(sx,R:NextInteger(2,6),sz),V(px,R:NextInteger(0,3),pz),M[R:NextInteger(1,4)]).Orientation=V(R:NextInteger(-3,3)*10,R:NextInteger(0,8)*10,R:NextInteger(-3,3)*10)
    elseif w<.8 then block(V(sx,10,sz),V(px,5,pz)) end
   elseif r<.35 then local h=if kind==3 then R:NextInteger(1,8) else 10 block(V(sx,h,sz),V(px,h/2,pz),M[R:NextInteger(1,4)])
   elseif r<.75 and kind~=1 then local z=zone(V(sx,6,sz),V(px,3,pz),({"A","B","C"})[R:NextInteger(1,3)],false) if kind==2 and R:NextNumber()<.4 then z.Orientation=V(0,R:NextInteger(0,17)*10,0) end
   elseif r<.9 then block(V(sx,10,sz),V(px,5,pz),M[R:NextInteger(1,4)]) if kind~=1 then zone(V(math.max(2,sx//2),8,sz+2),V(px,4,pz),"P",true) end end end end
  for q=1,4 do local a,b=V(R:NextNumber(-35,35),3,R:NextNumber(-35,35)),V(R:NextNumber(-35,35),3,R:NextNumber(-35,35))
   local C={.25,.5,1.5,2,3,5,10,math.huge} local costs={} for _,k in {"Plastic","Grass","Wood","Slate","A","B","C","P"} do if R:NextNumber()<.5 then costs[k]=C[R:NextInteger(1,8)] end end
   if R:NextNumber()<.3 or seed>104 then costs={} end
   local opt={AgentRadius=({.5,1,1.5,2.5})[R:NextInteger(1,4)],AgentHeight=5,AgentCanJump=q%2==0,WaypointSpacing=if q>2 then 6 else 1000,Costs=costs}
   todo[#todo+1]={seed.."."..m.."."..q.." k"..kind,o,a,b,opt} end end
 task.wait(6)
 for _,t in todo do local p=PS:CreatePath(t[5]) p:ComputeAsync(t[2]+t[3],t[2]+t[4]) local w=p:GetWaypoints() local s={} for _,x in w do local q=x.Position-t[2] s[#s+1]=f2(q.X)..","..f2(q.Y)..","..f2(q.Z)..(if x.Action.Name=="Walk" then "" else "!")..(if x.Label=="Plastic" then "" else x.Label:sub(1,2)) end
  out[#out+1]=t[1].." = "..#w.." "..table.concat(s," ") end
 for _,p in J do p:Destroy() end table.clear(J) task.wait(2) end
return table.concat(out,"\n") end
return gen(NAME,SEEDS)
end)
