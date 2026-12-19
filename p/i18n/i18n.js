/* Klarita — μεταφράσεις οθόνης (Ελληνικά → English). Μεταφράζει ό,τι γράφει η εφαρμογή,
   όχι ό,τι γράφουν οι χρήστες (μηνύματα, σημειώσεις, πεδία).
   KKI18N.start(lang, url)  → μεταφράζει όλη τη σελίδα (και ό,τι εμφανίζεται μετά)
   KKI18N.make(dict)        → ξεχωριστός μεταφραστής για ένα κομμάτι (π.χ. PDF πλάνου) */
(function(){
  var GR = /[\u0370-\u03FF\u1F00-\u1FFF]/, SKIP_DEF = "textarea,input,script,style,[data-notr],.notr,.cb,.cmsgs .cb";
  var fold = function(s){ return s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase(); };
  var norm = function(s){ return s.replace(/\s+/g, " ").trim(); };
  var ATTR = ["placeholder", "aria-label", "title", "alt"];

  function make(dict, opt){
    opt = opt || {};
    var exact = new Map(), low = new Map(), pats = [], miss = new Set(), SKIP = opt.skip || SKIP_DEF;
    function add(d){
      Object.keys(d || {}).forEach(function(k){
        var v = d[k]; if(v == null || v === "" || v === k) return; k = norm(k); if(!k) return;
        if(k.indexOf("{}") < 0){ exact.set(k, v); low.set(fold(k), v); return; }
        var lit = k.replace(/\{\}/g, "").length; if(lit < 2) return;
        var re = "^" + k.split("{}").map(function(p){ return p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"); }).join("([\\s\\S]*?)") + "$";
        pats.push({ re: new RegExp(re), v: v, n: lit });
      });
      pats.sort(function(a, b){ return b.n - a.n; });
    }
    add(dict);
    function word(w){ if(exact.has(w)) return exact.get(w); var f = low.get(fold(w)); if(f == null) return null; return w === w.toUpperCase() && w !== w.toLowerCase() ? f.toUpperCase() : f; }
    function one(k, depth){
      var lw = word(k); if(lw != null) return lw;
      if(depth > 2) return null;
      for(var i = 0; i < pats.length; i++){
        var m = pats[i].re.exec(k); if(!m) continue;
        var g = m.slice(1), j = 0;
        return pats[i].v.replace(/\{\}/g, function(){ var x = g[j++] || ""; if(GR.test(x)){ var y = one(norm(x), depth + 1); if(y == null) y = parts(norm(x)); if(y != null) return y; } return x; });
      }
      var m2 = /^([^\u0370-\u03FF\u1F00-\u1FFFA-Za-z0-9«(]+)\s*(.+)$/.exec(k);
      if(m2 && depth < 2){ var y2 = one(m2[2], depth + 1); if(y2 != null) return m2[1] + " " + y2; }
      var m3 = /^(.+?)\s*([:;·.!?…✎✓✔⚠️▾▴›‹→←↓↑*]+)$/.exec(k);
      if(m3 && depth < 2){ var y3 = one(m3[1], depth + 1); if(y3 != null) return y3 + (/^[:;·.!?…]/.test(m3[2]) ? "" : " ") + m3[2]; }
      return null;
    }
    // τελευταία λύση: κομμάτια χωρισμένα με · – , : ( ) / — αν μεταφραστούν όλα· αλλιώς λέξη-λέξη μόνο αν μεταφραστούν όλες
    function parts(k){
      var bits = k.split(/(\s*[·•–—,:;\/()+=]\s*)/), any = false, all = true;
      var out = bits.map(function(b){ if(!GR.test(b)) return b; var t = word(b.trim()) || one(b.trim(), 1); if(t == null){ all = false; return b; } any = true; return t; });
      if(any && all) return out.join("");
      if(any && opt.partial){ bits.forEach(function(b){ if(GR.test(b) && word(b.trim()) == null && one(b.trim(), 1) == null && miss.size < 5000) miss.add(b.trim()); }); return out.join(""); }
      var ws = k.split(/(\s+)/), ok = true, got = false;
      var o2 = ws.map(function(b){ if(!GR.test(b)) return b; var w0 = word(b); if(w0 != null){ got = true; return w0; } var m = /^([«(]*)(.*?)([».,!?;:)]*)$/.exec(b), t = word(m[2]); if(t == null){ ok = false; return b; } got = true; return m[1] + t + m[3]; });
      return ok && got ? o2.join("") : null;
    }
    function tr(s){
      if(!s || !GR.test(s)) return s;
      var lead = s.match(/^\s*/)[0], trail = s.match(/\s*$/)[0], k = norm(s);
      var r = one(k, 0);
      if(r == null){ r = parts(k); if(r == null){ if(miss.size < 5000) miss.add(k); return s; } }
      return lead + r + trail;
    }
    function skip(el){ return el && el.closest && el.closest(SKIP); }
    function attrs(el){
      if(!el.getAttribute) return;
      for(var i = 0; i < ATTR.length; i++){ var a = el.getAttribute(ATTR[i]); if(a && GR.test(a)){ var v = tr(a); if(v !== a) el.setAttribute(ATTR[i], v); } }
      if(el.tagName === "A" && el.href && /klaritakalemi\.com\/el\//.test(el.href)) el.href = el.href.replace("/el/impressum", "/en/legal-notice").replace("/el/datenschutz", "/en/privacy");
      if(el.tagName === "INPUT" && /^(button|submit)$/.test(el.type) && GR.test(el.value)) el.value = tr(el.value);
    }
    function walk(root){
      if(!root) return;
      if(root.nodeType === 3){ if(root.parentElement && root.parentElement.tagName === "OPTION" && !root.parentElement.hasAttribute("value")) return; if(!skip(root.parentElement)){ var t = tr(root.nodeValue); if(t !== root.nodeValue) root.nodeValue = t; } return; }
      if(root.nodeType !== 1 && root.nodeType !== 9 && root.nodeType !== 11) return;
      if(root.nodeType === 1){ if(skip(root)) return; attrs(root); }
      var w = document.createTreeWalker(root, 5, { acceptNode: function(n){ return n.nodeType === 1 && skip(n) ? 2 : 1; } }), n;
      while((n = w.nextNode())){
        if(n.nodeType === 3){ var pe = n.parentElement; if(pe && pe.tagName === "OPTION" && !pe.hasAttribute("value")) continue; if(GR.test(n.nodeValue)){ var v = tr(n.nodeValue); if(v !== n.nodeValue) n.nodeValue = v; } }
        else attrs(n);
      }
    }
    return { add: add, tr: tr, walk: walk, attr: function(el){ if(el && el.nodeType === 1 && !skip(el)) attrs(el); }, missing: function(){ return Array.from(miss); }, clearMissing: function(){ miss.clear(); } };
  }

  // ---- όλη η σελίδα ----
  var T = null, on = false, lang = "el", dictCache = {};
  var mo = new MutationObserver(function(list){
    if(!on) return;
    for(var i = 0; i < list.length; i++){
      var r = list[i];
      if(r.type === "characterData") T.walk(r.target);
      else if(r.type === "attributes") T.attr(r.target);
      else for(var j = 0; j < r.addedNodes.length; j++) T.walk(r.addedNodes[j]);
    }
    if(GR.test(document.title)) document.title = T.tr(document.title);
  });
  var LOC = function(l){ return on && (!l || /^el/i.test(String(l))) ? "en-GB" : l; };
  ["toLocaleDateString", "toLocaleTimeString", "toLocaleString"].forEach(function(f){ var o = Date.prototype[f]; Date.prototype[f] = function(l, opt){ return o.call(this, LOC(l), opt); }; });
  var oA = window.alert, oC = window.confirm, oP = window.prompt;
  window.alert = function(m){ return oA.call(window, on ? T.tr(String(m)) : m); };
  window.confirm = function(m){ return oC.call(window, on ? T.tr(String(m)) : m); };
  window.prompt = function(m, d){ return oP.call(window, on ? T.tr(String(m)) : m, d); };
  function fetchDict(url){ if(!dictCache[url]) dictCache[url] = fetch(url, { cache: "no-cache" }).then(function(r){ return r.json(); }); return dictCache[url]; }

  window.KKI18N = {
    get lang(){ return lang; },
    get on(){ return on; },
    t: function(s){ return on ? T.tr(s) : s; },
    add: function(d){ if(T) T.add(d); if(on) T.walk(document.body); },
    missing: function(){ return T ? T.missing() : []; },
    make: make, fetch: fetchDict,
    start: function(l, url){
      lang = l === "en" ? "en" : "el"; document.documentElement.lang = lang;
      if(lang !== "en"){ on = false; mo.disconnect(); return Promise.resolve(false); }
      return fetchDict(url).then(function(d){
        T = make(d); on = true; if(document.body) T.walk(document.body); document.title = T.tr(document.title);
        mo.observe(document.documentElement, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ATTR });
        return true;
      }).catch(function(){ return false; });
    }
  };
})();
