use JSON::Fast;

# =============================================================================
# Reku::AST::Render —— rakuast-json 文档渲染：tree / dot / mermaid / 自包含 HTML。
# =============================================================================
unit module Reku::AST::Render;

sub html-escape(Str:D $s --> Str:D) {
    $s.subst('&', '&amp;', :g).subst('<', '&lt;', :g).subst('>', '&gt;', :g)
      .subst('"', '&quot;', :g).subst("'", '&#39;', :g);
}

sub dot-escape(Str:D $s --> Str:D) {
    $s.subst('\\', '\\\\', :g).subst('"', '\\"', :g).subst("\n", '\\n', :g);
}

sub fields-summary($n --> Str:D) {
    return '' unless ($n<fields> // Empty) ~~ Hash && $n<fields>.elems;
    $n<fields>.sort({ .key }).map(-> $p { $p.key ~ '=' ~ ($p.value // 'null') }).join(' ');
}

sub range-str($r --> Str:D) {
    return '-' unless $r.defined;
    "{$r<start>[0]}:{$r<start>[1]}..{$r<end>[0]}:{$r<end>[1]}";
}

our sub render-tree($doc --> Str:D) is export {
    my @nodes = @($doc<nodes>);
    my %by-id = @nodes.map(-> $n { $n<id> => $n });
    my @lines;
    my sub emit($n, Int $depth --> Nil) {
        my Str $fs = fields-summary($n);
        @lines.push: ('  ' x $depth) ~ "[{$n<id>}] {$n<type>} " ~ range-str($n<range>)
            ~ ($fs.chars ?? " $fs" !! '') ~ (($n<unsupported> // False) ?? ' (unsupported)' !! '');
        for @($n<children>) -> $cid {
            emit(%by-id{$cid}, $depth + 1) if %by-id{$cid}:exists;
        }
    }
    emit(@nodes[0], 0) if @nodes.elems;
    @lines.join("\n") ~ "\n";
}

our sub render-dot($doc --> Str:D) is export {
    my @nodes = @($doc<nodes>);
    my @lines = ('digraph ast {', '  node [shape=box, fontname="monospace", fontsize=10];');
    for @nodes -> $n {
        my Str $fs = fields-summary($n);
        my Str $label = $n<type> ~ (($n<range> // Any).defined ?? "\n" ~ range-str($n<range>) !! '')
            ~ ($fs.chars ?? "\n" ~ $fs !! '');
        @lines.push: '  n' ~ $n<id> ~ ' [label="' ~ dot-escape($label) ~ '"];';
    }
    for @nodes -> $n {
        for @($n<children>) -> $cid {
            @lines.push: '  n' ~ $n<id> ~ ' -> n' ~ $cid ~ ';';
        }
    }
    @lines.push: '}';
    @lines.join("\n") ~ "\n";
}

our sub render-mermaid($doc --> Str:D) is export {
    my @nodes = @($doc<nodes>);
    my @lines = ('graph TD');
    for @nodes -> $n {
        my Str $fs = fields-summary($n);
        my Str $label = $n<type> ~ ($fs.chars ?? ' ' ~ $fs !! '');
        $label = $label.subst('"', '#quot;', :g).subst("\n", ' ', :g);
        @lines.push: '  n' ~ $n<id> ~ '["' ~ $label ~ '"]';
    }
    for @nodes -> $n {
        for @($n<children>) -> $cid {
            @lines.push: '  n' ~ $n<id> ~ ' --> n' ~ $cid;
        }
    }
    @lines.join("\n") ~ "\n";
}

#| 自包含交互式 HTML 查看器（内联 CSS/JS，无外部网络资源）。
#| 源码行号 + 节点↔源码行点击联动 + 类型/字段/源码文本搜索 + 树按需展开懒渲染。
our sub render-html(
    $doc,
    Str:D :$title = 'RakuAST',
    Str:D :$source = '',
    --> Str:D
) is export {
    my Str $json = to-json($doc, :sorted-keys, :!pretty).subst('</', '<\/', :g);
    my Str $lines-json = to-json($source.lines.List, :!pretty).subst('</', '<\/', :g);
    my Str $title-html = html-escape($title);
    my Str $tpl = q:to/HTML/;
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>%%TITLE%% · AST</title>
<style>
  body { font-family: system-ui, sans-serif; margin: 0; display: flex; height: 100vh; }
  #side { width: 40%; min-width: 300px; overflow: auto; border-right: 1px solid #ccc; padding: 10px; box-sizing: border-box; }
  #main { flex: 1; overflow: auto; padding: 10px; box-sizing: border-box; }
  .node { cursor: pointer; white-space: pre-wrap; font-family: ui-monospace, Consolas, monospace; font-size: 12px; padding: 1px 2px; border-radius: 3px; }
  .node:hover, .node.sel { background: #e6f0ff; }
  .toggle { display: inline-block; width: 1em; color: #555; user-select: none; }
  .type { color: #0b4f9c; font-weight: 600; }
  .range { color: #777; }
  .fields { color: #8a3b00; }
  .kids { margin-left: 14px; border-left: 1px dotted #ccc; padding-left: 6px; }
  #detail { background: #f7f7f9; padding: 8px; border: 1px solid #ddd; margin-bottom: 10px; }
  #filter { width: 100%; box-sizing: border-box; margin-bottom: 6px; padding: 4px; }
  #stats { color: #666; font-size: 12px; margin-bottom: 6px; }
  #src { font-family: ui-monospace, Consolas, monospace; font-size: 12px; }
  .src-line { display: flex; white-space: pre; padding: 0 2px; border-radius: 2px; }
  .src-line:hover { background: #f2f6ff; cursor: pointer; }
  .src-line .ln { color: #999; min-width: 3.5em; text-align: right; padding-right: 0.8em; user-select: none; }
  .src-line .txt { white-space: pre-wrap; word-break: break-word; }
  .src-line.line-hl { background: #fff7cc; }
  mark { background: #ffd54f; color: inherit; }
  .empty { color: #888; padding: 6px; }
</style>
</head>
<body>
<div id="side">
  <input id="filter" placeholder="search type / fields / source text...">
  <div id="stats"></div>
  <div id="tree"></div>
</div>
<div id="main">
  <div id="detail">click a node or a source line</div>
  <div id="src"></div>
</div>
<script id="ast-data" type="application/json">%%AST_JSON%%</script>
<script id="source-data" type="application/json">%%SOURCE_LINES%%</script>
<script>
(function() {
  const doc = JSON.parse(document.getElementById('ast-data').textContent);
  const lines = JSON.parse(document.getElementById('source-data').textContent);
  const byId = new Map(doc.nodes.map(n => [n.id, n]));
  const treeEl = document.getElementById('tree');
  const detailEl = document.getElementById('detail');
  const srcEl = document.getElementById('src');
  const filterEl = document.getElementById('filter');
  const statEl = document.getElementById('stats');
  const expanded = new Set([doc.root]);
  let selectedId = null;
  let searchHits = null;

  function esc(s) { return String(s).replace(/[&<>"]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c])); }
  function rangeStr(r) { return r ? r.start[0]+':'+r.start[1]+'..'+r.end[0]+':'+r.end[1] : '-'; }
  function fieldsStr(f) { return Object.keys(f || {}).sort().map(k => k+'='+f[k]).join(' '); }
  function childIds(n) { return (n.children || []).filter(c => byId.has(c)); }
  function endLine(r) {
    let e = r.end[0];
    if (e > r.start[0] && r.end[1] === 0) e--;
    return e;
  }
  function sourceOf(n) {
    if (!n.range) return '';
    return lines.slice(n.range.start[0], endLine(n.range) + 1).join('\n');
  }
  function rowHtml(n, withToggle) {
    const kids = childIds(n);
    let toggle = '';
    if (withToggle) toggle = '<span class="toggle">' + (kids.length ? (expanded.has(n.id) ? '▾' : '▸') : '·') + '</span> ';
    return toggle + '<span class="type">[' + n.id + '] ' + esc(n.type) + '</span> <span class="range">' + rangeStr(n.range) + '</span> <span class="fields">' + esc(fieldsStr(n.fields)) + '</span>';
  }
  function renderNode(id) {
    const n = byId.get(id); if (!n) return null;
    const wrap = document.createElement('div'); wrap.className = 'node-wrap';
    const row = document.createElement('div');
    row.className = 'node' + (selectedId === id ? ' sel' : '');
    row.dataset.id = id;
    row.innerHTML = rowHtml(n, true);
    const kids = childIds(n);
    const tog = row.querySelector('.toggle');
    if (tog) tog.onclick = (e) => {
      e.stopPropagation();
      if (!kids.length) return;
      if (expanded.has(id)) expanded.delete(id); else expanded.add(id);
      renderTree();
    };
    row.onclick = (e) => { e.stopPropagation(); selectNode(n); };
    wrap.appendChild(row);
    if (kids.length && expanded.has(id)) {
      const box = document.createElement('div'); box.className = 'kids';
      for (const c of kids) { const el = renderNode(c); if (el) box.appendChild(el); }
      wrap.appendChild(box);
    }
    return wrap;
  }
  function renderTree() {
    treeEl.innerHTML = '';
    const rootEl = renderNode(doc.root);
    if (rootEl) treeEl.appendChild(rootEl);
    statEl.textContent = 'nodes: ' + doc.nodes.length + (searchHits ? ' | matches: ' + searchHits.length : '');
  }
  function matchesQuery(n, q) {
    const hay = [n.type, fieldsStr(n.fields), sourceOf(n)].join('\n').toLowerCase();
    return hay.indexOf(q) !== -1;
  }
  function renderSearch() {
    treeEl.innerHTML = '';
    if (!searchHits || !searchHits.length) {
      treeEl.innerHTML = '<div class="empty">no matches</div>';
      statEl.textContent = 'nodes: ' + doc.nodes.length + ' | matches: 0';
      return;
    }
    for (const n of searchHits) {
      const row = document.createElement('div');
      row.className = 'node' + (selectedId === n.id ? ' sel' : '');
      row.dataset.id = n.id;
      row.innerHTML = rowHtml(n, false);
      row.onclick = (e) => { e.stopPropagation(); selectNode(n); };
      treeEl.appendChild(row);
    }
    statEl.textContent = 'nodes: ' + doc.nodes.length + ' | matches: ' + searchHits.length;
  }
  function renderSource(range) {
    const sl = range ? range.start[0] : -1;
    const el = range ? endLine(range) : -1;
    let html = '';
    for (let i = 0; i < lines.length; i++) {
      let lineHtml = esc(lines[i]);
      const hit = range && i >= sl && i <= el;
      if (hit) {
        let cs = 0, ce = lines[i].length;
        if (i === range.start[0]) cs = Math.min(range.start[1], lines[i].length);
        if (i === endLine(range)) ce = Math.min(range.end[1], lines[i].length);
        if (ce < cs) ce = cs;
        if (ce > cs) lineHtml = esc(lines[i].slice(0, cs)) + '<mark>' + esc(lines[i].slice(cs, ce)) + '</mark>' + esc(lines[i].slice(ce));
      }
      html += '<div class="src-line' + (hit ? ' line-hl' : '') + '" data-line="' + i + '"><span class="ln">' + (i + 1) + '</span><span class="txt">' + lineHtml + '</span></div>';
    }
    srcEl.innerHTML = html;
    const mark = srcEl.querySelector('mark');
    if (mark && mark.scrollIntoView) mark.scrollIntoView({block:'center'});
  }
  function selectNode(n) {
    selectedId = n.id;
    let p = n.parent;
    while (p !== null && p !== undefined && byId.has(p)) { expanded.add(p); p = byId.get(p).parent; }
    if (searchHits) renderSearch(); else renderTree();
    const row = treeEl.querySelector('.node[data-id="' + n.id + '"]');
    if (row && row.scrollIntoView) row.scrollIntoView({block:'nearest'});
    detailEl.innerHTML = '<b>' + esc(n.type) + '</b> (#' + n.id + ')<br>path: ' + esc(n.path || '') + '<br>range: ' + rangeStr(n.range) + '<br>fields: <code>' + esc(JSON.stringify(n.fields || {})) + '</code>';
    renderSource(n.range);
  }
  filterEl.oninput = (e) => {
    const q = e.target.value.trim().toLowerCase();
    if (!q) { searchHits = null; renderTree(); return; }
    searchHits = doc.nodes.filter(n => matchesQuery(n, q));
    renderSearch();
  };
  srcEl.onclick = (e) => {
    const lineEl = e.target.closest ? e.target.closest('.src-line') : null;
    if (!lineEl) return;
    const line = +lineEl.dataset.line;
    const cands = doc.nodes.filter(n => {
      if (!n.range || n.range.to <= n.range.from) return false;
      const s = n.range.start[0];
      const en = (n.range.end[0] > s && n.range.end[1] === 0) ? n.range.end[0] - 1 : n.range.end[0];
      return line >= s && line <= en;
    }).sort((a, b) => (a.range.to - a.range.from) - (b.range.to - b.range.from) || b.id - a.id);
    if (cands.length) selectNode(cands[0]);
  };
  renderSource(null);
  renderTree();
})();
</script>
</body>
</html>
HTML
    $tpl.subst('%%AST_JSON%%', { $json }, :g)
        .subst('%%SOURCE_LINES%%', { $lines-json }, :g)
        .subst('%%TITLE%%', { $title-html }, :g);
}
