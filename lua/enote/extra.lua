-- Enote extras: the link graph as a web page, and pasting clipboard images.
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

--- Notes and the links between them. With `center`, only what is within `depth` links of it.
function M.graph(vault, center, depth)
  vault:refresh(true)
  local nodes, edges, near, seen = {}, {}, {}, {}
  local function touch(a, b) near[a] = near[a] or {} near[a][b] = true end
  local notes = vault:list()
  for _, n in ipairs(notes) do
    for _, l in ipairs(n.links) do
      local to = l.target ~= '' and vault:resolve(l, n.path)
      if to and to ~= n.path and vault.notes[to] and not seen[n.path .. '\0' .. to] then
        seen[n.path .. '\0' .. to] = true
        edges[#edges + 1] = { n.path, to }
        touch(n.path, to)
        touch(to, n.path)
      end
    end
  end
  local keep
  if center then
    keep = { [center] = true }
    local frontier = { center }
    for _ = 1, depth or 1 do
      local after = {}
      for _, p in ipairs(frontier) do
        for q in pairs(near[p] or {}) do
          if not keep[q] then keep[q] = true after[#after + 1] = q end
        end
      end
      frontier = after
    end
  end
  local id = {}
  for _, n in ipairs(notes) do
    if not keep or keep[n.path] then
      id[n.path] = #nodes
      nodes[#nodes + 1] = { name = n.name, group = vault:category(n.path), path = n.path, here = n.path == center or nil }
    end
  end
  local links = {}
  for _, e in ipairs(edges) do
    if id[e[1]] and id[e[2]] then links[#links + 1] = { id[e[1]], id[e[2]] } end
  end
  return { nodes = nodes, links = links }
end

local page = [==[<!doctype html>
<html><head><meta charset="utf-8"><title>Enote graph</title>
<style>html,body{margin:0;height:100%;background:#1e1e2e;color:#cdd6f4;font:13px system-ui,sans-serif}
canvas{display:block;cursor:grab}#q{position:fixed;top:10px;left:10px;padding:6px 10px;border-radius:6px;border:1px solid #585b70;background:#313244;color:inherit}</style></head>
<body><input id="q" placeholder="Filter notes or categories"><canvas id="c"></canvas><script>
const G=__DATA__;const c=document.getElementById('c'),x=c.getContext('2d'),q=document.getElementById('q');
let W,H,scale=1,ox=0,oy=0,drag=null,pan=null,hover=null,heat=1;
function size(){W=c.width=innerWidth;H=c.height=innerHeight}size();addEventListener('resize',()=>{size();draw()});
const N=G.nodes.map((n,i)=>({...n,x:Math.cos(i*2.4)*12*Math.sqrt(i+1),y:Math.sin(i*2.4)*12*Math.sqrt(i+1),vx:0,vy:0,d:0}));
G.links.forEach(([a,b])=>{N[a].d++;N[b].d++});
const groups=[...new Set(N.map(n=>n.group))];const color=g=>`hsl(${groups.indexOf(g)*67%360} 65% 68%)`;
function step(){const repel=N.length<1500;
 if(repel)for(let i=0;i<N.length;i++)for(let j=i+1;j<N.length;j++){const a=N[i],b=N[j];let dx=a.x-b.x,dy=a.y-b.y,d2=dx*dx+dy*dy||.01;
  if(d2>90000)continue;const f=900/d2;a.vx+=dx*f;a.vy+=dy*f;b.vx-=dx*f;b.vy-=dy*f}
 for(const[a,b]of G.links){const s=N[a],t=N[b],dx=t.x-s.x,dy=t.y-s.y,d=Math.hypot(dx,dy)||1,f=(d-70)*.01/d;
  s.vx+=dx*f*d/10;s.vy+=dy*f*d/10;t.vx-=dx*f*d/10;t.vy-=dy*f*d/10}
 for(const n of N){n.vx-=n.x*.003;n.vy-=n.y*.003;if(n!==drag){n.x+=Math.max(-8,Math.min(8,n.vx))*heat;n.y+=Math.max(-8,Math.min(8,n.vy))*heat}n.vx*=.8;n.vy*=.8}}
const match=n=>{const s=q.value.toLowerCase();return!s||(n.group+'/'+n.name).toLowerCase().includes(s)};
function draw(){x.setTransform(1,0,0,1,0,0);x.clearRect(0,0,W,H);x.setTransform(scale,0,0,scale,W/2+ox,H/2+oy);
 for(const[a,b]of G.links){const on=hover&&(N[a]===hover||N[b]===hover);x.strokeStyle=on?'#f9e2af':'#45475a';x.lineWidth=(on?2:1)/scale;
  x.beginPath();x.moveTo(N[a].x,N[a].y);x.lineTo(N[b].x,N[b].y);x.stroke()}
 for(const n of N){x.globalAlpha=match(n)?1:.15;x.fillStyle=color(n.group);x.beginPath();x.arc(n.x,n.y,4+Math.sqrt(n.d)*2,0,7);x.fill();
  if(n.here){x.strokeStyle='#fff';x.lineWidth=2/scale;x.stroke()}
  if(scale>.7||n===hover){x.fillStyle='#cdd6f4';x.fillText(n===hover&&n.group?n.group+'/'+n.name:n.name,n.x+9,n.y+4)}}
 x.globalAlpha=1}
const at=e=>({x:(e.clientX-W/2-ox)/scale,y:(e.clientY-H/2-oy)/scale});
const pick=p=>N.find(n=>Math.hypot(n.x-p.x,n.y-p.y)<6+Math.sqrt(n.d)*2);
c.onpointerdown=e=>{drag=pick(at(e))||null;if(!drag)pan={x:e.clientX-ox,y:e.clientY-oy};heat=Math.max(heat,.5)};
c.onpointermove=e=>{const p=at(e);if(drag){drag.x=p.x;drag.y=p.y;heat=.5}else if(pan){ox=e.clientX-pan.x;oy=e.clientY-pan.y}else hover=pick(p)||null;draw()};
addEventListener('pointerup',()=>{drag=pan=null});
c.onwheel=e=>{e.preventDefault();const p=at(e),k=e.deltaY<0?1.15:1/1.15;scale*=k;ox-=p.x*scale*(1-1/k);oy-=p.y*scale*(1-1/k);draw()};
q.oninput=draw;
(function loop(){if(heat>.02){step();heat*=.995;draw()}requestAnimationFrame(loop)})();draw();
</script></body></html>
]==]

--- The page for a graph. "<" is escaped so no note name can end the script.
function M.html(graph)
  local nodes = vim.tbl_map(function(n) return { name = n.name, group = n.group, here = n.here } end, graph.nodes)
  local data = vim.json.encode({ nodes = nodes, links = graph.links })
  if #nodes == 0 then data = '{"nodes":[],"links":[]}' end
  data = data:gsub('<', '\\u003c')
  return (page:gsub('__DATA__', function() return data end))
end

--- The command that prints a clipboard image, or nil.
function M.clipboard_command()
  local env = vim.env
  if vim.fn.has('mac') == 1 and vim.fn.executable('pngpaste') == 1 then return { 'pngpaste', '-' } end
  if env.WAYLAND_DISPLAY and vim.fn.executable('wl-paste') == 1 then return { 'wl-paste', '--type', 'image/png' } end
  if vim.fn.executable('xclip') == 1 then return { 'xclip', '-selection', 'clipboard', '-t', 'image/png', '-o' } end
  if vim.fn.executable('wl-paste') == 1 then return { 'wl-paste', '--type', 'image/png' } end
end

--- Save the clipboard image under dir/name.png without overwriting. Returns path or nil, reason.
function M.save_image(dir, name)
  local cmd = M.clipboard_command()
  if not cmd then return nil, 'needs wl-paste, xclip or pngpaste' end
  local ok, res = pcall(function() return vim.system(cmd, { text = false, timeout = 10000 }):wait() end)
  local data = ok and res.code == 0 and res.stdout or ''
  if data:sub(1, 8) ~= '\137PNG\r\n\26\n' then return nil, 'the clipboard holds no PNG image' end
  vim.fn.mkdir(dir, 'p')
  local path, i = dir .. '/' .. name .. '.png', 1
  while uv.fs_stat(path) do
    i = i + 1
    path = ('%s/%s-%d.png'):format(dir, name, i)
  end
  local fd = io.open(path, 'wb')
  if not fd then return nil, 'cannot write ' .. path end
  fd:write(data)
  fd:close()
  return path
end

return M
