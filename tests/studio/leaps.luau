-- Which jumps there are between two pieces of ground, by gap, height and direction, and which
-- of two equal ones is taken.
for _, c in workspace:GetChildren() do if c:IsA("BasePart") and c.ClassName ~= "Terrain" then c:Destroy() end end
local function probe(run) for line in run():gmatch("[^\n]+") do local name, answer = line:match("^(.-)[:=] ?(.*)$") if name then P(name, answer) end end end
probe(function()
local out={"PTHQ"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local function block(s,p0) local p=Instance.new("Part") p.Anchored=true p.Size=s p.CFrame=CFrame.new(p0) p.Parent=workspace J[#J+1]=p end
-- which gaps are jumped between a block 14 high and one d lower in each direction, over a floor or over nothing
local D={} local n=0
for _,floor in {true,false} do for _,u in {V(1,0,0),V(-1,0,0),V(0,0,1),V(0,0,-1)} do for d=0,7 do for g=0,7 do
 local o=V(n%24*64+32,900,-8960+n//24*64+32) n+=1
 if floor then block(V(60,1,60),o+V(0,-.5,0)) end
 block(V(10,14,10),o-u*5+V(0,7,0)) block(V(10,14-d,10),o+u*(g+5)+V(0,(14-d)/2,0)) D[#D+1]={floor,u,d,g,o} end end task.wait() end end
task.wait(25)
local rows={}
for _,q in D do local f,u,d,g,o=q[1],q[2],q[3],q[4],q[5] local side=V(math.abs(u.Z),0,math.abs(u.X))*.5
 local function ok(a,b) local p=PS:CreatePath{AgentCanJump=true,WaypointSpacing=1000,AgentRadius=1} p:ComputeAsync(o+a,o+b) return #p:GetWaypoints()>0 end
 local a,b=-u*7+V(0,15,0)+side,u*(g+7)+V(0,15-d,0)+side
 local k=(f and "floor" or "void").." "..(u.X~=0 and (u.X>0 and "+x" or "-x") or (u.Z>0 and "+z" or "-z")).." d"..d
 if not rows[k] then rows[k]={"",""} out[#out+1]=k end
 if ok(a,b) then rows[k][1]..=g end if ok(b,a) then rows[k][2]..=g end end
for i,l in out do if rows[l] then out[i]=l.."= Success 0 down "..rows[l][1].." up "..rows[l][2] end end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
probe(function()
local out={"PTHR"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local function block(s,p0) local p=Instance.new("Part") p.Anchored=true p.Size=s p.CFrame=CFrame.new(p0) p.Parent=workspace J[#J+1]=p end
-- which of two equal jumps is taken, half a stud to either side of the straight line, by kind, width and direction
local kinds={{"level1",0,1},{"level2",0,2},{"level6",0,6},{"void d2 g2",-2,2},{"void d5 g1",-5,1},{"onto1.9",2,0},{"onto3",3,0},{"onto4",4,0},{"onto6",6,0},{"onto8",8,0},{"wall2",2,-2},{"wall3",3,-2},{"wall4",4,-2},{"wall6",6,-2},{"wall4 thick",4,-5},{"wall4 thin",4,-1}}
local D={} local n=0
for _,k in kinds do for _,ax in {"x","z"} do for _,W in {4,10,24,60} do
 local o=V(n%12*128+32,900,-8960+n//12*128+32) n+=1
 local function box(a,b,h) local s,c=b-a,(a+b)/2 local y=h+6 if ax=="x" then block(V(s,y,W),o+V(c,h-y/2,0)) else block(V(W,y,s),o+V(0,h-y/2,c)) end end
 local h,g=k[2],k[3]
 if g>0 then box(-20,-3,0) box(-3+g,20,h) elseif g==0 then box(-20,0,0) box(0,20,h) else box(-20,20,0) box(-1,-1-g,h) end
 D[#D+1]={k[1],ax,o,h=if g<0 then 0 else h} end end end
task.wait(20)
local rows={}
for _,q in D do local k,ax,o=q[1],q[2],q[3] local u=ax=="x" and V(1,0,0) or V(0,0,1)
 for _,s in {1,-1} do
  local a,b=o+u*-15+V(0,1,0),o+u*16+V(0,1+q.h,0) if s<0 then a,b=b,a end
  local p=PS:CreatePath{AgentCanJump=true,WaypointSpacing=1000,AgentRadius=1} p:ComputeAsync(a,b) local r="0"
  for _,w in p:GetWaypoints() do if w.Action.Name=="Jump" then local d=w.Position-o local c=ax=="x" and d.Z or d.X r=c>.25 and "+" or c<-.25 and "-" or "=" if math.abs(c)>.75 then r=string.format("(%.1f)",c) end break end end
  if #p:GetWaypoints()==0 then r="n" end
  local i=(s>0 and "+" or "-")..ax rows[k]=rows[k] or {} rows[k][i]=(rows[k][i] or "")..r end end
for _,k in kinds do local r=rows[k[1]] out[#out+1]=k[1]..": +x "..r["+x"].." -x "..r["-x"].." +z "..r["+z"].." -z "..r["-z"] end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
probe(function()
local out={"PTHS"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local function block(s,p0) local p=Instance.new("Part") p.Anchored=true p.Size=s p.CFrame=CFrame.new(p0) p.Parent=workspace J[#J+1]=p end
-- which of two equal jumps over a wall is taken, by width; and whether the wall's top is reached and left from either side
local kinds={{"wall4",4,-2},{"wall4 thin",4,-1},{"wall2",2,-2},{"wall4 of 3",4,-3},{"wall4 of 4",4,-4}}
local D={} local n=0
for _,k in kinds do for W=2,40,2 do
 local o=V(n%12*128+32,900,-8960+n//12*128+32) n+=1
 local function box(a,b,h) local s,c=b-a,(a+b)/2 local y=h+6 block(V(s,y,W),o+V(c,h-y/2,0)) end
 box(-20,20,0) box(0,-k[3],k[2]) D[#D+1]={k[1],o,k[2]} end task.wait() end
task.wait(25)
local rows={}
for _,q in D do local k,o,h=q[1],q[2],q[3]
 local function go(i,a,b,r) local p=PS:CreatePath{AgentCanJump=true,WaypointSpacing=1000,AgentRadius=r} p:ComputeAsync(o+a+V(0,1,0),o+b+V(0,1,0)) local r="0"
  for _,w in p:GetWaypoints() do if w.Action.Name=="Jump" then local c=(w.Position-o).Z r=c>.25 and "+" or c<-.25 and "-" or "=" break end end
  if #p:GetWaypoints()==0 then r="n" end rows[k]=rows[k] or {} rows[k][i]=(rows[k][i] or "")..r end
 local A,B,T=V(-15,0,0),V(16,0,0),V(.5,h,0)
 go("+x",A,B,1) go("-x",B,A,1) go("up+",A,T,1) go("up-",B,T,1) go("down-",T,A,1) go("down+",T,B,1) end
for _,k in kinds do for _,i in {"+x","-x","up+","up-","down-","down+"} do out[#out+1]=k[1].." "..i..": "..rows[k[1]][i] end end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
probe(function()
local out={"PTHT"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local function block(s,p0) local p=Instance.new("Part") p.Anchored=true p.Size=s p.CFrame=CFrame.new(p0) p.Parent=workspace J[#J+1]=p end
-- a wall 4 high over a floor: what makes the way over it change sides
local D={} local n=0
for _,fl in {{40,40},{60,60},{64,64},{80,40},{80,64},{80,80},{40,80}} do for _,wx in {-1,0} do for _,wz in {6,20,40,72} do
 local o=V(n%12*128+32,900,-8960+n//12*128+32) n+=1
 block(V(fl[1],1,fl[2]),o+V(0,-.5,0)) block(V(2,4,math.min(wz,fl[2])),o+V(wx+1,2,0)) D[#D+1]={"floor "..fl[1].."x"..fl[2].." wall at "..wx,o} end end end
task.wait(20)
local rows,order={},{}
for _,q in D do local k,o=q[1],q[2]
 if not rows[k] then rows[k]={} order[#order+1]=k end
 for i,c in {{-15,16,1,1},{-15,15,1,1},{-20,20,1,1},{-20,20,3,1},{-20,20,3},{-15,16,1}} do local a,b=V(c[1],c[3],0),V(c[2],c[3],0)
  local p=PS:CreatePath{AgentCanJump=true,WaypointSpacing=1000,AgentRadius=c[4]} p:ComputeAsync(o+a,o+b) local r="0"
  for _,w in p:GetWaypoints() do if w.Action.Name=="Jump" then local d=(w.Position-o).Z r=d>.25 and "+" or d<-.25 and "-" or "=" break end end
  if #p:GetWaypoints()==0 then r="n" end rows[k][i]=(rows[k][i] or "")..r end end
for _,k in order do out[#out+1]=k..": "..table.concat(rows[k]," ") end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
probe(function()
local out={"PTHU"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local function block(s,p0) local p=Instance.new("Part") p.Anchored=true p.Size=s p.CFrame=CFrame.new(p0) p.Parent=workspace J[#J+1]=p end
-- a high and a low block 3 apart over a floor, the second shifted along the gap: from which end is the jump looked for
local D={} local n=0
local shifts={-12,-6,-1,0,1,6,12}
for _,ax in {"x","z"} do for _,floor in {"floor","tile","none"} do for _,hi in {"first high","second high"} do for _,sh in shifts do
 local o=V(n%12*128+32,900,-8960+n//12*128+32) n+=1
 local function box(a,b,c,h) local y=h+6 if ax=="x" then block(V(b-a,y,16),o+V((a+b)/2,h-y/2,c)) else block(V(16,y,b-a),o+V(c,h-y/2,(a+b)/2)) end end
 if floor=="floor" then block(V(56,1,56),o+V(0,-.5,0)) elseif floor=="tile" then block(V(90,1,90),o+V(0,-.5,0)) end
 local h1,h2=14,11 if hi=="second high" then h1,h2=11,14 end
 box(-12,0,0,h1) box(3,15,sh,h2) D[#D+1]={ax.." "..floor.." "..hi,o,ax=="x" and V(-6,h1+1,0) or V(0,h1+1,-6),ax=="x" and V(9,h2+1,sh) or V(sh,h2+1,9)} end end end end
task.wait(20)
local rows,order={},{}
for _,q in D do local k,o=q[1],q[2] if not rows[k] then rows[k]={"",""} order[#order+1]=k end
 for i=1,2 do local a,b=q[3],q[4] if i==2 then a,b=b,a end
  local p=PS:CreatePath{AgentCanJump=true,WaypointSpacing=1000,AgentRadius=1} p:ComputeAsync(o+a,o+b) local c=0 for _,w in p:GetWaypoints() do if w.Action.Name=="Jump" then c+=1 end end
  rows[k][i]..=#p:GetWaypoints()==0 and "n" or tostring(c) end end
for _,k in order do out[#out+1]=k..": "..table.concat(rows[k]," ") end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
probe(function()
local out={"PTHV"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local function block(s,p0) local p=Instance.new("Part") p.Anchored=true p.Size=s p.CFrame=CFrame.new(p0) p.Parent=workspace J[#J+1]=p end
-- a straight way that touches one corner of a block 10 square, in every direction that does not cross it
local W={} local n=0
for _,c in {{1,1},{1,-1},{-1,1},{-1,-1}} do local o=V(n%8*128+32,900,-8960+n//8*128+32) n+=1
 block(V(64,1,64),o+V(0,-.5,0)) block(V(10,20,10),o+V(-5*c[1],10,-5*c[2])) W[#W+1]={c,o} end
task.wait(8)
for _,w in W do local c,o=w[1],w[2]
 for _,d in {{1,0},{-1,0},{0,1},{0,-1},{1,1},{-1,-1},{1,-1},{-1,1},{2,1},{-2,-1},{2,-1},{-2,1},{1,2},{-1,-2},{1,-2},{-1,2}} do
  -- crosses the block when it runs into the quarter the block fills
  local a,b=d[1]*c[1],d[2]*c[2]
  if a*b<0 then
   local v=V(d[1],0,d[2])*(d[1]*d[2]==0 and 20 or 10)
   local p=PS:CreatePath{AgentCanJump=false,WaypointSpacing=1000,AgentRadius=1} p:ComputeAsync(o-v+V(0,1,0),o+v+V(0,1,0)) local s={}
   for i,x in p:GetWaypoints() do local q=x.Position-o if i>1 and i<#p:GetWaypoints() then s[#s+1]=string.format("%.2f,%.2f",q.X,q.Z) end end
   out[#out+1]="corner "..c[1]..","..c[2].." going "..d[1]..","..d[2]..": "..table.concat(s," ") end end end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
