-- What an Explosion leaves of the voxels around it, in tenths.
local T,M=workspace.Terrain,Enum.Material
local k=0
local function blast(name,off,r,mat,part)
	k+=1 local at=V(k*200,1000,0) T:FillBlock(CFrame.new(at),V(48,48,48),mat or M.Rock) task.wait(.1)
	local e=Instance.new("Explosion") e.Position=at+off e.BlastRadius=r e.Parent=workspace task.wait(.4)
	local m,o=T:ReadVoxels(Region3.new(at-V(24,24,24),at+V(24,24,24)),4) local s={}
	for j=5,10 do local q="" for x=1,12 do for z=j,j do local v=o[x][7][z] q..=if m[x][7][z]==M.Air then "." elseif v>=1 then "#" else tostring(math.floor(v*10)) end end s[#s+1]=q end
	P(name,table.concat(s," "))
end
for _,r in {1,2,3,4,5,6,7,8,9,10,11,12,14,16,20} do blast("r"..r,Vector3.zero,r) end
for _,r in {2,3.4,3.6,4,6,6.5,7,8,10} do blast("m"..r,V(2,2,2),r) end
for _,r in {3,5,7,9,11} do blast("o"..r,V(1,.5,-1.5),r) end
for _,m in {"Grass","Sand","Concrete","Water"} do blast(m.."8",V(1,1,1),8,M[m]) end
