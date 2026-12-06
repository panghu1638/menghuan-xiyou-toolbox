(function(){
  "use strict";

  // ===== 实测字宽表（1 行 = 97px，已一比一还原用户截图 13 行）=====
  var W = { cn:14, digit:6.5, dash:6, upperW:11, upper:10, lower:9 };
  var state = {
    cap: 97, emojiW: 22, maxEmoji: 1, emojiFace: "😮",
    style: "space", customFill: "-", autoSplit: true, fillPos: "smart"
  };
  // "安全线" = 一行减去最窄字符的宽度：只要多出来的空白装不下任何一个字符，下一段必然被挤到新行
  var SAFE = function(){ return Math.min(W.cn, W.digit, W.dash, W.upperW, W.upper, W.lower) || W.dash; };
  var SAFE_MARGIN = 4;                // 按下一条首字宽判断换行时预留 4px 字体误差余量
  var THIN = 48;                      // 缺口超过这么多 px 就算"这段太空"，八成是被空格切碎的半句话
  var $ = function(id){ return typeof document !== "undefined" ? document.getElementById(id) : null; };

  function isFullwidth(code){
    return (code>=0x1100 && (code<=0x115f || code===0x2329 || code===0x232a ||
      (code>=0x2e80&&code<=0xa4cf&&code!==0x303f) || (code>=0xac00&&code<=0xd7a3) ||
      (code>=0xf900&&code<=0xfaff) || (code>=0xfe10&&code<=0xfe19) ||
      (code>=0xfe30&&code<=0xfe6f) || (code>=0xff00&&code<=0xff60) ||
      (code>=0xffe0&&code<=0xffe6) || (code>=0x1f300&&code<=0x1faff) ||
      (code>=0x20000&&code<=0x3fffd)));
  }
  function pxOf(ch){
    if(ch>="0" && ch<="9") return W.digit;
    if(ch==="W" || ch==="M") return W.upperW;
    if(ch>="A" && ch<="Z") return W.upper;
    if(ch>="a" && ch<="z") return W.lower;
    if(ch===" ") return W.dash;
    if(/[-=._+#:!?/\\|,;'"()\[\]]/.test(ch)) return W.dash;
    var c = ch.codePointAt(0);
    if(isFullwidth(c)) return W.cn;
    return 6.5;
  }
  function textWidth(s){
    var w=0, arr=Array.from(s);
    for(var i=0;i<arr.length;i++) w += pxOf(arr[i]);
    return w;
  }
  var FORMAT_RE = /#[A-Za-z][0-9A-Fa-f]{6}|#[A-Za-z]/g;
  function tokenize(line){
    var raw=[], re=/#\d+/g, last=0, m;
    function pt(s){ if(s) raw.push({type:"text", text:s, width:textWidth(s)}); }
    while((m=re.exec(line))!==null){
      pt(line.slice(last,m.index));
      // 表情码只有 1~2 位；`#32140` 这种是 #32 和 140 粘在一起了，拆开算，别让 140 白白消失
      var code=m[0], dg=code.slice(1), emo=code, rest="";
      if(dg.length >= 4){ emo = "#" + dg.slice(0,2); rest = dg.slice(2); }
      raw.push({type:"emoji", text:emo, width:state.emojiW});
      if(rest) raw.push({type:"text", text:rest, width:textWidth(rest)});
      last = m.index + m[0].length;
    }
    pt(line.slice(last));
    var out=[];
    raw.forEach(function(t){
      if(t.type!=="text"){ out.push(t); return; }
      var s=t.text, x=0, fm, fre=new RegExp(FORMAT_RE.source,"g");
      while((fm=fre.exec(s))!==null){
        if(fm.index>x) out.push({type:"text", text:s.slice(x,fm.index), width:textWidth(s.slice(x,fm.index))});
        out.push({type:"fmt", text:fm[0], width:0});
        x = fm.index + fm[0].length;
      }
      if(x<s.length) out.push({type:"text", text:s.slice(x), width:textWidth(s.slice(x))});
    });
    return out;
  }
  function tokensWidth(ts){ var w=0; for(var i=0;i<ts.length;i++) w+=ts[i].width; return w; }
  function lineWidth(line){ return tokensWidth(tokenize(line)); }
  function fmtW(v){ return (Math.round(v*10)/10).toString(); }

  // 一条占到多少 px 才算"必然换行"：
  // ① 留白小于最窄字符(6px)，无论下一条首字是什么都塞不进来；
  // ② 当前宽 + 下一条首字宽 > 行宽 + 安全余量(4px)，游戏内必然在条间换行
  function isSafe(w){ return w > state.cap - SAFE() - 0.01; }
  function firstVisibleWidth(line){
    if(!line) return 0;
    var ts = tokenize(line);
    for(var i=0;i<ts.length;i++){
      if(ts[i].type==="fmt") continue;
      if(ts[i].type==="emoji") return ts[i].width;
      var arr = Array.from(ts[i].text);
      if(arr.length) return pxOf(arr[0]);
    }
    return 0;
  }
  function isSafeFor(w, nextFirstW){
    if(isSafe(w)) return true;
    if(nextFirstW > 0 && w + nextFirstW > state.cap + SAFE_MARGIN - 0.01) return true;
    return false;
  }

  // 整条喊话占主导的符号（= 还是 -），混搭模式下没有自带符号的行会沿用它，整段风格统一
  var defaultSym = "-";
  function detectDefaultSym(gs){
    var eq = 0, da = 0;
    (gs || []).forEach(function(g){
      var t = String(g || "").replace(/#[A-Za-z][0-9A-Fa-f]{6}|#[A-Za-z]|#\d+/g, "");
      eq += (t.match(/=/g) || []).length;
      da += (t.match(/-/g) || []).length;
    });
    return eq > da ? "=" : "-";
  }

  /* ================= 填充 ================= */
  function fillString(gap, base, nextStartsDigit, minGap){
    if(gap <= 0.2) return "";
    var st=state.style, s="", left=gap, needLeft=(minGap!==undefined && minGap!==null) ? Math.min(gap, Math.max(0, minGap)) : gap, i, n;
    var had = (base ? (String(base).match(/#\d+/g)||[]).length : 0);
    var quota = (st==="mix" || st==="emoji" || st==="custom") ? Math.max(0, state.maxEmoji - had) : 0;

    // 下一条以数字开头时，表情后必须紧跟一个分隔符，防止粘成 #32140 被游戏吃掉
    var sep = fillCharFor(base, st) || defaultSym;
    var needSep = (nextStartsDigit !== false);
    var EMO = state.emojiW + (needSep ? W.dash : 0);
    // 表情配额：缺口够"表情(+分隔符)"且还需要补宽才放
    if(st!=="space" && st!=="custom"){
      while(quota>0 && needLeft > 0.2 && left >= EMO - 0.01){
        s += "#32" + (needSep ? sep : ""); left -= EMO; needLeft -= EMO; quota--;
      }
    }
    // 自定义字符
    if(st==="custom" && state.customFill){
      var isEmo = /#\d+/.test(state.customFill);          // 自定义里写表情码时也要受配额限制
      var glued = isEmo && /\d$/.test(state.customFill) && needSep;  // 结尾是数字且下条数字开头 → 补分隔
      var uw = lineWidth(state.customFill) + (glued ? W.dash : 0), g=0;
      if(uw > 0){
        while(needLeft > 0.2 && left >= uw - 0.01 && g++ < 300){
          if(isEmo && quota <= 0) break;
          s += state.customFill + (glued ? sep : ""); left -= uw; needLeft -= uw;
          if(isEmo) quota--;
        }
      }
    }
    // 其余用 6px 单元补 —— 补到刚好稳稳换行即可，不多塞无谓的符号
    var sym = fillCharFor(base, st);
    var maxN = Math.floor((left + 0.01) / W.dash);
    n = needLeft > 0.2 ? Math.min(maxN, Math.ceil((needLeft - 0.01) / W.dash)) : 0;
    for(i=0;i<n;i++){
      if(st==="eq") s += "=";
      else if(st==="space") s += " ";
      else if(st==="alt") s += (i%2===0 ? "=" : "-");
      else if(st==="custom") s += (sym || defaultSym);
      else s += sym;                                   // mix：跟这条原文或整段主符号保持一致
    }
    return s;
  }

  // 这条该用哪种填充符号：原文已经有 = 就用 =，已经只有 - 就用 -，都没有则沿用整段主符号
  function fillCharFor(base, st){
    if(st==="eq") return "=";
    if(st==="space") return " ";
    if(st==="dash") return "-";
    if(st==="custom") return null;
    if(st==="alt") return null;
    var t = String(base||"").replace(/#[A-Za-z][0-9A-Fa-f]{6}|#[A-Za-z]|#\d+/g, "");
    if(/=/.test(t)) return "=";      // 原文里有等号，就整排用等号（读起来像"项目 = 价格"）
    if(/-/.test(t)) return "-";
    return defaultSym;
  }

  // 一排只用一种符号：把这条里所有的 - / = 都换成同一种（两者都是 6px，宽度不变）
  function unifySymbol(line, sym){
    if(!sym || (sym !== "=" && sym !== "-")) return line;
    return String(line).replace(/[-=]/g, sym);   // 颜色码/表情码里不含 - 和 =，放心替换
  }

  // 表情码后面直接跟数字（#32 + 140灵饰）会被游戏当成 #32140 这种不存在的表情，把数字吞掉
  // → 中间补一个 - 隔开。只处理 4 位以上的数字串，#100 这类三位表情不碰
  function fixEmojiGlue(s){
    return String(s).replace(/#(\d{2})(\d{2,})/g, "#$1-$2");
  }

  /* ================= 补在哪：名称后 / 尾部 ================= */
  // 把颜色码和表情码挖成等长的占位符，这样正则找到的下标能直接用在原文上
  function maskCodes(s){
    return String(s).replace(/#[A-Za-z][0-9A-Fa-f]{6}|#[A-Za-z]|#\d+/g, function(m){
      var r=""; for(var i=0;i<m.length;i++) r += "\u0001"; return r;
    });
  }
  // 插入点 = 最后一个数字串（= 价格）之前；前面没有名字就返回 -1，退回尾部补
  function midPos(line){
    var ms = maskCodes(line), re = /\d+(?:\.\d+)?/g, m, last = null;
    while((m = re.exec(ms)) !== null) last = m;
    if(!last || last.index === 0) return -1;
    var head = ms.slice(0, last.index);
    if(!/[\u4e00-\u9fa5A-Za-z]/.test(head)) return -1;   // 前面只有符号（如 "==5W"）就别插手
    return last.index;
  }
  // 填充串拆成"单元"：需要防数字粘连时，#32 连同紧跟的分隔符算一个整体，其它一字符一个
  function fillUnits(f, keepEmoSep){
    var out=[], i=0, n=f.length, m;
    while(i<n){
      m = /^#\d+/.exec(f.slice(i));
      if(m){
        var u = m[0]; i += u.length;
        if(keepEmoSep && i<n && /[-= ]/.test(f.charAt(i))){ u += f.charAt(i); i++; }
        out.push(u);
      }else{ out.push(f.charAt(i)); i++; }
    }
    return out;
  }
  // 补满一条：新补的符号往名称后塞，表情一律留行尾（必要时带分隔，防数字粘连）
  // carry = 你原来就写在行尾的那串符号，原地保留不动，免得每点一次就左右抖一次
  function padWith(line, gap, carry, base, force, nextStartsDigit, minGap){
    var pos = midPos(line);
    // 一键对准：名称后本来就有 2 个以上符号，就别再把尾部那串搬过来堆成一坨
    if(force && pos >= 0){
      var pre = line.slice(0,pos), mm = (pre.match(/[-=]+$/) || [""])[0].length;
      if(mm >= 2) force = false;
    }
    var f = fillString(gap, base || (line + (carry || "")), nextStartsDigit, minGap);
    if(force) f = (carry || "") + f;        // 一键对准：连旧尾部符号一起重新分配
    var tail = force ? "" : (carry || "");
    if(!f && !tail) return line;
    var us = fillUnits(f, nextStartsDigit !== false), emos=[], syms=[];
    us.forEach(function(u){ (/^#\d+/.test(u) ? emos : syms).push(u); });
    // 空格填充一律放行尾，避免插在名称和价格中间（且再次粘回也能自然分条）
    if(state.style === "space" || state.fillPos === "tail" || pos < 0) return line + tail + syms.join("") + emos.join("");
    var k;
    if(state.fillPos === "mid") k = syms.length;
    else{
      k = Math.min(2, syms.length);                 // 中间最多 2 个，看起来才像个分隔符
      if(syms.length - k === 1) k = syms.length;    // 只剩 1 个的话别丢在行尾，一起塞中间
      if(syms.length <= 1) k = 0;                   // 就 1 个：放行尾，塞中间反而像打错字
    }
    return line.slice(0,pos) + syms.slice(0,k).join("") + line.slice(pos) +
           syms.slice(k).join("") + emos.join("") + tail;
  }

  function targetWidthFor(nextFirstW){
    if(nextFirstW > 0){
      return Math.min(state.cap, Math.max(state.cap - 8, state.cap - nextFirstW + SAFE_MARGIN));
    }
    return state.cap;
  }

  /* ================= 单条对准 ================= */
  function alignLine(orig0, force, nextRaw){
    var orig = fixEmojiGlue(orig0);
    var origW = lineWidth(orig);
    var nextFirstW = firstVisibleWidth(nextRaw);
    var nextStartsDigit = !!(nextRaw && /^\d/.test(nextRaw));
    // 一排只用一种符号：先把这条里 - / = 统一（宽度不变），原文列仍显示你写的样子
    var line = orig;
    if(state.style==="mix" || state.style==="dash" || state.style==="eq"){
      line = unifySymbol(orig, fillCharFor(orig, state.style));
    }
    var cap=state.cap;
    // 只有下一条以数字开头时，行尾的表情码才会粘成 #32140 → 补个分隔符；下一条是汉字/符号则不必多管
    var emojiGuarded = false;
    var te = line.match(/#\d+$/);
    if(te && nextStartsDigit){
      if(lineWidth(line) + W.dash <= cap + 0.01){
        var sc = fillCharFor(line, state.style);
        line += (sc && sc !== " " ? sc : defaultSym);
        emojiGuarded = true;
      }else{
        line = line.slice(0, line.length - te[0].length);
        emojiGuarded = true;
      }
    }
    // 把原来补在行尾的那串 - / = 收回来，等会儿按"补在哪"重新分配（宽度不变）
    var carry = "", tm = line.match(/[-=]+$/);
    if(tm && hasInfo(line.slice(0, line.length - tm[0].length))){
      carry = tm[0];
      line = line.slice(0, line.length - carry.length);
    }
    var wc = lineWidth(carry), w0 = lineWidth(line);
    var w = w0 + wc;
    if(w <= cap + 0.01){
      // 已经能在下一条之前稳稳换行（且无需防数字粘连）→ 保持原样，不再硬塞符号以免撑爆
      if(isSafeFor(w, nextFirstW)){
        return { src:orig, core:line + carry, text:line + carry, width:w, orig:origW,
                 status: emojiGuarded ? "padded" : "safe", underSafe:false, over:0 };
      }
      var minGap = Math.max(0, targetWidthFor(nextFirstW) - w);
      var txt = padWith(line, cap - w, carry, line + carry, force, nextStartsDigit, minGap);
      var nw = lineWidth(txt);
      var changed = (txt !== (line + carry)) || emojiGuarded;
      return { src:orig, core:line + carry, text:txt, width:nw, orig:origW,
               status: changed ? "padded" : (isSafeFor(nw, nextFirstW) ? "safe" : "padded"),
               underSafe: !isSafeFor(nw, nextFirstW), over:0 };
    }
    // 超了：只删填充类（空格 / - / = / 表情），绝不删正文
    var s=line + carry, over=w-cap, guard=0;
    while(over > 0.01 && guard++ < 200){
      var ts=tokenize(s), hit=null;
      for(var i=ts.length-1;i>=0;i--){
        if(ts[i].type==="emoji"){ hit=ts[i]; break; }
        if(ts[i].type==="text" && /[ =\-]/.test(ts[i].text)){ hit=ts[i]; break; }
      }
      if(!hit) break;
      if(hit.type==="emoji"){ s = s.replace(hit.text, ""); over -= state.emojiW; }
      else {
        var pos=s.lastIndexOf(hit.text);
        if(pos<0) break;
        var body=hit.text, k=body.search(/[ =\-]/);
        if(k<0) break;
        s = s.slice(0,pos+k) + body.slice(k+1) + s.slice(pos+body.length);
        over -= W.dash;
      }
    }
    var nw2=lineWidth(s);
    if(nw2 <= cap + 0.01){
      var s2=s, c2="", t2m=s2.match(/[-=]+$/);
      if(t2m && hasInfo(s2.slice(0, s2.length - t2m[0].length))){
        c2 = t2m[0]; s2 = s2.slice(0, s2.length - c2.length);
      }
      var minGap2 = Math.max(0, targetWidthFor(nextFirstW) - nw2);
      var t2 = isSafeFor(nw2, nextFirstW)
        ? (s2 + c2)
        : padWith(s2, cap - lineWidth(s2) - lineWidth(c2), c2, s, force, nextStartsDigit, minGap2);
      var t2w = lineWidth(t2);
      return { src:orig, core:s2 + c2, text:t2, width:t2w, orig:origW, status:"trimmed",
               underSafe: !isSafeFor(t2w, nextFirstW), over:0 };
    }
    // 删掉填充仍超宽：说明正文自己就超过一行，不要破坏用户原文里的 = / - / 表情
    return { src:orig, core:orig, text:orig, width:origW, orig:origW, status:"over", underSafe:false, over:origW-cap };
  }

  // 参考写法：先删填充，再从尾巴收字，最后补满
  function shrinkToFit(src){
    var s=src, g=0;
    while(lineWidth(s) > state.cap + 0.01 && g++ < 200){
      var i=Math.max(s.lastIndexOf("="), s.lastIndexOf("-"), s.lastIndexOf(" "));
      if(i<0) break;
      s = s.slice(0,i) + s.slice(i+1);
    }
    while(lineWidth(s) > state.cap + 0.01 && s.length>1) s = s.slice(0,-1);
    return padWith(s, state.cap - lineWidth(s));
  }

  /* ================= 整段自动拆条 ================= */
  // 过长的一段，按游戏真实 97px 折行边界切成多条：
  // 保留已对准的“名称=价格”整行，不把价格从名称上硬劈开；仅在词中间或“价格+符号”后回退
  function splitAtoms(group){
    var atoms=[];
    tokenize(group).forEach(function(t){
      if(t.type==="emoji" || t.type==="fmt"){
        atoms.push({text:t.text, w:t.width, fill:(t.type==="emoji"), type:t.type});
      }else{
        Array.from(t.text).forEach(function(ch){
          atoms.push({text:ch, w:pxOf(ch), fill:/[ =\-]/.test(ch), type:"char"});
        });
      }
    });
    return atoms;
  }
  function isWordChar(a){ return !!a && a.text.length===1 && /[0-9A-Za-z.]/.test(a.text); }
  function isCnChar(a){ return !!a && /[\u4e00-\u9fa5]/.test(a.text); }
  function isPriceUnit(a){ return !!a && /[Ww万]$/.test(a.text); }
  var ITEM_START_RE = /^[收卖出售求免代甩低高换送清秒诚长全特]/;
  var lastHardCuts = 0;              // 这次拆条有几处是"硬切"（把一个词劈开了）
  function autoSplit(group){
    var atoms = splitAtoms(group), out=[], i=0;
    while(i < atoms.length){
      // 拆到下一行时，去掉行首残留的纯分隔符（以及夹在分隔符之间的纯表情填充，如 100W-#32-小丸子）
      if(i > 0){
        var prevFill = atoms[i-1].fill;
        while(i < atoms.length && atoms[i].type === "char" && atoms[i].fill) i++;
        if(prevFill && i < atoms.length && atoms[i].type === "emoji"){
          var look = i;
          while(look < atoms.length && atoms[look].type === "emoji") look++;
          if(look < atoms.length && atoms[look].type === "char" && atoms[look].fill){
            while(look < atoms.length && atoms[look].type === "char" && atoms[look].fill) look++;
            i = look;
          }
        }
        if(i >= atoms.length) break;
      }

      var j=i, w=0;
      while(j<atoms.length && w + atoms[j].w <= state.cap + 0.01){ w += atoms[j].w; j++; }
      // 行尾 0 宽颜色码（#Y 等）留给下一条开头，不挂在上一条末尾
      while(j > i && j < atoms.length && atoms[j-1].type === "fmt") j--;
      if(j >= atoms.length){ out.push(atoms.slice(i).map(function(a){return a.text;}).join("")); break; }

      if(j === i){ j = i+1; }                                  // 单个字符就比一行宽（异常）
      else if(isWordChar(atoms[j-1]) && isWordChar(atoms[j])){
        // 切在两个字母数字之间：如果前一个字是 W/w/万（如 250W|140），已是两条边界；否则退回词首，且跨不过前面的价格单位
        if(!isPriceUnit(atoms[j-1])){
          var k2=j;
          while(k2>i+1 && isWordChar(atoms[k2-1]) && !isPriceUnit(atoms[k2-1])) k2--;
          if(k2>i) j=k2;
        }
      }else if(isCnChar(atoms[j-1]) && isCnChar(atoms[j])){
        // 切在两个汉字之间（可能是未对准文本被劈开了词，如 大丸子=74W-神|兽诞）：
        // 只有前面存在“价格/表情 + 填充符”的明确条目结束点，才回退到那里；绝不劈开内部的“名称=价格”或“未开图纸==也来”
        var k=j, sum=0;
        while(k>i+1 && !atoms[k-1].fill) k--;
        if(k>i+1){
          var p=k-1;
          while(p>=i && atoms[p].fill && atoms[p].type!=="emoji") p--;
          var isItemEnd = p>=i && (atoms[p].type==="emoji" || /[Ww万0-9]$/.test(atoms[p].text));
          if(isItemEnd){
            for(var q3=i;q3<k;q3++) sum += atoms[q3].w;
            if(sum >= state.cap*0.5) j=k;
          }
        }
      }
      // 切点落在两个汉字之间且下一字不像新条目开头 = 可能把词劈开了，提示用户确认
      if(j<atoms.length && isCnChar(atoms[j-1]) && isCnChar(atoms[j]) && !ITEM_START_RE.test(atoms[j].text)) lastHardCuts++;
      out.push(atoms.slice(i,j).map(function(a){return a.text;}).join(""));
      i = j;
    }
    // 只含填充符号（如 =-= 、---）的碎片本身不是一条信息：去掉，否则游戏里会多出一行纯符号
    function hasContent(s){
      return s.replace(/#\d+/g,"").replace(/[ =\-]/g,"").trim() !== "";
    }
    out = out.filter(function(s){ return s.trim()!==""; });
    var contentful = out.filter(hasContent);
    if(contentful.length) out = contentful;   // 全段都是符号时保持原样，交给超宽提示，不吞掉内容
    return out;
  }

  var CLAUSE_START_RE = /^[收卖出售求免代甩买清换送秒找诚长低高另也还可包带满直立全单双一现]/;
  var KEEP_WORDS = ["灵饰","武器","装备","环装","家具","图纸","地板","现货","丸子","幸运","神兽","兜兜","玉魄","无级别","一条龙","买多","可退","高价","低价","免费","打造","强化","各类","各种","狗托"];
  function breaksKeepWord(atoms, c){
    var left = (c >= 2 ? atoms[c-2].text : "") + atoms[c-1].text;
    var right = atoms[c].text + (c + 1 < atoms.length ? atoms[c+1].text : "");
    var pair = atoms[c-1].text + atoms[c].text;
    for(var i=0; i<KEEP_WORDS.length; i++){
      var w = KEEP_WORDS[i];
      if(w.length === 2 && pair === w) return true;
      if(w.length === 3 && ((left + atoms[c].text) === w || (atoms[c-1].text + right) === w)) return true;
    }
    return false;
  }
  function trimFillerWidth(s){
    var stripped = String(s).replace(/#\d+/g, "").replace(/[ =\-]/g, "");
    return lineWidth(stripped);
  }
  // 智能把单条超宽句（如“狗托幸运丸买多可退”）拆成语义自然、长短均衡的两行，不删字
  function smartSplitOverline(line){
    var cap = state.cap;
    if(lineWidth(line) <= cap + 0.01) return [line];
    var atoms = splitAtoms(line), out = [], i = 0;
    while(i < atoms.length){
      if(i > 0){
        while(i < atoms.length && atoms[i].type === "char" && atoms[i].fill) i++;
        if(i >= atoms.length) break;
      }
      var remW = 0;
      for(var q = i; q < atoms.length; q++) remW += atoms[q].w;
      if(remW <= cap + 0.01){
        out.push(atoms.slice(i).map(function(a){ return a.text; }).join(""));
        break;
      }
      var maxJ = i, acc = 0;
      while(maxJ < atoms.length && acc + atoms[maxJ].w <= cap + 0.01){ acc += atoms[maxJ].w; maxJ++; }
      if(maxJ === i) maxJ = i + 1;

      var minLines = Math.ceil(remW / cap);
      var idealW = remW / minLines;
      var bestC = maxJ, bestScore = -1e9, curW = 0;
      for(var c = i + 1; c <= maxJ; c++){
        curW += atoms[c - 1].w;
        if(c >= atoms.length) break;
        if(atoms[c - 1].type === "fmt") continue;
        var rightW = remW - curW;
        var score = (Math.ceil(rightW / cap) > (minLines - 1)) ? -200 : 0;
        var prev = atoms[c - 1], next = atoms[c];
        if(isWordChar(prev) && isWordChar(next) && !isPriceUnit(prev)) score -= 300;
        if(prev.type === "char" && prev.fill && /[0-9]/.test(next.text)) score -= 120;
        if(prev.type === "emoji") score += 100;
        else if(isPriceUnit(prev)) score += 95;
        else if(prev.type === "char" && prev.fill && !/[0-9]/.test(next.text)) score += 80;
        if(CLAUSE_START_RE.test(next.text)) score += 65;
        if(breaksKeepWord(atoms, c)) score -= 50;
        if(curW < 24 || rightW < 24) score -= 90;
        score -= Math.abs(curW - idealW) * 0.6;
        if(score > bestScore){ bestScore = score; bestC = c; }
      }
      out.push(atoms.slice(i, bestC).map(function(a){ return a.text; }).join(""));
      i = bestC;
    }
    return out.filter(function(s){ return s.trim() !== ""; });
  }

  /* ================= 分组 ================= */
  function splitGroups(line){ return line.split(/[\s\u200B\uFEFF]+/).filter(function(s){ return s!==""; }); }
  // 去掉颜色码、表情码、填充符号后还剩什么 —— 只剩这些的段不算一条信息
  function stripAll(g){
    return String(g).replace(new RegExp(FORMAT_RE.source,"g"), "")
                    .replace(/#\d+/g, "").replace(/[ =\-]/g, "").trim();
  }
  function hasInfo(g){ return stripAll(g) !== ""; }
  var lastDropped = 0;               // 这次被丢掉几个"塞不下的纯表情/符号碎片"
  var lastSmartSplits = 0;           // 这次有几条超宽短句被智能拆成了两行
  function splitInputText(rawText){
    var raw = String(rawText || "").replace(/\r/g, ""), out = [];
    lastDropped = 0;
    lastHardCuts = 0;
    lastSmartSplits = 0;
    raw.split("\n").forEach(function(l){
      var segs=[];
      splitGroups(l).forEach(function(g){
        var gw = lineWidth(g);
        if(state.autoSplit && gw > state.cap * 1.5){
          autoSplit(g).forEach(function(p){ segs.push(p); });
        }else if(state.autoSplit && gw > state.cap + 0.01 && trimFillerWidth(g) > state.cap + 0.01){
          var parts = smartSplitOverline(g);
          if(parts.length > 1) lastSmartSplits++;
          parts.forEach(function(p){ segs.push(p); });
        }else{
          segs.push(g);
        }
      });
      var gl=[];
      for(var j=0; j<segs.length; ){
        var g=segs[j];
        if(!hasInfo(g)){
          // ① 段里的颜色码是 0 宽的，本来给后面的字上色 → 贴到下一条开头去
          var codes=(g.match(new RegExp(FORMAT_RE.source,"g"))||[]).join("");
          var body=String(g).replace(new RegExp(FORMAT_RE.source,"g"),"");
          if(codes && segs[j+1]!==undefined){
            segs[j+1]=codes+segs[j+1];
            if(body===""){ segs.splice(j,1); continue; }
            segs[j]=body; continue;
          }
          // ② 纯表情/符号：先并到上一条末尾，再试着贴到下一条开头
          var prev=gl[gl.length-1];
          if(prev!==undefined && lineWidth(prev+g)<=state.cap+0.01){ gl[gl.length-1]=prev+g; segs.splice(j,1); continue; }
          var nxt=segs[j+1];
          if(nxt!==undefined && lineWidth(g+nxt)<=state.cap+0.01){ segs[j+1]=g+nxt; segs.splice(j,1); continue; }
          // ③ 塞哪都会撑爆 → 丢掉，否则它会白占一整行、被补成一排符号
          lastDropped++; segs.splice(j,1); continue;
        }
        gl.push(g); segs.splice(j,1);
      }
      gl.forEach(function(g){ out.push(g); });
    });
    return out;
  }
  function currentGroups(){
    return splitInputText($("input").value);
  }

  /* ================= 折行模拟 ================= */
  function chunkTokens(tokens, cap){
    var rows=[], cur=[], used=0, pending=[];
    function flush(){ if(cur.length){ rows.push({tokens:cur, width:used}); cur=[]; used=0; } }
    // 颜色码不占宽，但要"跟着下一个字符走"：换行时不能把它留在上一行末尾
    function place(t){
      if(pending.length){ for(var k=0;k<pending.length;k++) cur.push(pending[k]); pending=[]; }
      cur.push(t);
    }
    tokens.forEach(function(t){
      if(t.type==="fmt"){ pending.push(t); return; }
      if(t.type==="emoji"){
        if(used + t.width > cap + 0.01) flush();
        place(t); used += t.width;
        return;
      }
      var chars = Array.from(t.text), i=0;
      while(i < chars.length){
        var cw = pxOf(chars[i]);
        if(used + cw > cap + 0.01) flush();
        var room = cap - used, piece="", acc=0;
        while(i < chars.length){
          var c2 = pxOf(chars[i]);
          if(acc + c2 > room + 0.01) break;
          piece += chars[i]; acc += c2; i++;
        }
        if(piece){ place({type:"text", text:piece, width:acc}); used += acc; }
        else { place({type:"text", text:chars[i], width:cw}); used += cw; i++; }
      }
    });
    // 收尾：还剩颜色码就挂到已有行的末尾，绝不凭空造出一个 0 宽的空行
    if(pending.length){
      var host = cur.length ? cur : (rows.length ? rows[rows.length-1].tokens : null);
      if(host){ for(var q=0;q<pending.length;q++) host.push(pending[q]); }
      else { rows.push({tokens:pending.slice(), width:0}); }   // 整段只有颜色码时也别丢
      pending = [];
    }
    flush();
    return rows;
  }

  function spillText(it){
    var segs = chunkTokens(tokenize(it.text), state.cap), out="";
    for(var k=1;k<segs.length;k++){
      out += segs[k].tokens.map(function(t){ return t.type==="emoji" ? state.emojiFace : t.text; }).join("");
    }
    return out;
  }

  function esc(s){ return String(s).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;"); }
  function escAttr(s){ return String(s).replace(/&/g,"&amp;").replace(/"/g,"&quot;").replace(/</g,"&lt;").replace(/>/g,"&gt;"); }

  /* ================= 主流程 ================= */
  var items=[];
  function stripFmt(s){ return String(s||"").replace(new RegExp(FORMAT_RE.source,"g"), ""); }
  function renderPreview(list, resultText){
    var box = $("previewRows"), tip = $("previewTip");
    if(!box || !tip) return;
    if(!resultText){
      box.innerHTML = '<div class="preview-empty">输入内容后，这里会按 '+state.cap+'px 模拟游戏内真实折行效果</div>';
      tip.innerHTML = "";
      return;
    }
    var rows = chunkTokens(tokenize(resultText), state.cap);
    var mismatches = 0;
    var html = rows.map(function(r, idx){
      var raw = r.tokens.map(function(t){ return t.text; }).join("");
      var vis = r.tokens.map(function(t){
        if(t.type==="fmt") return "";
        if(t.type==="emoji") return state.emojiFace;
        return t.text;
      }).join("");
      var expected = list[idx] ? stripFmt(list[idx].text) : null;
      var ok = (expected !== null && stripFmt(raw) === expected);
      if(!ok) mismatches++;
      var pct = Math.min(100, Math.round((r.width / state.cap) * 100));
      return '<div class="pv-row'+(ok ? '' : ' pv-bad')+'">'+
        '<span class="pv-idx">'+(idx+1)+'</span>'+
        '<span class="pv-text mono">'+esc(vis)+'</span>'+
        '<span class="pv-meta"><span class="pv-bar"><span style="width:'+pct+'%"></span></span>'+
        '<span class="pv-w">'+fmtW(r.width)+'/'+state.cap+'px</span></span>'+
      '</div>';
    }).join("");
    box.innerHTML = html;
    if(rows.length === list.length && mismatches === 0){
      tip.innerHTML = '<span style="color:var(--ok)">✓ 折行验证通过：'+list.length+' 条 = 游戏内 '+rows.length+' 行，逐行对应不串行</span>';
    }else{
      tip.innerHTML = '<span style="color:var(--err)">⚠ 折行不一致：输入 '+list.length+' 条，按 '+state.cap+'px 实际折成 '+rows.length+' 行（标红行发生了串行或溢出）</span>';
    }
  }

  function alignGroups(gs, force){
    defaultSym = detectDefaultSym(gs);
    var out = gs.map(function(g, idx){
      var nextRaw = idx < gs.length - 1 ? gs[idx + 1] : null;
      return alignLine(g, !!force, nextRaw);
    });
    // 最后一条后面没内容了，不必补满——补了只是一串多余符号
    if(out.length){
      var li = out.length - 1;
      if(out[li].status !== "over"){
        out[li] = Object.assign({}, out[li], {
          text: out[li].core, status: "end", width: lineWidth(out[li].core), underSafe: false
        });
      }
    }
    return out;
  }

  function rowBadgeAndMeta(it){
    var added = Math.max(0, it.width - it.orig);
    var badge;
    if(it.status==="over"){
      badge = '<span class="badge b-over">多 '+fmtW(it.width-state.cap)+'px</span>';
    }else if(it.status==="trimmed"){
      badge = '<span class="badge b-fill">删了多余填充</span>';
    }else if(it.status==="safe"){
      badge = '<span class="badge b-ok">已对齐</span>';
    }else if(it.status==="end"){
      badge = '<span class="badge b-ok">末条·不用补</span>';
    }else if(state.cap - it.orig > THIN){
      badge = '<span class="badge b-thin">偏短 · 补 '+fmtW(added || (state.cap-it.orig))+'px</span>';
    }else{
      badge = '<span class="badge b-fill">补 '+fmtW(added || (state.cap-it.orig))+'px</span>';
    }
    var tail="";
    if(it.status==="over"){
      tail = '<div class="sub" style="color:var(--err);margin-top:3px">'+fmtW(it.width)+'px &gt; '+state.cap+'px，点右侧「拆」可自动拆成两行</div>';
    }else if(it.status==="trimmed"){
      tail = '<div class="sub" style="margin-top:3px;color:var(--blue)">自动删掉了多余的 = / - / 空格 / 表情</div>';
    }else if(it.underSafe){
      tail = '<div class="sub" style="margin-top:3px;color:var(--err)">补完仍只有 '+fmtW(it.width)+'px，可能被下一条吸过去（试试换窄一点的填充符）</div>';
    }
    var wSub = (it.status==="padded" || it.status==="trimmed") && Math.abs(it.width - it.orig) > 0.05
      ? fmtW(it.orig)+' → '+fmtW(it.width)+'/'+state.cap+'px'
      : fmtW(it.orig)+'/'+state.cap+'px';
    return { badge:badge, tail:tail, wSub:wSub };
  }

  function updateSummaryAndPreview(lines, gs){
    var overCount=0, underCount=0;
    items.forEach(function(it){
      if(it.status==="over") overCount++;
      if(it.underSafe) underCount++;
    });
    var splitNote = lastSmartSplits
      ? '<div style="color:var(--blue);margin-top:4px">✨ 已将 '+lastSmartSplits+' 条超宽短句按语义自动拆成两行（一个字都没删），下方可直接改字或调顺序。</div>'
      : '';
    var hardTip = lastHardCuts
      ? '<div style="color:var(--gold);margin-top:4px">⚠ 有 '+lastHardCuts+' 处落在两个汉字之间，请确认没把词劈开；直接改下方对应行即可。</div>'
      : '';
    $("tableTip").innerHTML = (!lines.length ? ''
      : overCount
        ? '<span style="color:var(--err)">有 '+overCount+' 条超过一行：点该行右侧「拆」自动分两行，或直接精简几个字。</span>'
        : underCount
          ? '<span style="color:var(--err)">有 '+underCount+' 条补完后仍可能被下一条吸过去，请检查填充符或手动微调。</span>'
          : '<span style="color:var(--ok)">'+items.length+' 条全部对齐 ✓（可直接复制成品，或在下方直接改字、调顺序）</span>'
      ) + splitNote + hardTip;

    var resultText = items.map(function(it){ return it.text; }).join("");
    $("resultText").value = resultText;
    renderPreview(items, resultText);
  }

  function compute(){
    var raw = $("input").value.replace(/\r/g,"");
    var lines = raw.split("\n").filter(function(l){ return l.trim()!==""; });

    var gs = currentGroups();
    items = alignGroups(gs, false);

    var h="";
    items.forEach(function(it,i){
      var m = rowBadgeAndMeta(it);
      var canSplit = it.orig > state.cap + 0.01;
      var actions = '<div class="row-acts">'+
        (canSplit ? '<button class="mini" data-rsplit="'+i+'" title="智能拆成两行">拆</button>' : '')+
        (i > 0 ? '<button class="mini ghost" data-rup="'+i+'" title="上移一行">↑</button>' : '')+
        (i < items.length - 1 ? '<button class="mini ghost" data-rdown="'+i+'" title="下移一行">↓</button>' : '')+
        (i > 0 ? '<button class="mini ghost" data-rjoin="'+i+'" title="并到上一条">并</button>' : '')+
        '<button class="mini ghost danger" data-rdel="'+i+'" title="删除这一条">×</button>'+
      '</div>';
      h += '<tr data-row="'+i+'"><td class="idx">'+(i+1)+'</td>'+
           '<td><input class="row-in mono" data-redit="'+i+'" value="'+escAttr(it.src)+'" /></td>'+
           '<td data-rmeta="'+i+'">'+m.badge+'<div class="sub">'+m.wSub+'</div></td>'+
           '<td data-rtxt="'+i+'"><span class="mono">'+esc(it.text)+'</span>'+m.tail+'</td>'+
           '<td class="acts-col">'+actions+'</td></tr>';
    });

    $("entries").innerHTML = h || '<tr><td colspan="5" style="color:var(--sub)">先在上方粘贴或输入喊话内容 ↑</td></tr>';
    bindRowEditors(gs);

    // ---- 待微调清单 ----
    var over = items.filter(function(it){ return it.status==="over"; });
    var thin = items.filter(function(it){
      return it.status!=="over" && it.status!=="end" && (state.cap - it.orig) > THIN;
    });
    if(!lines.length){
      $("todo").innerHTML = "";
    }else if(!over.length && !thin.length){
      $("todo").innerHTML = '<div class="todo-ok">✓ '+items.length+' 条全部对齐，可直接复制粘贴进游戏</div>';
    }else{
      var th = "";
      if(lastDropped){
        th += '<div class="todo-note" style="margin-bottom:9px">已忽略 '+lastDropped+
          ' 个单独占位的表情/符号（它塞不进任何一条里，留着只会白占一整行、被补成一排符号）。</div>';
      }
      if(thin.length){
        th += '<div class="todo-hd" style="color:#b45309">💡 下面 '+thin.length+' 条比较短（补的符号会多一点，可移到最后一行省符号，或并到上一条）：</div>';
        thin.forEach(function(it){
          var idx = items.indexOf(it);
          th += '<div class="todo-item" style="background:#fffaf0;border-color:#f0dcae">'+
            '<div class="todo-row">'+
              '<span class="todo-idx">第'+(idx+1)+'条</span>'+
              '<span class="mono">'+esc(it.src)+'</span>'+
              '<span class="todo-bad" style="background:#fff3d6;color:#b45309">只有 '+fmtW(it.orig)+'px</span>'+
              '<button class="mini" data-toend="'+idx+'">移到末行(省符号)</button>'+
              (idx > 0 ? '<button class="mini ghost" data-join="'+idx+'">并到上一条</button>' : '')+
            '</div>'+
          '</div>';
        });
      }
      if(over.length){
        th += '<div class="todo-hd">⚠ 下面 '+over.length+' 条超过一行宽度，可一键「智能拆成2行」（不删字）或自行改短：</div>';
        over.forEach(function(it){
          var idx = items.indexOf(it), parts = smartSplitOverline(it.src);
          th += '<div class="todo-item">'+
            '<div class="todo-row">'+
              '<span class="todo-idx">第'+(idx+1)+'条</span>'+
              '<span class="mono">'+esc(it.src)+'</span>'+
              '<span class="todo-bad">多 '+fmtW(it.width-state.cap)+'px</span>'+
              '<button class="mini" data-split="'+idx+'">✂ 智能拆成'+parts.length+'行</button>'+
            '</div>'+
            '<div class="todo-note" style="margin-top:4px">智能拆分预览：'+esc(parts.join("  /  "))+'</div>'+
            '<div class="todo-edit">'+
              '<span class="lbl">或改短成1行</span>'+
              '<input class="fixin mono" data-idx="'+idx+'" value="'+escAttr(it.src)+'" />'+
              '<span class="wtag" data-w="'+idx+'"></span>'+
              '<button class="mini" data-use="'+idx+'">采用</button>'+
            '</div>'+
          '</div>';
        });
        th += '<button class="btn blue" id="fixAllBtn">全部采用</button>';
      }
      $("todo").innerHTML = th;
      bindTodo();
    }

    updateSummaryAndPreview(lines, gs);
  }

  function writeGroups(gs){
    $("input").value = gs.filter(function(s){ return String(s).trim() !== ""; }).join("\n");
    compute();
  }

  function bindRowEditors(gs){
    var tbody = $("entries"); if(!tbody || !tbody.querySelectorAll) return;
    Array.prototype.forEach.call(tbody.querySelectorAll("input[data-redit]"), function(inp){
      var idx = parseInt(inp.getAttribute("data-redit"), 10);
      inp.addEventListener("input", function(){
        var nextGs = gs.slice();
        nextGs[idx] = inp.value;
        // 同步回顶部输入框并实时按空格/换行重新分组预览，不重绘表格免得打断输入光标
        var joinedRaw = nextGs.join("\n");
        $("input").value = joinedRaw;
        var parsed = splitInputText(joinedRaw);
        items = alignGroups(parsed, false);
        if(parsed.length === nextGs.length){
          items.forEach(function(it, j){
            var m = rowBadgeAndMeta(it);
            var mc = tbody.querySelector('[data-rmeta="'+j+'"]');
            var tc = tbody.querySelector('[data-rtxt="'+j+'"]');
            if(mc) mc.innerHTML = m.badge + '<div class="sub">' + m.wSub + '</div>';
            if(tc) tc.innerHTML = '<span class="mono">' + esc(it.text) + '</span>' + m.tail;
          });
        }
        gs = nextGs;
        updateSummaryAndPreview(joinedRaw.split("\n").filter(function(l){ return l.trim()!==""; }), parsed);
      });
      inp.addEventListener("keydown", function(e){
        if(e.key === "Enter"){ e.preventDefault(); compute(); }
      });
      inp.addEventListener("blur", function(){
        if(/[\s\u200B\uFEFF]/.test(inp.value) || (lineWidth(inp.value) > state.cap + 0.01 && state.autoSplit)) compute();
      });
    });
    Array.prototype.forEach.call(tbody.querySelectorAll("[data-rsplit]"), function(b){
      b.addEventListener("click", function(){ splitRowAt(parseInt(b.getAttribute("data-rsplit"), 10)); });
    });
    Array.prototype.forEach.call(tbody.querySelectorAll("[data-rup]"), function(b){
      b.addEventListener("click", function(){ moveRow(parseInt(b.getAttribute("data-rup"), 10), -1); });
    });
    Array.prototype.forEach.call(tbody.querySelectorAll("[data-rdown]"), function(b){
      b.addEventListener("click", function(){ moveRow(parseInt(b.getAttribute("data-rdown"), 10), 1); });
    });
    Array.prototype.forEach.call(tbody.querySelectorAll("[data-rjoin]"), function(b){
      b.addEventListener("click", function(){ joinToPrev(parseInt(b.getAttribute("data-rjoin"), 10)); });
    });
    Array.prototype.forEach.call(tbody.querySelectorAll("[data-rdel]"), function(b){
      b.addEventListener("click", function(){
        var idx = parseInt(b.getAttribute("data-rdel"), 10);
        var cur = currentGroups();
        cur.splice(idx, 1);
        writeGroups(cur);
      });
    });
  }

  function splitRowAt(idx){
    var cur = currentGroups();
    if(idx < 0 || idx >= cur.length) return;
    var parts = smartSplitOverline(cur[idx]);
    Array.prototype.splice.apply(cur, [idx, 1].concat(parts));
    writeGroups(cur);
  }
  function moveRow(idx, delta){
    var cur = currentGroups(), to = idx + delta;
    if(idx < 0 || to < 0 || idx >= cur.length || to >= cur.length) return;
    var tmp = cur[idx]; cur[idx] = cur[to]; cur[to] = tmp;
    writeGroups(cur);
  }
  function moveRowToEnd(idx){
    var cur = currentGroups();
    if(idx < 0 || idx >= cur.length - 1) return;
    var item = cur.splice(idx, 1)[0];
    cur.push(item);
    writeGroups(cur);
  }

  function oneMap(idx, val){ var m={}; m[idx]=val; return m; }

  function updateWTag(idx, val){
    var box=$("todo"); if(!box || !box.querySelector) return;
    var el=box.querySelector('.wtag[data-w="'+idx+'"]'); if(!el) return;
    var w=lineWidth(val);
    var st = w>state.cap ? 'bad' : (isSafe(w) ? 'good' : 'mid');
    el.textContent = fmtW(w)+'/'+state.cap+'px' +
      (w>state.cap ? ' 多'+fmtW(w-state.cap) : (isSafe(w) ? ' ✓' : ' 还差'+fmtW(state.cap-w)));
    el.className = 'wtag '+st;
  }
  function bindTodo(){
    var box=$("todo"); if(!box || !box.querySelectorAll) return;
    Array.prototype.forEach.call(box.querySelectorAll("input[data-idx]"), function(inp){
      var idx=parseInt(inp.getAttribute("data-idx"),10);
      updateWTag(idx, inp.value);
      inp.addEventListener("input", function(){ updateWTag(idx, inp.value); });
      inp.addEventListener("keydown", function(e){ if(e.key==="Enter"){ applyFixes(oneMap(idx, inp.value)); } });
    });
    Array.prototype.forEach.call(box.querySelectorAll("[data-split]"), function(b){
      b.addEventListener("click", function(){
        splitRowAt(parseInt(b.getAttribute("data-split"), 10));
      });
    });
    Array.prototype.forEach.call(box.querySelectorAll("[data-toend]"), function(b){
      b.addEventListener("click", function(){
        moveRowToEnd(parseInt(b.getAttribute("data-toend"), 10));
      });
    });
    Array.prototype.forEach.call(box.querySelectorAll("[data-use]"), function(b){
      b.addEventListener("click", function(){
        var idx=parseInt(b.getAttribute("data-use"),10);
        var inp=box.querySelector('input[data-idx="'+idx+'"]'); if(!inp) return;
        applyFixes(oneMap(idx, inp.value));
      });
    });
    Array.prototype.forEach.call(box.querySelectorAll("[data-join]"), function(b){
      b.addEventListener("click", function(){
        joinToPrev(parseInt(b.getAttribute("data-join"),10));
      });
    });
    var allBtn = box.querySelector("#fixAllBtn");
    if(allBtn){
      allBtn.addEventListener("click", function(){
        var map={};
        Array.prototype.forEach.call(box.querySelectorAll("input[data-idx]"), function(inp){
          map[parseInt(inp.getAttribute("data-idx"),10)] = inp.value;
        });
        applyFixes(map);
      });
    }
  }

  // 把改法写回输入框（但拆过条的场合按"条"替换更可靠：先还原成一条一条）
  function applyFixes(map){
    var groups = currentGroups(), out=[];
    groups.forEach(function(g,i){
      out.push((map[i]!==undefined && String(map[i])!=="") ? map[i] : g);
    });
    $("input").value = out.join("\n");
    compute();
  }

  // 把第 idx 条并到上一条末尾（"太空"的碎片多半就该这样合回去）
  function joinToPrev(idx){
    var gs = currentGroups();
    if(idx<=0 || idx>=gs.length) return;
    gs[idx-1] = gs[idx-1] + gs[idx];
    gs.splice(idx,1);
    $("input").value = gs.join("\n");
    compute();
  }

  // 一键删掉所有表情码（#32 等）和填充符号（= - _ ~ 等）；先按行拆条再清理，避免原本分好行的词粘在一起
  // 颜色码 #Y / #c008000 和价格小数点（14.5W）原样保留
  var FILL_SYM_ONE_RE = /[-=_~—－＝]/g;
  function stripEmojisAndSymbols(v){
    var text = String(v || "");
    if(!text.trim()) return { text: text, emojiCount: 0, symCount: 0 };
    var emoCount = (text.match(/#\d+/g) || []).length;
    var masked = text.replace(new RegExp(FORMAT_RE.source, "g"), "").replace(/#\d+/g, "");
    var symCount = (masked.match(FILL_SYM_ONE_RE) || []).length;
    if(!emoCount && !symCount) return { text: text, emojiCount: 0, symCount: 0 };

    var groups = splitInputText(text);
    var cleanRe = new RegExp("(?:" + FORMAT_RE.source + ")|[-=_~—－＝]+", "g");
    var cleaned = groups.map(function(g){
      var s = g.replace(/#(\d{2})(\d{2,})/g, "$2").replace(/#\d+/g, "");
      s = s.replace(cleanRe, function(m){ return m.charAt(0) === "#" ? m : ""; });
      return s.trim();
    }).filter(function(s){ return s !== ""; });

    return { text: cleaned.join("\n"), emojiCount: emoCount, symCount: symCount };
  }

  if(typeof globalThis !== "undefined"){
    globalThis.__chatAligner = {
      W: W,
      state: state,
      tokenize: tokenize,
      lineWidth: lineWidth,
      firstVisibleWidth: firstVisibleWidth,
      isSafe: isSafe,
      isSafeFor: isSafeFor,
      autoSplit: autoSplit,
      smartSplitOverline: smartSplitOverline,
      splitInputText: splitInputText,
      stripEmojisAndSymbols: stripEmojisAndSymbols,
      alignLine: alignLine,
      alignGroups: alignGroups,
      chunkTokens: chunkTokens,
      splitGroups: splitGroups
    };
  }

  /* ================= 绑定 ================= */
  if(typeof document === "undefined") return;
  function bindStep(btn,inp,delta,key,apply){
    $(btn).addEventListener("click",function(){
      var el=$(inp), v=(parseFloat(el.value)||0)+delta;
      v = Math.max(parseFloat(el.min), Math.min(parseFloat(el.max), v));
      el.value = v; state[key] = v; if(apply) apply(); compute();
    });
    $(inp).addEventListener("input",function(){
      var v=parseFloat(this.value); if(isNaN(v)) return;
      var lo=parseFloat(this.min), hi=parseFloat(this.max);
      if(isNaN(lo)) lo=0; if(isNaN(hi)) hi=200;          // min="0" 时不能用 || 兜底（0 会被当假值抬成 1）
      state[key] = Math.max(lo, Math.min(hi, v)); if(apply) apply();
      if(String(state[key]) !== this.value) this.value = state[key];   // 越界时把显示也拉回合法值
      compute();
    });
  }
  bindStep("maxEmoMinus","maxEmoji",-1,"maxEmoji");
  bindStep("maxEmoPlus","maxEmoji",1,"maxEmoji");

  // 高级里的两个数（没有 ± 按钮，直接输入）
  [["capacity","cap"],["emoWidth","emojiW"]].forEach(function(p){
    var el=$(p[0]); if(!el) return;
    el.addEventListener("input", function(){
      var v=parseFloat(this.value); if(isNaN(v)) return;
      var lo=parseFloat(this.min)||1, hi=parseFloat(this.max)||200;
      state[p[1]] = Math.max(lo, Math.min(hi, v));
      if(String(state[p[1]]) !== this.value) this.value = state[p[1]];
      compute();
    });
  });

  [["wCn","cn"],["wDigit","digit"],["wDash","dash"],["wUpper","upperW"],["wUpper2","upper"],["wLower","lower"]]
  .forEach(function(p){
    var el=$(p[0]);
    if(el) el.addEventListener("input", function(){
      var v=parseFloat(this.value); if(!isNaN(v) && v>0) W[p[1]]=v;
      compute();
    });
  });

  $("input").addEventListener("input",function(){
    var v = this.value;
    var runs = (v.match(/(?:#\d+[ ]*){2,}/g) || []).length;
    var glue = (v.match(/#\d{4,}/g) || []);
    $("inputTip").innerHTML = glue.length
      ? '<span style="color:var(--gold)">检测到 '+glue.length+' 处 <b>'+glue[0]+'</b> 这种写法：表情码和数字粘在一起，游戏会把 <b>#32140</b> 当成不存在的表情、把数字吞掉。已按 <b>#32</b> + 数字 分开计算，成品里会自动加 <b>-</b> 隔开。</span>'
      : (runs
        ? '<span style="color:var(--err)">检测到 '+runs+' 处连排表情（通常是以前填充留下的），建议点「🧹 连排表情压成 1 个」。</span>'
        : '<span style="color:var(--sub)">回车换下一条；同一条里想连着写就直接连。用 <b>空格</b> 隔开的每一段会各算一条。</span>');
    compute();
  });
  state.autoSplit = $("autoSplit").checked;
  $("autoSplit").addEventListener("change",function(){
    state.autoSplit = this.checked; compute();
  });

  $("demoBtn").addEventListener("click",function(){
    var raw = "#Y10W收死亡幽灵4级老家具20W-图纸也来#32#32-收60灵饰=55W-80灵饰--85W--120灵饰--250W140灵饰--380W垃圾玉魄100W-#32#32#32#32#32#32-小丸子=14.5W-大丸子73W#32#32神兽诞145W=-=";
    $("input").value = raw.replace(/(?:#\d+[ ]*){2,}/g, "#32");   // 示例里先把连排表情压掉，避免一上手就是一堆表情
    $("inputTip").innerHTML = '<span style="color:var(--sub)">这是你上次发的那一整段（已把连排表情压成 1 个）。勾着「自动拆条」时，工具会在 - = #32 处把它拆成一条一条，再各自补满。</span>';
    compute();
  });
  $("clearBtn").addEventListener("click",function(){ $("input").value=""; compute(); });

  $("alignBtn").addEventListener("click",function(){
    // 仍然超宽的那条保持原样：不替用户删他写的符号，只把能自动搞定的写好；末条也不多余补符号
    var gs = currentGroups();
    var aligned = alignGroups(gs, true);
    $("input").value = aligned.map(function(r, idx){
      return r.status === "over" ? gs[idx] : r.text;
    }).join("\n");
    compute();
  });

  // 连排表情（2 个以上 #32 紧挨着）压成 1 个——这些通常是以前填充留下来的，视觉上很挤
  $("cleanEmoBtn").addEventListener("click",function(){
    var v=$("input").value;
    $("input").value = v.replace(/(?:#\d+[ ]*){2,}/g, "#32");
    $("inputTip").innerHTML = '<span style="color:var(--sub)">已把连续 2 个以上的表情压成 1 个，其余内容没动。</span>';
    compute();
  });

  // 一键删掉所有表情码（#32 / #100）和填充符号（= - _ ~）；先拆条再清理，颜色码 #Y、小数点保留
  $("stripEmoBtn").addEventListener("click",function(){
    var v = $("input").value;
    if(!v.trim()){ $("inputTip").innerHTML = '<span style="color:var(--sub)">输入框是空的。</span>'; return; }
    var res = stripEmojisAndSymbols(v);
    if(res.emojiCount || res.symCount){
      $("input").value = res.text;
    }
    $("inputTip").innerHTML = (res.emojiCount || res.symCount)
      ? '<span style="color:var(--sub)">已删掉 <b>'+res.emojiCount+'</b> 个表情码和 <b>'+res.symCount+'</b> 个符号（= / - 等），并按行分开保留了颜色码 #Y 和小数点。'+
        '不想让成品再自动补表情，把下方「每条最多几个表情」设成 0。</span>'
      : '<span style="color:var(--sub)">没找到表情码或多余符号，内容没动。</span>';
    compute();
  });

  Array.prototype.forEach.call(document.querySelectorAll(".style-opt"),function(o){
    o.addEventListener("click",function(){
      Array.prototype.forEach.call(document.querySelectorAll(".style-opt"),function(x){ x.classList.remove("on"); });
      o.classList.add("on"); state.style = o.getAttribute("data-style");
      $("customRow").classList.toggle("show", state.style==="custom"); compute();
    });
  });
  $("customFill").addEventListener("input",function(){ state.customFill=this.value; compute(); });

  Array.prototype.forEach.call(document.querySelectorAll(".pos-opt"),function(o){
    o.addEventListener("click",function(){
      Array.prototype.forEach.call(document.querySelectorAll(".pos-opt"),function(x){ x.classList.remove("on"); });
      o.classList.add("on"); state.fillPos = o.getAttribute("data-pos"); compute();
    });
  });

  function copyResult(tipEl){
    var text=$("resultText").value, tip=tipEl || $("copyTip");
    if(!text){
      if(tip){ tip.textContent="成品还是空的，先输入几条信息"; tip.style.color="var(--err)";
        setTimeout(function(){ tip.textContent="没换行符，游戏会自己折行"; tip.style.color=""; },2000); }
      return;
    }
    function done(){
      if(tip){ tip.textContent="✅ 已复制，直接粘到游戏对话框"; tip.style.color="var(--ok)";
        setTimeout(function(){ tip.textContent="没换行符，游戏会自己折行"; tip.style.color=""; },2500); }
    }
    function fb(){ var ta=$("resultText"); ta.select(); try{ document.execCommand("copy"); done(); }catch(e){} }
    if(navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(text).then(done, fb);
    else fb();
  }
  $("copyBtn").addEventListener("click",function(){ copyResult($("copyTip")); });
  if($("quickCopyBtn")){
    $("quickCopyBtn").addEventListener("click",function(){ copyResult($("copyTip")); });
  }
  if($("addRowBtn")){
    $("addRowBtn").addEventListener("click",function(){
      var addInp = $("addRowInput");
      var v = addInp ? addInp.value.trim() : "";
      if(!v) return;
      var cur = currentGroups();
      cur.push(v);
      if(addInp) addInp.value = "";
      writeGroups(cur);
    });
  }
  if($("addRowInput")){
    $("addRowInput").addEventListener("keydown",function(e){
      if(e.key==="Enter"){ e.preventDefault(); $("addRowBtn").click(); }
    });
  }

  compute();
})();
