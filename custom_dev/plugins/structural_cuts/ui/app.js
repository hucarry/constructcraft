const el = id => document.getElementById(id);
const api = window.constructcraft;
const rules = [
  ["structural_column","floor","柱切板"],["structural_column","beam","柱切梁"],
  ["structural_column","wall","柱切墙"],["beam","architectural_wall","梁切建筑墙"],
  ["beam","architectural_column","梁切建筑柱"],["beam","floor","梁切板"],
  ["floor","architectural_wall","板切建筑墙"],["floor","structural_wall","板切结构墙"],
  ["floor","beam","板切梁"],["foundation","beam","基础切梁"],
  ["structural_wall","floor","结构墙切板"],["structural_wall","beam","结构墙切梁"],
  ["structural_wall","architectural_wall","结构墙切建筑墙"]
];
const excluded = new Set([5,7,9,10,11,12]);
const opposite = {5:8,8:5,7:10,10:7};
const checks = [];
let serial = 0, pending = false, reviewed = null;
let picked = {};
const scope = () => document.querySelector('input[name="scope"]:checked').value;
function invalidate() {
  if (el("preview").disabled) return;
  serial++;
  reviewed = null;
  el("apply").disabled = true;
  el("status").textContent = "选择完成后点击预览";
}
function setRule(i, enabled) {
  checks[i].checked = enabled;
  if (enabled && opposite[i] !== undefined) checks[opposite[i]].checked = false;
}
function draw(canvas, first, second) {
  const ctx = canvas.getContext("2d");
  const dims = name => name.includes("column") ? [10,10,48] :
    name.includes("wall") ? [44,7,30] : name === "beam" ? [50,9,10] :
    name === "floor" ? [42,34,5] : [26,26,16];
  const size = [dims(second),dims(first)];
  const faces = [];
  size.forEach(([w,d,h],i) => {
    if (first.includes("wall") && second.includes("wall") && !i) [w,d,h]=[7,36,32];
    const z = i===1 ? 2 : -4;
    const p = (x,y,v) => [x,y,v+z];
    const pts=[p(-w/2,-d/2,-h/2),p(w/2,-d/2,-h/2),p(w/2,d/2,-h/2),p(-w/2,d/2,-h/2),
      p(-w/2,-d/2,h/2),p(w/2,-d/2,h/2),p(w/2,d/2,h/2),p(-w/2,d/2,h/2)];
    const palette=i ? ["#61a67f","#8bc99e","#b0dfb9"] : ["#a8b3b8","#c3cdd0","#e0e7e9"];
    for (const [j,indices] of [[1,2,6,5],[2,3,7,6],[4,5,6,7]].entries()) {
      const coords=indices.map(ix=>pts[ix]);
      faces.push({coords,color:palette[j],depth:coords.reduce((sum,[x,y,z])=>sum+x+y+z*.6,0)});
    }
  });
  ctx.scale(2,2);
  for (const f of faces.sort((a,b)=>a.depth-b.depth)) {
    ctx.beginPath();
    f.coords.forEach(([x,y,z],i)=>{
      const px=55+x*.95-y*.70, py=34+x*.28+y*.38-z*.85;
      if (i) ctx.lineTo(px,py); else ctx.moveTo(px,py);
    });
    ctx.closePath();ctx.fillStyle=f.color;ctx.fill();ctx.strokeStyle="#485951";ctx.lineWidth=.8;ctx.stroke();
  }
}
function setupRules() {
  rules.forEach(([from,to,title],i)=>{
    const label=document.createElement("label");
    label.className="rule";
    const image=document.createElement("canvas");
    image.width=220;image.height=140;
    image.setAttribute("aria-hidden","true");
    draw(image,from,to);
    const check=document.createElement("input");
    check.type="checkbox";check.checked=!excluded.has(i);
    checks.push(check);
    check.onchange=()=>{setRule(i,check.checked);invalidate();};
    const caption=document.createElement("span");
    caption.append(check,title);label.append(image,caption);el("rules").append(label);
  });
}
function setupTools() {
  for (const bar of document.querySelectorAll(".tools")) {
    for (const action of ["全选","全不选","反选"]) {
      const btn=document.createElement("button");btn.textContent=action;bar.append(btn);
      btn.onclick=()=>{
        const items=bar.dataset.group==="rules" ? checks : [...el("levels").querySelectorAll("input")];
        const old=items.map(x=>x.checked);
        const next=old.map(value=>action==="全选" || (action==="反选" && !value));
        if (items===checks) {
          for (const [a,b] of [[5,8],[7,10]]) {
            if (next[a] && next[b]) next[old[b] ? a : b]=false;
          }
        }
        items.forEach((x,i)=>{x.checked=next[i];});
        invalidate();
      };
    }
  }
}
function captureControls() {
  const mode=scope();
  const box=el("capture");box.replaceChildren();box.hidden=mode==="levels";
  el("levels").closest("fieldset").disabled=mode==="pairs";
  for (const [key,caption] of mode==="pairs" ? [["cutters","读取切割构件"],["targets","读取被切构件"]] :
      mode==="selection" ? [["selection","读取画布选集"]] : []) {
    const btn=document.createElement("button");box.append(btn);
    const label=()=>{btn.textContent=caption+"（"+(picked[key]?.length || 0)+"）";};
    label();
    btn.onclick=async()=>{
      try {picked[key]=(await api.context()).selection;label();invalidate();}
      catch(e) {el("status").textContent=e.message;}
    };
  }
}
function parameters() {
  const result={rules:[]};
  rules.forEach(([from,to],i)=>{
    if (checks[i].checked) for (const target of to==="wall" ? ["structural_wall","architectural_wall"] : [to])
      result.rules.push([from,target]);
  });
  if (!result.rules.length) throw Error("请选择剪切方式");
  if (scope()!=="pairs") {
    result.levels=[...el("levels").querySelectorAll("input:checked")].map(x=>Number(x.value));
    if (!result.levels.length) throw Error("请选择楼层");
  }
  if (scope()!=="levels") {
    result.cutters=scope()==="pairs" ? picked.cutters : picked.selection;
    result.targets=scope()==="pairs" ? picked.targets : picked.selection;
    if (!result.cutters?.length || !result.targets?.length) throw Error("请先在画布中选择构件，再读取选集");
  }
  return result;
}
el("preview").onclick=async()=>{
  invalidate();const token=serial;
  try {
    const params=parameters();el("status").textContent="正在计算相交实体…";
    const result=await api.run("preview",params);
    if (token!==serial) return;
    reviewed=params;el("apply").disabled=!result.count;
    el("status").textContent="可扣减 "+result.count+" 对"+
      (result.count ? "（切割 → 被切："+result.sample.slice(0,3).map(p=>p.join(" → ")).join("、")+"）" : "");
  } catch(e) {if(token===serial) el("status").textContent=e.message;}
};
el("apply").onclick=async()=>{
  if (pending || !reviewed) return;
  pending=true;document.querySelector("main").inert=true;el("preview").disabled=true;el("close").disabled=true;
  el("apply").disabled=true;
  try {const result=await api.run("apply",reviewed);el("status").textContent="已扣减 "+result.count+" 对构件，可撤销";}
  catch(e) {el("status").textContent=e.message;}
  finally {pending=false;reviewed=null;document.querySelector("main").inert=false;el("preview").disabled=false;el("close").disabled=false;}
};
el("close").onclick=()=>api.close();
async function openPanel() {
  el("preview").disabled=true;
  setupRules();setupTools();captureControls();
  for (const radio of document.querySelectorAll('[name="scope"]')) radio.onchange=()=>{captureControls();invalidate();};
  try {
    const levels=await api.run("open",{});
    el("preview").disabled=false;
    for (const level of levels) {
      const label=document.createElement("label"),check=document.createElement("input");
      check.type="checkbox";check.value=level.id;check.checked=true;check.onchange=invalidate;
      label.append(check,level.name);el("levels").append(label);
    }
    invalidate();
  } catch(e) {el("status").textContent=e.message;}
}
openPanel();
